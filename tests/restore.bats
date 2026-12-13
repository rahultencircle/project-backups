#!/usr/bin/env bats
# Restore, schedule, upgrade and helper-script tests.

load helpers

setup() {
  common_setup
  run_setup >/dev/null
  bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
}

# Simulate a second Mac: fresh HOME with only the backup cloned (as gh repo clone would).
new_mac() {
  export HOME="$BATS_TEST_TMPDIR/newmac"
  export PB_DIR="$HOME/claude-backups" PB_LOCAL_STATE="$HOME/.config/project-backups"
  mkdir -p "$HOME"
  git clone -q "$REMOTE" "$PB_DIR"
}

@test "restore scans the backup first and stops on a secret in older history" {
  new_mac
  # A secret committed by hand, outside the backup script's scan.
  printf 'token = "%s"\n' "$FAKE_GH_TOKEN" > "$PB_DIR/sample-project/project/notes/leak.md"
  git -C "$PB_DIR" add -A; git -C "$PB_DIR" commit -qm "hand-made commit"
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project
  [ "$status" -eq 3 ]
  [[ "$output" == *"sample-project/project/notes/leak.md:1"* ]] || false
  [[ "$output" != *"$FAKE_GH_TOKEN"* ]] || false
  [ ! -e "$HOME/restore-test/sample-project" ]
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --allow-findings
  [ "$status" -eq 0 ]
  [ -f "$HOME/restore-test/sample-project/notes/leak.md" ]
}

@test "a false positive allowed at backup time does not stop the restore" {
  printf 'token = "%s"\n' "$FAKE_GH_TOKEN" > "$PROJ/notes/example.md"
  bash "$PB_DIR/_tools/backup.sh" >/dev/null 2>&1 || true
  fp="$(grep -o 'fingerprint=[^ ]*' "$PB_DIR/_tools/last-error.txt" | head -n1 | cut -d= -f2-)"
  [ -n "$fp" ]
  bash "$PB_DIR/_tools/allow-finding.sh" "$fp" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  new_mac
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project
  echo "$output"
  [ "$status" -eq 0 ]
  [ -f "$HOME/restore-test/sample-project/notes/example.md" ]
}

@test "a line marked gitleaks:allow passes the backup and the restore scan" {
  printf 'token = "%s" <!-- gitleaks:allow -->\n' "$FAKE_GH_TOKEN" > "$PROJ/notes/marked.md"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  new_mac
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project
  [ "$status" -eq 0 ]
  [ -f "$HOME/restore-test/sample-project/notes/marked.md" ]
}

@test "restore prints how to get back the code repos the backup skipped" {
  new_mac
  printf 'sites/shop|https://example.invalid/shop.git\nnotes|https://example.invalid/notes.git\n' > "$PB_DIR/sample-project/repos.txt"
  git -C "$PB_DIR" add -A; git -C "$PB_DIR" commit -qm "repos list"
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project
  [ "$status" -eq 0 ]
  [[ "$output" == *"git clone https://example.invalid/shop.git \"$HOME/restore-test/sample-project/sites/shop\""* ]] || false
  # A repo that was copied (here: notes) comes back as plain files; say where it came from instead.
  [[ "$output" == *"notes came back as plain files with your local changes, without git history. Clone https://example.invalid/notes.git elsewhere"* ]] || false
}

@test "list shows projects with their last backup time" {
  new_mac
  run bash "$PB_DIR/_tools/restore.sh" --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"sample-project | $BATS_TEST_TMPDIR/home/Work/Sample Project | 20"* ]] || false
}

@test "restore without the backup asks for --clone" {
  export HOME="$BATS_TEST_TMPDIR/bare"; mkdir -p "$HOME"
  export PB_DIR="$HOME/claude-backups" PB_LOCAL_STATE="$HOME/.config/project-backups"
  run bash "$SCRIPTS/restore.sh" --list
  [ "$status" -eq 3 ]
  [[ "$output" == *"--clone"* ]] || false
}

