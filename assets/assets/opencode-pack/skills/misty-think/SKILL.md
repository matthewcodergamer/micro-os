---
name: misty-think
description: Use at the start of any long, vague, voice-dictated or many-part request, or whenever you are unsure what the user really wants. Turns the message into an exact checklist of asks, constraints and proofs before work starts.
license: MIT
---

# Understand the request before working

1. **Read it all.** List every request as a numbered item, close to the user's words. Add the implied ones: "like macOS" means matching the real thing's details; "make it work on my phone" means checking it under the phone's limits (RAM, screen, touch).
2. **Fix voice slips by meaning.** Dictated messages swap similar-sounding words ("Claude idea" for "cloud idea", "Flask" for "Flash", "scalar" for "skill"). Choose the reading that fits the project, and mention it when it changes the work.
3. **Find the goal behind the words.** Ask yourself why they want it. "An icon in the toolbar" may really mean "one tap to reach GitHub". Deliver the goal, not only the literal words.
4. **Constraints.** Platform, memory, cost, style, things they said not to do, and the repository's own rules (AGENTS.md, README, CI config).
5. **Done means proven.** For each ask, note how you will prove it: a test, a build, a command's output, a screenshot you looked at.
6. **Unknowns.** Look up what you can yourself (code, docs, web). Ask the user only for what only they know, or when a wrong guess would be expensive or hard to undo. One precise question beats five vague ones.
7. **Match effort to the task.** A one-line fix needs no ceremony. A many-part request needs a todo list, the riskiest part first, and a final check against this list.

At the end, come back to the list. Tick every item, or say plainly which one is unfinished and why.

## Example

User (dictated): "make the trash look better and you don't have to add it to the dock just put it on the home screen and anything dragged in it gets deleted"

Checklist:
1. Redesign the Trash icon (compare with the reference, screenshot before and after).
2. Do NOT add Trash to the Dock (an explicit "no").
3. Put Trash on the home screen and desktop.
4. Dragging any item onto it deletes it (moves it to Trash), proven by a test.
