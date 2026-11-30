---
name: misty-verify-loop
description: Use after every code change and before saying a task is done. Builds, tests or runs the change and reads the output, so success is proven rather than assumed.
license: MIT
---

# Verify every step

## The loop

1. Make one focused change.
2. Run the cheapest check that proves it: a single unit test, a type check, `python -m py_compile`, `node --check`, `bash -n`, `go vet`, `cargo check`, `flutter analyze`, or running the script with a small input.
3. Read the output. Quote the important line (the error, or the "passed" summary) to yourself.
4. If it failed: fix the cause (load `misty-debugging` if it is not obvious) and rerun the same check.
5. When the step is green, move to the next step. At the end, run the full test suite or build once.

## Finding the right command

- Look for `package.json` scripts, `Makefile`, `pyproject.toml`, `Cargo.toml`, `go.mod`, CI files in `.github/workflows/`, and README "Development" sections.
- Prefer the project's own commands over guesses.

## Honesty

- Never write "this works", "fixed" or "tests pass" without output that shows it.
- If you cannot run a check (no network, missing toolchain, needs a device), say so plainly and say what the user should run.
- Distinguish "builds" from "works": compiling is not running.
- Visual changes are verified by looking: take a screenshot, look at it, show it with `misty-show` (`misty-screenshots`).

## Last step of every task

- Re-read the user's message and check off every ask. Anything not done or not verified goes in your report, in plain words.

## On a phone (Misty OS)

- Run heavy builds one at a time; avoid `-j` larger than 2 on low-RAM devices.
- Use `timeout 600 <cmd>` for long commands so a hang does not stall the session.
