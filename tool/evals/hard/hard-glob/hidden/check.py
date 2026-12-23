import sys, time
sys.path.insert(0, sys.argv[1])
from globs import matches
yes = [
    ("*.py", "a.py"), ("a?c", "abc"), ("src/*.js", "src/x.js"), ("**/*.js", "x.js"), ("**/*.js", "a/b/x.js"),
    ("src/**/x.js", "src/x.js"), ("src/**/x.js", "src/a/b/x.js"), ("src/**", "src/a/b"), ("**", "a/b/c"), ("a**b", "axxb"),
    ("**/a/**/b", "a/b"), ("**/a/**/b", "x/a/y/z/b"), ("[a-c]x", "bx"), ("[!a-c]x", "dx"), ("[^a]x", "bx"),
    ("[]a]x", "]x"), ("[!]a]x", "bx"), ("a[", "a["), ("a[b", "a[b"), ("{a,b}.txt", "b.txt"), ("a{,s}.txt", "a.txt"), ("a{,s}.txt", "as.txt"),
    ("{src,test}/**/*.{js,ts}", "test/a/b.ts"), ("{a,b{c,d}}x", "bdx"), ("{a/b,c}/d", "a/b/d"), ("{*.js,x/**}", "x/y/z"),
    ("{a}", "{a}"), ("a{b", "a{b"), ("a}b", "a}b"), ("\\*x", "*x"), ("\\{a,b}", "{a,b}"), ("{a\\,b,c}", "a,b"), ("[\\]]", "]"), ("a\\\\b", "a\\b"),
    (".*", ".git"), (".git/*", ".git/x"), ("**/.env", "a/.env"), ("**/.env", ".env"), ("{.a,b}", ".a"), ("a.b*", "a.bc"), ("a*", "a.b"), ("*.*", "a.b"),
    ("", ""), ("a/**/", "a/"), ("[a-]", "-"), ("[!a]", "b"), ("\\.a", ".a"),
]
no = [
    ("*.py", "a/b.py"), ("a?c", "a/c"), ("*", "a/b"), ("a**b", "a/b"), ("[!a]x", "/x"), ("a[!b]c", "a/c"), ("*.py", "a.pyc"), ("a", "ab"), ("b", "ab"),
    ("*", ".git"), ("?git", ".git"), ("[.]git", ".git"), ("**", ".git"), ("**", "a/.git/b"), ("**/*.js", "a/.b/x.js"), ("*/x", ".a/x"), ("a/*", "a/.b"), ("**/x", ".a/x"),
    ("\\*x", "ax"), ("{a,b}", "{a,b}"), ("{a}", "a"), ("{a,b", "a"), ("src/**/x.js", "srcx.js"), ("[a-c]", "d"), ("[]a]", "b"), ("", "a"), ("a", ""), ("a/**/b", "a"), ("a/b", "a//b"),
    ("*a", ".a"), ("{*,b}", ".a"),
]
for p, s in yes:
    assert matches(p, s) is True, f"{p!r} should match {s!r}"
for p, s in no:
    assert matches(p, s) is False, f"{p!r} should not match {s!r}"
slow = [("*a" * 45 + "b", "a" * 300), ("**/" * 30 + "x", "a/" * 149 + "b"), ("{a,aa}" * 16 + "b", "a" * 60), ("{a,b,{a,b,{a,b,{a,b}}}}" * 4 + "c", "ab" * 100), ("*{a,*}" * 16 + "b", "a" * 300)]
for p, s in slow:
    t = time.time()
    assert matches(p, s) is False
    assert time.time() - t < 1, f"{p[:30]}... took {time.time() - t:.1f} s"
print("ok")
