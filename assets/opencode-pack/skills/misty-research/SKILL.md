---
name: misty-research
description: Use before relying on an unfamiliar library, CLI, API, file format or version-specific behaviour. Verifies facts from docs, help output or source instead of guessing.
license: MIT
---

# Look it up, don't guess

1. **Local first** (fast, free): `<tool> --help`, `man <tool>`, `pip show <pkg>`, `npm view <pkg> version`, reading the installed package source (`python3 -c "import x, inspect; print(inspect.getsourcefile(x))"`, `node_modules/<pkg>/`).
2. **Project first**: how does this codebase already use the library? Copy those patterns.
3. **Official docs** next: the project's own documentation or repository README, for the version you have installed.
4. **Confirm the version**: APIs change between versions. Check the installed version before using an example.
5. **Try it small**: run a two-line experiment before building on an assumption.

## Rules

- Never invent function names, flags, config keys or endpoints. If you cannot confirm one, say so.
- When you use the browser tool for web pages, prefer official sources over blog posts and forums.
- Note in your answer where a non-obvious fact came from.
