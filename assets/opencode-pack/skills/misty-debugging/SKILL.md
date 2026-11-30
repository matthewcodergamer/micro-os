---
name: misty-debugging
description: Use when a command, test or program fails, crashes, hangs or gives the wrong result. A systematic method to find the real cause instead of guessing.
license: MIT
---

# Debug systematically

1. **Reproduce**: run the failing command yourself and capture the exact error. Make the repro as small and fast as possible.
2. **Read the error properly**: the first error is usually the real one; later errors are often consequences. Note the file, line and the values involved.
3. **Locate**: open the code at that location. Trace where the bad value comes from (callers, inputs, config, environment).
4. **Hypothesize one cause at a time**: write it down ("X is None because Y returns early when Z").
5. **Test the hypothesis cheaply**: add a print/log, run a one-liner, check a file or env var, or `git stash` to compare with the last good version. `git bisect` helps when something "used to work".
6. **Fix the cause, not the symptom**: avoid broad try/except, sleeps, or disabling checks. Keep the fix minimal.
7. **Prove it**: rerun the original repro, then the related tests. Add a regression test when the project has tests.
8. **Clean up**: remove temporary logging.

## Common traps

- Stale state: rebuild, clear caches, restart the dev server.
- Wrong environment: check `which`, versions (`node -v`, `python3 -V`), PATH, working directory.
- Hidden output: rerun with verbose flags (`-v`, `--verbose`, `DEBUG=1`).
- After two failed attempts at the same idea, step back and question your assumption instead of trying variations.
