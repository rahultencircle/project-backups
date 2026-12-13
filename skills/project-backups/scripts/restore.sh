#!/usr/bin/env bash
# Guided restore. Does every step in order and only stops for things a person
# must do. Never pushes, never touches deploy keys, never overwrites files.
#
#   restore.sh --list                                  projects in the backup
#   restore.sh --mode test|real (--all | --project <slug> [--project <slug>...])
#              [--global] [--install-plugins] [--brew] [--to <folder>] [--clone <github-user> [--repo <name>]]
#              [--allow-findings]   restore even if the secret scan finds something
#   restore.sh --apply-secrets                         after filling the secrets file
#
# test: restores into ~/restore-test/<slug>/ (safe on any computer; the old one keeps backing up)
# real: restores to the original paths (adjusted to this Mac's home folder) on your new main computer
# --global: also your user-level setup: CLAUDE.md, agents, skills, commands, hooks,
#           settings (merged, yours kept), user MCP servers
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"
# Claude Code and Homebrew tools may not be on PATH in every shell.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

ALLOW_FINDINGS=0; MODE=""; ALL=0; TO=""; GLOBAL=0; PLUGINS=0; BREWB=0; CLONE_USER=""; CLONE_REPO="claude-backups"; LIST=0; APPLY=0
SLUGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --mode) MODE="${2:-}"; shift 2 ;;
    --project) SLUGS+=("${2:-}"); shift 2 ;;
    --all) ALL=1; shift ;;
    --to) TO="${2:-}"; shift 2 ;;
    --global) GLOBAL=1; shift ;;
    --install-plugins) PLUGINS=1; shift ;;
    --brew) BREWB=1; shift ;;
    --clone) CLONE_USER="${2:-}"; shift 2 ;;
    --repo) CLONE_REPO="${2:-}"; shift 2 ;;
    --list) LIST=1; shift ;;
    --apply-secrets) APPLY=1; shift ;;
    --allow-findings) ALLOW_FINDINGS=1; shift ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

STATE="$PB_LOCAL_STATE/restore"
SECRETS_FILE="$HOME/claude-restore-secrets.txt"
mkdir -p "$STATE"
chmod 700 "$PB_LOCAL_STATE" "$STATE"   # working copies hold real secret values once filled in

# ---------------------------------------------------------------------------
# Secrets: every REDACTED value goes into one plain text file the person fills
# in (never in chat). --apply-secrets puts the values where they belong.
# Line format:  <target> | <json path> = <value>
#   target is a JSON file path, or mcp-local:<project folder>, or mcp-user
# ---------------------------------------------------------------------------
# Paths are written as a.b.c, or as a JSON array when a key itself contains a dot
# (for example an MCP server named acme.io), so they can be read back exactly.
add_secret_lines() {  # <json file> <target label>
  local f="$1" target="$2" p
  [ -f "$f" ] || return 0
  jq -r 'paths(type == "string" and . == "REDACTED") | if any(.[]; tostring | contains(".")) then tojson else map(tostring) | join(".") end' "$f" 2>/dev/null \
    | while IFS= read -r p; do printf '%s | %s = \n' "$target" "$p"; done >> "$SECRETS_FILE"
}

# Add MCP servers with `claude mcp add-json`. Servers still holding REDACTED
# values wait in $STATE until --apply-secrets.
add_mcp_servers() {  # <servers json file> <scope local|user> <project dir or "">
  local f="$1" scope="$2" dir="$3" name json
  [ -f "$f" ] || return 0
  while IFS= read -r name; do
    json="$(jq -c --arg n "$name" '.[$n]' "$f")"
    case "$json" in *'"REDACTED"'*) say "    MCP server '$name' waits for its secrets"; continue ;; esac
    if command -v claude >/dev/null 2>&1; then
      if ( cd "${dir:-$HOME}" && claude mcp add-json --scope "$scope" "$name" "$json" >/dev/null 2>&1 ); then
        say "    MCP server '$name' added ($scope)"
      else
        say "    MCP server '$name': could not add automatically (maybe it already exists)"
      fi
    else
      say "    MCP server '$name': run in ${dir:-~}: claude mcp add-json --scope $scope $name '$json'"
    fi
  done < <(jq -r 'keys[]' "$f" 2>/dev/null)
}

