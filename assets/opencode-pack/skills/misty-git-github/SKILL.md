---
name: misty-git-github
description: Use for git and GitHub work - branches, commits, pull requests, GitHub Actions, releases - including with the gh CLI and the token set up in Misty OS.
license: MIT
---

# Git and GitHub

## Everyday flow

1. `git status` and `git branch --show-current` before changing anything.
2. Work on a branch: `git switch -c feature/short-name`. Do not commit straight to `main` unless the user asks.
3. Commit small, logical steps with clear messages: a short summary line in the imperative ("Fix login crash on empty password"), then why.
4. Before pushing: run the project's checks (`misty-verify-loop`) and review the diff (`misty-code-review`).
5. Push: `git push -u origin HEAD`.

## gh CLI

- Auth check: `gh auth status`. The GitHub token you paste in Misty OS Settings is used by `git` for github.com; if `gh` is not logged in, run `gh auth login --with-token` and paste the same token (or `export GH_TOKEN=...`).
- Pull requests: `gh pr create --fill` (or `--title`/`--body`), `gh pr view --web`, `gh pr checks`.
- Actions: `gh run list --limit 5`, `gh run view <id> --log-failed | tail -n 80`, `gh run watch`.
- Issues: `gh issue list`, `gh issue view <n>`.

## Safety

- Never force-push to `main`/`master`. Use `--force-with-lease` only on your own branches.
- Never commit secrets (`.env`, tokens, keystores). Check `git diff --staged` before committing.
- If a merge conflict appears, read both sides and resolve deliberately; then rerun the checks.
