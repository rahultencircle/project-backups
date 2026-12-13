# Changelog

All notable changes are listed here. Versions follow [Semantic Versioning](https://semver.org).

## [0.1.21] - 2026-12-13

- Restoring another Mac's backups next to this Mac's own (a separate source folder) no longer offers to take over backups, which would have replaced this Mac's scripts with that repo's copies.
- Restore finds every backup repo on accounts with more than 30 repos.

## [0.1.20] - 2026-12-13

- Two Macs with different projects can now each back up to their own private repo. Setup takes `--repo <name>` (default `claude-backups`) and remembers it, so an update never switches repos. When setup finds another Mac's repo, the skill offers "Back up this Mac to its own repo". Restore asks which Mac's backups to bring back (`restore.sh --clone <account> --repo <name>`).
- Security: setup now checks who owns a repo before adding this Mac's deploy key, so a second Mac never gets write access to the first Mac's backups. Each repo gets its own key, since GitHub allows a deploy key on one repo only.
- Setup stops early, before changing anything, when `~/claude-backups` holds another Mac's copy, and says how to move it aside.

## [0.1.19] - 2026-12-13

- Restore now also points paths to a project's own folder at where the project was restored: test mode (`~/restore-test/`), another folder, or a project that lived on an external drive. Memory notes, CLAUDE.md and project settings follow the project. Similar names such as `App2` or `App.old` are left alone.
- `/backup` and `/backup-status` now tell you when a newer release is on GitHub and offer to update the plugin. The README has a new "Stay up to date" section, including how to turn on auto-update.
- Security: the nightly backup refuses to pull in changes to `_tools/` (scripts, the scheduled-job template, config) or to the secret-scan allow list made on GitHub rather than on this Mac, so a leaked or forgotten deploy key can't make your Mac run new code or let a secret through. After a history trim, a Mac that no longer owns the backups stops instead of taking them back.
- Choosing manual backups now also stops a daily job that was already running, including one left by an earlier install.
- Taking over backups on a new Mac first brings its copy up to date with what the old Mac backed up since the restore (also after a history trim), and keeps manual backups manual instead of switching to 8 PM daily.
- Each project's CLAUDE.md no longer says "backed up daily" when backups are manual, and the restore guide in the backup repo now lists rules.

## [0.1.18] - 2026-12-13

- Restore on a Mac with a different username now also rewrites old home-folder paths written inside memory notes, scheduled task prompts, CLAUDE.md files, agents, skills, commands, rules and hook scripts, not only in settings and MCP servers. Only files restore adds are changed; code files and files already on the Mac are not rewritten, and scripts keep their permissions. Thanks to a reader on LinkedIn for asking. Links are restored as links and never written through.
- When no project lived under the old home folder, restore now finds it from the global settings, so the rewrite still happens.
- A backup stopped by the secret scan now shows the macOS notification too, like every other failure.
- README says exactly which files the username rewrite covers, and adds a Use cases section and answers on paths inside scheduled tasks and memory, and on testing a restore first. It also names the folders skipped at any depth (`build`, `dist`, `vendor` and others).

## [0.1.17] - 2026-12-13

- Setup now asks whether to back up daily or only by hand, and how many recent backups to keep (last 15 suggested, last 30, or every backup). `setup.sh --keep N|all` saves the choice; without it, an existing install keeps its setting, so updating never starts deleting old backups.
- New "Backup settings" step in the skill (also `/schedule-backup`): change the time, switch between daily and manual, or change how many backups are kept, at any time.
- Manual-only installs are now offered script updates too, and the update keeps them manual.
- `~/.claude/rules/` (user-level rules) is now backed up and restored with the rest of your global setup.
- Restore on a Mac with a different username now rewrites paths under the old home folder in restored settings, hooks and MCP servers, so they don't fail silently.
- Restoring settings now combines the allowed, denied and ask command lists from the backup and this Mac, instead of keeping only this Mac's lists.
- A failed backup now shows a macOS notification, so a nightly failure isn't silent until someone checks `/backup-status`.
- The skill asks you to quit other Claude Code sessions before a restore, since a running one can write its settings back over the restored ones.
- README: key features, and new answers on username changes, failure alerts, manual backups, official sync and plain git repos of `~/.claude`.

## [0.1.16] - 2026-12-13

- The skill's memory-folder naming rule now matches the code exactly: only A to Z, a to z and 0 to 9 are kept, so accented letters also become `-`. Before, a folder name like "Café Notes" could get its memory moved to a name Claude Code never looks at.

## [0.1.15] - 2026-12-13

- After a project folder is moved in Finder, the skill now offers to move its Claude memory to the new folder path before backing up again. Before, the next backup found no memory for the new path and dropped it from the latest copy (it stayed on the Mac and in history).

## [0.1.14] - 2026-12-13

- Skill rewrite: a short "How it works" section, the reasons behind each rule, and a wider description so it also helps with moving Claude Code to a new Mac or checking last night's backup.
- After a backup, Claude explains a moved project folder and code repos whose unsaved work is in no backup.
- On restore, Claude offers to clone the code repos listed in the checklist, and checks memory by asking Claude in the exact restored folder instead of `/memory`.

## [0.1.13] - 2026-12-13

- The "restore by hand" steps in `RESTORE.md` and the missing-tools message in `restore.sh` now include gitleaks, which restore needs since 0.1.9.

## [0.1.12] - 2026-12-13

- `repos.txt` now lists every code repo with a remote inside a project, including ones copied because they have local changes. Restore says where a copied repo came from, since it comes back as plain files without git history, and prints `git clone` for the skipped ones as before.

## [0.1.11] - 2026-12-13

- The backup records every code repo inside a project that it left out (skipped because it is on its own remote, or excluded), with its remote URL, in `<project>/repos.txt`. Any login in the URL is removed first. Restore prints the `git clone` command for each one in its final checklist.

## [0.1.10] - 2026-12-13

- Backup and restore now share one function for dropping allowed findings, so they can never disagree about what is allowed.
- `allow-finding.sh` and the restore stop message explain that an allowed finding is tied to its line number, and suggest `gitleaks:allow` on the line itself for files that change.
- `prereqs.sh` no longer takes `--for`; setup and restore need the same tools.

## [0.1.9] - 2026-12-13

- Restore now scans what it is about to put back with gitleaks and stops on a possible secret, naming file, line and rule but never the value. This covers history from before the backup-side scan or commits made by hand. False positives confirmed with `allow-finding.sh` are allowed, and `--allow-findings` restores anyway after a check. Thanks to a LinkedIn commenter for the suggestion.
- `prereqs.sh --for restore` now also checks for gitleaks.
- Fixed reading `.gitleaksignore` when the file does not exist: the allowed list came out invalid. The backup still blocked on findings, but only by accident.

## [0.1.8] - 2026-12-12

- The backup's connection to GitHub now gives up after about 30 seconds to connect or 60 seconds of silence, and never waits for a prompt. Before, a dropped connection could hang the scheduled run for hours, and macOS starts no new run while one hangs, so backups stopped silently.

## [0.1.7] - 2026-12-12

- New option to keep only the last N backups: `schedule.sh --keep N` (or say "keep the last N backups"). Off by default, so every backup is kept. When set, older backups are removed from the history after the newest one is safely on GitHub, the kept ones keep their original dates, and a refused trim (for example a protected branch) keeps everything and does not fail the backup.
- A copy of the backup repo made before a trim follows the trimmed history instead of failing.
- `/backup-status` shows how many backups are kept.

## [0.1.6] - 2026-12-12

- A git repo inside a project that has uncommitted, unpushed or stashed work, but is excluded by `.backupignore` or a default rule, is now reported as "excluded, so that work is in no backup". Before, the warning wrongly said it was copied.

## [0.1.5] - 2026-12-12

- Stopping backups now records the schedule as off. `/backup-status` shows "Schedule: off" instead of reporting a failure, and the update card no longer turns a stopped schedule back on.
- The update card only appears on the Mac that owns the backups. Before, a second Mac after a restore could be offered it, and setup would add a push key before refusing.
- A moved or missing project folder no longer stops the backup of the other projects. Its last copy stays, and the run is reported as failed so `/backup-status` shows it.
- A git repo inside a project is copied, not skipped, when it has stashed work or commits on a detached HEAD.
- `move-project.sh` says so when it could not move the memory folder, instead of reporting success.
- Removed the unused `--repo` option from `restore.sh`.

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