if [ "$APPLY" = "1" ]; then
  [ -f "$SECRETS_FILE" ] || die "No secrets file at $SECRETS_FILE (nothing to apply)."
  command -v jq >/dev/null 2>&1 || die "jq is required"
  filled=0; empty=0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|\#*) continue ;; esac
    case "$line" in *' | '*' ='*) ;; *) continue ;; esac
    target="${line%% | *}"; rest="${line#* | }"; jpath="${rest%% =*}"; value="${rest#* =}"; value="${value# }"
    if [ -z "$value" ]; then empty=$((empty + 1)); continue; fi
    case "$target" in
      mcp-local:*) file="$STATE/mcp-local-$(encode_path "${target#mcp-local:}").json" ;;
      mcp-user) file="$STATE/mcp-user.json" ;;
      *) file="$target" ;;
    esac
    [ -f "$file" ] || { warn "Target not found for: $target"; continue; }
    tmp="$(mktemp)"
    jq --arg p "$jpath" --arg v "$value" 'setpath($p | if startswith("[") then fromjson else split(".") | map(if test("^[0-9]+$") then tonumber else . end) end; $v)' "$file" > "$tmp"
    cat "$tmp" > "$file"; rm -f "$tmp"
    filled=$((filled + 1))
  done < "$SECRETS_FILE"
  say "Filled $filled value(s); $empty left empty."
  for f in "$STATE"/mcp-local-*.json; do
    [ -e "$f" ] || continue
    add_mcp_servers "$f" local "$(cat "${f%.json}.dir")"
  done
  if [ -f "$STATE/mcp-user.json" ]; then add_mcp_servers "$STATE/mcp-user.json" user ""; fi
  if [ "$empty" -eq 0 ]; then
    rm -f "$SECRETS_FILE" "$STATE"/mcp-*.json "$STATE"/*.dir
    say "All secrets applied. The secrets file and its working copies were deleted."
  else
    say "Fill the empty lines in $SECRETS_FILE and run --apply-secrets again, or leave them for later."
  fi
  exit 0
fi

# ---- Get the backup repo ----
if [ ! -d "$PB_DIR/.git" ]; then
  [ -n "$CLONE_USER" ] || need_action "The backup isn't on this computer yet. Re-run with --clone <github-username>."
  valid_github_user "$CLONE_USER" || die "Bad GitHub username"
  valid_repo "$CLONE_REPO" || die "Bad repo name"
  require_gh_account "$CLONE_USER"
  say "Downloading your backup ..."
  gh repo clone "$CLONE_USER/$CLONE_REPO" "$PB_DIR" -- -q
fi
BREW_PREFIX="$(cfg BREW_PREFIX)"
if is_macos && [ -z "$BREW_PREFIX" ]; then BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"; fi
set_path
command -v jq >/dev/null 2>&1 || need_action "Install tools first: brew install jq rsync gh gitleaks"
require_rsync
PROJECTS="$PB_TOOLS/projects.txt"
[ -f "$PROJECTS" ] || die "No projects.txt in the backup."

project_lines() { grep -v '^#' "$PROJECTS" | sed '/^$/d' || true; }

if [ "$LIST" = "1" ]; then
  say "project | original folder | last backed up"
  project_lines | while IFS='|' read -r slug path; do
    when="$(git -C "$PB_DIR" log -1 --format=%cd --date=format:'%Y-%m-%d %H:%M' -- "$slug" 2>/dev/null || true)"
    say "$slug | $path | ${when:-never}"
  done
  exit 0
fi

case "$MODE" in test|real) ;; *) die "--mode must be test or real" ;; esac
if [ "$ALL" = "1" ]; then
  SLUGS=()
  while IFS='|' read -r s _; do SLUGS+=("$s"); done < <(project_lines)
fi
[ "${#SLUGS[@]}" -gt 0 ] || die "Pick projects with --project <slug> or --all. See --list."
[ -z "$TO" ] || [ "${#SLUGS[@]}" -eq 1 ] || die "--to works with one project only"

# ---- Secret scan of what is about to be restored ----
# Backups are scanned before every commit, but older history (from before that
# scan, or a commit made by hand) may still hold a secret. Check before copying.
if [ "$ALLOW_FINDINGS" != "1" ]; then
  command -v gitleaks >/dev/null 2>&1 || need_action "Install gitleaks first (brew install gitleaks): restore scans your backup before putting it back."
  targets=("${SLUGS[@]}"); [ "$GLOBAL" = "0" ] || targets+=(_global)
  found=""
  for t in "${targets[@]}"; do
    [ -d "$PB_DIR/$t" ] || continue
    rep="$STATE/scan.json"; rm -f "$rep"
    rc=0; (cd "$PB_DIR" && gitleaks dir --no-banner --redact --report-format json --report-path "$rep" "$t" >/dev/null 2>&1) || rc=$?
    [ "$rc" -eq 0 ] && continue
    [ -s "$rep" ] || die "The secret scan (gitleaks) failed to run (exit $rc)."
    drop_allowed "$rep"   # false positives confirmed when backing up are allowed here too
    found="$found$(jq -r '.[] | "  \(.File):\(.StartLine) rule=\(.RuleID)\n"' "$rep")"
  done
  rm -f "$STATE/scan.json"
  if [ -n "$found" ]; then
    printf 'Possible secrets in the backup (values not shown):\n%s' "$found" >&2
    need_action "Nothing was restored. Check those lines. To restore anyway, rerun with --allow-findings. A line you allowed before may have moved: an allowed finding is tied to its line number."
  fi
fi

STEPS=$(( ${#SLUGS[@]} + GLOBAL + PLUGINS + BREWB + 1 ))
STEP=0
step() { STEP=$((STEP + 1)); say "[$STEP/$STEPS] $*"; }

# Keep the secrets file (and pending MCP servers) from an earlier restore run;
# new lines are added below the old ones.
if [ ! -f "$SECRETS_FILE" ]; then
rm -f "$STATE"/mcp-*.json "$STATE"/*.dir
{
  printf '# Fill in each value after the "=" sign, save this file, then tell Claude "secrets filled".\n'
  printf '# Get the values from your password manager. Never paste them into the chat.\n'
  printf '# Lines you leave empty are skipped; you can fill them later.\n'
  printf '# A line ending in .args.N is one whole command-line argument: type it as it was, for example --token=abc123.\n\n'
} > "$SECRETS_FILE"
fi
chmod 600 "$SECRETS_FILE"

# Where a project goes on this Mac. A different username is handled automatically.
dest_for() {
  local slug="$1" old="$2"
  if [ -n "$TO" ]; then printf '%s' "$TO"; return; fi
  if [ "$MODE" = "test" ]; then printf '%s' "$HOME/restore-test/$slug"; return; fi
  case "$old" in
    /Users/*/*|/home/*/*)
      if [ ! -d "$(dirname "$old")" ] && [ "${old#"$HOME"/}" = "$old" ]; then
        printf '%s/%s' "$HOME" "$(printf '%s' "$old" | cut -d/ -f4-)"; return
      fi ;;
  esac
  printf '%s' "$old"
}

# The home folder the backup was made in, from the first recorded project path.
# Hooks and MCP servers often hold absolute paths, which fail silently under a new username.
OLD_HOME="$(sed -nE 's#^path=(/(Users|home)/[^/]+)/.*#\1#p' "$PB_DIR"/*/meta.txt 2>/dev/null | head -n1)"
# No project under a home folder: fall back to the first home path in the global settings.
[ -n "$OLD_HOME" ] || OLD_HOME="$(grep -oE '/(Users|home)/[^/"]+/' "$PB_DIR/_global/settings.json" 2>/dev/null | grep -v '^/Users/Shared/' | head -n1 | sed 's#/$##' || true)"
# While a project is restored, PROJ_FROM/PROJ_TO hold its old and new folder, so paths
# to the project itself follow it (test mode, --to, a project that lived on another drive).
PROJ_FROM=""; PROJ_TO=""
esc_re() { printf '%s' "$1" | sed 's/[][\.*^$|(){}+?]/\\&/g'; }
esc_to() { printf '%s' "$1" | sed 's/[\&]/\\&/g'; }
D=$'\001'  # sed delimiter: a character no path holds
rehome() {  # <file>: point old project and home-folder paths at this Mac's (keeps the file's permissions)
  [ -f "$1" ] || return 0
  local ex=()
  # The project folder first: it is the more exact match. It must end where the name ends,
  # so /Work/App changes but /Work/App2 and /Work/App.old don't; "in /Work/App." does.
  [ -z "$PROJ_FROM" ] || [ "$PROJ_FROM" = "$PROJ_TO" ] \
    || ex+=(-e "s$D$(esc_re "$PROJ_FROM")(/|[^A-Za-z0-9._-]|\.[^A-Za-z0-9_-]|\.\$|\$)$D$(esc_to "$PROJ_TO")\\1${D}g")
  [ -z "$OLD_HOME" ] || [ "$OLD_HOME" = "$HOME" ] || ex+=(-e "s$D$(esc_re "$OLD_HOME/")$D$(esc_to "$HOME/")${D}g")
  [ "${#ex[@]}" -gt 0 ] || return 0
  LC_ALL=C sed -E "${ex[@]}" "$1" > "$1.tmp" && cat "$1.tmp" > "$1"; rm -f "$1.tmp"
}
rehome_text() {  # <file>: rehome only text files that mention an old path
  local pat=()
  [ -z "$OLD_HOME" ] || pat+=(-e "$OLD_HOME/")
  [ -z "$PROJ_FROM" ] || pat+=(-e "$PROJ_FROM")
  if [ "${#pat[@]}" -gt 0 ] && [ -f "$1" ] && [ ! -L "$1" ] && LC_ALL=C grep -IqF "${pat[@]}" "$1"; then rehome "$1"; fi
}
copy_new() {  # <src dir> <dst dir>: copy without overwriting, then rehome the text files it added
  local f list
  list="$("$RSYNC" -a --ignore-existing --out-format='%n' "$1/" "$2/")"  # rsync names a file before it lands, so read the list after
  while IFS= read -r f; do [ -z "$f" ] || rehome_text "$2/$f"; done <<< "$list"
}

