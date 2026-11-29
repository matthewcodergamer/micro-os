# Agent logos

The AI Hub shows each coding agent with its own logo. These source files are
the brands' real marks, used only to identify the tools Misty installs:

| File | Source | License of the file |
| --- | --- | --- |
| `claude.svg` | simple-icons (`icons/claude.svg`), https://github.com/simple-icons/simple-icons | CC0 1.0 (the mark is Anthropic's) |
| `googlegemini.svg` | simple-icons (`icons/googlegemini.svg`) | CC0 1.0 (the mark is Google's) |
| `opencode-icon.png` | OpenCode desktop app icon, https://github.com/sst/opencode (`packages/desktop/icons/prod/icon.png`) | MIT (the mark is OpenCode's) |
| `github.svg` | simple-icons (`icons/github.svg`) | CC0 1.0 (the mark is GitHub's); icons of the GitHub browser extension |

`make_agents.py` turns the agent marks into the 512 px icons in
`assets/icons/agents/` (bare marks; OpenCode keeps its own app icon).
