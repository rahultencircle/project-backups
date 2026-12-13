#!/usr/bin/env bash
# project-backups setup. Safe to re-run: every step checks before it acts.
#
# Usage:
#   setup.sh --user <github-username> --time HH:MM [--take-over] [--no-schedule] [--keep N|all] [--repo <name>]
#   Without --keep, an existing install keeps its setting (none means every backup).
#   --repo: a second Mac with other projects backs up to its own repo (default claude-backups).
#
# Exit codes: 0 done, 1 error, 3 a person needs to do something, then re-run.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

GITHUB_USER=""; SCHEDULE_TIME=""; REPO_NAME=""
TAKE_OVER=0; NO_SCHEDULE=0; LOCAL_REMOTE=""; KEEP=""; KEEP_SET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --user) GITHUB_USER="${2:-}"; shift 2 ;;
    --time) SCHEDULE_TIME="${2:-}"; shift 2 ;;
    --take-over) TAKE_OVER=1; shift ;;
    --no-schedule) NO_SCHEDULE=1; shift ;;
    --keep) KEEP="${2:-}"; KEEP_SET=1; shift 2 ;;
    --repo) REPO_NAME="${2:-}"; [ -n "$REPO_NAME" ] || die "--repo needs a name"; shift 2 ;;
    --local-remote) LOCAL_REMOTE="${2:-}"; shift 2 ;;   # tests/offline only
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

valid_github_user "$GITHUB_USER" || die "--user must be a GitHub username (got '$GITHUB_USER')"
# Without --repo, keep the repo this install already uses, so an update never switches repos.
[ -n "$REPO_NAME" ] || REPO_NAME="$(cfg REPO_NAME)"; REPO_NAME="${REPO_NAME:-claude-backups}"
valid_repo "$REPO_NAME" || die "--repo must be a GitHub repo name: letters, digits, '.', '_' or '-' (got '$REPO_NAME')"
not_owner() {  # another computer backs up into this repo
  need_action "This backup repo belongs to another computer ($1). Two computers must never back up the same repo. If this Mac has different projects, back it up to its own repo with --repo <new name>. If that computer is gone or its backups are switched off, re-run with --take-over."
}
# The folder may hold another Mac's backups (a restore copy). Say so before touching GitHub.
if [ -d "$PB_DIR/.git" ]; then
  got="$(git -C "$PB_DIR" ls-remote --get-url origin 2>/dev/null || true)"
  case "$got" in
    */"$REPO_NAME"|*/"$REPO_NAME".git|*:"$GITHUB_USER/$REPO_NAME".git|"${LOCAL_REMOTE:-/nonexistent}") ;;
    *) need_action "$PB_DIR holds a different backup repo ($got). To back up this Mac to its own repo, move that folder aside first, for example: mv \"$PB_DIR\" \"$PB_DIR-other-mac\". Then run setup again. Nothing was changed." ;;
  esac
  if [ -f "$PB_TOOLS/machine.txt" ] && [ "$TAKE_OVER" != "1" ] && [ "$(head -n1 "$PB_TOOLS/machine.txt" | cut -d'|' -f1)" != "$(machine_id)" ]; then
    not_owner "$(cut -d'|' -f2 "$PB_TOOLS/machine.txt")"
  fi
fi
SCHEDULE_TIME="${SCHEDULE_TIME:-20:00}"
valid_time "$SCHEDULE_TIME" || die "--time must be HH:MM in 24-hour time (got '$SCHEDULE_TIME')"
if [ "$KEEP_SET" = "1" ]; then
  case "$KEEP" in
    all) KEEP="" ;;
    ''|*[!0-9]*|0*) die "--keep must be a whole number of 1 or more, or all" ;;
  esac
fi

# ---- 1. Platform and tools ----
if ! is_macos && [ "${PB_ALLOW_NON_MACOS:-0}" != "1" ]; then
  die "project-backups currently supports macOS only."
