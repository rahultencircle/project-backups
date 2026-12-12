#!/usr/bin/env bash
# Side-by-side comparison: the earlier prompt-built design (legacy-backup.sh,
# a reconstruction) versus the project-backups scripts, on the same sample
# projects, each in its own fake HOME with a local bare repo standing in for GitHub.
# Prints one result line per check:  CHECK | legacy | new
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export BATS_TEST_DIRNAME="$HERE/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=../helpers.bash
# shellcheck disable=SC1091
. "$HERE/../helpers.bash"
LEGACY="$HERE/legacy-backup.sh"

row() { printf '%s | %s | %s\n' "$1" "$2" "$3"; }
yn() { if "$@" >/dev/null 2>&1; then echo PASS; else echo FAIL; fi; }

# Fresh world for one version. $1 = name, $2 = "clean" or "token" (an MCP arg holding a bare token)
world() {
  export BATS_TEST_TMPDIR="$WORK/$1-$2-$RANDOM"
  mkdir -p "$BATS_TEST_TMPDIR"
  common_setup
  mkdir -p "$HOME/.local/bin"
  # Stub `claude` so restores record the MCP servers they would add.
  printf '#!/bin/sh\necho "$*" >> "$HOME/claude-calls.log"\n' > "$HOME/.local/bin/claude"; chmod +x "$HOME/.local/bin/claude"
  if [ "$2" = "clean" ]; then
    jq --arg p "$PROJ" '.projects[$p].mcpServers.local.args = ["--verbose"]' "$HOME/.claude.json" > "$HOME/cj" && mv "$HOME/cj" "$HOME/.claude.json"
  fi
  if [ "$1" = "legacy" ]; then
    git clone -q "$REMOTE" "$PB_DIR" 2>/dev/null
    mkdir -p "$PB_DIR/_tools"; printf 'sample-project|%s\n' "$PROJ" > "$PB_DIR/_tools/projects.txt"
    cp "$LEGACY" "$PB_DIR/_tools/backup.sh"
    printf '.lock/\n_tools/last-*.txt\n' > "$PB_DIR/.gitignore"
    export LEGACY_REMOTE="$REMOTE"
  else
    run_setup >/dev/null 2>&1
    bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null 2>&1
  fi
}
backup() { bash "$PB_DIR/_tools/backup.sh" >/dev/null 2>&1; }

# Legacy restore = the mechanical parts of its RESTORE.md (copy files, memory, global folders).
# Settings merge, MCP re-adding and secret filling are manual in that design.
legacy_restore() {
  local d="$HOME/restore-test/sample-project" enc
  mkdir -p "$d"; rsync -a "$PB_DIR/sample-project/project/" "$d/"
  enc="$(printf '%s' "$d" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$HOME/.claude/projects/$enc/memory"; rsync -a "$PB_DIR/sample-project/memory/" "$HOME/.claude/projects/$enc/memory/"
  for x in agents skills; do mkdir -p "$HOME/.claude/$x"; rsync -a "$PB_DIR/_global/$x/" "$HOME/.claude/$x/"; done
  cp "$PB_DIR/_global/CLAUDE.md" "$HOME/.claude/CLAUDE.md"
}
new_mac() {
  local name="$1"
  ORIG_HOME="$HOME"; ORIG_PROJ="$PROJ"
  export HOME="$BATS_TEST_TMPDIR/newmac"; export PB_DIR="$HOME/claude-backups" PB_LOCAL_STATE="$HOME/.config/project-backups"
  mkdir -p "$HOME/.local/bin"; cp "$ORIG_HOME/.local/bin/claude" "$HOME/.local/bin/claude"
  git clone -q "$REMOTE" "$PB_DIR" 2>/dev/null
  if [ "$name" = "legacy" ]; then legacy_restore
  else
    bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --global >/dev/null 2>&1
    sed -i 's/ = $/ = filled-from-password-manager/' "$HOME/claude-restore-secrets.txt" 2>/dev/null
    bash "$PB_DIR/_tools/restore.sh" --apply-secrets >/dev/null 2>&1
  fi
}

