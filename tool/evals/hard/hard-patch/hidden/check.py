import difflib, os, random, sys
sys.path.insert(0, os.path.abspath(sys.argv[1]))
from patcher import PatchError, apply_patch
problems = []


def expect(what, text, patch, want):
    try:
        got = apply_patch(text, patch)
    except Exception as error:
        got = error
    if isinstance(want, int):
        if not isinstance(got, PatchError) or getattr(got, "hunk", None) != want:
            problems.append(f"{what}: got {got!r}, expected PatchError for hunk {want}")
    elif got != want:
        problems.append(f"{what}: got {got!r}, expected {want!r}")


if not issubclass(PatchError, ValueError):
    problems.append("PatchError is not a ValueError")
abc = "a\nb\nc\nd\ne\n"
expect("a change", abc, "--- x\n+++ x\n@@ -2,3 +2,3 @@ def f():\n b\n-c\n+C\n d\n", "a\nb\nC\nd\ne\n")
expect("git's header lines", abc, "diff --git a/x b/x\nindex 1..2 100644\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+A\n", "A\nb\nc\nd\ne\n")
expect("inserted after a line", abc, "@@ -2,0 +3 @@\n+new\n", "a\nb\nnew\nc\nd\ne\n")
expect("inserted at the top", abc, "@@ -0,0 +1,2 @@\n+1\n+2\n", "1\n2\n" + abc)
expect("a new file", "", "--- /dev/null\n+++ b/x\n@@ -0,0 +1,2 @@\n+1\n+2\n", "1\n2\n")
expect("everything removed", "a\nb\n", "@@ -1,2 +0,0 @@\n-a\n-b\n", "")
expect("a line that looks like a header", "x\n-- old\ny\n", "--- f\n+++ f\n@@ -1,3 +1,3 @@\n x\n--- old\n+++ new\n y\n", "x\n++ new\ny\n")
expect("a stripped empty line", "a\n\nb\n", "@@ -1,3 +1,3 @@\n a\n\n-b\n+B\n", "a\n\nB\n")
expect("two hunks", abc, "@@ -1,2 +1,3 @@\n a\n+x\n b\n@@ -4,2 +5,1 @@\n d\n-e\n", "a\nx\nb\nc\nd\n")
expect("a newline is added", "a\nb", "@@ -1,2 +1,2 @@\n a\n-b\n\\ No newline at end of file\n+b\n", "a\nb\n")
expect("a newline is removed", "a\nb\n", "@@ -1,2 +1,2 @@\n a\n-b\n+b\n\\ No newline at end of file\n", "a\nb")
expect("no newline on both sides", "a\nb", "@@ -1,2 +1,2 @@\n-a\n+A\n b\n\\ No newline at end of file\n", "A\nb")
expect("the missing newline matters", "a\nb", "@@ -1,2 +1,2 @@\n-a\n+A\n b\n", 1)
expect("moved down", "0\n0\n" + abc, "@@ -2,2 +2,2 @@\n b\n-c\n+C\n", "0\n0\na\nb\nC\nd\ne\n")
expect("nearest place", "x\n1\nx\n2\n3\n4\nx\n", "@@ -4,1 +4,1 @@\n-x\n+y\n", "x\n1\ny\n2\n3\n4\nx\n")
expect("the earlier of two", "x\n1\n2\n3\nx\n", "@@ -3 +3 @@\n-x\n+y\n", "y\n1\n2\n3\nx\n")
expect("not before the previous hunk", "x\na\nb\nc\nc2\nc3\nx\n", "@@ -2 +2 @@\n-a\n+A\n@@ -3 +3 @@\n-x\n+y\n", "x\nA\nb\nc\nc2\nc3\ny\n")
expect("the offset carries over", "p\np\np\na\nx\nb\nx\nc\nx\n", "@@ -1 +1 @@\n-a\n+A\n@@ -4 +4 @@\n-x\n+y\n", "p\np\np\nA\nx\nb\ny\nc\nx\n")
expect("the offset counts for insertions", "p\na\nb\nc\n", "@@ -1 +1 @@\n-a\n+A\n@@ -2,0 +3 @@\n+n\n", "p\nA\nb\nn\nc\n")
expect("an insertion past the end", "a\n", "@@ -5,0 +6 @@\n+n\n", 1)
expect("a hunk that fits nowhere", abc, "@@ -1 +1 @@\n-a\n+A\n@@ -3 +3 @@\n-zzz\n+C\n", 2)
expect("a short hunk", abc, "@@ -1,3 +1,3 @@\n a\n-b\n+B\n", 1)
expect("a strange line", abc, "@@ -1,2 +1,2 @@\n a\n*b\n", 1)
expect("no hunks", abc, "diff --git a/x b/x\nold mode 100644\n", abc)
expect("an empty patch", abc, "", abc)
expect("windows lines", "a\r\nb\r\n", "@@ -1,2 +1,2 @@\n a\r\n-b\r\n+B\r\n", "a\r\nB\r\n")
expect("a missing \\r does not match", "a\r\nb\r\n", "@@ -1,2 +1,2 @@\n a\n-b\n+B\n", 1)
expect("a form feed is no line end", "a\fb\nc\n", "@@ -2 +2 @@\n-c\n+C\n", "a\fb\nC\n")

rng = random.Random(7)
wrong = 0
for _ in range(600):
    a = [rng.choice(["a", "b", "", "-- c", "++ d", "@@ -1 +1 @@"]) + "\n" for _ in range(rng.randrange(0, 14))]
    b = [line for line in a if rng.random() > 0.2]
    for _ in range(rng.randrange(0, 4)):
        b.insert(rng.randint(0, len(b)), rng.choice(["new", "", "a", "-- z"]) + "\n")
    if a and rng.random() < 0.3 and a[-1] != "\n":
        a[-1] = a[-1][:-1]
    if b and rng.random() < 0.3 and b[-1] != "\n":
        b[-1] = b[-1][:-1]
    if any(not line.endswith("\n") for line in a[:-1] + b[:-1]):
        continue
    patch = "".join(l if l.endswith("\n") else l + "\n\\ No newline at end of file\n" for l in difflib.unified_diff(a, b, "x", "y", n=rng.randrange(0, 4)))
    try:
        if apply_patch("".join(a), patch) != "".join(b):
            wrong += 1
    except Exception:
        wrong += 1
if wrong:
    problems.append(f"{wrong} of 600 random diffs are applied wrongly")
if problems:
    print("\n".join(problems[:12])); sys.exit(1)
print("ok")