SUMMARY=(); CLONES=()
restore_one() {
  local slug="$1" src="$PB_DIR/$1" old dest enc memdst n tmp
  valid_slug "$slug" || die "Bad project name '$slug'"
  [ -d "$src/project" ] || die "No backup for '$slug'. See --list."
  old="$(sed -n 's/^path=//p' "$src/meta.txt" 2>/dev/null)"; old="${old%%$'\n'*}"
  dest="$(dest_for "$slug" "$old")"
  step "Restoring '$slug' to $dest"
  case "$dest" in /*) ;; *) die "Destination must be an absolute path" ;; esac
  if [ -d "$dest" ] && [ -n "$(ls -A "$dest" 2>/dev/null)" ]; then
    die "$dest is not empty. Restore never overwrites. Choose another folder (--to) or empty it first."
  fi
  mkdir -p "$dest"
  "$RSYNC" -a "$src/project/" "$dest/"
  PROJ_FROM="$old"; PROJ_TO="$dest"
  # Only Claude's own files: CLAUDE.md and .claude/ (agents, commands, rules). Code is left as is.
  while IFS= read -r n; do rehome_text "$n"; done < <(find "$dest/CLAUDE.md" "$dest/.claude" -type f 2>/dev/null)
  say "    files copied"

  enc="$(encode_path "$dest")"
  memdst="$HOME/.claude/projects/$enc/memory"
  if [ -d "$src/memory" ]; then
    mkdir -p "$memdst"
    copy_new "$src/memory" "$memdst"
    say "    Claude Code memory placed where Claude will find it"
  fi

  if [ -f "$src/mcp-project.json" ] && [ ! -e "$dest/.mcp.json" ]; then
    cp "$src/mcp-project.json" "$dest/.mcp.json"; rehome "$dest/.mcp.json"; add_secret_lines "$dest/.mcp.json" "$dest/.mcp.json"
  fi
  for n in settings settings.local; do
    if [ -f "$src/claude-$n.json" ] && [ ! -e "$dest/.claude/$n.json" ]; then
      mkdir -p "$dest/.claude"; cp "$src/claude-$n.json" "$dest/.claude/$n.json"; rehome "$dest/.claude/$n.json"
      add_secret_lines "$dest/.claude/$n.json" "$dest/.claude/$n.json"
    fi
  done
  if [ -f "$src/mcp-local.json" ]; then
    cp "$src/mcp-local.json" "$STATE/mcp-local-$enc.json"; rehome "$STATE/mcp-local-$enc.json"; printf '%s' "$dest" > "$STATE/mcp-local-$enc.dir"
    add_secret_lines "$STATE/mcp-local-$enc.json" "mcp-local:$dest"
    add_mcp_servers "$STATE/mcp-local-$enc.json" local "$dest"
  fi
  if [ "$MODE" = "real" ] && [ "$dest" != "$old" ]; then
    tmp="$(mktemp)"
    awk -F'|' -v s="$slug" -v d="$dest" 'BEGIN{OFS="|"} $1==s{$2=d} {print}' "$PROJECTS" > "$tmp" && cat "$tmp" > "$PROJECTS"; rm -f "$tmp"
  fi
  # Code repos the backup skipped because they live on their own remote.
  if [ -f "$src/repos.txt" ]; then
    while IFS='|' read -r rel url || [ -n "$rel" ]; do
      [ -n "$rel" ] && [ -n "$url" ] || continue
      if [ -e "$dest/$rel" ]; then
        CLONES+=("$rel came back as plain files with your local changes, without git history. Clone $url elsewhere and copy them over.")
      else
        CLONES+=("git clone $url \"$dest/$rel\"")
      fi
    done < "$src/repos.txt"
  fi
  SUMMARY+=("$slug -> $dest")
  PROJ_FROM=""; PROJ_TO=""
}

for s in "${SLUGS[@]}"; do restore_one "$s"; done

if [ "$GLOBAL" = "1" ]; then
  G="$PB_DIR/_global"; C="$HOME/.claude"
  step "Restoring your user-level Claude Code setup"
  [ -d "$G" ] || die "No _global folder in the backup."
  mkdir -p "$C"
  for d in agents skills commands hooks output-styles scheduled-tasks rules; do
    if [ -d "$G/$d" ]; then mkdir -p "$C/$d"; copy_new "$G/$d" "$C/$d"; fi
  done
  for f in CLAUDE.md keybindings.json; do
    if [ -f "$G/$f" ] && [ ! -e "$C/$f" ]; then cp "$G/$f" "$C/$f"; rehome_text "$C/$f"; fi
  done
  if [ -d "$G/hook-scripts" ]; then copy_new "$G/hook-scripts" "$HOME"; fi
  if [ -d "$G/extra" ]; then "$RSYNC" -a --ignore-existing "$G/extra/" "$HOME/"; fi
  say "    CLAUDE.md, agents, skills, commands, hooks, scheduled tasks and hook scripts copied (existing files kept)"
  if [ -f "$G/settings.json" ]; then
    # Merge: the backup fills in what's missing; anything already on this Mac wins.
    # REDACTED values are left out and listed in the secrets file instead.
    clean="$(mktemp)"
    jq 'del(.. | select(. == "REDACTED"))' "$G/settings.json" > "$clean" 2>/dev/null || cp "$G/settings.json" "$clean"
    rehome "$clean"
    if [ -f "$C/settings.json" ]; then
      cp -p "$C/settings.json" "$C/settings.json.before-restore-$(date +%Y%m%d%H%M%S)"
      # Permission lists are joined, so allowed and denied commands from both survive.
      jq -s '.[0] as $b | .[1] as $m | reduce ("allow", "deny", "ask") as $k ($b * $m;
          if ($b.permissions[$k] // $m.permissions[$k]) == null then . else .permissions[$k] = ((($m.permissions[$k] // []) + ($b.permissions[$k] // [])) | unique) end)' \
        "$clean" "$C/settings.json" > "$C/settings.json.tmp" && mv "$C/settings.json.tmp" "$C/settings.json"
    else
      cp "$clean" "$C/settings.json"
    fi
    rm -f "$clean"
    add_secret_lines "$G/settings.json" "$C/settings.json"
    say "    settings merged into ~/.claude/settings.json (old copy kept next to it)"
  fi
  if [ -f "$G/mcp-user.json" ]; then
    cp "$G/mcp-user.json" "$STATE/mcp-user.json"; rehome "$STATE/mcp-user.json"
    add_secret_lines "$STATE/mcp-user.json" "mcp-user"
    add_mcp_servers "$STATE/mcp-user.json" user ""
  fi
fi

if [ "$PLUGINS" = "1" ]; then
  step "Reinstalling plugins"
  G="$PB_DIR/_global/plugins"
  if ! command -v claude >/dev/null 2>&1; then
    say "    'claude' is not on PATH; the plugin list is in $G/installed_plugins.json"
  elif [ -f "$G/installed_plugins.json" ]; then
    if [ -f "$G/known_marketplaces.json" ]; then
      jq -r 'to_entries[] | .value.source // {} | (.repo // .url // empty)' "$G/known_marketplaces.json" 2>/dev/null \
        | while IFS= read -r m; do
            if claude plugin marketplace add "$m" >/dev/null 2>&1; then say "    marketplace $m added"; else say "    marketplace $m: already there or failed"; fi
          done
    fi
    jq -r '.plugins | keys[]' "$G/installed_plugins.json" 2>/dev/null | while IFS= read -r p; do
      if claude plugin install "$p" >/dev/null 2>&1; then say "    plugin $p installed"; else say "    plugin $p: already there or failed"; fi
    done
  else
    say "    no plugin list in the backup"
  fi
fi

if [ "$BREWB" = "1" ]; then
  step "Installing apps and tools from the Brewfile"
  if [ -f "$PB_DIR/_global/Brewfile" ] && command -v brew >/dev/null 2>&1; then
    brew bundle --file="$PB_DIR/_global/Brewfile" || warn "Some Brewfile entries failed; the rest are installed."
  else
    say "    no Brewfile in the backup, or Homebrew missing"
  fi
fi

step "Final checklist"
n_secrets="$(grep -c ' = $' "$SECRETS_FILE" || true)"
n_entries="$(grep -c ' | .* =' "$SECRETS_FILE" || true)"
for s in "${SUMMARY[@]}"; do say "    restored: $s"; done
if [ "${#CLONES[@]}" -gt 0 ]; then
  say "    code repos (the backup never holds their git history):"
  for c in "${CLONES[@]}"; do say "      $c"; done
fi
if [ "$n_secrets" -gt 0 ]; then
  say "    SECRETS: $n_secrets value(s) to fill in: $SECRETS_FILE"
  say "    then run: bash \"$PB_TOOLS/restore.sh\" --apply-secrets"
elif [ "$n_entries" -gt 0 ]; then
  # Every value is filled in but not applied yet: keep the file, never lose typed secrets.
  say "    SECRETS: all values are filled in. Apply them with: bash \"$PB_TOOLS/restore.sh\" --apply-secrets"
else
  # Nothing needs a secret, so no MCP server is waiting: remove the working copies too.
  rm -f "$SECRETS_FILE" "$STATE"/mcp-*.json "$STATE"/*.dir
  say "    no secrets to fill in"
fi
say "    open Claude Code in each restored folder and run /mcp to sign in to any OAuth servers"
say "    old conversation history does not carry over; RESUME.md in each project replaces it"
# Only from the usual folder: a separate source folder is another Mac's repo, restored next to this Mac's own backups.
if [ "$MODE" = "real" ] && [ "$PB_DIR" = "$HOME/claude-backups" ]; then
  say "    to make THIS Mac the one that backs up (only once the old Mac has stopped):"
  say "      bash \"$PB_TOOLS/setup.sh\" --user <github-username> --time HH:MM --take-over"
  say "      then delete the old Mac's deploy key on GitHub (repo Settings > Deploy keys)"
fi