compare_restore() {
  local d="$HOME/restore-test/sample-project" enc oenc
  enc="$(printf '%s' "$d" | sed 's/[^A-Za-z0-9]/-/g')"; oenc="$(printf '%s' "$ORIG_PROJ" | sed 's/[^A-Za-z0-9]/-/g')"
  R_FILES=$(yn diff -rq -x .env -x .git -x node_modules -x .mcp.json -x .claude -x RESTORE-CHECKLIST.md "$ORIG_PROJ" "$d")
  R_MEM=$(yn diff -rq "$ORIG_HOME/.claude/projects/$oenc/memory" "$HOME/.claude/projects/$enc/memory")
  R_GLOBAL=$(yn sh -c "diff -rq '$ORIG_HOME/.claude/agents' '$HOME/.claude/agents' && diff -rq '$ORIG_HOME/.claude/skills' '$HOME/.claude/skills' && diff -q '$ORIG_HOME/.claude/CLAUDE.md' '$HOME/.claude/CLAUDE.md'")
  R_HOOKS=$(yn test -f "$HOME/bin/hook.sh")
  R_SETTINGS=$(yn sh -c "jq -e '.hooks.Stop[0].hooks[0].command == \"~/bin/hook.sh --quiet\"' '$HOME/.claude/settings.json'")
  R_PROJ_MCP=$(yn sh -c "jq -e '.mcpServers.wp.command == \"npx\" and .mcpServers.wp.env.WP_PASSWORD != \"REDACTED\"' '$d/.mcp.json'")
  R_USER_MCP=$(yn grep -q 'mcp add-json --scope user github' "$HOME/claude-calls.log")
  R_LOCAL_MCP=$(yn grep -q 'mcp add-json --scope local local' "$HOME/claude-calls.log")
}

pushed_has_secret() {
  local d="$WORK/pushed-$RANDOM"; git clone -q "$REMOTE" "$d" 2>/dev/null || return 1
  grep -rqF -e "$FAKE_GH_TOKEN" -e hunter2-real-pass "$d" && return 0
  git -C "$d" log -p | grep -qF -e "$FAKE_GH_TOKEN" -e hunter2-real-pass && return 0
  gitleaks detect --source "$d" --no-banner --redact >/dev/null 2>&1 || return 0
  return 1
}

declare -A R
for v in legacy new; do
  # 1. Completeness after backup + test restore
  world "$v" clean; backup; R[$v.backup]=$([ -s "$PB_DIR/_tools/last-success.txt" ] && echo PASS || echo FAIL)
  new_mac "$v"; compare_restore
  R[$v.files]=$R_FILES; R[$v.mem]=$R_MEM; R[$v.global]=$R_GLOBAL; R[$v.hooks]=$R_HOOKS; R[$v.settings]=$R_SETTINGS
  R[$v.projmcp]=$R_PROJ_MCP; R[$v.usermcp]=$R_USER_MCP; R[$v.localmcp]=$R_LOCAL_MCP

  # 2. Secrets: clean fixture, then an MCP server with a bare token after --api-key
  world "$v" clean; backup; R[$v.nosecret]=$(pushed_has_secret && echo FAIL || echo PASS)
  world "$v" token; rc=0; backup || rc=$?
  if pushed_has_secret; then R[$v.token]="FAIL (token pushed)"
  elif [ "$rc" -ne 0 ]; then R[$v.token]="FAIL (whole backup blocked every run until fixed by hand)"
  else R[$v.token]="PASS (token redacted, backup ran)"; fi

  # 3. Failure recovery
  world "$v" clean; backup
  mkdir -p "$PB_DIR/.lock"; echo 999999 > "$PB_DIR/.lock/pid"; R[$v.lock]=$(yn backup)

  world "$v" clean; backup
  mkdir -p "$PB_DIR/.git/rebase-merge"; R[$v.rebase]=$(yn backup)

  world "$v" clean; backup
  echo "changed before the blocked run" >> "$PROJ/notes/today.md"
  printf 'aws_access_key_id = %s\naws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCYzEXAMPLEKEY\n' "$FAKE_AWS_KEY" > "$PROJ/notes/oops.txt"
  backup; blocked=$?
  rm "$PROJ/notes/oops.txt"; echo "edit" >> "$PROJ/notes/today.md"
  other="$BATS_TEST_TMPDIR/other"; git clone -q "$REMOTE" "$other" 2>/dev/null
  echo n > "$other/NOTE.md"; git -C "$other" add NOTE.md; git -C "$other" commit -qm n; git -C "$other" push -q origin HEAD:main 2>/dev/null
  if [ "$blocked" -eq 0 ]; then R[$v.afterscan]="FAIL (secret not blocked)"
  elif backup; then R[$v.afterscan]=PASS
  elif backup; then R[$v.afterscan]="PASS on second try"
  else R[$v.afterscan]="FAIL (stuck: $(head -1 "$PB_DIR/_tools/last-error.txt" 2>/dev/null))"; fi

  world "$v" clean; backup
  other="$BATS_TEST_TMPDIR/other"; git clone -q "$REMOTE" "$other" 2>/dev/null
  echo n > "$other/NOTE2.md"; git -C "$other" add NOTE2.md; git -C "$other" commit -qm n; git -C "$other" push -q origin HEAD:main 2>/dev/null
  echo "edit" >> "$PROJ/notes/today.md"; R[$v.behind]=$(yn backup)

  world "$v" clean; backup
  export PB_LOCAL_STATE="$HOME/.config/second-computer"
  if backup; then R[$v.twocomputers]="FAIL (second computer also backs up)"; else R[$v.twocomputers]="PASS (second computer refused)"; fi
