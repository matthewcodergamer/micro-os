---
name: misty-research
description: Use whenever the answer depends on facts outside this repository - library APIs, CLI flags, config keys, versions, error messages, prices, current products or news. Finds primary sources, checks dates and versions, and cross-checks before trusting anything.
license: MIT
---

# Research like an expert

## 1. Local and project first (fast and free)
- `<tool> --help`, `man <tool>`, `npm view <pkg> version`, `pip show <pkg>`, the installed source in `node_modules/<pkg>/` or `site-packages/`.
- How does this codebase already use the library? Copy those patterns.

## 2. Search the web well
- Use `websearch`. Start short (2-5 words), then narrow. Every new query must change the wording or the angle: the official name, the exact error text in quotes, the version number, `site:github.com`, "changelog", "release notes", "migration".
- When a question has several parts, search each part separately, in the same step.
- Prefer primary sources: official docs, the project's GitHub (README, releases, issues, source at the matching tag), standards, papers. Forums and blogs are leads, not proof.

## 3. Read the source, not the snippet
- Open promising results with `webfetch` and read the relevant section.
- Check the date and the version. In fast-moving tools, last year's answer can be wrong today.
- The installed version is the truth. If the docs and the installed version disagree, trust a small experiment: run a two-line test.

## 4. Decide carefully
- Two independent sources that agree beat one confident source.
- When several answers fit, test each against the most specific fact you have (the exact version, platform or error) instead of collecting more support for your favourite.
- Never invent flags, functions, config keys, URLs or numbers. Say "I could not confirm X".

## 5. Report
- The answer first, then the key facts with links (and dates when they matter), then what is still uncertain.
- Summarize in your own words; quote only short, essential phrases.
