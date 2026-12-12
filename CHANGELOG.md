# Changelog

All notable changes are listed here. Versions follow [Semantic Versioning](https://semver.org).

## [0.1.4] - 2026-12-12

- `/backup` and `/backup-status` check whether the nightly backup scripts are older than the installed plugin. If so, they ask before updating them by re-running setup. Nothing updates without your yes.

## [0.1.3] - 2026-12-12

- Restore no longer leaves an empty `mcp-user.json` in its working folder when there are no secrets to fill in.
- Restore keeps a secrets file whose values are all filled in but not yet applied, instead of deleting it on the next restore.
- Tests: every `[[ ... ]]` check now fails the test when it should. With the bash 3.2 that ships on macOS, a failing `[[ ]]` was silently ignored.

## [0.1.2] - 2026-12-12

- Git repos inside a project that have their own remote and nothing uncommitted or unpushed are skipped instead of copied. Before, a site repo inside a project was copied in full and its third-party code could stop the backup at the secret scan. A repo with local changes is still copied.

## [0.1.1] - 2026-12-12

- Setup and restore use the GitHub CLI's active account instead of reading its token. If the active account is a different one, they stop and show the `gh auth login` or `gh auth switch` command to run.

## [0.1.0] - 2026-12-12

First public version.

- Slash commands: `/backup`, `/schedule-backup`, `/restore`, `/backup-status`.

- Daily backup on macOS of project folders, per-project Claude memory, global Claude Code setup (CLAUDE.md, agents, skills, commands, hooks, output styles, scheduled tasks, keybindings, plugin list) and redacted settings and MCP servers, to a private GitHub repo.
- Setup asks for the GitHub account and backup time (default 8 PM), creates the private repo and a deploy key for that repo only.
- Secret handling: file excludes, JSON redaction, a gitleaks scan before every commit, and a public-repo check before every push.
- One computer backs up at a time; a second Mac is refused until it takes over.
- Guided restore with choice cards: test or real, all or some projects, global setup, plugins and Brewfile. Missing secrets are collected in one file and applied in one step.
- Upgrade in place from a hand-built `~/claude-backups` install: repo, history, key and project list kept, old scheduled job retired.
- End-to-end tests with bats.