@test "--clone uses the active gh account and stops if it is another one" {
  export HOME="$BATS_TEST_TMPDIR/bare"; mkdir -p "$HOME/.local/bin"
  export PB_DIR="$HOME/claude-backups" PB_LOCAL_STATE="$HOME/.config/project-backups"
  # Stand-in gh: reports $FAKE_GH_LOGIN as the active account and clones the local "GitHub" repo.
  cat > "$HOME/.local/bin/gh" <<EOF
#!/bin/sh
case "\$1 \$2" in
  "api user") echo "\$FAKE_GH_LOGIN" ;;
  "repo clone") git clone -q "$REMOTE" "\$4" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$HOME/.local/bin/gh"
  FAKE_GH_LOGIN=someone-else run bash "$SCRIPTS/restore.sh" --clone test-user --list
  [ "$status" -eq 3 ]
  [[ "$output" == *"active account is 'someone-else'"* ]] || false
  [ ! -d "$PB_DIR" ]
  FAKE_GH_LOGIN=Test-User run bash "$SCRIPTS/restore.sh" --clone test-user --list
  [ "$status" -eq 0 ]
  [[ "$output" == *"sample-project |"* ]] || false
}

@test "test-mode restore: files, memory at the right path, secrets file, never pushes" {
  h1="$(remote_head)"
  new_mac
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --global
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[1/3] Restoring 'sample-project'"* ]] || false
  dest="$HOME/restore-test/sample-project"
  [ -f "$dest/CLAUDE.md" ] && [ -f "$dest/notes/today.md" ]
  enc="$(printf '%s' "$dest" | sed 's/[^A-Za-z0-9]/-/g')"
  [ -f "$HOME/.claude/projects/$enc/memory/MEMORY.md" ]
  [ "$(jq -r '.mcpServers.wp.env.WP_PASSWORD' "$dest/.mcp.json")" = "REDACTED" ]
  sf="$HOME/claude-restore-secrets.txt"
  [ -f "$sf" ]
  grep -qF "$dest/.mcp.json | mcpServers.wp.env.WP_PASSWORD = " "$sf"
  grep -qF "mcp-local:$dest | local.args.1 = " "$sf"
  [ "$(grep -cF "mcp-local:$dest | local.args.0 = " "$sf")" -eq 0 ]
  grep -qF "mcp-user | github.env.GITHUB_TOKEN = " "$sf"
  # Global setup restored, settings merged without REDACTED values.
  [ -f "$HOME/.claude/agents/reviewer.md" ] && [ -f "$HOME/.claude/rules/style.md" ]
  [ -f "$HOME/.claude/scheduled-tasks/daily-update/SKILL.md" ]
  [ -f "$HOME/bin/hook.sh" ]
  [ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$HOME/.claude/settings.json")" = "~/bin/hook.sh --quiet" ]
  [ "$(grep -cF REDACTED "$HOME/.claude/settings.json")" -eq 0 ]
  grep -qF "$HOME/.claude/settings.json | env.OPENAI_API_KEY = " "$sf"
  # Nothing pushed.
  [ "$(remote_head)" = "$h1" ]
}

@test "apply-secrets fills values and removes the secrets file" {
  new_mac
  bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --global >/dev/null
  sf="$HOME/claude-restore-secrets.txt"
  sed_i 's/^\(.*WP_PASSWORD\) = $/\1 = new-pass-1/; s/^\(.*OPENAI_API_KEY\) = $/\1 = key with spaces = and equals/' "$sf"
  run bash "$PB_DIR/_tools/restore.sh" --apply-secrets
  echo "$output"
  [ "$status" -eq 0 ]
  dest="$HOME/restore-test/sample-project"
  [ "$(jq -r '.mcpServers.wp.env.WP_PASSWORD' "$dest/.mcp.json")" = "new-pass-1" ]
  [ "$(jq -r '.env.OPENAI_API_KEY' "$HOME/.claude/settings.json")" = "key with spaces = and equals" ]
  [ -f "$sf" ]   # other lines still empty
  # Fill everything else.
  sed_i 's/ = $/ = filled/' "$sf"
  run bash "$PB_DIR/_tools/restore.sh" --apply-secrets
  [ "$status" -eq 0 ]
  [ ! -f "$sf" ]
  [ "$(jq -r '.mcpServers.docs.url' "$dest/.mcp.json")" = "filled" ]
}

