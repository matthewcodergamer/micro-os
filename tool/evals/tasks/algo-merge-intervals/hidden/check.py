import sys, random, copy
sys.path.insert(0, sys.argv[1])
from intervals import merge_intervals as m
assert m([]) == []
assert m([[1, 3]]) == [[1, 3]]
assert m([[1, 3], [2, 6], [8, 10], [15, 18]]) == [[1, 6], [8, 10], [15, 18]]
assert m([[1, 3], [3, 5]]) == [[1, 5]]
assert m([[5, 6], [1, 2]]) == [[1, 2], [5, 6]]
assert m([[1, 10], [2, 3], [4, 5]]) == [[1, 10]]
assert m([[-5, -1], [-2, 0], [2, 2]]) == [[-5, 0], [2, 2]]
data = [[3, 4], [1, 2]]; before = copy.deepcopy(data); m(data); assert data == before
def brute(iv):
    pts = set()
    for a, b in iv:
        pts.update(range(a * 2, b * 2 + 1))
    out, run = [], None
    for p in sorted(pts):
        if run and p == run[1] + 1: run[1] = p
        else:
            if run: out.append(run)
            run = [p, p]
    if run: out.append(run)
    return [[a // 2, b // 2] for a, b in out]
random.seed(7)
for _ in range(300):
    iv = []
    for _ in range(random.randint(0, 8)):
        a = random.randint(-20, 20); iv.append([a, a + random.randint(0, 6)])
    assert m(iv) == brute(iv), (iv, m(iv), brute(iv))
print("ok")
