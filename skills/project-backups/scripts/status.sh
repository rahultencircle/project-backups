#!/usr/bin/env bash
# Show backup health. Exit 0 healthy, 2 stale (no success in 2 days) or last run failed, 1 not set up.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
load_config
set_path

rc=0
now="$(date +%s)"
owner_here=0
[ -f "$PB_TOOLS/machine.txt" ] && [ "$(cut -d'|' -f1 "$PB_TOOLS/machine.txt")" = "$(machine_id)" ] && owner_here=1
# Run from the plugin (not the installed copy): say when the installed scripts are older.
# Only where backups run: updating re-runs setup, which adds a push key and a schedule.
inst="$(cfg VERSION)"
if [ "$SCRIPT_DIR" != "$PB_TOOLS" ] && [ -n "$SCHEDULE_TIME" ] && [ "$owner_here" = "1" ] && [ -n "$inst" ] && [ "$inst" != "$PB_VERSION" ] \
   && [ "$(printf '%s\n%s\n' "$inst" "$PB_VERSION" | sort -V | tail -n1)" = "$PB_VERSION" ]; then
  say "UPDATE AVAILABLE: the nightly backup scripts are version $inst; this plugin is $PB_VERSION."
fi
say "Backup repo:  $REMOTE_URL"
if [ -z "$SCHEDULE_TIME" ]; then
  say "Schedule:     off (backups run only by hand)"
else
  say "Schedule:     daily at $SCHEDULE_TIME"
fi
keep="$(cfg KEEP_BACKUPS)"
if [ -n "$keep" ]; then say "Keeping:      last $keep backups"; else say "Keeping:      every backup"; fi
if [ -n "$SCHEDULE_TIME" ] && have_launchctl; then
  if launchctl print "gui/$(id -u)/$PB_LABEL" >/dev/null 2>&1; then say "Job loaded:   yes ($PB_LABEL)"; else say "Job loaded:   NO"; rc=2; fi
fi

if [ -f "$PB_TOOLS/last-success.txt" ]; then
  line="$(head -n1 "$PB_TOOLS/last-success.txt")"
  ts="${line%%|*}"
  case "$ts" in ''|*[!0-9]*)   # older format: use the file's modification time
    ts="$(stat -f %m "$PB_TOOLS/last-success.txt" 2>/dev/null || stat -c %Y "$PB_TOOLS/last-success.txt")" ;;
  esac
  age_h=$(( (now - ts) / 3600 ))
  say "Last success: $line (${age_h}h ago)"
  if [ "$age_h" -ge 48 ] && [ -n "$SCHEDULE_TIME" ]; then say "STALE: no successful backup in over 2 days."; rc=2; fi
else
  say "Last success: never"; [ -z "$SCHEDULE_TIME" ] || rc=2
fi

if [ -s "$PB_TOOLS/last-error.txt" ]; then
  say "Last error:"; sed 's/^/  /' "$PB_TOOLS/last-error.txt"; rc=2
fi

if [ -f "$PB_TOOLS/machine.txt" ]; then
  if [ "$owner_here" = "1" ]; then say "This computer: owns the backups"; else say "This computer: NOT the owner ($(cut -d'|' -f2 "$PB_TOOLS/machine.txt") is)"; fi
fi

say "Projects:"
while IFS='|' read -r slug path || [ -n "${slug:-}" ]; do
  [ -n "${slug:-}" ] || continue
  case "$slug" in \#*) continue ;; esac
  mem="no memory folder"
  [ -d "$HOME/.claude/projects/$(encode_path "$path")/memory" ] && mem="memory found"
  exists="ok"; [ -d "$path" ] || { exists="FOLDER MISSING"; rc=2; }
  say "  $slug  $path  ($exists, $mem)"
done < "$PB_TOOLS/projects.txt"
exit "$rc"
