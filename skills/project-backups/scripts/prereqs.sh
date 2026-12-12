#!/usr/bin/env bash
# Check what this Mac needs before setup or restore, in one go.
#   prereqs.sh [--for setup|restore]
# Prints one line per tool, the single command that installs what's missing,
# and the GitHub accounts gh is signed in to. Exit 0 all present, 3 something missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

# --for setup|restore is accepted; both now need the same tools.

BREW_PREFIX=""
if is_macos; then
  for b in "$(command -v brew 2>/dev/null || true)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [ -n "$b" ] && [ -x "$b" ] && { BREW_PREFIX="$("$b" --prefix)"; break; }
  done
  if [ -z "$BREW_PREFIX" ]; then
    say "homebrew: MISSING"
    say "NEXT: Install Homebrew in Terminal (it asks for your Mac password):"
    say '  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
    exit 3
  fi
  say "homebrew: ok ($BREW_PREFIX)"
fi
set_path

tools="git jq gh gitleaks"   # restore scans the backup too
missing=""
for t in $tools; do
  if command -v "$t" >/dev/null 2>&1; then say "$t: ok"; else say "$t: MISSING"; missing="$missing $t"; fi
done
if pick_rsync; then say "rsync: ok ($RSYNC)"; else say "rsync: MISSING (need version 3)"; missing="$missing rsync"; fi
if command -v claude >/dev/null 2>&1; then say "claude: ok"; else say "claude: not on PATH (fine if you use the desktop app)"; fi

if command -v gh >/dev/null 2>&1; then
  accts="$(gh auth status 2>&1 | sed -nE 's/.*Logged in to github\.com (account|as) ([A-Za-z0-9-]+).*/\2/p' | sort -u | tr '\n' ' ' || true)"
  say "github accounts signed in: ${accts:-none}"
fi

if [ -n "$missing" ]; then
  say "NEXT: brew install$missing"
  exit 3
fi
say "All tools present."
