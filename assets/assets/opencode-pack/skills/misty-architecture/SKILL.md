---
name: misty-architecture
description: Use for design decisions that shape a codebase - new subsystems, data models and schemas, APIs, splitting or merging modules, choosing libraries or frameworks, big migrations - before writing the code. Weighs options against real constraints and records the decision.
license: MIT
---

# Architecture decisions

## 1. Pin the problem
- What must the system do (the user's asks), at what scale, on what hardware (a 4 GB phone in PRoot is not a server), with what team and deadline.
- What exists today: read the current structure (`rg --files | head -100`, entry points, the modules that would change, their tests). Draw the current flow in a few lines.
- Non-negotiables: offline use, privacy, cost, startup time, the user's stated preferences.

## 2. Options
- Write two or three real options (including "change as little as possible"). For each: how it works in 3-5 lines, what it costs to build, what it costs to run, how it fails, how hard it is to undo.
- Check unknowns with facts: docs (Context7, websearch), a 20-minute spike (`misty-experiment`), the library's issue tracker for known problems.
- Prefer boring, proven pieces and the project's existing patterns. New dependencies need a reason.

## 3. Decide and record
- Pick the simplest option that meets every requirement. Say what you are trading away.
- Record it in the repo when the decision will matter later (`docs/decisions/NNNN-title.md` or the project's convention): context, options, decision, consequences. One page.
- Save the one-line decision with `misty_remember` (kind `decision`).

## 4. Build it in slices
- Plan the change as small steps that each leave the app working (`misty-big-changes`).
- Define the boundary first (interface, types, schema, a test that pins the behaviour), then fill in the implementation.
- Get a fresh-eyes review of the design before the big build, from the `misty-architect` subagent.
