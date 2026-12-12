---
description: Set, change or stop the daily automatic backup
argument-hint: "[time like 9pm, or off]"
---
Use the project-backups skill. Arguments: $ARGUMENTS

1. If `~/claude-backups/_tools/backup.sh` does not exist, do the skill's **Set up backups** section. If a time was given above, use it instead of asking for one.
2. Otherwise, if the argument is `off` or `stop`, do **Stop backups on this Mac** from **Status, time, stop**.
3. Otherwise change the time: use the time given above, or ask with the time card from setup, then run `bash ~/claude-backups/_tools/schedule.sh --time <HH:MM>`. Confirm in one line when it will next run.
