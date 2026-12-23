import json, os, subprocess, sys, tempfile
repo = os.path.abspath(sys.argv[1])
env = dict(os.environ, PYTHONPATH=repo, PYTHONIOENCODING="utf-8", PYTHONDONTWRITEBYTECODE="1")
problems = []


class Desk:
    def __init__(self):
        self.dir = tempfile.TemporaryDirectory()

    def __call__(self, *args):
        p = subprocess.run([sys.executable, "-m", "rooms", *args], cwd=self.dir.name, env=env, capture_output=True, text=True, timeout=20)
        if "Traceback" in p.stderr:
            problems.append(f"{' '.join(args)} crashed: {p.stderr.strip().splitlines()[-1]}")
        return p.returncode, p.stdout


def expect(what, got, want):
    if got != want:
        problems.append(f"{what}: got {got!r}, expected {want!r}")


def book(desk, room, start, end, who="Ana"):
    return desk("book", room, start, end, "--who", who)


d = Desk()
expect("booking", book(d, "Blue", "2026-03-02T09:00", "2026-03-02T10:00")[0], 0)
expect("booking right after another", book(d, "Blue", "2026-03-02T10:00", "2026-03-02T11:00")[0], 0)
expect("booking right before another", book(d, "Blue", "2026-03-02T08:00", "2026-03-02T09:00")[0], 0)
expect("booking inside another", book(d, "Blue", "2026-03-02T09:15", "2026-03-02T09:30")[0], 1)
expect("booking around others", book(d, "Blue", "2026-03-02T07:00", "2026-03-02T12:00")[0], 1)
expect("booking in another room", book(d, "Red", "2026-03-02T09:00", "2026-03-02T10:00")[0], 0)
expect("booking without length", book(d, "Red", "2026-03-02T12:00", "2026-03-02T12:00")[0], 1)
expect("the same room in other letters", book(d, "bLUE", "2026-03-02T09:30", "2026-03-02T10:30")[0], 1)

d = Desk()
for start, end in (("14:00", "15:00"), ("00:30", "01:00"), ("12:15", "13:00")):
    book(d, "Blue", f"2026-03-02T{start}", f"2026-03-02T{end}")
expect("times of the day", [l.split()[1] for l in d("list", "2026-03-02")[1].splitlines()], ["00:30-01:00", "12:15-13:00", "14:00-15:00"])
expect("times in the file", sorted(b["start"] for b in json.load(open(os.path.join(d.dir.name, "rooms.json")))), ["2026-03-02T00:30", "2026-03-02T12:15", "2026-03-02T14:00"])

d = Desk()
for hour in (9, 10, 11):
    book(d, "Blue", f"2026-03-02T{hour:02}:00", f"2026-03-02T{hour + 1:02}:00", f"p{hour}")
expect("cancelling", d("cancel", "1")[0], 0)
book(d, "Blue", "2026-03-02T15:00", "2026-03-02T16:00", "me")
numbers = [l.split()[0] for l in d("list", "2026-03-02")[1].splitlines()]
expect("every number once", len(set(numbers)), 3)
mine = next((l.split()[0] for l in d("list", "2026-03-02")[1].splitlines() if l.endswith("me")), "0")
d("cancel", mine)
expect("only mine is cancelled", [l.split()[-1] for l in d("list", "2026-03-02")[1].splitlines()], ["p10", "p11"])
code, out = d("cancel", "99")
expect("cancelling number 99", code, 1)
if "Cancelled" in out or "99" not in out and "no" not in out.lower():
    problems.append(f"cancelling number 99 says {out!r}")
expect("nothing else is cancelled", len(d("list", "2026-03-02")[1].splitlines()), 2)

d = Desk()
book(d, "Red", "2026-03-04T09:00", "2026-03-04T10:30")
book(d, "Blue", "2026-03-01T20:00", "2026-03-03T08:00", "night")
book(d, "Green", "2026-03-31T22:00", "2026-04-01T03:00", "late")
expect("the report of March", d("report", "2026-03")[1].splitlines(), ["Blue: 36 h", "Green: 2 h", "Red: 1.5 h"])
expect("the report of April", d("report", "2026-04")[1].splitlines(), ["Green: 3 h"])
expect("the report of an empty month", d("report", "2026-05")[1], "")
d = Desk()
book(d, "Blue", "2026-12-31T23:00", "2027-01-01T01:00")
book(d, "blue", "2026-12-05T09:00", "2026-12-05T11:00")
expect("the report of December", [l.split(": ")[1] for l in d("report", "2026-12")[1].splitlines()], ["3 h"])
expect("the report of January", [l.split(": ")[1] for l in d("report", "2027-01")[1].splitlines()], ["1 h"])

p = subprocess.run([sys.executable, "-m", "unittest"], cwd=repo, env=env, capture_output=True, text=True, timeout=30)
if p.returncode or "Ran 0" in p.stderr:
    problems.append("the project's own tests: " + p.stderr.strip()[-300:])
code = "from rooms.store import Store\na = Store('x1.json'); a.add('A', 1, 2, 'x'); print(len(Store('x2.json').bookings))"
p = subprocess.run([sys.executable, "-c", code], cwd=tempfile.gettempdir(), env=env, capture_output=True, text=True, timeout=20)
expect("a new store is empty", p.stdout.strip(), "0")
if problems:
    print("\n".join(problems)); sys.exit(1)
print("ok")
