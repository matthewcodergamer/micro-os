---
name: misty-subagents
description: Use when work can be split or checked independently - broad codebase searches, several separate research questions, parallel independent tasks, or a fresh-eyes review of finished work - by delegating to subagents with the task tool.
license: MIT
---

# Working with subagents

Subagents start with a clean context. That makes them good for two things: doing independent work in parallel, and checking your work without your blind spots.

## When to delegate
- **Broad search** ("where is X handled?", "which files use Y?"): the `explore` subagent.
- **Independent parallel work** (three separate research questions, two unrelated modules): one `general` subagent per piece, started in the same step.
- **Web research** that would fill your context with pages: the `misty-researcher` subagent.
- **Fresh-eyes review** before you report: the `misty-reviewer` subagent (or `general`).
- Do NOT delegate small tasks you could finish in a couple of steps, or tightly connected steps where each depends on the last.

## Writing the subagent prompt
A subagent knows nothing about your conversation. Give it:
1. The goal in one sentence, and why it matters.
2. The context: repository path, files, branch, what you already know or ruled out.
3. The constraints: read-only or allowed to edit, what not to touch.
4. Exactly what to return: "a list of file:line with one sentence each", "the answer plus links", "bugs ranked by severity with a suggested fix".

Example (review):
> Review the uncommitted changes in /root/Projects/app (`git diff`). Goal: tapping a screenshot opens the viewer at the right image. Find real bugs - wrong behaviour, crashes, missed edge cases, broken callers. For each: file:line, what goes wrong, a fix. Do not edit files. Do not report style nits.

## After it returns
- Treat its answer as a lead, not as truth: check the claims that matter (open the file, run the test).
- Fix confirmed problems, then rerun your checks.
