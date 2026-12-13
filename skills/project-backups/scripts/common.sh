# shellcheck shell=bash
# shellcheck disable=SC2034  # variables here are used by the scripts that source this file
# Shared helpers for project-backups. Sourced by the other scripts; not run directly.

PB_VERSION="0.1.20"
# Set to the public repo URL when publishing.
PB_HOMEPAGE="https://github.com/rahultencircle/project-backups"
PB_DIR="${PB_DIR:-$HOME/claude-backups}"
PB_TOOLS="$PB_DIR/_tools"
PB_CONFIG="$PB_TOOLS/config"
PB_LOCAL_STATE="${PB_LOCAL_STATE:-$HOME/.config/project-backups}"
PB_LABEL="${PB_LABEL:-com.claude-backups}"

# GitHub's published SSH host key fingerprints (ed25519, ecdsa, rsa).
# https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
GITHUB_FINGERPRINTS="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s"

say()  { printf '%s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
# Exit code 3 means "a person needs to do something, then run this again".
need_action() { printf 'ACTION NEEDED: %s\n' "$*" >&2; exit 3; }

is_macos() { [ "$(uname -s)" = "Darwin" ]; }
# PB_NO_LAUNCHCTL=1 (tests): never load or query a real launchd job.
have_launchctl() { [ "${PB_NO_LAUNCHCTL:-0}" != "1" ] && is_macos && command -v launchctl >/dev/null 2>&1; }

# Read KEY=value lines from the config file. No eval, no sourcing.
cfg() {
  local key="$1" line
  [ -f "$PB_CONFIG" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "$key="*) printf '%s' "${line#*=}"; return 0 ;;
    esac
  done < "$PB_CONFIG"
}

# Drop findings a person confirmed as false positives (.gitleaksignore) from a
# gitleaks JSON report, in place. Backup and restore both use it, so they agree.
drop_allowed() {  # <report.json>
  local allowed='[]'   # jq prints [] even when it fails on a missing file, so test for the file first
  [ ! -f "$PB_DIR/.gitleaksignore" ] || allowed="$(jq -R -s 'split("\n") | map(select(length > 0 and (startswith("#") | not)))' "$PB_DIR/.gitleaksignore")"
  jq --argjson ok "$allowed" '[.[] | select(.Fingerprint as $f | ($ok | index($f)) | not)]' "$1" > "$1.tmp"
  mv "$1.tmp" "$1"
}

# Set KEY=value in the config file, replacing any earlier value.
set_cfg() {
  local tmp; tmp="$(mktemp)"
  grep -v "^$1=" "$PB_CONFIG" > "$tmp" || true
  printf '%s=%s\n' "$1" "$2" >> "$tmp"
  mv "$tmp" "$PB_CONFIG"
}

load_config() {
  [ -f "$PB_CONFIG" ] || die "No config at $PB_CONFIG. Run setup first."
  GITHUB_USER="$(cfg GITHUB_USER)"
  REPO_NAME="$(cfg REPO_NAME)"
  REMOTE_URL="$(cfg REMOTE_URL)"
  BREW_PREFIX="$(cfg BREW_PREFIX)"
  SCHEDULE_TIME="$(cfg SCHEDULE_TIME)"
  MAX_FILE_SIZE="$(cfg MAX_FILE_SIZE)"
  MAX_FILE_SIZE="${MAX_FILE_SIZE:-20m}"
  [ -n "$REMOTE_URL" ] || die "REMOTE_URL missing from $PB_CONFIG"
}

set_path() {
  local prefix="${BREW_PREFIX:-}"
  if [ -n "$prefix" ]; then
    export PATH="$prefix/bin:$prefix/sbin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  else
    export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
  fi
}

# rsync 3.x is required (macOS ships an older or different rsync).
pick_rsync() {
  local c v
  for c in "${BREW_PREFIX:+$BREW_PREFIX/bin/rsync}" "$(command -v rsync 2>/dev/null || true)"; do
    [ -n "$c" ] && [ -x "$c" ] || continue
    v="$("$c" --version 2>/dev/null || true)"; v="${v%%$'\n'*}"
    if printf '%s' "$v" | grep -Eq 'version (3|[4-9])\.'; then
      RSYNC="$c"; return 0
    fi
  done
  return 1
}
require_rsync() { pick_rsync || die "rsync 3 or newer not found. On macOS: brew install rsync"; }

# Claude Code stores per-project data under ~/.claude/projects/<encoded path>,
# where every character that is not a letter or digit becomes "-".
# Done per character (not per byte), so accented names match Claude Code.
encode_path() {
  if command -v perl >/dev/null 2>&1; then
    perl -MEncode -e 'my $s = decode("UTF-8", $ARGV[0]); $s =~ s/[^A-Za-z0-9]/-/g; print encode("UTF-8", $s);' -- "$1"
  else
    printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'
  fi
}

valid_slug() { printf '%s' "$1" | grep -Eq '^[a-z0-9][a-z0-9-]{0,62}$'; }

slugify() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -c1-63
}

