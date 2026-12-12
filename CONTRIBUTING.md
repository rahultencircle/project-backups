# Contributing

Thanks for helping. Bug reports, fixes and ideas are all welcome.

## Set up

```bash
brew install bats-core shellcheck jq rsync gitleaks
bats tests/
shellcheck skills/project-backups/scripts/*.sh
```

The tests run every script end to end against a fake home folder and a local repo standing in for GitHub, including planted fake secrets that must never reach the repo. Both commands must pass before a pull request is merged; CI runs them on macOS and Ubuntu.

## Changes

- Open an issue first for anything large, so we can agree on the approach.
- Keep the scripts plain bash with no new dependencies.
- Add a test for any new branch of logic, especially anything touching secrets, pushes or restore.
- Never commit a real secret, even in a test. Split fake tokens the way `tests/helpers.bash` does.

## Ideas

Open an issue describing the problem you want solved, not only the feature.
