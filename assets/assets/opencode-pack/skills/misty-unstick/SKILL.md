---
name: misty-unstick
description: Use when the same error, failed test or broken approach has come back twice, when you are going in circles, or when progress has stalled. A reset routine that finds a new route instead of repeating the old one.
license: MIT
---

# Getting unstuck

Repeating the same fix with small variations wastes time and money. Stop and do this instead:

1. **Stop editing.** Write down, in two lines, what you expected and what actually happens. Quote the exact error.
2. **Question one assumption at a time.** Is the code you are editing actually the code that runs (right file, rebuilt, cache cleared, server restarted)? Right working directory, PATH, versions, environment variables? Is the input what you think it is? Print it.
3. **Shrink the problem.** Make the smallest possible repro: one file, one command, a few lines. If it works small and fails big, the difference is the cause.
4. **Compare with a known-good state.** `git stash` or `git diff`, an older commit (`git bisect`), a fresh example from the docs.
5. **Search the exact error text** (in quotes, with the tool name and version) and read the project's issues (`misty-research`).
6. **Change approach.** Try a different library call, a simpler design, or a different tool for the step. Rule out the old route on purpose instead of returning to it.
7. **Get fresh eyes.** Ask a subagent (task tool, `general`) to look at the problem cold: give it the goal, the exact error and what you have already ruled out, and ask for causes you have not considered.
8. **Ask the user** if you need something only they have (a password, a decision, a device check). Say what you tried, what you ruled out, and the one thing you need.

Never hide a failure by deleting the test, skipping the check, adding sleeps, or catching and ignoring the error.