valid_github_user() { printf '%s' "$1" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?$'; }

# GitHub repo names: letters, digits, dot, dash, underscore; no leading dot or dash.
valid_repo_name() { printf '%s' "$1" | grep -Eq '^[A-Za-z0-9_][A-Za-z0-9._-]{0,99}$'; }

valid_time() { printf '%s' "$1" | grep -Eq '^([01][0-9]|2[0-3]):[0-5][0-9]$'; }

# Remote must be the dedicated SSH alias to GitHub, or (tests and offline use only)
# a local path when PB_ALLOW_LOCAL_REMOTE=1.
remote_is_local() { case "$1" in /*) return 0 ;; *) return 1 ;; esac; }

# The backup repo must be private. An anonymous request to a private repo returns 404.
check_private() {
  local url="$1" code
  if remote_is_local "$url"; then
    [ "${PB_ALLOW_LOCAL_REMOTE:-0}" = "1" ] || die "Local remote $url is only allowed with PB_ALLOW_LOCAL_REMOTE=1"
    return 0
  fi
  [ -n "${GITHUB_USER:-}" ] && [ -n "${REPO_NAME:-}" ] || die "GITHUB_USER or REPO_NAME missing"
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "https://github.com/$GITHUB_USER/$REPO_NAME" || true)"
  case "$code" in
    404) return 0 ;;
    200) die "https://github.com/$GITHUB_USER/$REPO_NAME is PUBLIC. Refusing to push. Make it private first." ;;
    *)   die "Could not confirm the backup repo is private (HTTP '$code'). Not pushing." ;;
  esac
}

# The Mac's hardware UUID. Empty where there is none (Linux test runs).
# PB_HW_ID overrides it, so tests can simulate a home folder copied to new hardware.
hardware_id() {
  if [ -n "${PB_HW_ID:-}" ]; then printf '%s' "$PB_HW_ID"; return; fi
  is_macos || return 0
  # awk reads to the end (no early exit), so ioreg never gets cut off mid-write.
  ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F'"' '/IOPlatformUUID/ && !n++ {print tolower($4)}' || true
}

# A random ID kept in the home folder, plus the hardware UUID. Migration Assistant
# and Time Machine copy the home folder to new hardware; the hardware part then
# differs, so the copy is not mistaken for the computer that owns the backups.
# The GitHub CLI must be signed in with this account as the active one. The scripts
# never read or pass a token; gh uses its own sign-in. Exit 3 tells the person what to run.
require_gh_account() {
  local want="$1" active
  command -v gh >/dev/null 2>&1 || need_action "Install the GitHub CLI first: brew install gh"
  active="$(gh api user -q .login 2>/dev/null || true)"
  if [ "$(printf '%s' "$active" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')" ]; then
    need_action "The GitHub CLI's active account is '${active:-none}', not $want. In Terminal run: gh auth login --hostname github.com --git-protocol https --web   (or, if $want is already signed in: gh auth switch --user $want). Then run this again. You can switch back afterwards."
  fi
}

machine_id() {
  local hw
  mkdir -p "$PB_LOCAL_STATE"
  if [ ! -s "$PB_LOCAL_STATE/machine-id" ]; then
    if command -v uuidgen >/dev/null 2>&1; then uuidgen | tr '[:upper:]' '[:lower:]' > "$PB_LOCAL_STATE/machine-id"
    else od -An -N16 -tx1 /dev/urandom | tr -d ' \n' > "$PB_LOCAL_STATE/machine-id"; fi
  fi
  hw="$(hardware_id)"
  printf '%s%s\n' "$(cat "$PB_LOCAL_STATE/machine-id")" "${hw:+-$hw}"
}

# jq program that redacts secrets but keeps structure and key names, so a
# restore shows what needs filling in.
# shellcheck disable=SC2016
JQ_REDACT='
def secretword: test("(token|secret|password|passwd|api.?key|auth|bearer|credential|cookie|private.?key)"; "i");
def knownsecret: test("^(ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|sk-|sk_live_|sk_test_|rk_live_|xox[abprs]-|AKIA|ASIA|AIza|glpat-|npm_|hf_)");
def secretstr: secretword or knownsecret or test("\\?") or test("://[^/@]*@");
def secretflag: test("^-{1,2}[A-Za-z0-9_.-]*(token|secret|password|passwd|api.?key|auth|bearer|credential|cookie|key)[A-Za-z0-9_.-]*$"; "i");
def red:
  if type == "object" then
    with_entries(
      if (.key == "env" or .key == "headers") then
        .value |= (if type == "object" then map_values("REDACTED") else "REDACTED" end)
      elif (.key | secretword) and ((.value | type) != "object") and ((.value | type) != "array") and (.value != null) and ((.value | type) != "boolean") then
        .value = "REDACTED"
      elif .key == "args" and ((.value | type) == "array") then
        .value |= (. as $a | [range(0; length) as $i | $a[$i] |
          if type == "string" and secretflag then .
          elif type == "string" and (secretstr or ($i > 0 and (($a[$i-1] | type) == "string") and ($a[$i-1] | secretflag)))
          then "REDACTED" else red end])
      elif .key == "url" and ((.value | type) == "string") and (.value | secretstr) then
        .value = "REDACTED"
      else .value |= red end)
  elif type == "array" then map(red)
  elif type == "string" and knownsecret then "REDACTED"
  else . end;
'

# redact_json <in> <out> [jq filter applied before redaction] [value for $p]
redact_json() {
  local in="$1" out="$2" pre="${3:-.}" pval="${4:-}"
  [ -f "$in" ] || return 0
  mkdir -p "$(dirname "$out")"
  if ! jq --arg p "$pval" "$JQ_REDACT ($pre) | red" "$in" > "$out.tmp" 2>/dev/null; then
    rm -f "$out.tmp"
    warn "Could not parse $in as JSON; skipped (not copied)."
    return 0
  fi
  mv "$out.tmp" "$out"
}

# Files that are never copied anywhere: secrets, keys, transcripts.
SECRET_EXCLUDES=(
  --exclude='.env*' --exclude='*.pem' --exclude='*.key' --exclude='*.p12' --exclude='*.pfx'
  --exclude='id_rsa*' --exclude='id_ed25519*' --exclude='id_ecdsa*'
  --exclude='*.jsonl' --exclude=.DS_Store
)
# Standard exclusions for project copies.
RSYNC_EXCLUDES=(
  --exclude=.git --exclude=node_modules --exclude=build --exclude=dist --exclude=.next
  --exclude=vendor --exclude=.venv --exclude=__pycache__
  "${SECRET_EXCLUDES[@]}"
  --exclude=/.mcp.json --exclude='/.claude/settings*.json'
  --exclude='*.log'
)
