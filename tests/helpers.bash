# shellcheck shell=bash
# Test fixtures: a fake HOME, a local bare repo standing in for GitHub, and a
# sample project with secrets that must never reach the backup.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SCRIPTS="$REPO_ROOT/skills/project-backups/scripts"

# Fake credentials, split so this file itself never looks like a secret to scanners.
FAKE_GH_TOKEN="ghp_""R4nd0mT0k3nV4lu3F0rT3st1ngOnly012345"
FAKE_AWS_KEY="AKIA""Z7VRSQ5TJN2XWLOB"

common_setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export PB_DIR="$HOME/claude-backups"
  export PB_LOCAL_STATE="$HOME/.config/project-backups"
  export PB_ALLOW_LOCAL_REMOTE=1 PB_ALLOW_NON_MACOS=1 PB_SKIP_BREWFILE=1 PB_LOCK_WAIT=0 PB_NO_LAUNCHCTL=1 PB_NO_NOTIFY=1
  export PB_LATEST_VERSION=""   # never ask GitHub for the latest release during tests
  export GIT_CONFIG_NOSYSTEM=1
  git config --global init.defaultBranch main
  git config --global user.name tester
  git config --global user.email tester@example.invalid
  REMOTE="$BATS_TEST_TMPDIR/remote.git"
  git init -q --bare "$REMOTE"
  make_project
}

make_project() {
  PROJ="$HOME/Work/Sample Project"
  mkdir -p "$PROJ/.claude" "$PROJ/notes" "$PROJ/node_modules/x" "$PROJ/.git"
  printf '# Sample\nUse the staging site.\n' > "$PROJ/CLAUDE.md"
  printf 'meeting notes\n' > "$PROJ/notes/today.md"
  printf 'junk\n' > "$PROJ/node_modules/x/index.js"
  printf 'ref: refs/heads/main\n' > "$PROJ/.git/HEAD"
  printf 'API_TOKEN=%s\n' "$FAKE_GH_TOKEN" > "$PROJ/.env"
  cat > "$PROJ/.mcp.json" <<EOF
{"mcpServers":{"wp":{"command":"npx","args":["-y","wp-mcp","--token=$FAKE_GH_TOKEN"],"env":{"WP_PASSWORD":"hunter2-real-pass"}},
 "docs":{"type":"http","url":"https://mcp.example.com/sse?key=abc","headers":{"Authorization":"Bearer xyz"}}}}
EOF
  cat > "$PROJ/.claude/settings.json" <<'EOF'
{"permissions":{"allow":["Bash(npm test)"]},"env":{"STRIPE_KEY":"sk_live_notreal"}}
EOF
  ENC="$(printf '%s' "$PROJ" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$HOME/.claude/projects/$ENC/memory"
  printf 'Client prefers email.\n' > "$HOME/.claude/projects/$ENC/memory/MEMORY.md"
  printf '{"transcript":1}\n' > "$HOME/.claude/projects/$ENC/session.jsonl"

  mkdir -p "$HOME/.claude/agents" "$HOME/.claude/skills/demo" "$HOME/bin"
  printf 'global rules\n' > "$HOME/.claude/CLAUDE.md"
  printf 'agent\n' > "$HOME/.claude/agents/reviewer.md"
  mkdir -p "$HOME/.claude/rules"; printf 'rule\n' > "$HOME/.claude/rules/style.md"
  printf 'skill\n' > "$HOME/.claude/skills/demo/SKILL.md"
  mkdir -p "$HOME/.claude/scheduled-tasks/daily-update"
  printf 'Send the daily update.\n' > "$HOME/.claude/scheduled-tasks/daily-update/SKILL.md"
  printf '#!/bin/sh\necho hook\n' > "$HOME/bin/hook.sh"
  cat > "$HOME/.claude/settings.json" <<'EOF'
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"~/bin/hook.sh --quiet"}]}]},"env":{"OPENAI_API_KEY":"sk-notreal"},"apiKeyHelper":"/usr/local/bin/get-key"}
EOF
  jq -n --arg p "$PROJ" --arg t "$FAKE_GH_TOKEN" \
    '{oauthAccount:{emailAddress:"me@example.invalid"},
      mcpServers:{github:{command:"gh-mcp",env:{GITHUB_TOKEN:$t}}},
      projects:{($p):{mcpServers:{local:{command:"x",args:["--api-key",$t]}}}}}' > "$HOME/.claude.json"
}

run_setup() {
  bash "$SCRIPTS/setup.sh" --user test-user --time 21:30 --local-remote "$REMOTE" --no-schedule "$@"
}

# In-place sed that works with both GNU sed (Linux) and BSD sed (macOS).
sed_i() { local f="${*: -1}"; sed -i.bak "$@" && rm -f "$f.bak"; }

remote_head() { git --git-dir="$REMOTE" rev-parse -q --verify refs/heads/main 2>/dev/null || echo none; }

# Clone what is on the "GitHub" side, to inspect exactly what was pushed.
remote_checkout() {
  local d="$BATS_TEST_TMPDIR/pushed"
  rm -rf "$d"; git clone -q "$REMOTE" "$d"; echo "$d"
}
