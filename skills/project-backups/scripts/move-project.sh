#!/usr/bin/env bash
# Move a project out of a folder macOS protects (Desktop, Documents, Downloads)
# so the scheduled job can read it without Full Disk Access.
# Quit every Claude Code session first.
#   move-project.sh --slug <slug> --to <new parent folder, default ~/Claude-Projects>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
load_config
set_path

SLUG=""; PARENT="$HOME/Claude-Projects"
while [ $# -gt 0 ]; do
  case "$1" in
    --slug) SLUG="${2:-}"; shift 2 ;;
    --to) PARENT="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done
valid_slug "$SLUG" || die "Give --slug"
PROJECTS="$PB_TOOLS/projects.txt"
OLD="$(awk -F'|' -v s="$SLUG" '$1==s{print $2}' "$PROJECTS")"
[ -n "$OLD" ] && [ -d "$OLD" ] || die "Project '$SLUG' not found or its folder is missing."
NEW="$PARENT/$(basename "$OLD")"
[ ! -e "$NEW" ] || die "$NEW already exists."
if [ "${PB_SKIP_PROCESS_CHECK:-0}" != "1" ] && pgrep -x claude >/dev/null 2>&1; then
  die "Claude Code is running. Quit every Claude Code session, then run this again."
fi

OLDENC="$(encode_path "$OLD")"; NEWENC="$(encode_path "$NEW")"
mkdir -p "$PARENT"
mv "$OLD" "$NEW"

mem_note="Claude Code memory and settings moved with it."
if [ -d "$HOME/.claude/projects/$OLDENC" ]; then
  if [ ! -e "$HOME/.claude/projects/$NEWENC" ]; then
    mv "$HOME/.claude/projects/$OLDENC" "$HOME/.claude/projects/$NEWENC"
  else
    mem_note="Memory was NOT moved: both ~/.claude/projects/$OLDENC and ~/.claude/projects/$NEWENC exist. Merge them by hand."
    warn "$mem_note"
  fi
fi

if [ -f "$HOME/.claude.json" ] && jq -e --arg o "$OLD" '.projects[$o]' "$HOME/.claude.json" >/dev/null 2>&1; then
  cp -p "$HOME/.claude.json" "$HOME/.claude.json.before-move-$(date +%Y%m%d%H%M%S)"
  tmp="$(mktemp)"
  jq --arg o "$OLD" --arg n "$NEW" '.projects[$n] = (.projects[$n] // .projects[$o])' "$HOME/.claude.json" > "$tmp"
  cat "$tmp" > "$HOME/.claude.json"; rm -f "$tmp"
fi

tmp="$(mktemp)"
awk -F'|' -v s="$SLUG" -v d="$NEW" 'BEGIN{OFS="|"} $1==s{$2=d} {print}' "$PROJECTS" > "$tmp" && mv "$tmp" "$PROJECTS"
say "Moved $OLD -> $NEW. $mem_note Open Claude Code in the new folder from now on."