fi
BREW_PREFIX=""
if is_macos; then
  command -v brew >/dev/null 2>&1 || [ -x /opt/homebrew/bin/brew ] || [ -x /usr/local/bin/brew ] \
    || need_action 'Install Homebrew first (it asks for your password): /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
  BREW="$(command -v brew || { [ -x /opt/homebrew/bin/brew ] && echo /opt/homebrew/bin/brew; } || echo /usr/local/bin/brew)"
  BREW_PREFIX="$("$BREW" --prefix)"
fi
set_path

missing=()
needed="git jq gitleaks"; [ -n "$LOCAL_REMOTE" ] || needed="$needed curl ssh ssh-keygen"
for t in $needed; do command -v "$t" >/dev/null 2>&1 || missing+=("$t"); done
RSYNC=""; pick_rsync || true
[ -n "$RSYNC" ] || missing+=("rsync")
if [ "${#missing[@]}" -gt 0 ]; then
  pkgs="$(printf '%s ' "${missing[@]}" | sed 's/ssh-keygen //; s/ssh //; s/curl //')"
  need_action "Missing tools: ${missing[*]}. Install with: brew install ${pkgs}"
fi
say "Tools OK (rsync: $RSYNC)."

# ---- 2. GitHub repo, deploy key, SSH alias ----
# GitHub allows a deploy key on one repo only, so a second repo gets its own key and SSH alias.
if [ "$REPO_NAME" = "claude-backups" ]; then KEY="$HOME/.ssh/claude_backups"; HOST_ALIAS="github-backups"
else KEY="$HOME/.ssh/$(printf '%s' "$REPO_NAME" | tr '.-' '__')"; HOST_ALIAS="github-$REPO_NAME"; fi
if [ -n "$LOCAL_REMOTE" ]; then
  [ "${PB_ALLOW_LOCAL_REMOTE:-0}" = "1" ] || die "--local-remote needs PB_ALLOW_LOCAL_REMOTE=1 (tests only)"
  REMOTE_URL="$LOCAL_REMOTE"
