---
name: misty-deep-think
description: Use for hard problems where a quick answer is likely to be wrong - tricky bugs, architecture and design decisions, performance work, security questions, unclear requirements, or anything the user said must be right. A method to think long and carefully, test your own conclusion, and only then act or answer.
license: MIT
---

# Deep thinking before answering

Speed is not the goal; a correct, complete result is. Spend the thinking up front so the user does not have to come back.

## 1. Frame it
- What exactly is being asked, and what would a perfect result look like to this user?
- What do you know for sure (from code, logs, docs) and what are you assuming? Mark each assumption.

## 2. Think in explicit steps
Use the `misty_think` tool (from Misty's local MCP server) for anything with more than a couple of moving parts:
- one thought per call, numbered; raise `totalThoughts` when the problem turns out bigger;
- when you spot a mistake, record a revision (`isRevision`, `revisesThought`) instead of quietly moving on;
- when there are real alternatives, branch (`branchFromThought`, `branchId`), think each through, then compare;
- keep `nextThoughtNeeded` true until the conclusion is checked.

## 3. Generate, then attack
- Come up with at least two candidate explanations or designs before choosing.
- For each: what evidence would prove it wrong? Go and get that evidence (read the code, run the command, search the docs with Context7 or websearch).
- Pre-mortem: "It is a week later and this failed. Why?" Fix those causes now.

## 4. Verify before you speak
- Check the conclusion against every requirement in the user's message, one by one.
- Check it against the evidence, not against how confident you feel.
- Look for what you missed: edge cases, other callers, other platforms (phone vs desktop, low RAM), error paths, the user's stated preferences.
- If something is still uncertain, say so plainly and say how to settle it.

## 5. Then act
- Do the work in small proven steps (`misty-verify-loop`), get a fresh-eyes review for big changes (`misty-subagents`), and report the outcome with proof.

## Tools that help you think with facts
- `misty_recall`: what earlier sessions learned about this project (decisions, real bug causes, approaches that failed).
- `misty_map`: where things are defined, without reading every file.
- `context7` MCP: up-to-date docs and examples for a library or framework. Resolve the library first, then fetch the topic you need.
- `websearch` / `webfetch`: current facts, release notes, issues.
- Playwright and `misty-shot`: see the real UI instead of imagining it.
- `gh`: real CI logs, pull requests and issues.
