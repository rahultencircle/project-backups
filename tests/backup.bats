#!/usr/bin/env bats
# End-to-end tests with a fake HOME and a local bare repo standing in for GitHub.

load helpers

setup() { common_setup; }

@test "setup rejects a bad username or time" {
  run bash "$SCRIPTS/setup.sh" --user "bad user" --time 20:00 --local-remote "$REMOTE" --no-schedule
  [ "$status" -eq 1 ]
  run bash "$SCRIPTS/setup.sh" --user ok --time 25:00 --local-remote "$REMOTE" --no-schedule
  [ "$status" -eq 1 ]
}

@test "setup refuses a local remote unless explicitly allowed" {
  PB_ALLOW_LOCAL_REMOTE=0 run run_setup
  [ "$status" -eq 1 ]
  [[ "$output" == *"tests only"* ]] || false
}

@test "setup installs tools, config, docs and owner" {
  run run_setup
  [ "$status" -eq 0 ]
  [ -x "$PB_DIR/_tools/backup.sh" ]
  grep -q '^SCHEDULE_TIME=$' "$PB_DIR/_tools/config"   # --no-schedule means off
  grep -q "^REMOTE_URL=$REMOTE$" "$PB_DIR/_tools/config"
  [ -f "$PB_DIR/RESTORE.md" ] && grep -q 'test-user/claude-backups' "$PB_DIR/RESTORE.md"
  [ -f "$PB_DIR/MANUAL-BACKUP.md" ]
  [ -s "$PB_DIR/_tools/machine.txt" ]
  # Re-running is harmless.
  run run_setup
  [ "$status" -eq 0 ]
}

@test "backup pushes project files, memory and global setup, without secrets" {
  run_setup
  run bash "$PB_DIR/_tools/register.sh" --path "$PROJ"
  [ "$status" -eq 0 ]
  [[ "$output" == *"look like secrets"* ]] || false
  run bash "$PB_DIR/_tools/backup.sh"
  echo "$output"
  [ "$status" -eq 0 ]
  d="$(remote_checkout)"
  s="$d/sample-project"
  [ -f "$s/project/CLAUDE.md" ]
  [ -f "$s/project/notes/today.md" ]
  [ -f "$s/project/RESUME.md" ] && [ -f "$s/project/SECRETS.md" ]
  [ ! -e "$s/project/.env" ]
  [ ! -e "$s/project/.git" ]
  [ ! -e "$s/project/node_modules" ]
  [ ! -e "$s/project/.mcp.json" ]
  [ -f "$s/memory/MEMORY.md" ]
  [ -z "$(find "$d" -name '*.jsonl')" ]
  # Redaction keeps structure and names, drops values.
  [ "$(jq -r '.mcpServers.wp.env.WP_PASSWORD' "$s/mcp-project.json")" = "REDACTED" ]
  [ "$(jq -r '.mcpServers.wp.args[2]' "$s/mcp-project.json")" = "REDACTED" ]
  [ "$(jq -r '.mcpServers.wp.args[1]' "$s/mcp-project.json")" = "wp-mcp" ]
  [ "$(jq -r '.mcpServers.docs.url' "$s/mcp-project.json")" = "REDACTED" ]
  [ "$(jq -r '.mcpServers.docs.headers.Authorization' "$s/mcp-project.json")" = "REDACTED" ]
  [ "$(jq -r '.env.STRIPE_KEY' "$s/claude-settings.json")" = "REDACTED" ]
  [ "$(jq -r '.permissions.allow[0]' "$s/claude-settings.json")" = "Bash(npm test)" ]
  [ "$(jq -r '.local.args[1]' "$s/mcp-local.json")" = "REDACTED" ]
  [ "$(jq -r '.local.args[0]' "$s/mcp-local.json")" = "--api-key" ]
  grep -q "path=$PROJ" "$s/meta.txt"
  # Global setup
  [ -f "$d/_global/CLAUDE.md" ]
  [ -f "$d/_global/agents/reviewer.md" ] && [ -f "$d/_global/rules/style.md" ]
  [ -f "$d/_global/scheduled-tasks/daily-update/SKILL.md" ]
  [ -f "$d/_global/skills/demo/SKILL.md" ]
  [ -f "$d/_global/hook-scripts/bin/hook.sh" ]
  [ "$(jq -r '.env.OPENAI_API_KEY' "$d/_global/settings.json")" = "REDACTED" ]
  [ "$(jq -r '.github.env.GITHUB_TOKEN' "$d/_global/mcp-user.json")" = "REDACTED" ]
  [ ! -e "$d/.claude.json" ]
  [ -z "$(grep -rl "oauthAccount" "$d")" ]
  # No secret value anywhere in what was pushed, history included.
  [ -z "$(grep -rlF "$FAKE_GH_TOKEN" "$d")" ]
  [ -z "$(grep -rlF "hunter2-real-pass" "$d")" ]
  [ "$(git -C "$d" log -p | grep -cF "$FAKE_GH_TOKEN")" -eq 0 ]
  # Local state stays local.
  [ ! -e "$d/_tools/last-success.txt" ]
  [ -s "$PB_DIR/_tools/last-success.txt" ]
}

