# Restore from this backup

This rebuilds your Claude Code setup on another Mac: projects, their Claude memory, and (if you want) your rules, agents, skills, commands, hooks, scheduled tasks, settings and MCP servers. It never overwrites files and never pushes to GitHub.

## The easy way

1. Install Claude Code on the new Mac and sign in.
2. In Claude Code, install the plugin:
   ```
   /plugin marketplace add {{HOMEPAGE_REPO}}
   /plugin install project-backups@project-backups
   ```
3. Say **"restore my backups"**.

Claude checks the tools, downloads this backup and asks a few questions as cards: test or real, which projects, whether to include your global setup, and what to reinstall. You only step in to:

- install Homebrew, if the Mac doesn't have it (it asks for your Mac password)
- sign in to GitHub as **{{GITHUB_USER}}** in the browser
- fill the secrets file that opens in TextEdit from your password manager, then say "secrets filled"
- sign in to any OAuth MCP servers with `/mcp`

**Test** restores into `~/restore-test/` and leaves your old Mac in charge of backups. **Real** puts projects back in their original folders (a different username is handled for you).

## By hand, without Claude

```bash
brew install jq rsync gh gitleaks
gh auth login --hostname github.com --git-protocol https --web     # sign in as {{GITHUB_USER}}
gh repo clone {{GITHUB_USER}}/{{REPO_NAME}} ~/claude-backups
bash ~/claude-backups/_tools/restore.sh --list
bash ~/claude-backups/_tools/restore.sh --mode test --all --global  # or --mode real, or --project <name>
open -e ~/claude-restore-secrets.txt                                # fill in, save
bash ~/claude-backups/_tools/restore.sh --apply-secrets
```

More options: `--install-plugins`, `--brew` (installs your Brewfile), `--to <folder>` (one project somewhere else).

## Real mode only: make this Mac the one that backs up

Do this only once the old Mac is gone or its backups are off, because two computers must never back up the same repo. Say "make this Mac the one that backs up", or run:

```bash
bash ~/claude-backups/_tools/setup.sh --user {{GITHUB_USER}} --time 20:00 --take-over
```

If you back up only by hand, use `--no-schedule` instead of `--time 20:00`.

Then delete the old Mac's deploy key on GitHub: this repo's **Settings > Deploy keys**.

## Good to know

- Old conversation history does not carry over. Each project's `RESUME.md` says where things stand.
- Secrets were never backed up. `SECRETS.md` in each project says what each one is for.