@test "a secret under a key with a dot in its name goes back to the right place" {
  jq '.mcpServers["acme.io"] = {command: "acme", env: {API_KEY: "real-value"}}' "$PROJ/.mcp.json" > "$PROJ/.mcp.tmp" && mv "$PROJ/.mcp.tmp" "$PROJ/.mcp.json"
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  new_mac
  bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project >/dev/null
  sf="$HOME/claude-restore-secrets.txt"
  grep -qF '["mcpServers","acme.io","env","API_KEY"] = ' "$sf"
  sed_i 's/^\(.*"API_KEY"\]\) = $/\1 = v1/' "$sf"
  run bash "$PB_DIR/_tools/restore.sh" --apply-secrets
  [ "$status" -eq 0 ]
  dest="$HOME/restore-test/sample-project"
  [ "$(jq -r '.mcpServers["acme.io"].env.API_KEY' "$dest/.mcp.json")" = "v1" ]
  [ "$(jq -r 'has("acme")' "$dest/.mcp.json")" = "false" ]
}

@test "a restore with no secrets leaves no secrets file or working copies behind" {
  new_mac
  rm -f "$PB_DIR/sample-project/"{mcp-project,claude-settings,claude-settings.local,mcp-local}.json
  echo '{}' > "$PB_DIR/_global/mcp-user.json"; echo '{}' > "$PB_DIR/_global/settings.json"
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --global
  [ "$status" -eq 0 ]
  [[ "$output" == *"no secrets to fill in"* ]] || false
  [ ! -e "$HOME/claude-restore-secrets.txt" ]
  [ -z "$(ls -A "$PB_LOCAL_STATE/restore")" ]
}

@test "filled-in secrets survive a second restore before they are applied" {
  new_mac
  bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --global >/dev/null
  sf="$HOME/claude-restore-secrets.txt"
  sed_i 's/ = $/ = typed-value/' "$sf"
  # A second restore that needs no secrets of its own.
  rm -f "$PB_DIR/sample-project/"{mcp-project,claude-settings,claude-settings.local,mcp-local}.json
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project --to "$HOME/second-copy"
  [ "$status" -eq 0 ]
  [[ "$output" == *"all values are filled in"* ]] || false
  grep -q 'typed-value' "$sf"
}

@test "restore never overwrites a non-empty folder" {
  new_mac
  mkdir -p "$HOME/restore-test/sample-project"; echo keep > "$HOME/restore-test/sample-project/mine.txt"
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project
  [ "$status" -eq 1 ]
  [[ "$output" == *"not empty"* ]] || false
  [ "$(cat "$HOME/restore-test/sample-project/mine.txt")" = keep ]
}