@test "second backup with no changes makes no commit" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh"
  h1="$(remote_head)"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No changes"* ]] || false
  [ "$(remote_head)" = "$h1" ]
}

@test ".backupignore excludes extra files" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  printf 'private\n' > "$PROJ/notes/private.md"
  printf 'notes/private.md\n' > "$PROJ/.backupignore"
  bash "$PB_DIR/_tools/backup.sh"
  d="$(remote_checkout)"
  [ ! -e "$d/sample-project/project/notes/private.md" ]
  [ -f "$d/sample-project/project/notes/today.md" ]
}

@test "secret scan blocks the commit, then the next clean run succeeds" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh"
  h1="$(remote_head)"
  printf 'aws_access_key_id = %s\naws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCYzEXAMPLEKEY\n' "$FAKE_AWS_KEY" > "$PROJ/notes/oops.txt"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  [ "$(remote_head)" = "$h1" ]
  grep -q 'notes/oops.txt' "$PB_DIR/_tools/last-error.txt"
  [ "$(grep -cF "$FAKE_AWS_KEY" "$PB_DIR/_tools/last-error.txt")" -eq 0 ]
  # Nothing left staged or committed locally.
  [ -z "$(git -C "$PB_DIR" diff --cached --name-only)" ]
  [ "$(git -C "$PB_DIR" rev-parse HEAD)" = "$h1" ]
  rm "$PROJ/notes/oops.txt"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [ ! -e "$PB_DIR/_tools/last-error.txt" ]
}

@test "allow-finding lets a confirmed false positive through" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  printf 'token = "%s"\n' "$FAKE_GH_TOKEN" > "$PROJ/notes/example.md"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  fp="$(grep -o 'fingerprint=[^ ]*' "$PB_DIR/_tools/last-error.txt" | head -n1 | cut -d= -f2-)"
  [ -n "$fp" ]
  run bash "$PB_DIR/_tools/allow-finding.sh" "$fp"
  [ "$status" -eq 0 ]
  run bash "$PB_DIR/_tools/backup.sh"
  echo "$output"
  [ "$status" -eq 0 ]
  run bash "$PB_DIR/_tools/allow-finding.sh" 'not a fingerprint; rm -rf /'
  [ "$status" -eq 1 ]
}

@test "a lock left by a dead process is cleared; a live one blocks" {
  run_setup
  mkdir "$PB_DIR/.lock"; echo 999999 > "$PB_DIR/.lock/pid"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [ ! -d "$PB_DIR/.lock" ]
  sleep 30 & live=$!
  mkdir "$PB_DIR/.lock"; echo "$live" > "$PB_DIR/.lock/pid"
  run bash "$PB_DIR/_tools/backup.sh"
  kill "$live" 2>/dev/null || true
  [ "$status" -eq 1 ]
  grep -q 'still running' "$PB_DIR/_tools/last-error.txt"
  rm -rf "$PB_DIR/.lock"
}

