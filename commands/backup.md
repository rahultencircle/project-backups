---
description: Back up your Claude Code setup now (first run sets everything up)
---
Use the project-backups skill.

1. If `~/claude-backups/_tools/backup.sh` does not exist, this Mac isn't set up yet: do the skill's **Set up backups** section (it asks for the GitHub account, a daily time or manual backups, and how many backups to keep, adds this project and runs the first backup), then stop.
2. If the current folder is a project that isn't in `~/claude-backups/_tools/projects.txt`, do **Add this project** first, without asking.
3. Do the skill's **Update check**.
4. Do **Back up now** and report the result in one line.
