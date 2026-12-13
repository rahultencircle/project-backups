# Back up by hand

Any of these runs a backup now:

- In any Claude Code session, say **"backup now"**.
- In Terminal: `bash ~/claude-backups/_tools/backup.sh`
- Run the scheduled job now: `launchctl kickstart -k gui/$(id -u)/{{LABEL}}`

Check the result:

- `bash ~/claude-backups/_tools/status.sh`
- or `cat ~/claude-backups/_tools/last-success.txt ~/claude-backups/_tools/last-error.txt`

Change the daily time: `bash ~/claude-backups/_tools/schedule.sh --time 21:30`. Back up only by hand: `--remove`.

Keep only the last 30 backups (older ones are removed from the history and can't be restored): `bash ~/claude-backups/_tools/schedule.sh --keep 30`. Keep every backup again: `--keep all`.
