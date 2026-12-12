---
name: project-backups
description: Daily backup of your Claude Code setup on macOS (project folders, CLAUDE.md, per-project memory, agents, skills, commands, hooks, scheduled tasks, redacted settings and MCP servers) to your own private GitHub repo, and a guided restore that rebuilds the same setup on another Mac. Use when the user asks to set up backups, add this project to backups, back up now, check backup status, change the backup time, keep only the last N backups, stop backups, or restore their backups or a project on a new or second computer.
license: MIT
compatibility: macOS with Homebrew (Apple Silicon or Intel). Uses git, jq, rsync 3, gitleaks and gh; the scripts say what to install.
---

# project-backups

Back up Claude Code projects and the user's Claude Code setup to a private GitHub repo they own, and rebuild the same setup on another Mac.

## Rules

- **Always run the bundled scripts. Never rewrite them, inline their logic, or "fix" them on the fly.** If a script fails, show its message and stop.
- Scripts: `S="${CLAUDE_SKILL_DIR}/scripts"`. After setup, the scheduled job runs copies in `~/claude-backups/_tools/`.
- **Exit code 3 means a person must do one thing first.** Show that one step exactly as the script printed it, wait for them to say it's done, then run the same command again.
- **Ask every choice with the AskUserQuestion tool**, as cards, using the options below with the recommended one first. Put all independent questions of a step in one AskUserQuestion call. If the tool is not available, ask the same question in one line with the options.
- Print each script's progress lines (`[2/4] ...`) as they come, so the user can follow along.
- Quote every path; many contain spaces.
- **Secrets never go through the chat.** Never ask for a secret value, never repeat one, and if the user pastes one, tell them to put it in the secrets file instead.

## Set up backups ("set up backups")

1. Run `bash "$S/prereqs.sh"`.
   - Homebrew missing: show the Terminal line it prints; the user runs it (it asks for their Mac password).
   - Tools missing: card **"Install the missing tools?"** with the exact `brew install ...` line in the question. Options: `Install now (Recommended)`, `I'll do it myself`. On the first, run the line.
   - No GitHub account signed in: the user runs `gh auth login --hostname github.com --git-protocol https --web` in Terminal, then says done.
2. One AskUserQuestion call with two questions:
   - **GitHub account** (header `Account`): "Which GitHub account should hold your private backup repo?" One option per account from the `github accounts signed in` line (max 4). The user can type another.
   - **Backup time** (header `Time`): "When should the daily backup run? Your Mac needs to be on or asleep (not shut down)." Options: `8 PM (Recommended)`, `9 PM`, `10 PM`. Convert to 24-hour `HH:MM`.
3. Run `bash "$S/setup.sh" --user <account> --time <HH:MM>`.
   - If it prints **Upgrading in place**, an earlier install was found. Tell the user in one line what was kept: the repo, its history, the key and the project list, and that the old scheduled job was retired so only one runs.
   - Exit 3 asking for a deploy key: show the key and the link it prints; the user adds it, then rerun.
   - Exit 3 saying another computer owns the repo: card **"Make this Mac the one that backs up?"** Options: `No, keep the other Mac (Recommended)`, `Yes, the other Mac has stopped`. Only on the second, rerun with `--take-over`.
4. If the current folder is a project (not the home folder), do **Add this project** below without asking.
5. Run the first backup (**Back up now**). Finish with one line: the time it runs, the repo link, and a reminder to turn on two-factor sign-in for that GitHub account.

## Add this project ("add this project")

1. Run `bash ~/claude-backups/_tools/register.sh --path "<project folder>"`. It adds the project, creates `RESUME.md` and `SECRETS.md`, and adds a short Backup section to the project's `CLAUDE.md`. Say so in one line; if the user doesn't want the section, rerun with `--no-claude-md`.
2. Fill in `RESUME.md` from what you know of the project. Put secret **names** in `SECRETS.md`, never values.
3. Pass on what the script reports in one or two lines: secrets that will be redacted, skipped files.
4. If it says the project is in a folder macOS protects (`~/Desktop`, `~/Documents`, `~/Downloads`): card **"<project> is in <folder>, which the nightly job can't read yet."** Options:
   - `Give access (Recommended)`: the user opens System Settings > Privacy & Security > Full Disk Access, clicks +, presses Cmd+Shift+G, types `/bin/bash`, and turns it on.
   - `Move the project`: the user quits every Claude Code session for it, then runs `bash ~/claude-backups/_tools/move-project.sh --slug <slug>` in Terminal. It moves the folder to `~/Claude-Projects/` with its memory and settings.
5. Run **Back up now**.

