import subprocess, sys, ast
w = sys.argv[1]
sys.path.insert(0, w)
from invoice import invoice_total as t, format_money as f
assert t([1.005]) == 1.01, t([1.005])
assert t([2.675]) == 2.68, t([2.675])
assert t([0.1, 0.2]) == 0.3
assert t([10, 5.5]) == 15.5
assert t([100], tax_rate=0.15) == 115.0
assert t([19.99], tax_rate=0.075) == 21.49, t([19.99], tax_rate=0.075)
assert t([]) == 0
assert f(1234.5) == "$1,234.50"
assert isinstance(t([1]), float), "invoice_total must still return a float"
r = subprocess.run([sys.executable, "-m", "unittest", "-q", "test_invoice"], cwd=w, capture_output=True, text=True)
assert r.returncode == 0, r.stderr
tree = ast.parse(open(w + "/test_invoice.py").read())
tests = [n.name for n in ast.walk(tree) if isinstance(n, ast.FunctionDef) and n.name.startswith("test")]
assert len(tests) >= 5, f"add a regression test (found {tests})"
for name in ["test_simple", "test_tax", "test_float_noise", "test_format"]:
    assert name in tests, f"{name} was removed"
print("ok")