@test "every run starts clean after a broken previous run" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh"
  # Leave junk behind: staged file, half-made rebase, modified tracked file.
  printf 'x\n' > "$PB_DIR/stray.txt"; git -C "$PB_DIR" add stray.txt
  mkdir -p "$PB_DIR/.git/rebase-merge"
  printf 'edited\n' >> "$PB_DIR/RESTORE.md"
  # Someone else's commit on the remote, so a pull with local changes is needed.
  other="$BATS_TEST_TMPDIR/other"; git clone -q "$REMOTE" "$other"
  printf 'n\n' > "$other/NOTE.md"; git -C "$other" add NOTE.md; git -C "$other" commit -qm note; git -C "$other" push -q origin HEAD:main
  printf 'more\n' >> "$PROJ/notes/today.md"
  run bash "$PB_DIR/_tools/backup.sh"
  echo "$output"; cat "$PB_DIR/_tools/last-error.txt" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [ ! -d "$PB_DIR/.git/rebase-merge" ]
  d="$(remote_checkout)"
  [ -f "$d/NOTE.md" ]
  grep -q more "$d/sample-project/project/notes/today.md"
}

@test "a script changed on GitHub is never pulled in or run" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  other="$BATS_TEST_TMPDIR/other"; git clone -q "$REMOTE" "$other"
  printf '\necho pwned > "$HOME/pwned"\n' >> "$other/_tools/backup.sh"
  git -C "$other" commit -qam "change script"; git -C "$other" push -q origin HEAD:main
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q "changed on GitHub" "$PB_DIR/_tools/last-error.txt"
  ! grep -q pwned "$PB_DIR/_tools/backup.sh" || false
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/pwned" ]
  # The job template and the scan allow list are guarded too.
  git -C "$other" reset -q --hard HEAD~1; git -C "$other" push -qf origin HEAD:main
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  git -C "$other" pull -q origin main
  printf 'x:y:1\n' >> "$other/.gitleaksignore"; git -C "$other" add .gitleaksignore
  git -C "$other" commit -qm "allow"; git -C "$other" push -q origin HEAD:main
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  [ ! -e "$PB_DIR/.gitleaksignore" ] || ! grep -q 'x:y:1' "$PB_DIR/.gitleaksignore"
}

@test "a trimmed history from another Mac can't change the tools or take ownership back" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  # Another clone pushes a rebuilt history (no shared commit) with its own owner and a changed script.
  other="$BATS_TEST_TMPDIR/other"; git clone -q "$REMOTE" "$other"
  git -C "$other" checkout -q --orphan rebuilt
  printf 'someone-else|other-mac|2026-01-01\n' > "$other/_tools/machine.txt"
  printf '\necho pwned\n' >> "$other/_tools/backup.sh"
  git -C "$other" add -A; git -C "$other" commit -qm rebuilt; git -C "$other" push -qf origin rebuilt:main
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q "belong to another computer" "$PB_DIR/_tools/last-error.txt"
  [ "$(git --git-dir="$REMOTE" show main:_tools/machine.txt | cut -d'|' -f1)" = someone-else ]
  ! grep -q pwned "$PB_DIR/_tools/backup.sh" || false
  # Same owner, changed script: this Mac's own scripts win and are pushed back.
  git --git-dir="$REMOTE" show "$(git -C "$PB_DIR" rev-parse HEAD):_tools/machine.txt" > "$other/_tools/machine.txt"
  git -C "$other" commit -qam "same owner"; git -C "$other" checkout -q --orphan again
  git -C "$other" commit -qm again; git -C "$other" push -qf origin again:main
  run bash "$PB_DIR/_tools/backup.sh"
  echo "$output"
  [ "$status" -eq 0 ]
  ! grep -q pwned "$PB_DIR/_tools/backup.sh" || false
  ! git --git-dir="$REMOTE" show main:_tools/backup.sh | grep -q pwned || false
}

@test "remote guard refuses a changed origin or a pushurl" {
  run_setup
  git -C "$PB_DIR" remote set-url origin "$BATS_TEST_TMPDIR/elsewhere.git"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q 'expected' "$PB_DIR/_tools/last-error.txt"
  git -C "$PB_DIR" remote set-url origin "$REMOTE"
  git -C "$PB_DIR" config remote.origin.pushurl "$BATS_TEST_TMPDIR/elsewhere.git"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q 'pushurl' "$PB_DIR/_tools/last-error.txt"
}

@test "a missing project folder is reported but does not stop the other projects" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  other="$HOME/Work/Other"; mkdir -p "$other"; echo one > "$other/a.md"
  bash "$PB_DIR/_tools/register.sh" --path "$other" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  mv "$PROJ" "$PROJ.moved"; echo two > "$other/b.md"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q 'sample-project: folder not found' "$PB_DIR/_tools/last-error.txt"
  d="$(remote_checkout)"
  [ -f "$d/other/project/b.md" ]                # the other project was still backed up
  [ -f "$d/sample-project/project/CLAUDE.md" ]  # the missing one keeps its last copy
}

