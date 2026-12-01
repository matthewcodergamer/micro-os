#!/usr/bin/env python3
"""Packs tool/evals/tasks into assets/opencode-pack/evals/suite.json, the task
collection that ships with Smart Mode. Reference solutions stay out of it, and
the hidden checks are gzip+base64 packed so the agent cannot find the answers
with a quick grep. Run make_tasks.py first.

usage: build_suite.py [--check]   (--check fails if suite.json is out of date)
"""
import base64, gzip, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TASKS = os.path.join(HERE, "tasks")
OUT = os.path.join(HERE, "..", "..", "assets", "opencode-pack", "evals", "suite.json")


def read_tree(base):
    files = {}
    for root, _, names in os.walk(base):
        for name in sorted(names):
            full = os.path.join(root, name)
            files[os.path.relpath(full, base)] = open(full, encoding="utf-8").read()
    return dict(sorted(files.items()))


def build():
    tasks = []
    for task_id in sorted(os.listdir(TASKS)):
        base = os.path.join(TASKS, task_id)
        meta = json.load(open(os.path.join(base, "task.json")))
        hidden = json.dumps(read_tree(os.path.join(base, "hidden")), sort_keys=True).encode()
        tasks.append({
            "id": meta["id"], "title": meta["title"], "category": meta["category"],
            "prompt": meta["prompt"], "timeout": meta["timeout"],
            "repo": read_tree(os.path.join(base, "repo")),
            # mtime=0 keeps the output identical between builds.
            "hidden": base64.b64encode(gzip.compress(hidden, mtime=0)).decode(),
        })
    return json.dumps({"version": 1, "tasks": tasks}, indent=1, sort_keys=False) + "\n"


def main():
    text = build()
    if "--check" in sys.argv:
        current = open(OUT).read() if os.path.exists(OUT) else ""
        if current != text:
            sys.exit("suite.json is out of date: run tool/evals/make_tasks.py && tool/evals/build_suite.py")
        print("suite.json is up to date")
        return
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    open(OUT, "w").write(text)
    print(f"wrote {os.path.normpath(OUT)} ({len(text) // 1024} KB, {len(json.loads(text)['tasks'])} tasks)")


if __name__ == "__main__":
    main()
