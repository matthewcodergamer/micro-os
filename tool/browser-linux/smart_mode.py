#!/usr/bin/env python3
"""Puts Smart Mode on the browser edition's Linux disk.

    smart_mode.py OUT     -> OUT/root/.config/opencode/{AGENTS.md,plugins,skills,...}

The same rules, plugin and skills as on Android, without what this small
emulated computer has no room for (the MCP servers) or cannot do (screenshots,
the phone's storage, Flutter).
"""
import re
import sys
from pathlib import Path

PACK = Path(__file__).resolve().parents[2] / "assets" / "opencode-pack"
SKILLS = """misty-think misty-plan-first misty-verify-loop misty-tdd misty-debugging misty-unstick
misty-code-review misty-big-changes misty-performance misty-security misty-research
misty-architecture misty-experiment misty-context-economy""".split()
AGENTS = ["misty-reviewer"]
COMMANDS = ["fresh-eyes"]

HERE = """### This computer
- You run in a small emulated Alpine Linux (x86_64) inside a browser tab: starting a program takes seconds and memory is tight. Prefer few, small steps; put several checks into one script.
- Work in ~/Misty/Projects: only files under ~/Misty are kept and shown in the user's Finder.
- Python 3, Node 20, git and ripgrep are here; install others with `apk add`. There is no desktop, sudo or browser: say what you could not look at.
"""
MEMORY = """### Memory
- What earlier sessions saved appears at the top of the request when there is some. Older ones: `rg WORD .misty/history`.
- Save what a future session needs as a line in `.misty/notes.md`: a working build command, a bug's real cause, a stated preference, a failed approach.
"""


def rules(text):
    parts = re.split(r"(?m)^(?=### )", text)
    intro, sections = parts[0], {part.split("\n", 1)[0][4:].strip(): part for part in parts[1:]}
    intro = re.sub(r"You are a senior engineer working[^.]*\.", "You are a senior engineer working in Misty OS on the user's phone.", intro, count=1)
    if "Android" in intro:
        raise SystemExit("AGENTS.md begins differently now: adapt smart_mode.py")
    for gone in ("Memory", "Phone toolbox"):
        del sections[gone]
    body = "".join(part.rstrip("\n") + "\n\n" for part in sections.values())
    # Lines about tools that are not here.
    body = "\n".join(line for line in body.split("\n") if not re.search(r"misty-show|misty-git-github", line))
    body = body.replace("the source, context7 or webfetch", "the source, websearch or webfetch")
    return intro + HERE + "\n" + body.rstrip("\n") + "\n\n" + MEMORY


def main(out):
    target = Path(out) / "root" / ".config" / "opencode"
    target.mkdir(parents=True, exist_ok=True)
    text = rules((PACK / "AGENTS.md").read_text(encoding="utf-8"))
    (target / "AGENTS.md").write_text(text, encoding="utf-8")
    files = ["plugins/misty-smart-mode.js"]
    files += [f"skills/{name}/SKILL.md" for name in SKILLS]
    files += [f"agents/{name}.md" for name in AGENTS] + [f"commands/{name}.md" for name in COMMANDS]
    for name in files:
        (target / name).parent.mkdir(parents=True, exist_ok=True)
        text_of = (PACK / name).read_text(encoding="utf-8")
        if name.endswith(".md"):
            text_of = re.sub(r"with `misty_remember` \(kind `\w+`\)", "in `.misty/notes.md`", text_of)
            text_of = re.sub(r", show it with `misty-show` \(`misty-screenshots`\)", "", text_of)
            left = re.search(r"misty_\w+|misty-sho[wt]|playwright_", text_of)
            if left:
                raise SystemExit(f"{name} mentions {left[0]}, which the browser edition does not have")
        (target / name).write_text(text_of, encoding="utf-8")
    print(f"Smart Mode for the browser: {len(files) + 1} files, {len(text)} characters of rules")


if __name__ == "__main__":
    main(sys.argv[1])