@test "real-mode restore maps a different username to this home folder" {
  old_home="$HOME"
  new_mac
  # Make the recorded path look like another Mac user's.
  sed_i "s|^path=.*|path=/Users/olduser/Work/Sample Project|" "$PB_DIR/sample-project/meta.txt"
  # Absolute paths under the old home in settings and MCP servers point here after restore.
  g="$PB_DIR/_global/settings.json"
  jq '.hooks.Stop[0].hooks[0].command = "/Users/olduser/bin/hook.sh --quiet" | .permissions.allow = ["Bash(git status)"]' "$g" > "$g.tmp" && mv "$g.tmp" "$g"
  jq '.local.command = "/Users/olduser/bin/wp-mcp"' "$PB_DIR/sample-project/mcp-local.json" > "$BATS_TEST_TMPDIR/m" && mv "$BATS_TEST_TMPDIR/m" "$PB_DIR/sample-project/mcp-local.json"
  jq '.github.command = "/Users/olduser/bin/gh-mcp"' "$PB_DIR/_global/mcp-user.json" > "$BATS_TEST_TMPDIR/m" && mv "$BATS_TEST_TMPDIR/m" "$PB_DIR/_global/mcp-user.json"
  mkdir -p "$HOME/.claude"; printf '{"permissions":{"allow":["Bash(ls)"]}}\n' > "$HOME/.claude/settings.json"
  run bash "$PB_DIR/_tools/restore.sh" --mode real --all --global
  echo "$output"
  [ "$status" -eq 0 ]
  [ -f "$HOME/Work/Sample Project/CLAUDE.md" ]
  [[ "$output" == *"--take-over"* ]] || false
  [ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$HOME/.claude/settings.json")" = "$HOME/bin/hook.sh --quiet" ]
  [ "$(jq -c '.permissions.allow' "$HOME/.claude/settings.json")" = '["Bash(git status)","Bash(ls)"]' ]
  grep -qF "\"$HOME/bin/wp-mcp\"" "$PB_LOCAL_STATE"/restore/mcp-local-*.json
  grep -qF "\"$HOME/bin/gh-mcp\"" "$PB_LOCAL_STATE/restore/mcp-user.json"
  run grep -rF /Users/olduser "$HOME/.claude/settings.json" "$PB_LOCAL_STATE"/restore/
  [ "$status" -eq 1 ]
  grep -qF "sample-project|$HOME/Work/Sample Project" "$PB_DIR/_tools/projects.txt"
  [ -d "$old_home/Work/Sample Project" ]
}

@test "a different username is also rewritten in memory, task prompts, CLAUDE.md and hooks" {
  new_mac
  sed_i "s|^path=.*|path=/Users/olduser/Work/Sample Project|" "$PB_DIR/sample-project/meta.txt"
  b="$PB_DIR/sample-project"; g="$PB_DIR/_global"
  printf 'Notes live in /Users/olduser/Work/notes.\n' > "$b/memory/MEMORY.md"
  printf 'See /Users/olduser/Work/Sample Project/docs.\n' > "$b/project/CLAUDE.md"
  printf 'Read /Users/olduser/Reports/today.md and summarise.\n' > "$g/scheduled-tasks/daily-update/SKILL.md"
  printf 'Paths start at /Users/olduser/Work.\n' > "$g/CLAUDE.md"
  mkdir -p "$g/hooks"; printf '#!/bin/sh\ncd /Users/olduser/Work\n' > "$g/hooks/go.sh"; chmod 755 "$g/hooks/go.sh"
  # A file already on this Mac is kept exactly as it is, also when a restored link points at it.
  mkdir -p "$HOME/.claude/rules" "$HOME/dotfiles"; printf 'mine /Users/olduser/x\n' > "$HOME/.claude/rules/style.md"
  printf 'shared /Users/olduser/y\n' > "$HOME/dotfiles/review.md"
  ln -s ../../dotfiles/review.md "$g/agents/review.md"
  run bash "$PB_DIR/_tools/restore.sh" --mode real --all --global
  echo "$output"
  [ "$status" -eq 0 ]
  enc="$(printf '%s' "$HOME/Work/Sample Project" | sed 's/[^A-Za-z0-9]/-/g')"
  grep -qF "$HOME/Work/notes." "$HOME/.claude/projects/$enc/memory/MEMORY.md"
  grep -qF "$HOME/Work/Sample Project/docs." "$HOME/Work/Sample Project/CLAUDE.md"
  grep -qF "$HOME/Reports/today.md" "$HOME/.claude/scheduled-tasks/daily-update/SKILL.md"
  grep -qF "$HOME/Work." "$HOME/.claude/CLAUDE.md"
  grep -qF "cd $HOME/Work" "$HOME/.claude/hooks/go.sh"
  [ -x "$HOME/.claude/hooks/go.sh" ]
  [ "$(cat "$HOME/.claude/rules/style.md")" = "mine /Users/olduser/x" ]
  [ -L "$HOME/.claude/agents/review.md" ]
  [ "$(cat "$HOME/dotfiles/review.md")" = "shared /Users/olduser/y" ]
}

