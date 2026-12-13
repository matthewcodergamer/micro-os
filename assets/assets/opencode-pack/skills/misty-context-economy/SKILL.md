---
name: misty-context-economy
description: Use on every long task, large repository or big log, and when the user wants to save credits. Keeps reads narrow and output short so each request costs less and stays focused.
license: MIT
---

# Spend context (and credits) wisely

Every file you read and every line of output you print is sent to the model again on later turns. Keep it lean.

## Reading

- Search before reading: `rg -n "pattern" path/` and `rg -l` to find files.
- Read ranges, not whole files: `sed -n '120,180p' file`. For big files, read the outline first (`rg -n "^(class|def|function|export) " file`).
- Do not re-read a file you just read or wrote unless it changed.

## Running commands

- Trim output: `| tail -n 40`, `| head -n 60`, `-q`/`--quiet` flags, `2>&1 | grep -E "error|warn|FAIL" | head`.
- For builds and tests, show the failing part and the summary, not the full log.
- Avoid printing large JSON; select fields (`jq '.items[] | .name'`).

## Working

- Batch related small edits into one change.
- Prefer one well-chosen command over many exploratory ones.
- Summarize what you learned in a sentence instead of keeping huge outputs around.
- For very long sessions, compact or start a fresh session with a short summary of the state.
