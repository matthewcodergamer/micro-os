---
name: misty-memory
description: Use at the start of work in a project (to read its notes) and whenever you learn something future sessions will need - a working build or test command, a gotcha, a decision or preference the user stated. Keeps a short project memory in .misty/notes.md.
license: MIT
---

# Project memory

Each session starts with no memory of the last one. A short notes file fixes that.

## Read
- At the start of work in a repository, if `.misty/notes.md` exists, read it before doing anything else.

## Write
Append one dated line when you learn something that will still matter next week:
- A command that works: `- 2026-11-30: build with flutter build apk --release --target-platform android-arm64`
- A gotcha: `- 2026-11-30: tests need FLUTTER_TEST_FONTS=1 or the goldens differ`
- A decision or preference the user stated: `- 2026-11-30: user wants no Trash in the Dock; Trash lives on the home screen`
- Where things are: `- 2026-11-30: terminal gestures live in lib/ui/terminal_touch_scroll.dart`

```bash
mkdir -p .misty && printf -- '- %s: %s\n' "$(date +%F)" "what you learned" >> .misty/notes.md
```

## Rules
- Keep it short: one line per fact, no logs, no task diaries. Update or delete lines that become wrong.
- Never store secrets, tokens or personal data.
- `.misty/` belongs to the user's machine. Do not commit it unless they ask; add it to `.gitignore` if git shows it.