@test "paths to the project folder follow it to where it is restored" {
  b="$PB_DIR/sample-project"
  printf 'Docs in %s/docs. Notes in %s. Not %s2 or %s.old\n' "$PROJ" "$PROJ" "$PROJ" "$PROJ" > "$b/memory/MEMORY.md"
  run bash "$PB_DIR/_tools/restore.sh" --mode test --project sample-project
  echo "$output"
  [ "$status" -eq 0 ]
  new="$HOME/restore-test/sample-project"
  enc="$(printf '%s' "$new" | sed 's/[^A-Za-z0-9]/-/g')"
  [ "$(cat "$HOME/.claude/projects/$enc/memory/MEMORY.md")" = "Docs in $new/docs. Notes in $new. Not ${PROJ}2 or $PROJ.old" ]
}

@test "restoring another Mac's repo from a separate folder never offers a take-over" {
  src="$HOME/restore-source-other"; git clone -q "$REMOTE" "$src"
  run env PB_DIR="$src" bash "$src/_tools/restore.sh" --mode real --project sample-project --to "$HOME/elsewhere"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"--take-over"* ]] || false
}

@test "with no project under the old home folder, the old home is taken from global settings" {
  new_mac
  sed_i "s|^path=.*|path=/Volumes/Work/Sample Project|" "$PB_DIR/sample-project/meta.txt"
  g="$PB_DIR/_global/settings.json"
  jq '.hooks.Stop[0].hooks[0].command = "/Users/olduser/bin/hook.sh --quiet" | {statusLine: {command: "/Users/Shared/s.sh"}} + .' "$g" > "$g.tmp" && mv "$g.tmp" "$g"
  printf 'Read /Users/olduser/Reports/today.md\n' > "$PB_DIR/_global/scheduled-tasks/daily-update/SKILL.md"
  run bash "$PB_DIR/_tools/restore.sh" --mode test --all --global
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$HOME/.claude/settings.json")" = "$HOME/bin/hook.sh --quiet" ]
  grep -qF "$HOME/Reports/today.md" "$HOME/.claude/scheduled-tasks/daily-update/SKILL.md"
}

@test "schedule writes a valid LaunchAgent at the chosen time and retires an old job" {
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$HOME/Library/LaunchAgents/com.example.old-backup.plist" <<EOF
<plist><dict><key>ProgramArguments</key><array><string>/bin/bash</string><string>$PB_DIR/_tools/backup.sh</string></array></dict></plist>
EOF
  printf '<plist><dict><string>/usr/bin/unrelated</string></dict></plist>\n' > "$HOME/Library/LaunchAgents/com.example.unrelated.plist"
  run bash "$PB_DIR/_tools/schedule.sh" --time 07:05
  echo "$output"
  [ "$status" -eq 0 ]
  p="$HOME/Library/LaunchAgents/com.claude-backups.plist"
  python3 -I -c 'import plistlib,sys; d=plistlib.load(open(sys.argv[1],"rb")); assert d["StartCalendarInterval"]=={"Hour":7,"Minute":5}, d; assert d["ProgramArguments"][1].endswith("/_tools/backup.sh"); assert d["RunAtLoad"] is True' "$p"
  [ ! -e "$HOME/Library/LaunchAgents/com.example.old-backup.plist" ]
  [ -e "$HOME/Library/LaunchAgents/com.example.unrelated.plist" ]
  [ -e "$PB_LOCAL_STATE/retired-launchagents/com.example.old-backup.plist" ]
  grep -q '^SCHEDULE_TIME=07:05$' "$PB_DIR/_tools/config"
  run bash "$PB_DIR/_tools/schedule.sh" --time 7pm
  [ "$status" -eq 1 ]
  run bash "$PB_DIR/_tools/schedule.sh" --remove
  [ ! -e "$p" ]
}

