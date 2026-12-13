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
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$1" ]; }  # is $1 newer than $2
# Run from the plugin: say when GitHub has a newer release. Offline or rate-limited stays silent.
if [ "$SCRIPT_DIR" != "$PB_TOOLS" ]; then
  latest="${PB_LATEST_VERSION-$(curl -fsS --max-time 5 "https://api.github.com/repos/${PB_HOMEPAGE#https://github.com/}/releases/latest" 2>/dev/null | jq -r '.tag_name // empty' 2>/dev/null || true)}"
  latest="${latest#v}"
  if grep -Eq '^[0-9]+(\.[0-9]+){1,3}$' <<< "$latest" && newer "$latest" "$PB_VERSION"; then
    say "PLUGIN UPDATE AVAILABLE: project-backups $latest is out; this plugin is $PB_VERSION."
  fi
fi
# Run from the plugin (not the installed copy): say when the installed scripts are older.
# Only on the Mac that owns the backups: updating re-runs setup, which adds a push key.
inst="$(cfg VERSION)"
if [ "$SCRIPT_DIR" != "$PB_TOOLS" ] && [ "$owner_here" = "1" ] && [ -n "$inst" ] && newer "$PB_VERSION" "$inst"; then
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
