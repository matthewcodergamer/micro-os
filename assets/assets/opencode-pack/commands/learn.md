---
description: Turn the latest eval failures (or this session's mistakes) into lasting lessons
---

Load the `misty-eval` and `misty-memory` skills.

1. If there are eval runs, read `misty-eval report --failures`. Otherwise, review this session: where did the user have to correct you, or where did a check fail?
2. For each failure, name the general mistake behind it, not the task-specific fix (skipped part of the request, did not run the code, fixed the symptom, broke an existing test, ignored an instruction, guessed an API).
3. Merge duplicates and save each lesson with `misty_remember` (kind `lesson`, scope `global`) as one short instruction to your future self.
4. Report the lessons you saved (one line each) and which tasks to re-run to confirm the improvement.

Focus: $ARGUMENTS
