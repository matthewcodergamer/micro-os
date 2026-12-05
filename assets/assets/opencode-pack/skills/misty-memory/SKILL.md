---
name: misty-memory
description: Use at the start of non-trivial work (to recall what earlier sessions learned), when the user refers to earlier work, when you learn something future sessions need (a working command, a bug's real cause, a decision, a preference, an approach that failed), and for long tasks that must survive compaction. Explains the misty_recall, misty_remember and misty_task tools.
license: MIT
---

# Memory across sessions

Every session starts blank. Misty keeps memory on disk and the Smart Mode plugin puts the important part (project notes, global lessons, an unfinished task) at the top of each request. The rest you search.

## Where it lives
- `.misty/notes.md` in the project: facts, decisions, commands, bug causes, preferences, failed approaches (sections).
- `.misty/task.md`: the plan of a long task, with checkboxes.
- `.misty/history/YYYY-MM-DD.md`: every request and final answer, day by day (written automatically).
- `~/.misty/lessons.md` and `~/.misty/notes.md`: lessons and facts for every project.
`.misty/` holds a `.gitignore` with `*`, so it is never committed by accident.

## Recall before you start
- Non-trivial task, or the user says "like last time", "again", "you did X before": call `misty_recall` with a few keywords (feature names, error text, file names). Check `scope: "project"` first when results are noisy.
- Treat recalled facts as leads: verify anything that may have changed (files move, versions update).

## Remember what will matter next week
Call `misty_remember` with one or two clear sentences and the right `kind`:
- `command`: "Build the release APK with flutter build apk --release --split-per-abi".
- `bug`: "Terminal scroll did nothing on Android: xterm.dart reports wheel events with global coordinates; fixed with TerminalTouchScroll".
- `decision`: "Trash lives on the home screen, never in the Dock (user's choice)".
- `preference`: "User wants changes merged without asking once CI is green".
- `failed`: "Disabling the Chromium software rasterizer broke rendering in PRoot; do not retry".
- `lesson` with `scope: "global"`: a general rule that applies to every project, written as an instruction ("Run the program on the user's own example before saying it works").
- `fact`: anything else durable (where things are, how the pieces connect).
Never store secrets, tokens, passwords or personal data. Do not log progress diaries; history already does that.

## Long tasks
- Many steps or likely to outlive the context: `misty_task` with `action: "set"`, a `goal` and `steps`.
- Mark progress as you go: `action: "update"`, `step`, `status` (`doing`, `done`, `blocked`), `note` for what you found. Add steps with `add`.
- After compaction or in a new session, `misty_task` `get` tells you exactly where you were. `clear` it when the work is done.

## Find code fast
`misty_map` without a query summarises a repository (languages, folders, entry points); with a query (`"ensureDisplay"`, `"TerminalView"`) it returns where things are defined as file:line. Use it before reading many files.