@test "upgrade from an earlier hand-built install keeps history and swaps the job" {
  # Turn the current install into an 'old' one.
  rm -f "$PB_DIR/_tools/config"
  printf '#!/bin/bash\necho old\n' > "$PB_DIR/_tools/backup.sh"
  printf 'old prompt\n' > "$PB_DIR/_tools/SETUP-PROMPT.md"
  printf 'old restore\n' > "$PB_DIR/RESTORE.md"
  printf 'some/file.md:generic-api-key:3\n' > "$PB_DIR/.gitleaksignore"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$HOME/Library/LaunchAgents/com.someone.claude-backup.plist" <<EOF
<plist><dict><string>$PB_DIR/_tools/backup.sh</string></dict></plist>
EOF
  commits_before="$(git -C "$PB_DIR" rev-list --count HEAD)"
  run bash "$SCRIPTS/setup.sh" --user test-user --time 20:00 --local-remote "$REMOTE"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Upgrading in place"* ]] || false
  [[ "$output" == *"Upgrade complete"* ]] || false
  [ -f "$PB_DIR/_tools/config" ]
  [ "$(grep -cF 'echo old' "$PB_DIR/_tools/backup.sh")" -eq 0 ]
  [ ! -e "$PB_DIR/_tools/SETUP-PROMPT.md" ]
  grep -q 'Restore from this backup' "$PB_DIR/RESTORE.md"
  grep -q 'generic-api-key' "$PB_DIR/.gitleaksignore"
  grep -q '^sample-project|' "$PB_DIR/_tools/projects.txt"
  [ ! -e "$HOME/Library/LaunchAgents/com.someone.claude-backup.plist" ]
  [ -e "$HOME/Library/LaunchAgents/com.claude-backups.plist" ]
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [ "$(git -C "$PB_DIR" rev-list --count HEAD)" -gt "$commits_before" ]
}

@test "register is idempotent, picks unique names, and respects an existing backup section" {
  run bash "$PB_DIR/_tools/register.sh" --path "$PROJ"
  [[ "$output" == *"Already registered"* ]] || false
  [ "$(grep -c 'project-backups:start' "$PROJ/CLAUDE.md")" -eq 1 ]
  other="$HOME/Other/Sample Project"; mkdir -p "$other"
  printf '## Backup\nRun ~/claude-backups/_tools/backup.sh after the daily update.\n' > "$other/CLAUDE.md"
  run bash "$PB_DIR/_tools/register.sh" --path "$other"
  [[ "$output" == *"'sample-project-2'"* ]] || false
  [[ "$output" == *"already has a backup section"* ]] || false
  [ "$(grep -cF 'project-backups:start' "$other/CLAUDE.md")" -eq 0 ]
  run bash "$PB_DIR/_tools/register.sh" --path "$HOME"
  [ "$status" -eq 1 ]
  run bash "$PB_DIR/_tools/register.sh" --remove sample-project-2
  [ "$status" -eq 0 ]
  [ "$(grep -c '^sample-project-2|' "$PB_DIR/_tools/projects.txt")" -eq 0 ]
}

@test "status is healthy after a backup and stale after two days" {
  run bash "$PB_DIR/_tools/status.sh"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sample-project"*"memory found"* ]] || false
  old=$(( $(date +%s) - 3 * 86400 ))
  printf '%s|old|abc\n' "$old" > "$PB_DIR/_tools/last-success.txt"
  run bash "$PB_DIR/_tools/status.sh"
  [ "$status" -eq 0 ]   # backups are off (no schedule): an old backup is expected, not stale
  sed_i 's/^SCHEDULE_TIME=.*/SCHEDULE_TIME=21:30/' "$PB_DIR/_tools/config"
  run bash "$PB_DIR/_tools/status.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *"STALE"* ]] || false
}

