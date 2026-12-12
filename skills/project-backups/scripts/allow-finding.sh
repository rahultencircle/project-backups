#!/usr/bin/env bash
# Mark one secret-scan finding as a false positive. Run this ONLY after a person
# has looked at the finding and confirmed it is not a secret.
#   allow-finding.sh <fingerprint from last-error.txt>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
load_config

fp="${1:-}"
[ -n "$fp" ] || die "Give the fingerprint shown in last-error.txt"
grep -Eq '^[A-Za-z0-9._/@ -]+:[A-Za-z0-9._-]+:[0-9]+$' <<< "$fp" || die "That does not look like a gitleaks fingerprint (file:rule:line)."
touch "$PB_DIR/.gitleaksignore"
if grep -qxF "$fp" "$PB_DIR/.gitleaksignore"; then say "Already allowed."; exit 0; fi
printf '%s\n' "$fp" >> "$PB_DIR/.gitleaksignore"
say "Allowed $fp. Run the backup again."
say "This is tied to that line number. In a file that changes, put the text gitleaks:allow on the line itself instead (in Markdown: <!-- gitleaks:allow -->); that moves with the line."