Claude files that live outside projects (for example another tool's config): confirm the path with the user, then `register.sh --global-path "<path>"`.

## Back up now ("backup now")

1. Refresh `RESUME.md` and `SECRETS.md` for the current project if it is registered.
2. Run `bash ~/claude-backups/_tools/backup.sh`.
3. Report in one line: projects backed up and `https://github.com/<account>/claude-backups/commit/<hash>` (hash is the last field of `_tools/last-success.txt`).
4. If the secret scan blocked it, show file, line and rule from `_tools/last-error.txt` (never the value). Card **"The backup stopped at a possible secret in <file>, line <n>."** Options: `I'll remove it`, `Skip that file from now on` (add its path, relative to the project, as a line in the project's `.backupignore`), `It's not a secret`. Only on the last, run `bash ~/claude-backups/_tools/allow-finding.sh "<fingerprint>"`. Then run the backup again.

## Update check

Run `bash "$S/status.sh"` (the plugin's copy). If its output has a line starting with `UPDATE AVAILABLE`, the nightly job still runs older scripts. Card **"Update the nightly backup scripts to <plugin version>?"** Options: `Update now (Recommended)`, `Not now`. On the first, run `bash "$S/setup.sh" --user <GITHUB_USER> --time <SCHEDULE_TIME>`, both read from `~/claude-backups/_tools/config`, and say in one line that the scripts are updated (setup also runs one backup straight away). Never update without the person's yes.

## Status, time, stop

- **"backup status"**: do the **Update check**; its `status.sh` output is the status. Summarise in two lines. Exit 2 means no success in 2 days or failing: say so plainly with the error.
- **Change the time**: the same time card as setup, then `bash ~/claude-backups/_tools/schedule.sh --time <HH:MM>`.
- **Keep only the last N backups** ("keep the last 30 backups"): card **"Keep only the last <N> backups? Older backups are removed from the history, on GitHub too, and can't be restored."** Options: `Keep every backup (Recommended)`, `Keep the last <N>`. Only on the second, run `bash ~/claude-backups/_tools/schedule.sh --keep <N>`. To undo for future backups: `--keep all`.
- **Stop backups on this Mac**: confirm with a card (`Keep backing up (Recommended)`, `Stop`), then `bash ~/claude-backups/_tools/uninstall.sh`. The repo and its history stay.
- **Remove a project**: `bash ~/claude-backups/_tools/register.sh --remove <slug>`.
- **"make this Mac the one that backs up"**: restore step 8.
- **"move this project"**: the `Move the project` option in Add this project, step 4.

## Restore ("restore my backups", "restore <project>")

Works on a Mac that has only Claude Code and this plugin. Run every step yourself; stop only for the person-only steps named here.

1. Run `bash "$S/prereqs.sh"` and handle it as in setup step 1.
2. If `~/claude-backups` does not exist yet: card **"Which GitHub account has your backups?"** with the signed-in accounts as options, then run `bash "$S/restore.sh" --clone <account> --list`. On exit 3, the user signs in to GitHub with the Terminal line it prints, then rerun.
3. Run `bash "$S/restore.sh" --list` and show the projects with their last backup dates.
4. One AskUserQuestion call with up to four questions:
   - **Mode** (header `Mode`): "Is this a test, or your new main computer?" Options: `Test (Recommended)`: restores into `~/restore-test/` and leaves your other Mac in charge of backups. `Real`: puts projects back in their original folders on this Mac.
   - **Projects** (header `Projects`, multiSelect): "Which projects should I restore?" Options: `All projects`, then up to three projects by most recent backup. With more projects, say the user can type names.
   - **Global setup** (header `Setup`): "Also restore your global Claude Code setup? Agents, skills, commands, hooks, scheduled tasks, global CLAUDE.md, settings and MCP servers. Anything already on this Mac is kept." Options: `Yes (Recommended)`, `No`.
   - **Reinstall** (header `Reinstall`, multiSelect): "Also reinstall these on this Mac? Leave both unticked to skip." Options: `Claude Code plugins`, `Homebrew apps from your Brewfile`.
   The answers are the user's yes for what they pick, including installs.
5. Run `bash "$S/restore.sh" --mode test|real` with `--all` or one `--project <slug>` per pick, plus `--global`, `--install-plugins`, `--brew` as chosen. It never overwrites files and never pushes. It first scans what it will restore for secrets; if it stops with `Possible secrets in the backup`, show the file, line and rule (never a value) and card **"The backup has possible secrets at <file>, line <n>. Restore anyway?"** Options: `Stop, I'll check them (Recommended)`, `Restore anyway`. Only on the second, rerun with `--allow-findings`. If the person says a line is not a secret and its file changes often, suggest adding `gitleaks:allow` to that line in the project (in Markdown: `<!-- gitleaks:allow -->`), which stays with the line, unlike an allowed fingerprint. If a destination is not empty it stops: card with `Restore into another folder` (rerun that project with `--to "<folder>"`) and `Skip this project`.
6. **Secrets**: if the final checklist names `~/claude-restore-secrets.txt`, run `open -e ~/claude-restore-secrets.txt`. Tell the user: fill each line after the `=` from their password manager, save, close, then say "secrets filled". Then run `bash "$S/restore.sh" --apply-secrets`, which puts each value in place and adds the waiting MCP servers. Empty lines can be filled later the same way.
7. Tell the user to open Claude Code in each restored folder and run `/mcp` to sign in to any OAuth servers, and `/memory` to see the memory is there. `RESUME.md` replaces the old conversation history.
8. **Real mode only**: card **"Make this Mac the one that backs up?"** Options: `Not yet (Recommended)`, `Yes, my old Mac has stopped backing up`. Only on the second, run `bash "$S/setup.sh" --user <account> --time <time from ~/claude-backups/_tools/config> --take-over`, then tell the user to delete the old Mac's deploy key on GitHub (repo Settings > Deploy keys). Two computers must never back up the same repo.

## Never

- Never make the backup repo public, push anywhere but the configured remote, or bypass the secret scan.
- Never copy `~/.claude.json` whole, credentials, `~/.ssh`, `.env` files or conversation transcripts into the backup.
- Never add a secret-scan exception without the user's own yes for that finding.
- Never set up the schedule or push from a Mac where the user chose a test restore.
