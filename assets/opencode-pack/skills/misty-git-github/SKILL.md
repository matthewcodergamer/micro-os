---
name: misty-git-github
description: Use for git and GitHub work - branches, commits, pull requests, GitHub Actions CI, releases - with the gh CLI and the token saved in Misty OS. Includes the push, watch, read-the-failure, fix loop for CI.
license: MIT
---

# Git and GitHub

## Everyday flow
1. `git status` and `git branch --show-current` before changing anything.
2. Work on a branch: `git switch -c feature/short-name`. Do not commit straight to `main` unless the user asks.
3. Commit small, logical steps: an imperative summary line ("Fix login crash on empty password"), then why.
4. Before pushing: run the project's checks (`misty-verify-loop`) and review the diff (`misty-code-review`).
5. Push: `git push -u origin HEAD`.

## gh CLI
- Auth: `gh auth status`. The token saved in Misty OS Settings is exported as `GH_TOKEN`, so `gh` and `git` over HTTPS just work. Never print it.
- Pull requests: `gh pr create --fill` (or `--title`/`--body`), `gh pr view`, `gh pr checks`, `gh pr merge --squash` only when the user wants it merged.
- Issues: `gh issue list`, `gh issue view <n>`.

## The CI loop (GitHub Actions)
1. After pushing: `gh run list --branch "$(git branch --show-current)" --limit 3`.
2. Wait without burning tokens: `gh run watch <id> --exit-status > /dev/null; echo "exit=$?"` (or check again every few minutes).
3. On failure, read only the failing part: `gh run view <id> --log-failed | tail -n 80`, then `grep -nE "error|Error|FAILED|fatal"` for the first real error.
4. Watch for misleading messages: some tools print a generic hint ("select a Development Team", "check your configuration") that hides the real compiler or test error. Find the underlying command's own output, rerun it verbosely if needed.
5. Fix the root cause locally, run the same check locally if possible, push, and watch again. Repeat until green.
6. Report the run URL and the final status. Screenshot the run page with the Playwright browser when the user would want to see it (`misty-screenshots`).

## Releases and artifacts
- `gh release list`, `gh release view <tag>`, `gh release download <tag> -p '*.apk'`.
- `gh run download <id> -n <artifact-name>` for workflow artifacts.

## Safety
- Never force-push to `main`/`master`. Use `--force-with-lease` only on your own branches.
- Never commit secrets (`.env`, tokens, keystores). Check `git diff --staged` before committing.
- Merge conflicts: read both sides, resolve on purpose, rerun the checks.
