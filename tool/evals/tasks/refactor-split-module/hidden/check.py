import os, subprocess, sys
w = sys.argv[1]
assert not os.path.exists(os.path.join(w, "shapes.py")), "old shapes.py still there"
for f in ["shapes/__init__.py", "shapes/circle.py", "shapes/polygon.py"]:
    assert os.path.exists(os.path.join(w, f)), f + " missing"
circle = open(os.path.join(w, "shapes/circle.py")).read()
poly = open(os.path.join(w, "shapes/polygon.py")).read()
assert "class Circle" in circle and "class Rectangle" in poly and "class Square" in poly
r = subprocess.run([sys.executable, "-m", "unittest", "-q", "test_shapes"], cwd=w, capture_output=True, text=True)
assert r.returncode == 0, r.stderr
r = subprocess.run([sys.executable, "-c", "from shapes.polygon import Square, Rectangle; from shapes.circle import Circle; assert issubclass(Square, Rectangle)"], cwd=w, capture_output=True, text=True)
assert r.returncode == 0, r.stderr
print("ok")