else
  REMOTE_URL="git@$HOST_ALIAS:$GITHUB_USER/$REPO_NAME.git"

  CFG="$HOME/.ssh/config"
  ssh_test() { ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=20 -T "$HOST_ALIAS" 2>&1 || true; }
  had_host="$(ssh-keygen -F github.com >/dev/null 2>&1 && echo yes || echo no)"
  verify_host_key() {
    [ "$had_host" = "no" ] || return 0
    local fps fp ok=0
    fps="$(ssh-keygen -l -F github.com 2>/dev/null | grep -o 'SHA256:[A-Za-z0-9+/=]*' || true)"
    for fp in $fps; do case " $GITHUB_FINGERPRINTS " in *" $fp "*) ok=1 ;; esac; done
    if [ "$ok" != "1" ]; then
      ssh-keygen -R github.com >/dev/null 2>&1 || true
      die "github.com host key did not match GitHub's published fingerprints. Removed it and stopped."
    fi
  }

  # Fast path (re-runs and upgrades): key, alias and deploy key already work,
  # so gh is not needed at all.
  out=""
  if [ -f "$KEY" ] && grep -Eq "^[[:space:]]*Host[[:space:]]+$HOST_ALIAS([[:space:]]|$)" "$CFG" 2>/dev/null; then
    out="$(ssh_test)"; verify_host_key
  fi
  case "$out" in
    *"Hi $GITHUB_USER/$REPO_NAME!"*) say "Existing deploy key works; skipping GitHub account steps." ;;
    *)
      # gh is used only here, to create the repo and add the deploy key.
      require_gh_account "$GITHUB_USER"

      if ! gh repo view "$GITHUB_USER/$REPO_NAME" >/dev/null 2>&1; then
        say "Creating private repo $GITHUB_USER/$REPO_NAME ..."
        gh repo create "$GITHUB_USER/$REPO_NAME" --private --description "Private backup of my Claude Code setup (project-backups)" >/dev/null
      fi
      vis="$(gh repo view "$GITHUB_USER/$REPO_NAME" --json visibility -q .visibility)"
      [ "$vis" = "PRIVATE" ] || die "$GITHUB_USER/$REPO_NAME is $vis, not PRIVATE. Stopping."
      # Check the owner before adding a key: a second Mac must not get write access to the first Mac's repo.
      owner_gh="$(gh api "repos/$GITHUB_USER/$REPO_NAME/contents/_tools/machine.txt" --jq .content 2>/dev/null | base64 --decode 2>/dev/null | head -n1 || true)"
      if [ -n "$owner_gh" ] && [ "$TAKE_OVER" != "1" ] && [ "${owner_gh%%|*}" != "$(machine_id)" ]; then
        not_owner "$(printf '%s' "$owner_gh" | cut -d'|' -f2)"
      fi

      mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
      if [ ! -f "$KEY" ]; then
        # No passphrase: launchd runs without an ssh-agent. The key can only write to this one repo.
        ssh-keygen -q -t ed25519 -N "" -C "claude-backups $(hostname -s 2>/dev/null || hostname)" -f "$KEY"
      fi
      chmod 600 "$KEY"; chmod 644 "$KEY.pub"

      if ! grep -Eq "^[[:space:]]*Host[[:space:]]+$HOST_ALIAS([[:space:]]|$)" "$CFG" 2>/dev/null; then
        if [ -f "$CFG" ]; then cp -p "$CFG" "$CFG.backup-$(date +%Y%m%d%H%M%S)"; fi
        tmp="$(mktemp)"
        {
          printf '# project-backups: dedicated deploy key for the backup repo only\n'
          printf 'Host %s\n  HostName github.com\n  User git\n  IdentityFile %s\n  IdentitiesOnly yes\n\n' "$HOST_ALIAS" "$KEY"
          if [ -f "$CFG" ]; then cat "$CFG"; fi
        } > "$tmp"
        mv "$tmp" "$CFG"; chmod 600 "$CFG"
        say "Added Host $HOST_ALIAS to the top of ~/.ssh/config (old copy saved next to it)."
      fi

      pub="$(cut -d' ' -f1,2 "$KEY.pub")"
      if ! grep -qxF "$pub" <<< "$(gh api "repos/$GITHUB_USER/$REPO_NAME/keys" --jq '.[].key' 2>/dev/null || true)"; then
        if ! gh repo deploy-key add "$KEY.pub" --repo "$GITHUB_USER/$REPO_NAME" --allow-write \
             --title "claude-backups $(hostname -s 2>/dev/null || hostname)" >/dev/null 2>&1; then
          need_action "Add this public key at https://github.com/$GITHUB_USER/$REPO_NAME/settings/keys with 'Allow write access' ticked, then run setup again:
$(cat "$KEY.pub")"
        fi
      fi

      out="$(ssh_test)"; verify_host_key
      case "$out" in
        *"Hi $GITHUB_USER/$REPO_NAME!"*) say "Deploy key works." ;;
        *) die "SSH test did not authenticate with the deploy key. Output: $out" ;;
      esac
      ;;
  esac
  check_private "$REMOTE_URL"
fi

# ---- 3. Clone ----
if [ -d "$PB_DIR/.git" ]; then
  got="$(git -C "$PB_DIR" ls-remote --get-url origin 2>/dev/null || true)"
  case "$got" in
    "$REMOTE_URL") ;;
    "https://github.com/$GITHUB_USER/$REPO_NAME" | "https://github.com/$GITHUB_USER/$REPO_NAME.git" | "git@github.com:$GITHUB_USER/$REPO_NAME.git")
      # A restore cloned it over HTTPS; backups push through the deploy key instead.
      git -C "$PB_DIR" remote set-url origin "$REMOTE_URL"
      say "Switched the backup repo to push through the backup key." ;;
    *) die "$PB_DIR exists but its origin is '$got', not '$REMOTE_URL'." ;;
  esac
