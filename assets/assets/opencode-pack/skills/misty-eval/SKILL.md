---
name: misty-eval
description: Use when the user wants to measure or improve the agent itself - "is Smart Mode helping?", "make the AI smarter", comparing models or efforts, checking for regressions after changing skills or rules, or adding their own test tasks. Explains the misty-eval tool and how to turn failures into lessons.
license: MIT
---

# Misty Eval Lab

`misty-eval` runs OpenCode on a fixed collection of coding tasks (debugging, features, refactors, algorithms, parsing, performance, security, UI, following instructions, regressions). Hidden checks the agent never sees score each attempt. It is the way to know whether a change made the agent better instead of guessing.

## Commands
- `misty-eval list` - the tasks (built-in plus the user's own in `~/.misty/evals/tasks`).
- `misty-eval run --mode both` - every task with Smart Mode (`smart`) and without it (`plain`), same model. Options: `--task id,id`, `--category debugging`, `--model provider/model`, `--variant high`, `--repeat 3` (models are not deterministic: repeat before trusting a small difference), `--resume` (finish an interrupted run).
- `misty-eval report [RUN] --failures` - pass rates, tokens, time, smart vs plain, regressions against the previous run, and what each failure did.
- `misty-eval show last TASK [MODE]` - one attempt in detail (session ID, check output, workspace).
- `misty-eval export` - passing sessions as JSONL chat transcripts, the raw material for fine-tuning a model later.
- `misty-eval new ID` - scaffold a task from a real problem the user hit.

## Rules
- A run calls the model for every task: it costs tokens and time (each task can take minutes). Tell the user the size first (tasks × modes × repeats) and run only what they agreed to; a single `--task` is a cheap smoke test.
- Never read or copy the hidden checks or the suite file to "help" a run. That is cheating and makes the measurement worthless.
- Do not tune skills to one task. Improve the general method, then re-run everything to catch regressions.

## Turning failures into lessons
1. `misty-eval report --failures`.
2. For each failure, find the general mistake (not the task-specific fix): skipped reading the whole request, did not run the code, fixed the symptom, broke an existing test, ignored an instruction...
3. Save each as one short, general lesson with `misty_remember` (kind `lesson`, scope `global`), e.g. "Before saying done, run the program on the user's own example input".
4. Re-run the failed tasks (`--task`), then the whole set, and compare with `misty-eval report`.

## Good custom tasks
Real problems from the user's projects, a starting repo small enough to set up in seconds, and a `hidden/check.sh` that tests behaviour (runs the code), not wording. Make sure the check fails on the starting repo and passes on a correct fix before relying on it.