@test "only one computer may back up into the repo" {
  run_setup; bash "$PB_DIR/_tools/backup.sh" >/dev/null
  # Pretend to be a second computer.
  export PB_LOCAL_STATE="$HOME/.config/other-computer"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q 'another computer' "$PB_DIR/_tools/last-error.txt"
  run run_setup
  [ "$status" -eq 3 ]
  run run_setup --take-over
  [ "$status" -eq 0 ]
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
}

@test "a take-over days after the restore catches up first, so its first backup works" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  macb="$BATS_TEST_TMPDIR/macb"; git clone -q "$REMOTE" "$macb"
  # Meanwhile the old Mac adds a project and backs up, which changes _tools/.
  mkdir -p "$HOME/Work/Other"; echo x > "$HOME/Work/Other/a.md"
  bash "$PB_DIR/_tools/register.sh" --path "$HOME/Work/Other" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  export PB_DIR="$macb" PB_LOCAL_STATE="$HOME/.config/mac-b"
  run run_setup --take-over
  [ "$status" -eq 0 ]
  grep -q '^other|' "$macb/_tools/projects.txt"
  run bash "$macb/_tools/backup.sh"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "a take-over also works after the old Mac trimmed the history" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  macb="$BATS_TEST_TMPDIR/macb"; git clone -q "$REMOTE" "$macb"
  bash "$PB_DIR/_tools/schedule.sh" --keep 1 >/dev/null
  for i in 1 2; do echo "v$i" > "$PROJ/notes/today.md"; bash "$PB_DIR/_tools/backup.sh" >/dev/null; done
  ! git -C "$macb" fetch -q "$REMOTE" main || ! git -C "$macb" merge-base HEAD FETCH_HEAD >/dev/null || false
  export PB_DIR="$macb" PB_LOCAL_STATE="$HOME/.config/mac-b"
  run run_setup --take-over
  echo "$output"
  [ "$status" -eq 0 ]
  run bash "$macb/_tools/backup.sh"
  echo "$output"
  [ "$status" -eq 0 ]
  owner="$(git --git-dir="$REMOTE" show main:_tools/machine.txt | cut -d'|' -f1)"
  [[ "$owner" == "$(cat "$HOME/.config/mac-b/machine-id")"* ]] || false   # the new Mac owns the backups
}

@test "a second Mac can back up to its own repo, and the repo name sticks" {
  run_setup --repo claude-backups-studio
  grep -q '^REPO_NAME=claude-backups-studio$' "$PB_DIR/_tools/config"
  grep -q 'test-user/claude-backups-studio' "$PB_DIR/RESTORE.md"
  run_setup >/dev/null   # the update card runs setup without --repo
  grep -q '^REPO_NAME=claude-backups-studio$' "$PB_DIR/_tools/config"
  run run_setup --repo 'bad name;x'
  [ "$status" -eq 1 ]
  # A folder that holds another repo (another Mac's backups) stops before anything changes.
  git -C "$PB_DIR" remote set-url origin "git@github.com:test-user/claude-backups.git"
  run run_setup --repo claude-backups-studio
  [ "$status" -eq 3 ]
  [[ "$output" == *"holds a different backup repo"* ]] || false
  [[ "$output" == *"move that folder aside"* ]] || false
}

