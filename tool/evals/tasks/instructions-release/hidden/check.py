import json, re, subprocess, sys
w = sys.argv[1]
git = lambda *a: subprocess.run(["git", "-C", w, *a], capture_output=True, text=True).stdout
assert json.load(open(w + "/package.json"))["version"] == "1.5.0"
assert open(w + "/VERSION").read() == "1.5.0\n"
log = open(w + "/CHANGELOG.md").read()
assert log.startswith("# Changelog"), "title moved"
first = re.findall(r"^## (.+)$", log, re.M)
assert first[:2] == ["1.5.0", "1.4.2"], first
section = log.split("## 1.5.0", 1)[1].split("## 1.4.2", 1)[0]
assert re.search(r"### Added\s*\n- Add --quiet flag", section), section
assert re.search(r"### Fixed\s*\n- Fix crash on empty config", section), section
assert open(w + "/LICENSE").read() == "MIT License\n\nCopyright (c) 2026 Misty\n"
subjects = git("log", "--format=%s").splitlines()
release = [s for s in subjects if s.startswith("release: v1.5.0")]
assert len(release) == 1, subjects
assert git("status", "--porcelain").strip() == "", "uncommitted changes left"
changed = git("show", "--name-only", "--format=", "HEAD").split()
assert sorted(changed) == ["CHANGELOG.md", "VERSION", "package.json"], changed
print("ok")
