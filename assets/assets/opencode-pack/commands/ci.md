---
description: Check GitHub Actions for this branch and fix failures until it is green
---

Check the GitHub Actions CI for the current branch and get it green. Load the `misty-git-github` skill and follow its CI loop:

1. Find the latest runs: `gh run list --branch "$(git branch --show-current)" --limit 5`.
2. If one is still running, wait for it with `gh run watch <id> --exit-status > /dev/null`.
3. If it failed, read only the failing part (`gh run view <id> --log-failed | tail -n 80`), find the first real error, fix the root cause, verify locally, commit, push, and watch again.
4. When it is green, take a screenshot of the run page with the Playwright browser and show it with `misty-show`.
5. Report the run URL and the final status.

Extra instructions: $ARGUMENTS
