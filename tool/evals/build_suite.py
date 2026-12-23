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


def pack(data):
    """gzip + base64 with every header byte pinned.

    mtime=0 already fixes the timestamp, but zlib also writes the build
    platform's OS code into byte 9 (Unix on CI, unknown on Python 3.11), so the
    same task packed on two machines produced different files and --check
    failed with no task changed. Pin the OS byte to unknown (255).
    """
    raw = bytearray(gzip.compress(data, mtime=0))
    if len(raw) > 9:
        raw[9] = 255
    return base64.b64encode(bytes(raw)).decode()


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
            "hidden": pack(hidden),
        })
    return json.dumps({"version": 1, "tasks": tasks}, indent=1, sort_keys=False) + "\n"


def unpacked(text):
    """The suite with its hidden checks unpacked. Two versions of zlib pack the
    same files into different bytes, so only the contents can be compared."""
    suite = json.loads(text)
    for task in suite["tasks"]:
        task["hidden"] = json.loads(gzip.decompress(base64.b64decode(task["hidden"])))
    return suite


def main():
    text = build()
    if "--check" in sys.argv:
        current = open(OUT).read() if os.path.exists(OUT) else ""
        if not current or unpacked(current) != unpacked(text):
            sys.exit("suite.json is out of date: run tool/evals/make_tasks.py && tool/evals/build_suite.py")
        print("suite.json is up to date")
        return
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    open(OUT, "w").write(text)
    print(f"wrote {os.path.normpath(OUT)} ({len(text) // 1024} KB, {len(json.loads(text)['tasks'])} tasks)")


if __name__ == "__main__":
    main()
