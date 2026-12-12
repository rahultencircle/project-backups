# project-backups

**Daily backups of your Claude Code setup to your own private GitHub repo, and a guided restore that rebuilds it on another Mac.**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Tests](https://github.com/rahultencircle/project-backups/actions/workflows/test.yml/badge.svg)](https://github.com/rahultencircle/project-backups/actions/workflows/test.yml)
![macOS](https://img.shields.io/badge/platform-macOS-lightgrey)

A Claude Code plugin with one skill. Run `/backup` once. Every evening your projects, their Claude memory, your agents, skills, hooks, settings and MCP servers go to a private repo on your GitHub account, with secrets stripped out. On a new Mac, run `/restore` and answer a few questions.

## Why

Claude Code keeps a lot of what makes it useful outside your project's git repo: per-project memory in `~/.claude/projects`, your agents and skills, hooks, settings, MCP servers and scheduled tasks. Lose the laptop and that work is gone, or it takes an afternoon to piece back together. Copying `~/.claude` to a cloud drive is not the answer, because it is full of tokens and conversation transcripts.

project-backups keeps a clean, versioned copy you can read on GitHub, and a restore that puts each piece back where Claude Code expects it.

## Quick start

Requirements: macOS (Apple Silicon or Intel), [Homebrew](https://brew.sh), Claude Code, a GitHub account.

**1. Install.** In Claude Code:

```
/plugin marketplace add rahultencircle/project-backups
/plugin install project-backups@project-backups
```

You can also tell Claude Code `install this skill: https://github.com/rahultencircle/project-backups`. It will usually show you these two commands to run, since the plugin sets up a scheduled job.

Restart Claude Code after installing.

**2. Use it.**

| Command | What it does |
|---|---|
| `/backup` | Back up now. The first time, it sets everything up and asks your GitHub account and backup time. |
| `/schedule-backup` | Set or change the daily backup time (8 PM by default). `/schedule-backup 9pm` or `/schedule-backup off`. |
| `/restore` | Restore on a new Mac, step by step. `/restore my-project` restores one project. |
| `/backup-status` | When the last backup ran and whether anything needs fixing. |

Run `/backup` once in each project you want covered.

> **Note for Claude** (when asked to "install this skill" from this link): run `claude plugin marketplace add rahultencircle/project-backups`, then `claude plugin install project-backups@project-backups`, then tell the user to restart Claude Code and run `/backup`.

## What gets backed up

| | Backed up | Never backed up |
|---|---|---|
| Project files | Everything in the project folder, files up to 20 MB | `.git`, `node_modules`, build folders, virtualenvs, `.env*`, keys and certificates, logs, `.jsonl` transcripts |
| Claude memory | `~/.claude/projects/<project>/memory/` | Conversation transcripts |
| Project config | `.mcp.json`, `.claude/settings*.json`, project-only MCP servers, all with secrets replaced by `REDACTED` | Secret values |
| Your global setup | `CLAUDE.md`, agents, skills, commands, hooks, output styles, scheduled tasks, keybindings, plugin list, settings and user MCP servers (redacted), scripts your hooks call, a Brewfile | `~/.claude.json` as a whole, credentials, `~/.ssh` |
| Notes for a fresh start | `RESUME.md` (where the project stands) and `SECRETS.md` (names of the secrets it needs, never values) in each project | |

Git repos inside a project folder that have their own remote and nothing uncommitted or unpushed are skipped, since their code already lives on that remote (files they ignore, such as uploads, are skipped with them). A repo with local changes is copied like any other folder. The backup records every such repo and its remote (without any login in the URL). Restore prints the `git clone` command for each skipped repo, and for a copied one says where it came from, since the backup never holds git history.

## Restore on a new Mac

Install Claude Code and the plugin, then say:

```
restore my backups
```

Claude downloads the backup and asks, as cards:

1. **Test or real.** Test restores into `~/restore-test/` and leaves your old Mac in charge. Real puts projects back where they were (a different username is handled).
2. **Which projects.** All, or pick.
3. **Your global setup.** Agents, skills, settings and MCP servers. Anything already on the new Mac wins.
4. **What to reinstall.** Plugins, and apps from your Brewfile.

It then does everything in order and stops only for what needs you: installing Homebrew, signing in to GitHub in the browser, filling one secrets file from your password manager (it opens in TextEdit; values never go through the chat), and signing in to OAuth MCP servers with `/mcp`.

Every backup repo also has a `RESTORE.md` with the same steps as plain commands, in case you'd rather not use Claude.

## Commands

Use the slash commands above, or say these in Claude Code:

| Say | What happens |
|---|---|
| set up backups | One-time setup, or upgrade an earlier install in place |
| add this project | Adds the current project and writes `RESUME.md` and `SECRETS.md` |
| backup now | Runs a backup and links the commit |
| backup status | Last success, any error, projects covered |
| change the backup time | Moves the daily run |
| restore my backups | Guided restore on this Mac |
| make this Mac the one that backs up | Hands over from your old Mac after a real restore |
| stop backups | Removes the schedule; the repo stays |

## Security model

- **Private repo, checked every time.** Before each push the script checks, without signing in, that GitHub does not show the repo publicly. If the repo is public, or the check can't tell, nothing is pushed.
- **A key that can only touch this one repo.** Pushes use a dedicated SSH deploy key (`~/.ssh/claude_backups`, host alias `github-backups`). Your GitHub sign-in is used only during setup, to create the repo and add the key. The nightly job never uses it.
- **Secrets are removed before anything is saved.** Files like `.env` and keys are excluded. In JSON config, values under `env` and `headers`, keys named like `token`, `password` or `api_key`, URLs with credentials or query strings, arguments after flags like `--api-key`, and strings that look like known token formats are replaced with `REDACTED`. Key names stay, so restore knows what to ask for.
- **A secret scanner has the last word.** [gitleaks](https://github.com/gitleaks/gitleaks) scans every commit before it is made. A finding stops the backup and is reported by file, line and rule, never by value. An exception is only added when you say it is not a secret.
- **One computer at a time.** The repo records which Mac backs up. A second Mac is refused until you hand over, so a test restore can never start pushing.
- **Restore is read-only.** It never pushes, never touches deploy keys and never overwrites a file.

Turn on two-factor sign-in for the GitHub account that holds the backup: the repo has your project notes.

## How it works

- `setup.sh` creates the repo, the deploy key and a LaunchAgent (`com.claude-backups`) that runs `backup.sh` daily at your time and once at login.
- `backup.sh` takes a lock, starts from a clean git state, copies each project with rsync, redacts config with jq, scans with gitleaks, commits, checks the repo is private and pushes, with retries.
- `restore.sh` copies files back, rebuilds the memory folder name for the new path, merges settings, re-adds MCP servers with `claude mcp add-json`, and collects every missing secret in `~/claude-restore-secrets.txt`.

Everything is plain bash, readable in `skills/project-backups/scripts/`.

## FAQ

**Why not Time Machine or iCloud?** Time Machine needs a disk and restores whole machines. iCloud syncs secrets and transcripts along with everything else. This keeps a small, readable, secret-free history you can restore one project at a time.

**Is the backup scanned again on restore?** Yes. Before copying anything back, restore runs gitleaks over the projects and setup it is about to restore, and stops if it finds a possible secret, for example in history from before the backup-side scan. Findings you confirmed as false positives when backing up are allowed. You can restore anyway after checking.

**Does it keep every backup?** Yes, by default. Each backup is a git commit that stores only what changed, and every one stays restorable. To keep only the last N, say "keep the last 30 backups" or run `bash ~/claude-backups/_tools/schedule.sh --keep 30` (`--keep all` turns it off). Older backups are then removed from the history, on GitHub too, and can't be restored. GitHub may keep the removed data for a while, so this is not a way to remove a leaked secret.

**Does my Mac need to be on?** On or asleep at the backup time. If it was off, the backup runs at next login.

**Can my team use it?** Yes. Each person sets it up with their own GitHub account and gets their own private repo. For client work, consider an organization account so backups stay with the business.

**I already built a backup like this by hand.** Say "set up backups". It finds `~/claude-backups` and upgrades in place: your repo, history, key and project list are kept, the scripts are replaced, and the old scheduled job is retired so only one runs.

**Linux or Windows?** Not yet. The scripts use launchd and macOS paths.

## Troubleshooting

| Symptom | Fix |
|---|---|
| "could not read some files (rsync 23)" | The project is in Desktop, Documents or Downloads. Give `/bin/bash` Full Disk Access (System Settings > Privacy & Security), or say "move this project" |
| Backup stopped at a possible secret | Say "backup now" and choose: remove it, skip the file, or mark it as not a secret |
| "This repo belongs to another computer" | Only one Mac backs up. Hand over with "make this Mac the one that backs up" after the old one has stopped |
| Status says stale | Check `~/claude-backups/_tools/last-error.txt` and `launchctl list \| grep claude-backups` |
| Deploy key rejected | Say "set up backups" again. It tests the key and SSH alias, and adds what is missing |

## Uninstall

Say "stop backups", or run `bash ~/claude-backups/_tools/uninstall.sh`. The repo and its history stay on GitHub. Then remove the plugin with `/plugin uninstall project-backups`.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security issue, see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