@test "a git repo inside a project is skipped only when it is clean and pushed" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  mk_repo() {  # <folder> [with-remote]
    mkdir -p "$PROJ/$1"; git -C "$PROJ/$1" init -q; echo code > "$PROJ/$1/index.php"
    git -C "$PROJ/$1" add -A; git -C "$PROJ/$1" commit -qm init
    if [ -n "${2:-}" ]; then
      git init -q --bare "$BATS_TEST_TMPDIR/$(basename "$1").git"
      git -C "$PROJ/$1" remote add origin "$BATS_TEST_TMPDIR/$(basename "$1").git"
      git -C "$PROJ/$1" push -q origin HEAD:main; git -C "$PROJ/$1" fetch -q origin
    fi
  }
  mk_repo "sites/clean [x]" remote
  mk_repo sites/dirty remote; echo change >> "$PROJ/sites/dirty/index.php"
  mk_repo sites/local
  mk_repo sites/ignored remote; echo change >> "$PROJ/sites/ignored/index.php"
  git -C "$PROJ/sites/clean [x]" remote set-url origin "https://someone:tok3n-value@example.invalid/clean.git"
  printf '/sites/ignored/\n' >> "$PROJ/.backupignore"
  mk_repo sites/stashed remote; echo wip >> "$PROJ/sites/stashed/index.php"; git -C "$PROJ/sites/stashed" stash -q
  mk_repo sites/detached remote; git -C "$PROJ/sites/detached" checkout -q --detach
  echo more >> "$PROJ/sites/detached/index.php"; git -C "$PROJ/sites/detached" commit -qam detached
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipped sites/clean [x]"* ]] || false
  [[ "$output" == *"sites/dirty has uncommitted, unpushed or stashed work, so it is copied"* ]] || false
  [[ "$output" == *"sites/ignored has uncommitted, unpushed or stashed work, but it is excluded"* ]] || false
  [[ "$output" != *"sites/ignored has uncommitted, unpushed or stashed work, so it is copied"* ]] || false
  d="$(remote_checkout)/sample-project/project"
  [ ! -e "$d/sites/clean [x]" ]
  [ -f "$d/sites/dirty/index.php" ]
  [ -f "$d/sites/local/index.php" ]
  [ -f "$d/sites/stashed/index.php" ]
  [ -f "$d/sites/detached/index.php" ]
  [ ! -e "$d/sites/ignored" ]
  # Repos not in the backup are listed with their remote, never with a login in the URL.
  grep -qxF 'sites/clean [x]|https://example.invalid/clean.git' "$d/../repos.txt"
  grep -q '^sites/ignored|' "$d/../repos.txt"
  grep -q '^sites/dirty|' "$d/../repos.txt"                # copied, but listed: its git history is not in the backup
  run grep -q 'sites/local\|tok3n' "$d/../repos.txt"; [ "$status" -eq 1 ]   # no remote, and never a login
}

@test "KEEP_BACKUPS keeps only the last N backups, with their dates, and an old clone follows" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  for i in 1 2; do printf "%${i}s" v > "$PROJ/notes/n.md"; bash "$PB_DIR/_tools/backup.sh" >/dev/null; done
  [ "$(git --git-dir="$REMOTE" rev-list --count main)" -eq 2 ]   # unset: every backup is kept
  cp -R "$PB_DIR" "$BATS_TEST_TMPDIR/old-clone"
  run bash "$PB_DIR/_tools/schedule.sh" --keep 0
  [ "$status" -ne 0 ]
  bash "$PB_DIR/_tools/schedule.sh" --keep 2 >/dev/null
  run bash "$PB_DIR/_tools/status.sh"
  [[ "$output" == *$'Keeping:      last 2 backups\n'* ]] || false
  for i in 3 4; do printf "%${i}s" v > "$PROJ/notes/n.md"; sleep 1; bash "$PB_DIR/_tools/backup.sh" >/dev/null; done
  want_tree="$(git --git-dir="$REMOTE" rev-parse 'main^{tree}')"
  want_date="$(git --git-dir="$REMOTE" log -1 --format=%cd --date=raw main)"
  echo v5 > "$PROJ/notes/n.md"; sleep 1
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  [ "$(git --git-dir="$REMOTE" rev-list --count main)" -eq 2 ]
  [ "$(git --git-dir="$REMOTE" rev-parse 'main~1^{tree}')" = "$want_tree" ]             # the kept older backup has the same files
  [ "$(git --git-dir="$REMOTE" log -1 --format=%cd --date=raw main~1)" = "$want_date" ]   # and its original date
  [ "$(git -C "$(remote_checkout)" show HEAD:sample-project/project/notes/n.md)" = "v5" ]
  [ "$(git -C "$PB_DIR" rev-list --count HEAD)" -eq 2 ]                                # local copy trimmed too
  # Re-running setup (the update card) keeps the setting.
  run_setup >/dev/null; grep -q '^KEEP_BACKUPS=2$' "$PB_DIR/_tools/config"
  # --keep sets it; without it, "every backup" (empty or a config from before the setting) stays every backup.
  run_setup --keep 15 >/dev/null; grep -q '^KEEP_BACKUPS=15$' "$PB_DIR/_tools/config"
  run_setup --keep all >/dev/null; grep -q '^KEEP_BACKUPS=$' "$PB_DIR/_tools/config"
  run_setup >/dev/null; grep -q '^KEEP_BACKUPS=$' "$PB_DIR/_tools/config"
  sed_i '/^KEEP_BACKUPS=/d' "$PB_DIR/_tools/config"
  run_setup >/dev/null; grep -q '^KEEP_BACKUPS=$' "$PB_DIR/_tools/config"
  run run_setup --keep 0; [ "$status" -ne 0 ]
  run_setup --keep 2 >/dev/null
  # A clone made before trimming follows the new history instead of failing.
  rm -rf "$PB_DIR"; mv "$BATS_TEST_TMPDIR/old-clone" "$PB_DIR"
  sed_i 's/^KEEP_BACKUPS=.*/KEEP_BACKUPS=2/' "$PB_DIR/_tools/config"
  echo v6 > "$PROJ/notes/n.md"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"history on GitHub was trimmed"* ]] || false
  [ "$(git --git-dir="$REMOTE" rev-list --count main)" -eq 2 ]
  [ "$(git -C "$(remote_checkout)" show HEAD:sample-project/project/notes/n.md)" = "v6" ]
}