elif [ -e "$PB_DIR" ]; then
  die "$PB_DIR exists and is not a git repo. Move it aside and re-run."
else
  git clone -q "$REMOTE_URL" "$PB_DIR" || die "Could not clone $REMOTE_URL into $PB_DIR"
fi
cd "$PB_DIR"
git rev-parse -q --verify HEAD >/dev/null 2>&1 || git symbolic-ref HEAD refs/heads/main
# A copy restored days ago misses what the old Mac backed up since. Catch up before taking over,
# so this Mac's first backup doesn't see those changes as made on GitHub. Local changes stay on top.
if [ "$TAKE_OVER" = "1" ] && [ -n "$(git ls-remote --heads "$REMOTE_URL" main 2>/dev/null || true)" ]; then
  git fetch -q "$REMOTE_URL" main
  # History trimmed since the restore: follow it (a mixed reset keeps the files here).
  git merge-base HEAD FETCH_HEAD >/dev/null 2>&1 || git reset -q FETCH_HEAD
  git pull -q --rebase --autostash "$REMOTE_URL" main \
    || { git rebase --abort 2>/dev/null || true; die "Could not bring $PB_DIR up to date from GitHub, so this Mac did not take over. Nothing was changed on GitHub."; }
fi
git config user.name "$GITHUB_USER"
git config user.email "$GITHUB_USER@users.noreply.github.com"
git config commit.gpgsign false
git config tag.gpgsign false

