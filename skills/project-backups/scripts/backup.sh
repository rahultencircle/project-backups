#!/usr/bin/env bash
# project-backups: back up registered Claude Code projects and your user-level
# Claude Code setup to your own private GitHub repo.
#
# Safe to run any time: by launchd on a schedule, or by hand.
#   bash ~/claude-backups/_tools/backup.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

LAST_ERROR="$PB_TOOLS/last-error.txt"
LAST_SUCCESS="$PB_TOOLS/last-success.txt"
CURRENT_STEP="starting"

# A nightly failure would otherwise stay silent until someone runs backup status.
notify() {
  [ "${PB_NO_NOTIFY:-0}" = "1" ] || ! command -v osascript >/dev/null 2>&1 \
    || osascript -e 'display notification "Run /backup-status in Claude Code to see why." with title "Claude backup needs attention"' >/dev/null 2>&1 || true
}
fail() {
  [ -d "$PB_TOOLS" ] && printf '%s | %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" > "$LAST_ERROR"
  notify
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}
# Shared checks stop with die; record those for backup status too.
die() { fail "$*"; }

load_config
set_path
cd "$PB_DIR"
# A dropped connection or a prompt must end the run, not hang it: while one run hangs,
# launchd starts no new ones. Fail after ~30s to connect or ~60s of silence instead.
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh} -o BatchMode=yes -o ConnectTimeout=30 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"
on_err() { printf '%s | failed during: %s (line %s)\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$CURRENT_STEP" "$1" > "$LAST_ERROR"; notify; }
trap 'on_err $LINENO' ERR

# ---- Lock: one run at a time; a lock left by a dead process is removed. ----
LOCK="$PB_DIR/.lock"
LOCK_WAIT="${PB_LOCK_WAIT:-300}"
acquire_lock() {
  local waited=0 pid
  while ! mkdir "$LOCK" 2>/dev/null; do
    pid="$(cat "$LOCK/pid" 2>/dev/null || true)"
    # The owner may have just made the folder and not yet written its pid.
    [ -n "$pid" ] || { sleep 1; pid="$(cat "$LOCK/pid" 2>/dev/null || true)"; }
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
      rm -rf "$LOCK"; continue
    fi
    [ "$waited" -ge "$LOCK_WAIT" ] && fail "Another backup (pid $pid) is still running after ${LOCK_WAIT}s."
    sleep 5; waited=$((waited + 5))
  done
  echo $$ > "$LOCK/pid"
  trap 'rm -rf "$LOCK"' EXIT
}
CURRENT_STEP="lock"
acquire_lock

# ---- Only one computer may back up into this repo. ----
CURRENT_STEP="owner check"
OWNER_FILE="$PB_TOOLS/machine.txt"
ME="$(machine_id)"
if [ -f "$OWNER_FILE" ]; then
  OWNER="$(head -n1 "$OWNER_FILE" | cut -d'|' -f1)"
  if [ "$OWNER" != "$ME" ]; then
    fail "This repo is backed up by another computer ($(cut -d'|' -f2 "$OWNER_FILE")). Stop backups there first, then run setup.sh --take-over here."
  fi
fi

# ---- Start clean, so one failed run never blocks the next. ----
CURRENT_STEP="clean start"
if [ -d .git/rebase-merge ] || [ -d .git/rebase-apply ]; then git rebase --abort 2>/dev/null || rm -rf .git/rebase-merge .git/rebase-apply; fi
if [ -f .git/MERGE_HEAD ]; then git merge --abort 2>/dev/null || true; fi
git reset -q 2>/dev/null || true

# ---- Remote guard ----
remote_guard() {
  local got pushurl
  got="$(git ls-remote --get-url origin 2>/dev/null || true)"
  [ "$got" = "$REMOTE_URL" ] || fail "origin is '$got', expected '$REMOTE_URL'. Not pushing."
  pushurl="$(git config --get remote.origin.pushurl || true)"
  [ -z "$pushurl" ] || fail "remote.origin.pushurl is set ($pushurl). Remove it; not pushing."
  check_private "$REMOTE_URL" || fail "Privacy check failed."
}
CURRENT_STEP="remote guard"
remote_guard

CURRENT_STEP="pull"
if [ -n "$(git ls-remote --heads "$REMOTE_URL" main 2>/dev/null || true)" ]; then
  # Trimmed history on GitHub shares no commit with an older clone: follow it. The files
  # here are rebuilt from the projects below, so nothing in them is lost.
  git fetch -q "$REMOTE_URL" main
  # Only this Mac writes _tools/ (scripts, job template, config) and the secret-scan allow list.
  # A change made on GitHub (a leaked or forgotten deploy key) must never run here: stop before pulling it.
  if base="$(git merge-base HEAD FETCH_HEAD 2>/dev/null)" && ! git diff --quiet "$base" FETCH_HEAD -- _tools .gitleaksignore; then
    fail "The backup tools in _tools/ or .gitleaksignore were changed on GitHub, not by this Mac. Not running them. If you moved backups to another Mac, stop backups here. Otherwise revert that commit on GitHub and check the repo's deploy keys, then back up again."
  fi
  if git rev-parse -q --verify HEAD >/dev/null && ! git merge-base HEAD FETCH_HEAD >/dev/null 2>&1; then
    # A rebuilt history naming another owner means backups moved: never take them back.
    remote_owner="$(git show FETCH_HEAD:_tools/machine.txt 2>/dev/null | head -n1 | cut -d'|' -f1 || true)"
    [ -z "$remote_owner" ] || [ "$remote_owner" = "$ME" ] \
      || fail "On GitHub, these backups now belong to another computer. Stop backups on this Mac, or run setup.sh --take-over here if that computer is gone."
    # Mixed reset: the files here, including this Mac's own _tools/ scripts, stay as they are and win.
    git reset -q FETCH_HEAD
    warn "The backup history on GitHub was trimmed; this copy now follows it."
  fi
  if ! git pull -q --rebase --autostash "$REMOTE_URL" main; then
    git rebase --abort 2>/dev/null || true
    fail "git pull --rebase failed. Nothing pushed."
  fi
fi

require_rsync
# rsync exit 24 = some files vanished during the copy; harmless.
rs() { local rc=0; "$RSYNC" "$@" || rc=$?; [ "$rc" -eq 0 ] || [ "$rc" -eq 24 ] || return "$rc"; }

# ---- Projects ----
SLUGS=(); MISSING=()
PROJECTS="$PB_TOOLS/projects.txt"
touch "$PROJECTS"
while IFS='|' read -r slug path <&3 || [ -n "${slug:-}" ]; do
  [ -n "${slug:-}" ] || continue
  case "$slug" in \#*) continue ;; esac
  valid_slug "$slug" || fail "Bad slug '$slug' in projects.txt"
  CURRENT_STEP="project $slug"
  # A moved folder must not stop the other projects; its last copy stays and the run is reported as failed.
  if [ ! -d "$path" ]; then warn "Project '$slug': folder not found: $path"; MISSING+=("$slug: folder not found: $path"); continue; fi

  extra=()
  if [ -f "$path/.backupignore" ]; then
    while IFS= read -r pat || [ -n "$pat" ]; do
      case "$pat" in ''|\#*) continue ;; esac
      extra+=("--exclude=$pat")
    done < "$path/.backupignore"
  fi

  # A git repo inside the project that is clean and fully pushed already has its
  # code on its own remote: skip it. One with local changes is copied, so nothing is lost.
  dirty=(); repos=()
  while IFS= read -r g; do
    r="$(dirname "$g")"; rel="${r#"$path"/}"
    remotes="$(git -C "$r" remote 2>/dev/null || true)"
    [ -n "$remotes" ] || continue
    name="$(grep -x origin <<< "$remotes" || head -n1 <<< "$remotes")"
    # Never store a login: https://user:token@host/... becomes https://host/...
    repos+=("$rel|$(git -C "$r" remote get-url "$name" 2>/dev/null | sed -E 's#://[^/@]*@#://#')")
    if [ -n "$(git -C "$r" status --porcelain 2>/dev/null)" ] || [ -n "$(git -C "$r" log --branches HEAD --not --remotes --oneline 2>/dev/null)" ] || [ -n "$(git -C "$r" stash list 2>/dev/null)" ]; then
      dirty+=("$rel"); continue
    fi
    extra+=("--exclude=/$(printf '%s' "$rel" | sed 's/[][*?\\]/\\&/g')/")
    say "Project '$slug': skipped $rel (a git repo with its own remote, nothing unpushed)."
  done < <(find "$path" -mindepth 2 -name node_modules -prune -o -name .git -print -prune 2>/dev/null)

  mkdir -p "$slug/project"
  rc=0
  rs -a --delete --delete-excluded --max-size="$MAX_FILE_SIZE" \
     "${RSYNC_EXCLUDES[@]}" ${extra[@]+"${extra[@]}"} "$path/" "$slug/project/" || rc=$?
  if [ "$rc" -ne 0 ]; then
    [ "$rc" -eq 23 ] && fail "Project '$slug': could not read some files (rsync 23). On macOS this usually means the scheduled job lacks access to ~/Desktop, ~/Documents or ~/Downloads."
    fail "Project '$slug': rsync failed with code $rc"
  fi
  # Record every repo with a remote, so restore can say where each came from: the backup
  # never holds a .git folder, so even a copied repo comes back without its history.
  if [ "${#repos[@]}" -gt 0 ]; then printf '%s\n' "${repos[@]}" > "$slug/repos.txt"; else rm -f "$slug/repos.txt"; fi
  # Report what actually happened: .backupignore or a default rule may have excluded it.
  for rel in ${dirty[@]+"${dirty[@]}"}; do
    if [ -e "$slug/project/$rel" ]; then
      warn "Project '$slug': $rel has uncommitted, unpushed or stashed work, so it is copied."
    else
      warn "Project '$slug': $rel has uncommitted, unpushed or stashed work, but it is excluded (.backupignore or a default rule), so that work is in no backup."
    fi
  done

  enc="$(encode_path "$path")"
  memdir="$HOME/.claude/projects/$enc/memory"
  if [ -d "$memdir" ]; then
    mkdir -p "$slug/memory"
    rs -a --delete --exclude='*.jsonl' "$memdir/" "$slug/memory/"
    memstate="found"
  else
    rm -rf "$slug/memory"
    memstate="not found (expected $memdir)"
  fi

  redact_json "$path/.mcp.json" "$slug/mcp-project.json"
  redact_json "$path/.claude/settings.json" "$slug/claude-settings.json"
  redact_json "$path/.claude/settings.local.json" "$slug/claude-settings.local.json"
  if [ -f "$HOME/.claude.json" ]; then
    if jq -e --arg p "$path" '.projects[$p].mcpServers // empty | length > 0' "$HOME/.claude.json" >/dev/null 2>&1; then
      redact_json "$HOME/.claude.json" "$slug/mcp-local.json" '.projects[$p].mcpServers // {}' "$path"
    else
      rm -f "$slug/mcp-local.json"
    fi
  fi

  {
    printf 'path=%s\n' "$path"
    printf 'encoded=%s\n' "$enc"
    printf 'memory=%s\n' "$memstate"
    printf 'user=%s\n' "$(id -un)"
  } > "$slug/meta.txt"
  SLUGS+=("$slug")
done 3< "$PROJECTS"

# ---- User-level Claude Code setup ----
CURRENT_STEP="global"
G="_global"
mkdir -p "$G"
C="$HOME/.claude"
for f in CLAUDE.md keybindings.json; do
  if [ -f "$C/$f" ]; then cp "$C/$f" "$G/$f"; else rm -f "$G/$f"; fi
done
for d in agents skills commands hooks output-styles scheduled-tasks rules; do
  if [ -d "$C/$d" ]; then
    mkdir -p "$G/$d"
    rs -a --delete --delete-excluded --max-size="$MAX_FILE_SIZE" --exclude=.git --exclude=node_modules \
       "${SECRET_EXCLUDES[@]}" "$C/$d/" "$G/$d/"
  else
    rm -rf "${G:?}/$d"
  fi
done
mkdir -p "$G/plugins"
for f in installed_plugins.json known_marketplaces.json; do
  redact_json "$C/plugins/$f" "$G/plugins/$f"
done
redact_json "$C/settings.json" "$G/settings.json"
if [ -f "$HOME/.claude.json" ]; then redact_json "$HOME/.claude.json" "$G/mcp-user.json" '.mcpServers // {}'; fi

# Scripts that hooks or the status line run, if they live under $HOME.
rm -rf "$G/hook-scripts"
if [ -f "$C/settings.json" ]; then
  jq -r '[.. | objects | .command? // empty | strings] | .[]' "$C/settings.json" 2>/dev/null \
    | tr ' ' '\n' | sed -e "s|^~/|$HOME/|" -e "s|^\$HOME/|$HOME/|" -e "s|^\${HOME}/|$HOME/|" -e 's/^["'\'']//; s/["'\'']$//' \
    | while IFS= read -r tok; do
        case "$tok" in "$HOME"/*) ;; *) continue ;; esac
        case "$tok" in "$HOME/.ssh"*|"$HOME/.claude.json"|*credentials*) continue ;; esac
        [ -f "$tok" ] || continue
        rel="${tok#"$HOME"/}"
        mkdir -p "$G/hook-scripts/$(dirname "$rel")"
        cp "$tok" "$G/hook-scripts/$rel"
      done || true   # an unreadable settings.json was already reported above; don't stop the backup
fi

# Extra paths added with register.sh --global-path (for example scheduled task files).
rm -rf "$G/extra"
if [ -f "$PB_TOOLS/extra-paths.txt" ]; then
  while IFS= read -r p <&3 || [ -n "$p" ]; do
    case "$p" in ''|\#*) continue ;; esac
    [ -e "$p" ] || { warn "extra path not found: $p"; continue; }
    rel="${p#"$HOME"/}"
    dest="$G/extra/$rel"
    mkdir -p "$(dirname "$dest")"
    if [ -d "$p" ]; then
      rs -a "${SECRET_EXCLUDES[@]}" "$p/" "$dest/"
      find "$dest" -name '*.json' -type f | while IFS= read -r j; do redact_json "$j" "$j"; done
    else
      case "$p" in *.json) redact_json "$p" "$dest" ;; *) cp "$p" "$dest" ;; esac
    fi
  done 3< "$PB_TOOLS/extra-paths.txt"
fi

{
  printf 'backup tool: project-backups %s\n' "$PB_VERSION"
  printf 'user: %s\n' "$(id -un)"
  if command -v sw_vers >/dev/null 2>&1; then sw_vers; else uname -sr; fi
  printf 'arch: %s\n' "$(uname -m)"
  if command -v claude >/dev/null 2>&1; then printf 'claude: %s\n' "$(claude --version 2>/dev/null | head -n1)"; fi
} > "$G/system.txt"
if command -v brew >/dev/null 2>&1 && [ "${PB_SKIP_BREWFILE:-0}" != "1" ]; then
  brew bundle dump --force --file="$G/Brewfile" >/dev/null 2>&1 || warn "brew bundle dump failed"
fi

# ---- Commit, with a secret scan as a hard gate ----
CURRENT_STEP="secret scan"
git add -A
if git diff --cached --quiet; then
  say "No changes since the last backup."
else
  report="$PB_TOOLS/gitleaks-report.json"
  rm -f "$report"
  rc=0; gitleaks git --pre-commit --staged --redact --no-banner --report-format json --report-path "$report" . >/dev/null 2>&1 || rc=$?
  # Drop findings a person has confirmed as false positives (.gitleaksignore).
  # Done here as well as by gitleaks, because older gitleaks versions ignore that file when scanning staged changes.
  remaining=0
  if [ "$rc" -ne 0 ] && [ -s "$report" ]; then
    drop_allowed "$report"
    remaining="$(jq 'length' "$report")"
    [ "$remaining" -eq 0 ] && rc=0
  fi
  if [ "$rc" -ne 0 ]; then
    git reset -q
    if [ "$remaining" -gt 0 ]; then
      findings="$(jq -r '.[] | "  \(.File):\(.StartLine) rule=\(.RuleID) fingerprint=\(.Fingerprint)"' "$report")"
      {
        printf '%s | Secret scan found possible secrets. Nothing was committed or pushed.\n' "$(date '+%Y-%m-%d %H:%M:%S')"
        printf '%s\n' "$findings"
        printf 'Remove the secret, add the file to .backupignore, or (only if it is NOT a secret) run allow-finding.sh <fingerprint>.\n'
      } > "$LAST_ERROR"
      notify
      cat "$LAST_ERROR" >&2
      exit 1
    fi
    fail "gitleaks failed to run (exit $rc). Nothing was committed."
  fi

  CURRENT_STEP="commit"
  git commit -q -m "backup $(date '+%Y-%m-%d %H:%M') ${SLUGS[*]:-global}"
fi

# Push on every run, not only after a new commit: an earlier run may have
# committed but failed to push. With nothing new, the push changes nothing.
if git rev-parse -q --verify HEAD >/dev/null; then
  CURRENT_STEP="push"
  remote_guard
  tries=0
  until git push -q "$REMOTE_URL" HEAD:main 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -ge 3 ] && fail "git push failed 3 times. The commit is saved locally and will be pushed next run."
    git pull -q --rebase --autostash "$REMOTE_URL" main || { git rebase --abort 2>/dev/null || true; fail "pull --rebase failed before retrying push."; }
  done

  # ---- Keep only the last KEEP_BACKUPS backups (off unless set) ----
  # Runs only after the newest backup is safely on GitHub. Every commit is a full
  # snapshot, so the newest N are rebuilt as a new chain with their original dates.
  KEEP="$(cfg KEEP_BACKUPS)"
  case "$KEEP" in
    ''|all) ;;
    *[!0-9]*|0*) warn "KEEP_BACKUPS='$KEEP' is not a whole number of 1 or more; keeping every backup." ;;
    *)
      if [ "$(git rev-list --count HEAD)" -gt "$KEEP" ]; then
        CURRENT_STEP="trim history"
        old="$(git rev-parse HEAD)"; new=""
        for c in $(git rev-list --reverse --max-count="$KEEP" HEAD); do
          parent=(); [ -z "$new" ] || parent=(-p "$new")
          new="$(git log -1 --format=%B "$c" | \
            GIT_AUTHOR_NAME="$(git log -1 --format=%an "$c")" GIT_AUTHOR_EMAIL="$(git log -1 --format=%ae "$c")" \
            GIT_AUTHOR_DATE="$(git log -1 --format=%ad --date=raw "$c")" \
            GIT_COMMITTER_NAME="$(git log -1 --format=%cn "$c")" GIT_COMMITTER_EMAIL="$(git log -1 --format=%ce "$c")" \
            GIT_COMMITTER_DATE="$(git log -1 --format=%cd --date=raw "$c")" \
            git commit-tree "$c^{tree}" ${parent[@]+"${parent[@]}"} -F -)"
        done
        if git push -q --force-with-lease="main:$old" "$REMOTE_URL" "$new:main" 2>/dev/null; then
          git reset -q --soft "$new"
          # The newest backup is already on GitHub: a failed cleanup must not mark the run failed.
          { git reflog expire --expire=now --all && git gc -q --prune=now; } || warn "Trimmed, but could not clean up the local copy; it stays larger until the next trim."
          say "Kept the last $KEEP backups; older ones were deleted."
        else
          warn "Could not trim the history on GitHub (is main protected?). Every backup is kept for now."
        fi
      fi ;;
  esac
fi

CURRENT_STEP="finish"
hash="$(git rev-parse --short HEAD 2>/dev/null || echo none)"
printf '%s|%s|%s\n' "$(date +%s)" "$(date '+%Y-%m-%d %H:%M:%S')" "$hash" > "$LAST_SUCCESS"
if [ "${#MISSING[@]}" -gt 0 ]; then
  { printf '%s | Backed up the other projects, but these folders are missing (moved or renamed?). Fix the path with register.sh --remove and --path:\n' "$(date '+%Y-%m-%d %H:%M:%S')"; printf '  %s\n' "${MISSING[@]}"; } > "$LAST_ERROR"
  notify
  cat "$LAST_ERROR" >&2
  exit 1
fi
rm -f "$LAST_ERROR"
say "Backup OK at $(date '+%Y-%m-%d %H:%M') commit $hash (${#SLUGS[@]} project(s))."
