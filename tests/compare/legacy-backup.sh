#!/usr/bin/env bash
# Reference reconstruction of the earlier prompt-built backup.sh (design v5),
# written line by line from that prompt, used only to compare against the new
# scripts. It is NOT the exact script on anyone's Mac: each Claude session wrote
# its own copy from the prompt.
set -euo pipefail
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
cd "$HOME/claude-backups"
EXPECTED="${LEGACY_REMOTE:?}"
ERR="_tools/last-error.txt"
trap 'echo "line $LINENO" > "$ERR"' ERR

if mkdir .lock 2>/dev/null; then :; else
  pid="$(cat .lock/pid 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo "locked" > "$ERR"; exit 1; fi
  rm -rf .lock; mkdir .lock
fi
echo $$ > .lock/pid; trap 'rm -rf .lock' EXIT

git rebase --abort 2>/dev/null || true
git reset -q 2>/dev/null || true

[ "$(git ls-remote --get-url origin)" = "$EXPECTED" ] || { echo "remote" > "$ERR"; exit 1; }
if [ -n "$(git ls-remote --heads "$EXPECTED" main)" ]; then
  git pull -q --rebase "$EXPECTED" main || { git rebase --abort 2>/dev/null || true; echo "pull failed" > "$ERR"; exit 1; }
fi

red='def red: if type=="object" then with_entries(
  if (.key=="env" or .key=="headers") then .value="REDACTED"
  elif (.key|test("(token|secret|password|passwd|api.?key|auth|bearer|credential|cookie)";"i")) and (.value|type)=="string" then .value="REDACTED"
  elif .key=="args" and (.value|type)=="array" then .value|=map(if type=="string" and test("(token|secret|password|passwd|api.?key|auth|bearer|credential|cookie)|\\?";"i") then "REDACTED" else . end)
  elif .key=="url" and (.value|type)=="string" and (.value|test("(token|secret|password|passwd|api.?key|auth|bearer|credential|cookie)|\\?";"i")) then .value="REDACTED"
  else .value|=red end) elif type=="array" then map(red) else . end;'

slugs=""
while IFS='|' read -r slug path; do
  [ -n "$slug" ] || continue
  mkdir -p "$slug/project"
  rc=0
  rsync -a --delete --delete-excluded --max-size=20m \
    --exclude=.git --exclude=node_modules --exclude=build --exclude=dist --exclude=.next --exclude=vendor \
    --exclude=.venv --exclude=__pycache__ --exclude='.env*' --exclude='*.pem' --exclude='*.key' --exclude='*.p12' \
    --exclude='*.pfx' --exclude='id_rsa*' --exclude='id_ed25519*' --exclude='id_ecdsa*' --exclude=/.mcp.json \
    --exclude='/.claude/settings*.json' --exclude='*.log' --exclude=.DS_Store "$path/" "$slug/project/" || rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 24 ] || { echo "rsync $rc" > "$ERR"; exit 1; }
  enc="$(printf '%s' "$path" | sed 's/[^A-Za-z0-9]/-/g')"
  if [ -d "$HOME/.claude/projects/$enc/memory" ]; then mkdir -p "$slug/memory"; rsync -a --delete "$HOME/.claude/projects/$enc/memory/" "$slug/memory/"; fi
  [ -f "$path/.mcp.json" ] && jq "$red . | red" "$path/.mcp.json" > "$slug/mcp-project.json"
  [ -f "$path/.claude/settings.json" ] && jq "$red . | red" "$path/.claude/settings.json" > "$slug/claude-settings.json"
  jq --arg p "$path" "$red .projects[\$p].mcpServers // {} | red" "$HOME/.claude.json" > "$slug/mcp-local.json"
  printf 'path=%s\n' "$path" > "$slug/meta.txt"
  slugs="$slugs $slug"
done < _tools/projects.txt

mkdir -p _global
C="$HOME/.claude"
[ -f "$C/CLAUDE.md" ] && cp "$C/CLAUDE.md" _global/
for d in agents skills commands hooks output-styles; do [ -d "$C/$d" ] && { mkdir -p "_global/$d"; rsync -a --delete "$C/$d/" "_global/$d/"; }; done
[ -f "$C/settings.json" ] && jq "$red . | red" "$C/settings.json" > _global/settings.json
jq "$red .mcpServers // {} | red" "$HOME/.claude.json" > _global/mcp-user.json

git add -A
if ! git diff --cached --quiet; then
  if gitleaks git --help >/dev/null 2>&1; then scan=(gitleaks git --pre-commit --staged --redact --no-banner .)
  else scan=(gitleaks protect --staged --redact --no-banner --source .); fi
  if ! "${scan[@]}" >/dev/null 2>&1; then git reset -q; echo "gitleaks finding" > "$ERR"; exit 1; fi
  git commit -q -m "backup$slugs"
  n=0
  until git push -q "$EXPECTED" HEAD:main 2>/dev/null; do
    n=$((n+1)); [ "$n" -ge 3 ] && { echo "push failed" > "$ERR"; exit 1; }
    git pull -q --rebase "$EXPECTED" main
  done
fi
date > _tools/last-success.txt
rm -f "$ERR"