# ---- Upgrade from an earlier hand-built install ----
UPGRADE=0
if [ -f "$PB_TOOLS/backup.sh" ] && [ ! -f "$PB_CONFIG" ]; then
  UPGRADE=1
  say "Found an earlier install in $PB_DIR. Upgrading in place: keeping the repo, history, deploy key, projects.txt and .gitleaksignore."
  # The project list must be "name|/full/path" per line. A bare path gets a name
  # from its folder; anything else stops here, before anything is changed.
  if [ -f "$PB_TOOLS/projects.txt" ]; then
    tmp="$(mktemp)"; bad=""
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        ''|\#*) printf '%s\n' "$line" ;;
        /*) printf '%s|%s\n' "$(slugify "$(basename "$line")")" "$line" ;;
        *'|/'*) if valid_slug "${line%%|*}"; then printf '%s\n' "$line"; else bad="$bad
  $line"; fi ;;
        *) bad="$bad
  $line" ;;
      esac
    done < "$PB_TOOLS/projects.txt" > "$tmp"
    if [ -n "$bad" ]; then
      rm -f "$tmp"
      die "These lines in $PB_TOOLS/projects.txt are not in the form name|/full/path, so the upgrade stopped before changing your backup:$bad"
    fi
    if ! cmp -s "$tmp" "$PB_TOOLS/projects.txt"; then
      cat "$tmp" > "$PB_TOOLS/projects.txt"; say "Converted projects.txt to name|path lines."
    fi
    rm -f "$tmp"
  fi
fi
if [ -f "$PB_TOOLS/SETUP-PROMPT.md" ]; then
  rm -f "$PB_TOOLS/SETUP-PROMPT.md"
  say "Removed _tools/SETUP-PROMPT.md (replaced by this package; it stays in git history)."
fi
if [ ! -d "$HOME/.claude/scheduled-tasks" ] && { [ -d "$PB_DIR/_global/scheduled-tasks" ] || [ -f "$PB_DIR/_global/scheduled-tasks.md" ]; }; then
  warn "_global/scheduled-tasks from the earlier install came from somewhere other than ~/.claude/scheduled-tasks, so it is no longer refreshed. Add that folder with: register.sh --global-path <path>."
fi

# ---- 4. Owner: only one computer backs up into this repo ----
mkdir -p "$PB_TOOLS"
ME="$(machine_id)"
HOSTNAME_S="$(hostname -s 2>/dev/null || hostname)"
if [ -f "$PB_TOOLS/machine.txt" ]; then
  owner="$(head -n1 "$PB_TOOLS/machine.txt" | cut -d'|' -f1)"
  if [ "$owner" != "$ME" ] && [ "$TAKE_OVER" != "1" ]; then
    not_owner "$(cut -d'|' -f2 "$PB_TOOLS/machine.txt")"
  fi
fi
printf '%s|%s|%s\n' "$ME" "$HOSTNAME_S" "$(date '+%Y-%m-%d')" > "$PB_TOOLS/machine.txt"

# ---- 5. Install scripts, config and docs into the repo ----
TEMPLATES="$SCRIPT_DIR/templates"; [ -d "$TEMPLATES" ] || TEMPLATES="$SCRIPT_DIR/../templates"
if [ "$SCRIPT_DIR" != "$PB_TOOLS" ]; then
  for s in common.sh backup.sh setup.sh register.sh status.sh restore.sh schedule.sh allow-finding.sh move-project.sh uninstall.sh prereqs.sh; do
    cp "$SCRIPT_DIR/$s" "$PB_TOOLS/$s"; chmod 755 "$PB_TOOLS/$s"
  done
  chmod 644 "$PB_TOOLS/common.sh"
  mkdir -p "$PB_TOOLS/templates"
  cp "$TEMPLATES"/* "$PB_TOOLS/templates/"
fi

prev_max="$(cfg MAX_FILE_SIZE)"; prev_keep="$(cfg KEEP_BACKUPS)"
[ "$KEEP_SET" = "0" ] || prev_keep="$KEEP"
{
  printf 'GITHUB_USER=%s\n' "$GITHUB_USER"
  printf 'REPO_NAME=%s\n' "$REPO_NAME"
  printf 'REMOTE_URL=%s\n' "$REMOTE_URL"
  printf 'BREW_PREFIX=%s\n' "$BREW_PREFIX"
  if [ "$NO_SCHEDULE" = "1" ]; then printf 'SCHEDULE_TIME=\n'; else printf 'SCHEDULE_TIME=%s\n' "$SCHEDULE_TIME"; fi
  printf 'MAX_FILE_SIZE=%s\n' "${prev_max:-20m}"
  printf 'KEEP_BACKUPS=%s\n' "$prev_keep"
  printf 'VERSION=%s\n' "$PB_VERSION"
} > "$PB_CONFIG"
touch "$PB_TOOLS/projects.txt"

cp "$TEMPLATES/gitignore" "$PB_DIR/.gitignore"
render() { sed -e "s|{{GITHUB_USER}}|$GITHUB_USER|g" -e "s|{{REPO_NAME}}|$REPO_NAME|g" -e "s|{{LABEL}}|$PB_LABEL|g" -e "s|{{HOMEPAGE_REPO}}|${PB_HOMEPAGE#https://github.com/}|g" -e "s|{{HOMEPAGE}}|$PB_HOMEPAGE|g" "$1"; }
render "$TEMPLATES/RESTORE.md" > "$PB_DIR/RESTORE.md"
render "$TEMPLATES/MANUAL-BACKUP.md" > "$PB_DIR/MANUAL-BACKUP.md"
render "$TEMPLATES/README-backup-repo.md" > "$PB_DIR/README.md"

# ---- 6. Schedule ----
if [ "$NO_SCHEDULE" = "1" ]; then
  # Switching to manual must also stop a job that already runs, or status and reality disagree.
  bash "$PB_TOOLS/schedule.sh" --remove >/dev/null
  say "No daily schedule: backups run only by hand (--no-schedule)."
else
  bash "$PB_TOOLS/schedule.sh" --time "$SCHEDULE_TIME"
fi

say ""
if [ "$UPGRADE" = "1" ]; then say "Upgrade complete: the earlier install now runs this package."; fi
say "Setup complete. Backups go to $REMOTE_URL"
say "Next: register a project with $PB_TOOLS/register.sh --path <project folder>, then run $PB_TOOLS/backup.sh"
say "Reminder: turn on two-factor authentication for GitHub account $GITHUB_USER. This repo will hold your project notes."
