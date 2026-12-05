#!/usr/bin/env python3
"""Proves every Eval Lab task is fair: its hidden check FAILS on the starting
repo and PASSES once the reference solution is applied. CI runs this so a
broken task can never reach the suite.

usage: validate.py [TASK_ID ...]
"""
import json, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TASKS = os.path.join(HERE, "tasks")


def git(work, *args):
    subprocess.run(["git", "-C", work, *args], check=True, capture_output=True,
                   env={**os.environ, "GIT_AUTHOR_NAME": "Misty", "GIT_AUTHOR_EMAIL": "eval@misty.local",
                        "GIT_COMMITTER_NAME": "Misty", "GIT_COMMITTER_EMAIL": "eval@misty.local"})


def prepare(task_dir, scratch):
    work = os.path.join(scratch, "work")
    shutil.copytree(os.path.join(task_dir, "repo"), work, copy_function=shutil.copy)
    git(work, "init", "-q", "-b", "main")
    git(work, "add", "-A")
    git(work, "commit", "-q", "-m", "start")
    hidden = os.path.join(scratch, "hidden")
    shutil.copytree(os.path.join(task_dir, "hidden"), hidden)
    return work, hidden


def check(hidden, work, timeout):
    try:
        r = subprocess.run(["bash", os.path.join(hidden, "check.sh"), work], capture_output=True,
                           text=True, timeout=timeout)
        return r.returncode == 0, (r.stdout + r.stderr).strip()[-600:]
    except subprocess.TimeoutExpired:
        return False, "check timed out"


def validate(task_id):
    task_dir = os.path.join(TASKS, task_id)
    meta = json.load(open(os.path.join(task_dir, "task.json")))
    with tempfile.TemporaryDirectory(prefix=f"misty-eval-{task_id}-") as scratch:
        work, hidden = prepare(task_dir, scratch)
        passed, out = check(hidden, work, 120)
        if passed:
            return f"check passes on the untouched repo:\n{out}"
        # shutil.copy (not copy2) gives fresh mtimes so git notices same-size edits
        shutil.copytree(os.path.join(task_dir, "solution"), work, dirs_exist_ok=True, copy_function=shutil.copy)
        for rel in meta.get("solution_delete", []):
            os.remove(os.path.join(work, rel))
        if meta.get("solution_commit"):
            git(work, "add", "-A")
            git(work, "commit", "-q", "-m", meta["solution_commit"])
        passed, out = check(hidden, work, 120)
        if not passed:
            return f"check fails with the reference solution:\n{out}"
    return None


def main():
    ids = sys.argv[1:] or sorted(os.listdir(TASKS))
    bad = 0
    for task_id in ids:
        problem = validate(task_id)
        print(("FAIL " if problem else "ok   ") + task_id)
        if problem:
            bad += 1
            print("     " + problem.replace("\n", "\n     "))
    print(f"{len(ids) - bad}/{len(ids)} tasks valid")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