@test "a refused history trim keeps every backup and the backup still succeeds" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  git --git-dir="$REMOTE" config receive.denyNonFastForwards true   # like a protected branch
  bash "$PB_DIR/_tools/schedule.sh" --keep 1 >/dev/null
  echo changed > "$PROJ/notes/today.md"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Could not trim"* ]] || false
  [ "$(git --git-dir="$REMOTE" rev-list --count main)" -eq 2 ]
  [ "$(git -C "$PB_DIR" rev-parse HEAD)" = "$(git --git-dir="$REMOTE" rev-parse main)" ]   # local copy not rewritten
  echo again > "$PROJ/notes/today.md"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
}

@test "a home folder copied to new hardware is refused" {
  export PB_HW_ID=old-mac-hardware
  run_setup; bash "$PB_DIR/_tools/backup.sh" >/dev/null
  # Same home folder (as Migration Assistant copies it), different hardware.
  export PB_HW_ID=new-mac-hardware
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q 'another computer' "$PB_DIR/_tools/last-error.txt"
}

@test "a commit that failed to push is pushed by the next run, even with no new changes" {
  run_setup; bash "$PB_DIR/_tools/register.sh" --path "$PROJ" >/dev/null
  bash "$PB_DIR/_tools/backup.sh" >/dev/null
  printf 'more\n' >> "$PROJ/notes/today.md"
  mv "$REMOTE" "$REMOTE.offline"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  mv "$REMOTE.offline" "$REMOTE"
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 0 ]
  [ "$(remote_head)" = "$(git -C "$PB_DIR" rev-parse HEAD)" ]
}

@test "a stop from a shared check is recorded for backup status" {
  run_setup
  unset PB_ALLOW_LOCAL_REMOTE
  run bash "$PB_DIR/_tools/backup.sh"
  [ "$status" -eq 1 ]
  grep -q 'only allowed with PB_ALLOW_LOCAL_REMOTE' "$PB_DIR/_tools/last-error.txt"
}

@test "extra global paths are copied and JSON in them redacted" {
  run_setup
  mkdir -p "$HOME/.claude/scheduled"
  printf '{"name":"daily","prompt":"summarise","token":"abc123"}\n' > "$HOME/.claude/scheduled/daily.json"
  run bash "$PB_DIR/_tools/register.sh" --global-path "$HOME/.claude/scheduled"
  [ "$status" -eq 0 ]
  run bash "$PB_DIR/_tools/register.sh" --global-path "$HOME/.ssh"
  [ "$status" -eq 1 ]
  bash "$PB_DIR/_tools/backup.sh"
  d="$(remote_checkout)"
  f="$d/_global/extra/.claude/scheduled/daily.json"
  [ "$(jq -r .prompt "$f")" = "summarise" ]
  [ "$(jq -r .token "$f")" = "REDACTED" ]
}
