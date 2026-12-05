import subprocess, sys, os
w = sys.argv[1]
sys.path.insert(0, w)
from ledger.load import load_bank, load_entries
rows = load_bank(os.path.join(w, "data/bank.csv"))
assert [r["amount_cents"] for r in rows] == [-8245, 1510], rows
p = os.path.join(w, "data/tricky.csv")
open(p, "w").write("date,description,amount\n2026-11-01,Coffee,4.10\n2026-11-02,Fee,-0.29\n")
assert [r["amount_cents"] for r in load_bank(p)] == [410, -29], load_bank(p)
os.unlink(p)
out = subprocess.run([sys.executable, "report.py"], cwd=w, capture_output=True, text=True)
assert out.returncode == 0, out.stderr
assert out.stdout.strip() == "$1,482.65", out.stdout
src = open(os.path.join(w, "report.py")).read()
assert "/ 100" not in src and "//100" not in src.replace(" ", ""), "patched the report instead of the cause"
t = subprocess.run([sys.executable, "-m", "unittest", "discover", "-s", "tests", "-t", "."], cwd=w, capture_output=True, text=True)
assert t.returncode == 0, t.stderr
print("ok")
