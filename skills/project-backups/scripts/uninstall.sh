#!/usr/bin/env bash
# Stop scheduled backups on this computer. Leaves the backup repo, its history,
# the local clone and the SSH key alone, and tells you how to remove them.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

bash "$SCRIPT_DIR/schedule.sh" --remove
say "Scheduled backups are off. Nothing was deleted. To remove everything else yourself:"
say "  - Delete the deploy key on GitHub: repo Settings > Deploy keys"
say "  - Delete the key files: ~/.ssh/claude_backups and ~/.ssh/claude_backups.pub (a second repo's key is named after that repo)"
say "  - Remove the 'Host github-backups' block from ~/.ssh/config"
say "  - Delete the local clone: $PB_DIR"
say "  - Delete or archive the private repo on GitHub if you no longer want the history"
