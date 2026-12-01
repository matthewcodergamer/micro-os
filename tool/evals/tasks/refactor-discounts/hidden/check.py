import ast, sys
sys.path.insert(0, sys.argv[1])
import price
cases = [(100, None), (100, "EXTRA"), (19.99, None), (0, "EXTRA"), (-5, None), (1234.5, "OTHER"), (1234.5, "EXTRA")]
def original(base):
    def f(amount, coupon=None):
        discount = base
        if coupon == "EXTRA":
            discount += 0.05
        total = amount * (1 - discount)
        if total < 0:
            total = 0
        return round(total, 2)
    return f
expected = {"bronze_price": original(0.05), "silver_price": original(0.10), "gold_price": original(0.20)}
for name, ref in expected.items():
    for a, c in cases:
        assert getattr(price, name)(a, c) == ref(a, c), (name, a, c)
tree = ast.parse(open(sys.argv[1] + "/price.py").read())
funcs = {f.name: f for f in tree.body if isinstance(f, ast.FunctionDef)}
for name in expected:
    assert len(funcs[name].body) <= 2, f"{name} still has its own copy of the logic"
assert len(funcs) >= 4, "expected a shared helper"
print("ok")
