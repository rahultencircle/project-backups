#!/usr/bin/env bash
# Add or remove a project, or add an extra path to back up.
#   register.sh --path <project folder> [--slug name] [--no-claude-md]
#   register.sh --remove <slug>
#   register.sh --global-path <file or folder>   (e.g. config another tool keeps outside ~/.claude)
#   register.sh --list
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
load_config
set_path

PATH_ARG=""; SLUG=""; NO_CLAUDE_MD=0; REMOVE=""; GLOBAL_PATH=""; LIST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --path) PATH_ARG="${2:-}"; shift 2 ;;
    --slug) SLUG="${2:-}"; shift 2 ;;
    --no-claude-md) NO_CLAUDE_MD=1; shift ;;
    --remove) REMOVE="${2:-}"; shift 2 ;;
    --global-path) GLOBAL_PATH="${2:-}"; shift 2 ;;
    --list) LIST=1; shift ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

PROJECTS="$PB_TOOLS/projects.txt"
touch "$PROJECTS"
TEMPLATES="$SCRIPT_DIR/templates"; [ -d "$TEMPLATES" ] || TEMPLATES="$SCRIPT_DIR/../templates"

if [ "$LIST" = "1" ]; then
  grep -v '^#' "$PROJECTS" | sed '/^$/d' || say "(no projects registered)"
  exit 0
fi

if [ -n "$REMOVE" ]; then
  valid_slug "$REMOVE" || die "Bad slug"
  grep -q "^$REMOVE|" "$PROJECTS" || die "No project '$REMOVE' registered."
  tmp="$(mktemp)"; grep -v "^$REMOVE|" "$PROJECTS" > "$tmp" || true; mv "$tmp" "$PROJECTS"
  rm -rf "${PB_DIR:?}/$REMOVE"
  say "Removed '$REMOVE' from backups. Its old copies stay in git history (unless only the last few backups are kept); the next backup removes the current copy."
  exit 0
fi

if [ -n "$GLOBAL_PATH" ]; then
  case "$GLOBAL_PATH" in /*) ;; *) die "--global-path must be absolute" ;; esac
  [ -e "$GLOBAL_PATH" ] || die "Not found: $GLOBAL_PATH"
  case "$GLOBAL_PATH" in "$HOME/.ssh"*|"$HOME/.claude.json"|*credential*|*.jsonl) die "Refusing to back up $GLOBAL_PATH" ;; esac
  touch "$PB_TOOLS/extra-paths.txt"
  grep -qxF "$GLOBAL_PATH" "$PB_TOOLS/extra-paths.txt" || printf '%s\n' "$GLOBAL_PATH" >> "$PB_TOOLS/extra-paths.txt"
  say "Added $GLOBAL_PATH (copied into _global/extra/, JSON files redacted)."
  exit 0
fi

[ -n "$PATH_ARG" ] || die "Give --path <project folder>"
[ -d "$PATH_ARG" ] || die "Not a folder: $PATH_ARG"
P="$(cd "$PATH_ARG" && pwd)"
case "$P" in "$HOME") die "Refusing to back up your whole home folder." ;; "$PB_DIR"|"$PB_DIR"/*) die "That is the backup repo itself." ;; esac

if existing="$(grep -F "|$P" "$PROJECTS" | awk -F'|' -v p="$P" '$2==p{print $1}')" && [ -n "$existing" ]; then
  say "Already registered as '$existing'."
  SLUG="$existing"
else
  [ -n "$SLUG" ] || SLUG="$(slugify "$(basename "$P")")"
  valid_slug "$SLUG" || die "Slug '$SLUG' is not valid (lowercase letters, digits, hyphens)."
  case "$SLUG" in _*|templates) die "Slug '$SLUG' is reserved." ;; esac
  base="$SLUG"; n=2
  while grep -q "^$SLUG|" "$PROJECTS"; do SLUG="$base-$n"; n=$((n + 1)); done
  printf '%s|%s\n' "$SLUG" "$P" >> "$PROJECTS"
  say "Registered '$SLUG' -> $P"
fi

for f in RESUME.md SECRETS.md; do
  if [ ! -f "$P/$f" ]; then sed "s|{{PROJECT}}|$SLUG|g" "$TEMPLATES/$f" > "$P/$f"; say "Created $f (fill it in; never put secret values in SECRETS.md)."; fi
done

if [ "$NO_CLAUDE_MD" != "1" ]; then
  CM="$P/CLAUDE.md"
  if [ -f "$CM" ] && { grep -q 'project-backups:start' "$CM" || grep -q 'claude-backups/_tools/backup.sh' "$CM"; }; then
    say "CLAUDE.md already has a backup section."
  else
    { [ -f "$CM" ] && printf '\n'; cat "$TEMPLATES/claude-md-section.md"; } >> "$CM"
    say "Added a Backup section to CLAUDE.md."
  fi
fi

# ---- Report what the person should know ----
enc="$(encode_path "$P")"
if [ -d "$HOME/.claude/projects/$enc/memory" ]; then
  say "Claude Code memory found for this project."
else
  say "No Claude Code memory folder yet at ~/.claude/projects/$enc/memory (normal for a new project)."
fi

count_redactions() {
  local f="$1" pre="${2:-.}" pval="${3:-}"
  [ -f "$f" ] || { echo 0; return; }
  jq --arg p "$pval" "$JQ_REDACT [($pre) | red | .. | strings | select(. == \"REDACTED\")] | length" "$f" 2>/dev/null || echo 0
}
n1="$(count_redactions "$P/.mcp.json")"
n2="$(count_redactions "$P/.claude/settings.json")"
n3="$(count_redactions "$P/.claude/settings.local.json")"
n4="$(count_redactions "$HOME/.claude.json" '.projects[$p].mcpServers // {}' "$P")"
total=$((n1 + n2 + n3 + n4))
if [ "$total" -gt 0 ]; then
  say "Note: $total value(s) in this project's MCP or settings files look like secrets or env values. They are saved as REDACTED; list each in SECRETS.md by name so you know what to fill in after a restore."
fi

require_rsync
big="$(find "$P" \( -name .git -o -name node_modules \) -prune -o -type f -size +"${MAX_FILE_SIZE%m}"M -print 2>/dev/null | head -n 10 || true)"
[ -z "$big" ] || say "Files over $MAX_FILE_SIZE are skipped:
$big"
sens="$(find "$P" \( -name .git -o -name node_modules \) -prune -o -type f \( -name '.env*' -o -name '*.pem' -o -name '*.key' -o -name 'id_rsa*' -o -name '*.p12' \) -print 2>/dev/null | head -n 10 || true)"
[ -z "$sens" ] || say "Never backed up (secret-looking files):
$sens"
case "$P" in
  "$HOME/Desktop"/*|"$HOME/Documents"/*|"$HOME/Downloads"/*)
    warn "This project is in a folder macOS protects. The scheduled job can only read it if /bin/bash has Full Disk Access, or after moving it with move-project.sh." ;;
esac
say "To skip more files, list patterns in $P/.backupignore (rsync exclude syntax)."
