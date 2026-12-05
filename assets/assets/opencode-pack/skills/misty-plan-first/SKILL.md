---
name: misty-plan-first
description: Use before any task with more than two steps, a multi-file change, or an unclear request. Turns the request into a short checked plan before writing code.
license: MIT
---

# Plan first

Strong agents spend a little time planning so they do not spend a lot of time undoing.

## Steps

1. **Goal**: write one sentence that says what "done" means, in terms you can check (a test passes, a command prints X, a screen shows Y).
2. **Explore narrowly**: list the files you expect to touch. Confirm with `rg -n "<symbol>"`, `ls`, and reading the relevant line ranges. Note existing patterns to copy (naming, error handling, tests).
3. **Constraints**: note what must not break (public APIs, callers, config formats, other platforms) and anything the user said explicitly.
4. **Plan**: 3–7 numbered steps, each small enough to verify on its own. Put risky or uncertain steps first, so surprises show up early.
5. **Checks**: for each step, write how you will verify it (which command, which test, what output you expect).
6. **Todo list**: keep the plan as a todo list and tick items off as you go. If you learn something that changes the plan, update the plan before continuing.

## Rules

- If the request is ambiguous and a wrong guess is expensive, ask one precise question. Otherwise pick the most reasonable reading, say which one you picked, and go.
- Prefer the smallest change that fully solves the problem. Do not refactor unrelated code.
- Do not start writing code until you know which files change and how you will check the result.
