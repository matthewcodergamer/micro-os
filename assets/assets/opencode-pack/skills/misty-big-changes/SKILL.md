---
name: misty-big-changes
description: Use for features or refactors that touch many files or take many steps. Keeps the project working at every step and the work easy to review.
license: MIT
---

# Large changes, safely

1. **Design note first**: in a few lines, write the approach, the files involved, and the order of steps. Mention the alternatives you rejected and why.
2. **Slice it**: split the work into steps that each leave the project building and its tests passing. Typical order: types/interfaces, core logic with tests, wiring, UI, cleanup.
3. **One slice at a time**: implement, verify (`misty-verify-loop`), commit. Never stack several unverified slices.
4. **Keep old paths working** until the new path is proven, then remove the old one in its own step.
5. **Track progress** in the todo list so you can resume after an interruption.
6. **Final pass**: full test/build, self-review the whole diff (`misty-code-review`), update docs or README if behaviour changed.
