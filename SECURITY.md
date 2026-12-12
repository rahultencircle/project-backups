# Security

project-backups handles your Claude Code settings and decides what reaches a GitHub repo, so security reports matter a lot here.

## Report a vulnerability

Please do not open a public issue. Report it privately through GitHub: go to the **Security** tab of this repo and click **Report a vulnerability**.

Useful details: what you ran, what reached the backup repo (or could have), and your macOS and gitleaks versions. Don't include real secret values; describe them instead.

## What counts

- A secret value, credential or transcript reaching the backup repo
- A push to a public repo, or to any remote other than the configured one
- A restore that overwrites existing files or pushes anything
- A second computer able to back up into the same repo without `--take-over`

## Supported versions

Only the latest release gets fixes.