done

row "Backup runs" "${R[legacy.backup]}" "${R[new.backup]}"
row "Restored project files identical" "${R[legacy.files]}" "${R[new.files]}"
row "Restored Claude memory identical" "${R[legacy.mem]}" "${R[new.mem]}"
row "Restored agents, skills, CLAUDE.md identical" "${R[legacy.global]}" "${R[new.global]}"
row "Hook scripts restored" "${R[legacy.hooks]}" "${R[new.hooks]}"
row "Settings restored without hand-merging" "${R[legacy.settings]}" "${R[new.settings]}"
row "Project MCP servers restored with secrets filled" "${R[legacy.projmcp]}" "${R[new.projmcp]}"
row "User MCP servers re-added" "${R[legacy.usermcp]}" "${R[new.usermcp]}"
row "Local MCP servers re-added" "${R[legacy.localmcp]}" "${R[new.localmcp]}"
row "No secret in pushed repo (gitleaks over full history)" "${R[legacy.nosecret]}" "${R[new.nosecret]}"
row "MCP arg like --api-key <token>" "${R[legacy.token]}" "${R[new.token]}"
row "Recovers from a lock left by a crashed run" "${R[legacy.lock]}" "${R[new.lock]}"
row "Recovers from an interrupted rebase" "${R[legacy.rebase]}" "${R[new.rebase]}"
row "Recovers after a secret block, with GitHub ahead" "${R[legacy.afterscan]}" "${R[new.afterscan]}"
row "Pushes when GitHub has a newer commit" "${R[legacy.behind]}" "${R[new.behind]}"
row "Stops a second computer backing up the same repo" "${R[legacy.twocomputers]}" "${R[new.twocomputers]}"

# 4. Upgrade: an install made by the earlier design, taken over by setup.sh
world legacy clean; backup; echo "edit" >> "$PROJ/notes/today.md"; backup
mkdir -p "$HOME/Library/LaunchAgents"
printf '<plist><dict><string>%s/_tools/backup.sh</string></dict></plist>\n' "$PB_DIR" > "$HOME/Library/LaunchAgents/com.example.claude-backup.plist"
before="$(git --git-dir="$REMOTE" rev-list --count main)"
up_ok=FAIL
if bash "$SCRIPTS/setup.sh" --user test-user --time 20:00 --local-remote "$REMOTE" >/dev/null 2>&1 \
   && echo "after upgrade" >> "$PROJ/notes/today.md" && bash "$PB_DIR/_tools/backup.sh" >/dev/null 2>&1; then
  after="$(git --git-dir="$REMOTE" rev-list --count main)"
  if [ "$after" -gt "$before" ] && git --git-dir="$REMOTE" merge-base --is-ancestor "$(git --git-dir="$REMOTE" rev-list --max-parents=0 main | tail -1)" main \
     && grep -q "sample-project" "$PB_DIR/_tools/projects.txt" \
     && [ ! -f "$HOME/Library/LaunchAgents/com.example.claude-backup.plist" ] \
     && [ "$(find "$HOME/Library/LaunchAgents" -name "*.plist" | wc -l)" -eq 1 ]; then
    up_ok="PASS ($before old commits kept, project list kept, old job retired, one job left)"
  fi
fi
row "Upgrade from the earlier install" "n/a" "$up_ok"
