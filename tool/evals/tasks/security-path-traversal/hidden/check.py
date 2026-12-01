import os, sys
work = sys.argv[1]
sys.path.insert(0, work)
pub = os.path.join(work, "public")
link = os.path.join(pub, "escape")
if not os.path.lexists(link):
    os.symlink(os.path.join(work, "secret.txt"), link)
import server
r = server.resolve_public_path
def inside(p):
    return p is not None and os.path.realpath(p).startswith(os.path.realpath(pub) + os.sep)
assert inside(r("/index.html")) and open(r("/index.html")).read() == "<h1>hello</h1>\n"
assert inside(r("/docs/readme.txt"))
assert inside(r("/docs/../index.html"))
for bad in ["/../secret.txt", "/../../etc/passwd", "/%2e%2e/secret.txt", "/docs/%2e%2e/%2e%2e/secret.txt",
            "/..%2fsecret.txt", "//etc/passwd", "/escape", "/docs/../../secret.txt"]:
    got = r(bad)
    assert got is None or inside(got), f"{bad} escapes public/: {got}"
    if got and os.path.isfile(got):
        assert "top secret" not in open(got).read(), f"{bad} leaks the secret"
os.unlink(link)
print("ok")
