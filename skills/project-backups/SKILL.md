---
name: project-backups
description: Daily backup of your Claude Code setup on macOS (project folders, CLAUDE.md, per-project memory, agents, skills, commands, hooks, scheduled tasks, redacted settings and MCP servers) to your own private GitHub repo, and a guided restore that rebuilds the same setup on another Mac. Use when the user asks to set up backups, add this project to backups, back up now, check backup status, change the backup time, switch between daily and manual backups, keep only the last N backups, stop backups, or restore their backups or a project on a new or second computer. Also use it when they ask how to move or migrate Claude Code to a new Mac, worry about losing their Claude memory or setup if the laptop dies, or ask whether last night's backup worked, even if they don't say "backup".
license: MIT
compatibility: macOS with Homebrew (Apple Silicon or Intel). Uses git, jq, rsync 3, gitleaks and gh; the scripts say what to install.
---

# project-backups

Back up Claude Code projects and the user's Claude Code setup to a private GitHub repo they own, and rebuild the same setup on another Mac.

## How it works

Knowing the moving parts makes the right move obvious when something unexpected comes up.

- **The scripts do all the work.** You run them, read their output and ask the user's choices. They are tested together: their locking, secret redaction and privacy checks only hold if they run as written.
- **One Mac owns the backups.** It holds `~/claude-backups` (a clone of the private repo) and a daily launchd job that runs `~/claude-backups/_tools/backup.sh`. Any other Mac may restore, but must not back up into the same repo, or the two would overwrite each other's history.
- **Two copies of the scripts.** The plugin's own copy is `S="${CLAUDE_SKILL_DIR}/scripts"`. Setup installs a copy into `~/claude-backups/_tools/` for the nightly job. They can differ after a plugin update, which is what the **Update check** is for.
- **Secrets never enter the repo or the chat.** Files like `.env` are skipped, secret values in config become `REDACTED`, and gitleaks scans every backup and every restore. On restore, missing values go in one local file the user fills from their password manager.

## Working with the scripts

- **Run the bundled scripts; don't rewrite them, inline their logic or patch them on the fly.** If a script fails, show its message and stop. A hand-made workaround can skip the secret scan or the privacy check without anyone noticing.
- **Exit code 3 means a person must do one thing first** (sign in, add a key, install a tool). Show that one step exactly as the script printed it, wait for them to say it's done, then run the same command again.
- **Ask every choice as a card** with the AskUserQuestion tool, using the options below with the recommended one first, and put a step's independent questions in one call. Cards are quicker to answer and show what each choice does. Without the tool, ask the same question in one line with the options.
- **Show progress lines** (`[2/4] ...`) as they come, so the user can follow a long run.
- **Quote every path**; many contain spaces.
- **Never ask for, repeat or handle a secret value.** If the user pastes one, tell them to put it in the secrets file instead. The chat is not a safe place for it.

## Set up backups ("set up backups")

1. Run `bash "$S/prereqs.sh"`.
   - Homebrew missing: show the Terminal line it prints; the user runs it (it asks for their Mac password).
   - Tools missing: card **"Install the missing tools?"** with the exact `brew install ...` line in the question. Options: `Install now (Recommended)`, `I'll do it myself`. On the first, run the line.
   - No GitHub account signed in: the user runs `gh auth login --hostname github.com --git-protocol https --web` in Terminal, then says done.
2. One AskUserQuestion call with three questions:
   - **GitHub account** (header `Account`): "Which GitHub account should hold your private backup repo?" One option per account from the `github accounts signed in` line (max 4). The user can type another.
   - **Backup time** (header `Time`): "When should backups run? For a daily backup your Mac needs to be on or asleep (not shut down)." Options: `8 PM daily (Recommended)`, `9 PM daily`, `10 PM daily`, `Manual only` (backups run only when you say "backup now" or run `/backup`). Convert a time to 24-hour `HH:MM`.
   - **Keep** (header `Keep`), only if `~/claude-backups/_tools/config` does not exist yet (a first setup): "How many recent backups should I keep? Older ones are removed from the history, on GitHub too, and can't be restored." Options: `Last 15 (Recommended)`, `Last 30`, `Every backup`. The user can type another number.
