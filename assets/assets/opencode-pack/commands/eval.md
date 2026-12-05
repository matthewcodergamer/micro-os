---
description: Measure the agent with Misty Eval Lab (hidden-check coding tasks, Smart Mode vs plain)
---

Load the `misty-eval` skill. The user's request: $ARGUMENTS

- No request given: run `misty-eval report` (or explain there are no runs yet), then run `misty-eval list` and tell the user in a few lines what a full comparison costs (tasks × 2 modes, real model calls, several minutes per task) and the cheapest useful next run.
- A request to run: build the matching `misty-eval run ...` command, say how many model runs it means, and run it. It can take a long time; report progress briefly, then the report (pass rates, smart vs plain, regressions).
- Never read the hidden checks or the suite file.