@test "status from the plugin offers a newer GitHub release, and only a real newer version" {
  v="$(sed -n 's/^PB_VERSION="\(.*\)"$/\1/p' "$SCRIPTS/common.sh")"
  PB_LATEST_VERSION="v99.0.0" run bash "$SCRIPTS/status.sh"
  [[ "$output" == *"PLUGIN UPDATE AVAILABLE: project-backups 99.0.0 is out; this plugin is $v."* ]] || false
  for bad in "v$v" "0.0.1" "" 'v1.0.0; rm -rf ~' "latest"; do
    PB_LATEST_VERSION="$bad" run bash "$SCRIPTS/status.sh"
    [[ "$output" != *"PLUGIN UPDATE"* ]] || false
  done
  # The nightly copy never looks.
  PB_LATEST_VERSION="v99.0.0" run bash "$PB_DIR/_tools/status.sh"
  [[ "$output" != *"PLUGIN UPDATE"* ]] || false
}

@test "setup with --no-schedule also stops a daily job that already runs" {
  mkdir -p "$HOME/Library/LaunchAgents"
  bash "$PB_DIR/_tools/schedule.sh" --time 21:00 >/dev/null
  [ -f "$HOME/Library/LaunchAgents/com.claude-backups.plist" ]
  # A job left by an earlier install that runs the same backup.sh is retired too.
  cat > "$HOME/Library/LaunchAgents/com.example.old-backup.plist" <<EOF
<plist><dict><key>ProgramArguments</key><array><string>/bin/bash</string><string>$PB_DIR/_tools/backup.sh</string></array></dict></plist>
EOF
  run_setup >/dev/null
  [ ! -e "$HOME/Library/LaunchAgents/com.claude-backups.plist" ]
  [ ! -e "$HOME/Library/LaunchAgents/com.example.old-backup.plist" ]
  grep -q '^SCHEDULE_TIME=$' "$PB_DIR/_tools/config"
}

@test "status from the plugin offers an update only when the installed scripts are older" {
  v="$(sed -n 's/^PB_VERSION="\(.*\)"$/\1/p' "$SCRIPTS/common.sh")"
  sed_i 's/^SCHEDULE_TIME=.*/SCHEDULE_TIME=21:30/' "$PB_DIR/_tools/config"
  run bash "$SCRIPTS/status.sh"
  [[ "$output" != *"UPDATE AVAILABLE"* ]] || false
  sed_i 's/^VERSION=.*/VERSION=0.0.9/' "$PB_DIR/_tools/config"
  run bash "$SCRIPTS/status.sh"
  [[ "$output" == *"UPDATE AVAILABLE: the nightly backup scripts are version 0.0.9; this plugin is $v."* ]] || false
  # The installed copy never offers it, and a newer install is not "updated" backwards.
  run bash "$PB_DIR/_tools/status.sh"
  [[ "$output" != *"UPDATE AVAILABLE"* ]] || false
  sed_i 's/^VERSION=.*/VERSION=9.9.9/' "$PB_DIR/_tools/config"
  run bash "$SCRIPTS/status.sh"
  [[ "$output" != *"UPDATE AVAILABLE"* ]] || false
  sed_i 's/^VERSION=.*/VERSION=0.0.9/' "$PB_DIR/_tools/config"
  # Not offered on a Mac that does not own the backups (a second Mac after a restore).
  PB_LOCAL_STATE="$HOME/.config/other-computer" run bash "$SCRIPTS/status.sh"
  [[ "$output" != *"UPDATE AVAILABLE"* ]] || false
  # Still offered with manual backups only (no schedule), and status does not call that a failure.
  bash "$PB_DIR/_tools/schedule.sh" --remove >/dev/null
  grep -q '^SCHEDULE_TIME=$' "$PB_DIR/_tools/config"
  run bash "$SCRIPTS/status.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Schedule:     off"* ]] || false
  [[ "$output" == *"UPDATE AVAILABLE"* ]] || false
}

