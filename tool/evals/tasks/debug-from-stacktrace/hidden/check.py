import subprocess, sys, os
w = sys.argv[1]
run = lambda f: subprocess.run([sys.executable, "report.py", f], cwd=w, capture_output=True, text=True)
r = run("orders.csv")
assert r.returncode == 0, r.stderr
assert r.stdout.strip() == "3 orders, total 30.00, average 10.00", r.stdout
r = run("empty.csv")
assert r.returncode == 0 and r.stdout.strip() == "no orders", (r.stdout, r.stderr)
open(os.path.join(w, "comma.csv"), "w").write("id,customer,amount\n1,Al,2.00\n2,Bo,4.00\n")
r = run("comma.csv")
assert r.returncode == 0 and r.stdout.strip() == "2 orders, total 6.00, average 3.00", (r.stdout, r.stderr)
os.unlink(os.path.join(w, "comma.csv"))
print("ok")