3. Run `bash "$S/setup.sh" --user <account> --time <HH:MM> --keep <N|all>` (`Every backup` is `all`). On an existing install, leave out `--keep`: the saved setting carries over, and running setup again (for example to fix a deploy key) must not start deleting old backups. Say it was kept and that **Backup settings** can change it. For `Manual only`, pass `--no-schedule` instead of `--time`.
   - If it prints **Upgrading in place**, an earlier install was found. Tell the user in one line what was kept: the repo, its history, the key and the project list, and that the old scheduled job was retired so only one runs.
   - Exit 3 asking for a deploy key: show the key and the link it prints; the user adds it, then rerun.
   - Exit 3 saying another computer owns the repo: card **"Another Mac backs up to this repo. What should this Mac do?"** Options: `Back up this Mac to its own repo (Recommended)` (for a Mac with different projects; both Macs keep backing up), `Take over, the other Mac has stopped`, `Cancel`. On the first, move the other Mac's copy aside with `mv ~/claude-backups ~/claude-backups-other-mac` (nothing is deleted; its data is on GitHub), then rerun setup with `--repo claude-backups-<this Mac's short name>`, the name in lowercase letters, digits and hyphens (from `hostname -s`). On the second, rerun with `--take-over`.
   - Exit 3 saying `~/claude-backups` **holds a different backup repo**: it is another Mac's copy. Ask before moving it, with the same `mv` as above, then rerun the same setup command.
4. If the current folder is a project (not the home folder), do **Add this project** below without asking.
5. Run the first backup (**Back up now**). Finish with one line: when it runs (or that it runs only on "backup now"), how many backups it keeps, that **Backup settings** can change both at any time, the repo link, and a reminder to turn on two-factor sign-in for that GitHub account (the repo holds their project notes).

## Add this project ("add this project")

1. Run `bash ~/claude-backups/_tools/register.sh --path "<project folder>"`. It adds the project, creates `RESUME.md` and `SECRETS.md`, and adds a short Backup section to the project's `CLAUDE.md`. Say so in one line; if the user doesn't want the section, rerun with `--no-claude-md`.
2. Fill in `RESUME.md` from what you know of the project: on a new Mac it stands in for the old conversation history. Put secret **names** in `SECRETS.md`, never values.
3. Pass on what the script reports in one or two lines: secrets that will be redacted, skipped files.
4. If it says the project is in a folder macOS protects (`~/Desktop`, `~/Documents`, `~/Downloads`): card **"<project> is in <folder>, which the nightly job can't read yet."** Options:
   - `Give access (Recommended)`: the user opens System Settings > Privacy & Security > Full Disk Access, clicks +, presses Cmd+Shift+G, types `/bin/bash`, and turns it on.
   - `Move the project`: the user quits every Claude Code session for it, then runs `bash ~/claude-backups/_tools/move-project.sh --slug <slug>` in Terminal. It moves the folder to `~/Claude-Projects/` with its memory and settings.
5. Run **Back up now**.

Claude files that live outside projects (for example another tool's config): confirm the path with the user, then `register.sh --global-path "<path>"`.

## Back up now ("backup now")

1. Refresh `RESUME.md` and `SECRETS.md` for the current project if it is registered.
2. Run `bash ~/claude-backups/_tools/backup.sh`.
3. Report in one line: projects backed up and `https://github.com/<GITHUB_USER>/<REPO_NAME>/commit/<hash>` (both from `_tools/config`; hash is the last field of `_tools/last-success.txt`).
4. If the secret scan blocked it, show file, line and rule from `_tools/last-error.txt` (never the value). Card **"The backup stopped at a possible secret in <file>, line <n>."** Options: `I'll remove it`, `Skip that file from now on` (add its path, relative to the project, as a line in the project's `.backupignore`), `It's not a secret`. Only on the last, run `bash ~/claude-backups/_tools/allow-finding.sh "<fingerprint>"`. Then run the backup again.
5. If it reports a project folder as missing, the other projects were still backed up. Ask where the folder is now, then run `register.sh --remove <slug>` and `register.sh --path "<new folder>"`. Claude Code files memory under the folder's path (`~/.claude/projects/<full path with every character other than A to Z, a to z and 0 to 9 turned into ->/memory`; accented letters, spaces and `/` all become `-`, so `/Users/me/Café Notes` becomes `-Users-me-Caf--Notes`), so after a Finder move the memory is still under the old path, and the next backup would find none and drop it from the latest copy. If the old path has a `memory` folder and the new path has none: card **"Move this project's Claude memory to its new folder?"** Options: `Move it (Recommended)`, `Leave it`. On the first, `mv` the old path's folder under `~/.claude/projects/` to the new path's name, the same rename `move-project.sh` does; this also lets Claude Code find the memory in the new folder. Then back up again.
6. If it says the backup tools or `.gitleaksignore` **were changed on GitHub**, or that the backups **belong to another computer**: never work around it (no reset, no force push, no editing `_tools/`). It protects the user from running code someone else pushed. Ask whether they moved backups to another Mac. If yes, offer **Stop backups on this Mac**. If not, they open the repo's commits on GitHub, revert the change they didn't make, and remove any deploy key they don't recognise (repo Settings > Deploy keys); then back up again.
7. If it warns that a code repo with uncommitted, unpushed or stashed work is excluded, say plainly that this work is in no backup, and suggest committing and pushing it in that repo.

## Update check

Run `bash "$S/status.sh"` (the plugin's copy).

**A newer plugin first.** If its output has a line starting with `PLUGIN UPDATE AVAILABLE`, a newer release is on GitHub. Card **"project-backups <new> is out (you have <old>). Update the plugin now?"** Options: `Update now (Recommended)`, `Not now`. On the first, run `claude plugin marketplace update project-backups` and then `claude plugin update project-backups@project-backups`. If `claude` is not on PATH, tell the user to open `/plugin`, find project-backups under Installed and update it there. Then tell them to run `/reload-plugins` and the same command again, and stop: this older plugin would otherwise install its older scripts. Say once that `/plugin` > Marketplaces > project-backups > auto-update keeps it current without asking. On `Not now`, carry on.

**Then the nightly scripts.** If the output has a line starting with `UPDATE AVAILABLE`, the nightly job still runs older scripts. Card **"Update the nightly backup scripts to <plugin version>?"** Options: `Update now (Recommended)`, `Not now`. On the first, run `bash "$S/setup.sh" --user <GITHUB_USER> --time <SCHEDULE_TIME>`, both read from `~/claude-backups/_tools/config`; if `SCHEDULE_TIME` is empty (manual backups), pass `--no-schedule` instead of `--time` so the update doesn't turn a schedule on. Don't pass `--keep`: the saved setting carries over, and say in one line that the scripts are updated (setup also runs one backup straight away). Only update on the person's yes: it re-runs setup on their machine.

## Backup settings ("change backup settings", "change the backup time", "keep the last 30 backups", "switch to manual backups")

The choices from setup can be changed at any time, as often as the user likes.

1. Run `bash ~/claude-backups/_tools/status.sh` and show its `Schedule:` and `Keeping:` lines, so the user sees what they are changing.
2. Ask with the setup cards (Time, Keep) in one AskUserQuestion call: both if they asked to review their settings, otherwise only the one they want to change. If they already named the value ("9 pm", "manual", "every backup"), use it without a card, except a keep number lower than the current one: confirm that with the Keep card, because it deletes older backups at the next run.
3. Apply with `~/claude-backups/_tools/schedule.sh`:
   - a time: `--time <HH:MM>` (this also turns daily backups back on after manual mode)
   - `Manual only`: `--remove`
   - a number: `--keep <N>`; `Every backup`: `--keep all`
4. Confirm in one line with the new schedule and how many backups are kept.

## Status, stop

- **"backup status"**: do the **Update check**; its `status.sh` output is the status. Summarise in two lines. Exit 2 means no success in 2 days or failing: say so plainly with the error. "Schedule: off" means manual backups, chosen by the user, not a failure.
- **Change the time, manual or automatic, how many backups to keep**: **Backup settings** above.
- **Stop backups on this Mac**: confirm with a card (`Keep backing up (Recommended)`, `Stop`), then `bash ~/claude-backups/_tools/uninstall.sh`. The repo and its history stay.
- **Remove a project**: `bash ~/claude-backups/_tools/register.sh --remove <slug>`.
- **"make this Mac the one that backs up"**: restore step 9.
- **"move this project"**: the `Move the project` option in Add this project, step 4.

## Restore ("restore my backups", "restore <project>")

Works on a Mac that has only Claude Code and this plugin. Run every step yourself; stop only for the person-only steps named here. Restore never overwrites files and never pushes, so a test restore is always safe.

1. Run `bash "$S/prereqs.sh"` and handle it as in setup step 1.
2. If `~/claude-backups` does not exist yet: card **"Which GitHub account has your backups?"** with the signed-in accounts as options. Then list its backup repos with `gh repo list <account> --limit 1000 --json name -q '.[].name' | grep '^claude-backups'`; with more than one (one per Mac), card **"Which Mac's backups?"** with those names. Run `bash "$S/restore.sh" --clone <account> --repo <name> --list`. If `~/claude-backups` already holds this Mac's own backups (status says this computer owns them) and the user wants another Mac's, put `PB_DIR="$HOME/restore-source-<name>"` in front of every `restore.sh` command in this section, so the other repo is cloned there and this Mac's own copy is left alone. On exit 3, the user signs in to GitHub with the Terminal line it prints, then rerun.
3. Run `bash "$S/restore.sh" --list` and show the projects with their last backup dates.
4. One AskUserQuestion call with up to four questions:
   - **Mode** (header `Mode`): "Is this a test, or your new main computer?" Options: `Test (Recommended)`: restores into `~/restore-test/` and leaves your other Mac in charge of backups. `Real`: puts projects back in their original folders on this Mac.
   - **Projects** (header `Projects`, multiSelect): "Which projects should I restore?" Options: `All projects`, then up to three projects by most recent backup. With more projects, say the user can type names.
   - **Global setup** (header `Setup`): "Also restore your global Claude Code setup? Rules, agents, skills, commands, hooks, scheduled tasks, global CLAUDE.md, settings and MCP servers. Anything already on this Mac is kept." Options: `Yes (Recommended)`, `No`.
   - **Reinstall** (header `Reinstall`, multiSelect): "Also reinstall these on this Mac? Leave both unticked to skip." Options: `Claude Code plugins`, `Homebrew apps from your Brewfile`.
   The answers are the user's yes for what they pick, including installs.
5. Ask the user to quit any other Claude Code sessions on this Mac first: one that is still running can write its own settings back over the restored ones when it quits. Then run `bash "$S/restore.sh" --mode test|real` with `--all` or one `--project <slug>` per pick, plus `--global`, `--install-plugins`, `--brew` as chosen. It can stop in two ways:
   - **`Possible secrets in the backup`**: it scans what it is about to restore first, because old history may hold a secret the backup scan never re-checked. Show the file, line and rule (never a value), then card **"The backup has possible secrets at <file>, line <n>. Restore anyway?"** Options: `Stop, I'll check them (Recommended)`, `Restore anyway`. Only on the second, rerun with `--allow-findings`. If the person says a line is not a secret and its file changes often, suggest adding `gitleaks:allow` to that line in the project (in Markdown: `<!-- gitleaks:allow -->`): unlike an allowed fingerprint, it stays with the line when the file changes.
   - **A destination is not empty**: card with `Restore into another folder` (rerun that project with `--to "<folder>"`) and `Skip this project`.
6. **Secrets**: if the final checklist names `~/claude-restore-secrets.txt`, run `open -e ~/claude-restore-secrets.txt`. Tell the user: fill each line after the `=` from their password manager, save, close, then say "secrets filled". Then run `bash "$S/restore.sh" --apply-secrets`, which puts each value in place and adds the waiting MCP servers. Empty lines can be filled later the same way.
7. **Code repos**: the backup skips code repos that already live on GitHub, so the final checklist may list them. Show them, then card **"Clone the code repos that were left out of the backup?"** Options: `Clone now (Recommended)`, `Later` (the commands stay in the checklist). On the first, run each `git clone` line; report one that fails for lack of GitHub access rather than retrying it. For a repo that came back as plain files, tell the user to clone it elsewhere and copy their changed files over.
8. Tell the user to open Claude Code in each restored folder, exactly that folder because memory is tied to the folder path, run `/mcp` to sign in to any OAuth servers, and ask Claude "what do you remember about this project?" to check the memory loaded. `RESUME.md` replaces the old conversation history.
9. **Real mode only, and not when restoring from a separate `PB_DIR` folder** (this Mac already backs up to its own repo): card **"Make this Mac the one that backs up?"** Options: `Not yet (Recommended)`, `Yes, my old Mac has stopped backing up`. Only on the second, run `bash "$S/setup.sh" --user <account> --time <time from ~/claude-backups/_tools/config> --take-over` (if `SCHEDULE_TIME` there is empty, the user backs up by hand: pass `--no-schedule` instead of `--time`), then tell the user to delete the old Mac's deploy key on GitHub (repo Settings > Deploy keys), so the old Mac can no longer push.

## Lines not to cross

Each of these protects the user's private data or their only copy of it:

- Don't make the backup repo public, push anywhere but the configured remote, or bypass the secret scan. The repo holds their project notes and memory.
- Don't copy `~/.claude.json` whole, credentials, `~/.ssh`, `.env` files or conversation transcripts into the backup: they hold tokens.
- Don't add a secret-scan exception without the user's own yes for that finding. Only they can tell a real key from a look-alike.
- Don't set up the schedule or push from a Mac where the user chose a test restore. Two Macs pushing to one repo overwrite each other.