@test "move-project moves the folder, its Claude memory and settings entry" {
  dt="$HOME/Desktop/Client Site"; mkdir -p "$dt"; echo hi > "$dt/a.md"
  enc_old="$(printf '%s' "$dt" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$HOME/.claude/projects/$enc_old/memory"; echo m > "$HOME/.claude/projects/$enc_old/memory/MEMORY.md"
  jq --arg p "$dt" '.projects[$p] = {allowedTools: ["x"]}' "$HOME/.claude.json" > "$HOME/.cj" && mv "$HOME/.cj" "$HOME/.claude.json"
  run bash "$PB_DIR/_tools/register.sh" --path "$dt"
  [[ "$output" == *"protects"* ]] || false
  PB_SKIP_PROCESS_CHECK=1 run bash "$PB_DIR/_tools/move-project.sh" --slug client-site
  echo "$output"
  [ "$status" -eq 0 ]
  new="$HOME/Claude-Projects/Client Site"
  [ -f "$new/a.md" ] && [ ! -e "$dt" ]
  enc_new="$(printf '%s' "$new" | sed 's/[^A-Za-z0-9]/-/g')"
  [ -f "$HOME/.claude/projects/$enc_new/memory/MEMORY.md" ]
  [ "$(jq -r --arg p "$new" '.projects[$p].allowedTools[0]' "$HOME/.claude.json")" = "x" ]
  grep -qF "client-site|$new" "$PB_DIR/_tools/projects.txt"
}

@test "move-project says so when memory exists at both paths instead of claiming it moved" {
  dt="$HOME/Desktop/Two Mem"; mkdir -p "$dt"
  bash "$PB_DIR/_tools/register.sh" --path "$dt" >/dev/null
  new="$HOME/Claude-Projects/Two Mem"
  for p in "$dt" "$new"; do mkdir -p "$HOME/.claude/projects/$(printf '%s' "$p" | sed 's/[^A-Za-z0-9]/-/g')/memory"; done
  PB_SKIP_PROCESS_CHECK=1 run bash "$PB_DIR/_tools/move-project.sh" --slug two-mem
  [ "$status" -eq 0 ]
  [[ "$output" == *"Memory was NOT moved"* ]] || false
  [[ "$output" != *"memory and settings moved"* ]] || false
}

@test "prereqs reports tools and exits 0 when everything is present" {
  run bash "$SCRIPTS/prereqs.sh"
  echo "$output"
  [ "$status" -eq 0 ] || [[ "$output" == *"gh: MISSING"* ]]
  [[ "$output" == *"rsync: ok"* ]] || false
}

@test "upgrade converts a bare-path project list and refuses one it can't read" {
  rm -f "$PB_DIR/_tools/config"
  printf '%s\n' "$PROJ" > "$PB_DIR/_tools/projects.txt"
  run bash "$SCRIPTS/setup.sh" --user test-user --time 20:00 --local-remote "$REMOTE" --no-schedule
  [ "$status" -eq 0 ]
  grep -qxF "sample-project|$PROJ" "$PB_DIR/_tools/projects.txt"

  rm -f "$PB_DIR/_tools/config"
  printf 'sample-project,%s\n' "$PROJ" > "$PB_DIR/_tools/projects.txt"
  run bash "$SCRIPTS/setup.sh" --user test-user --time 20:00 --local-remote "$REMOTE" --no-schedule
  [ "$status" -eq 1 ]
  [[ "$output" == *"not in the form name|/full/path"* ]] || false
  [ ! -f "$PB_DIR/_tools/config" ]
}
