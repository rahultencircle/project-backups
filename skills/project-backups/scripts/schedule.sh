#!/usr/bin/env bash
# Install or change the daily backup time (macOS LaunchAgent), or remove it.
#   schedule.sh --time HH:MM
#   schedule.sh --remove
# Any other LaunchAgent that runs this same backup.sh (for example one from an
# earlier install under a different label) is switched off and retired, so only
# one job ever runs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

TIME=""; REMOVE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --time) TIME="${2:-}"; shift 2 ;;
    --remove) REMOVE=1; shift ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

AGENTS="$HOME/Library/LaunchAgents"
PLIST="$AGENTS/$PB_LABEL.plist"
UIDN="$(id -u)"
unload() { have_launchctl && launchctl bootout "gui/$UIDN/$1" >/dev/null 2>&1 || true; }

retire_others() {
  local f label dest
  [ -d "$AGENTS" ] || return 0
  dest="$PB_LOCAL_STATE/retired-launchagents"
  for f in "$AGENTS"/*.plist; do
    [ -e "$f" ] || continue
    [ "$f" = "$PLIST" ] && continue
    grep -qF "$PB_TOOLS/backup.sh" "$f" 2>/dev/null || continue
    label="$(basename "$f" .plist)"
    unload "$label"
    mkdir -p "$dest"
    mv "$f" "$dest/"
    say "Retired old scheduled job '$label' (plist moved to $dest)."
  done
}

if [ "$REMOVE" = "1" ]; then
  unload "$PB_LABEL"
  rm -f "$PLIST"
  # An empty time means backups are off: status stops warning and no update re-enables them.
  if [ -f "$PB_CONFIG" ]; then tmp="$(mktemp)"; grep -v '^SCHEDULE_TIME=' "$PB_CONFIG" > "$tmp" || true; printf 'SCHEDULE_TIME=\n' >> "$tmp"; mv "$tmp" "$PB_CONFIG"; fi
  say "Daily backup schedule removed."
  exit 0
fi

valid_time "$TIME" || die "--time must be HH:MM in 24-hour time"
HOUR=$((10#${TIME%%:*})); MIN=$((10#${TIME##*:}))

load_config
TEMPLATES="$SCRIPT_DIR/templates"; [ -d "$TEMPLATES" ] || TEMPLATES="$SCRIPT_DIR/../templates"
# Escape for XML, then for use as a sed replacement.
xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' | sed -e 's/[\\&|]/\\&/g'; }
PATHVAL="${BREW_PREFIX:+$BREW_PREFIX/bin:$BREW_PREFIX/sbin:}$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

retire_others
mkdir -p "$AGENTS"
sed -e "s|{{LABEL}}|$(xml "$PB_LABEL")|g" \
    -e "s|{{SCRIPT}}|$(xml "$PB_TOOLS/backup.sh")|g" \
    -e "s|{{LOG}}|$(xml "$PB_TOOLS/launchd.log")|g" \
    -e "s|{{PATH}}|$(xml "$PATHVAL")|g" \
    -e "s|{{HOUR}}|$HOUR|g" -e "s|{{MINUTE}}|$MIN|g" \
    "$TEMPLATES/launchagent.plist" > "$PLIST.tmp"
mv "$PLIST.tmp" "$PLIST"

# Record the time in config.
tmp="$(mktemp)"
grep -v '^SCHEDULE_TIME=' "$PB_CONFIG" > "$tmp" || true
printf 'SCHEDULE_TIME=%s\n' "$TIME" >> "$tmp"
mv "$tmp" "$PB_CONFIG"

if have_launchctl; then
  plutil -lint "$PLIST" >/dev/null || die "Generated plist is invalid: $PLIST"
  unload "$PB_LABEL"
  launchctl bootstrap "gui/$UIDN" "$PLIST"
  say "Daily backup scheduled at $TIME (label $PB_LABEL). It also runs once now and at each login."
else
  say "Wrote $PLIST for $TIME (launchctl not available here, so it was not loaded)."
fi

# launchd cannot read these folders without Full Disk Access.
if [ -f "$PB_TOOLS/projects.txt" ]; then
  while IFS='|' read -r slug path || [ -n "${slug:-}" ]; do
    case "${path:-}" in
      "$HOME/Desktop"/*|"$HOME/Documents"/*|"$HOME/Downloads"/*)
        warn "Project '$slug' is in a folder macOS protects ($path). The scheduled job needs Full Disk Access for /bin/bash, or move the project with move-project.sh." ;;
    esac
  done < "$PB_TOOLS/projects.txt"
fi
