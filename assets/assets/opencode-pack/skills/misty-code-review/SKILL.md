---
name: misty-code-review
description: Use before finishing a task or opening a pull request. A self-review checklist over the diff to catch bugs, regressions and loose ends.
license: MIT
---

# Review your own diff

Run `git diff` (or `git diff --staged`) and read every hunk as a strict reviewer would.

## Checklist

- **Correctness**: does each change do what the plan said? Off-by-one, null/empty inputs, error paths, async/await, resource cleanup.
- **Callers**: did you change a function signature, config key, file format or API? Find every caller with `rg` and update them.
- **Edge cases**: empty lists, missing files, no network, unicode, very large inputs, concurrent use.
- **Security**: no secrets or tokens in code or logs; validate external input; no shell injection (quote variables, avoid building commands from strings); safe file paths.
- **Tests**: are there tests for the new behaviour or the fixed bug? Do existing tests still pass?
- **Leftovers**: debug prints, commented-out code, TODOs you meant to do, unused imports or variables.
- **Consistency**: follows the project's naming, formatting and error-handling style.
- **Scope**: nothing unrelated changed. Revert accidental edits.

Fix what you find, rerun the checks (`misty-verify-loop`), and only then report.

## Fresh eyes for bigger changes

You wrote the code, so you share its blind spots. For changes larger than a few lines, ask the `misty-reviewer` subagent (task tool) to review the diff against the goal. Give it the repository path, the goal and what to focus on; it returns concrete bugs. Check each finding yourself before fixing it (`misty-subagents`).

## Reporting

Summarize what changed and why, what you verified (with the command), and anything left for the user.
