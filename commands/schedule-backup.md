---
description: Change backup settings: daily time or manual only, and how many backups to keep
argument-hint: "[time like 9pm, manual, or keep 30]"
---
Use the project-backups skill. Arguments: $ARGUMENTS

1. If `~/claude-backups/_tools/backup.sh` does not exist, do the skill's **Set up backups** section. If a time was given above, use it instead of asking for one.
2. Otherwise do the skill's **Backup settings** section, using any value given above (a time, `manual` or `off` for manual only, or `keep <N>`/`keep all`) instead of asking for it.
