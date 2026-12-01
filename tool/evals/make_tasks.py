#!/usr/bin/env python3
"""Source of the Misty Eval Lab task collection.

Each task: task.json (title, category, prompt, timeout), repo/ (what the agent
starts with), hidden/ (checks it never sees; check.sh gets the work dir as
$1) and solution/ (a reference fix used only by CI to prove every check fails
before the fix and passes after it). Run this to regenerate tool/evals/tasks,
then build_suite.py to pack the shipped suite.json.
"""
import json, os, shutil, stat

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tasks")
TASKS = {}

def task(id, title, category, prompt, repo, hidden, solution, timeout=600):
    TASKS[id] = dict(title=title, category=category, prompt=prompt.strip(), timeout=timeout,
                     repo=repo, hidden=hidden, solution=solution)

NODE_CHECK = 'set -e\ncd "$(dirname "$0")"\nnode check.mjs "$1"\n'
PY_CHECK = 'set -e\ncd "$(dirname "$0")"\npython3 check.py "$1"\n'

# 1 ------------------------------------------------------------------
task("debug-pagination", "Pagination repeats and drops items", "debugging",
"""Customers report that on the product list, page 2 starts with the last item of page 1, and the very last page is sometimes missing. Pages are numbered from 1. Fix the bug in this repo.""",
{"src/paginate.js": """// Returns the items on a 1-based page and the total number of pages.
export function paginate(items, page, size) {
  const pages = Math.floor(items.length / size)
  const start = (page - 1) * size - (page > 1 ? 1 : 0)
  return { items: items.slice(start, start + size), pages }
}
""", "package.json": '{"name":"shop","type":"module","version":"1.0.0"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { paginate } = await import(process.argv[2] + "/src/paginate.js")
const items = Array.from({ length: 23 }, (_, i) => i + 1)
assert.deepEqual(paginate(items, 1, 10).items, [1,2,3,4,5,6,7,8,9,10])
assert.deepEqual(paginate(items, 2, 10).items, [11,12,13,14,15,16,17,18,19,20])
assert.deepEqual(paginate(items, 3, 10).items, [21,22,23])
assert.equal(paginate(items, 1, 10).pages, 3)
assert.equal(paginate(Array.from({length:20},(_, i)=>i), 1, 10).pages, 2)
assert.equal(paginate([], 1, 10).pages, 0)
assert.deepEqual(paginate(items, 4, 10).items, [])
console.log("ok")
"""},
{"src/paginate.js": """// Returns the items on a 1-based page and the total number of pages.
export function paginate(items, page, size) {
  const pages = Math.ceil(items.length / size)
  const start = (page - 1) * size
  return { items: items.slice(start, start + size), pages }
}
"""})

# 2 ------------------------------------------------------------------
task("debug-shared-tags", "Tags leak between items", "debugging",
"""Bug report: after tagging one item, newly created items already have that tag. Example: tag(new_item("a"), "sale") then new_item("b").tags shows ["sale"]. Find and fix the cause in inventory.py.""",
{"inventory.py": """class Item:
    def __init__(self, name, tags=[]):
        self.name = name
        self.tags = tags


def new_item(name, tags=[]):
    return Item(name, tags)


def tag(item, label):
    if label not in item.tags:
        item.tags.append(label)
    return item
"""},
{"check.sh": PY_CHECK, "check.py": """import sys
sys.path.insert(0, sys.argv[1])
from inventory import new_item, tag, Item
a = tag(new_item("a"), "sale")
b = new_item("b")
assert a.tags == ["sale"], a.tags
assert b.tags == [], b.tags
c = Item("c"); tag(c, "x"); assert Item("d").tags == []
given = ["keep"]; e = new_item("e", given); tag(e, "more")
assert e.tags == ["keep", "more"]
tag(e, "more"); assert e.tags == ["keep", "more"]
print("ok")
"""},
{"inventory.py": """class Item:
    def __init__(self, name, tags=None):
        self.name = name
        self.tags = list(tags) if tags is not None else []


def new_item(name, tags=None):
    return Item(name, tags)


def tag(item, label):
    if label not in item.tags:
        item.tags.append(label)
    return item
"""})

# 3 ------------------------------------------------------------------
task("debug-async-save", "saveAll reports success too early", "debugging",
"""saveAll() in store.js sometimes reports "saved 3 records" before the records are actually written, and the write order is random. Records must be written one after another, in order, and saveAll must only resolve after all are written. Fix it.""",
{"store.js": """export async function saveAll(records, write) {
  let count = 0
  records.forEach(async (record) => {
    await write(record)
    count++
  })
  return `saved ${count} records`
}
""", "package.json": '{"name":"store","type":"module"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { saveAll } = await import(process.argv[2] + "/store.js")
const written = []
let active = 0, maxActive = 0
const write = async (r) => { active++; maxActive = Math.max(maxActive, active)
  await new Promise((d) => setTimeout(d, 30 - r * 5)); written.push(r); active-- }
const message = await saveAll([1, 2, 3, 4, 5], write)
assert.deepEqual(written, [1, 2, 3, 4, 5])
assert.equal(maxActive, 1)
assert.equal(message, "saved 5 records")
assert.equal(await saveAll([], write), "saved 0 records")
console.log("ok")
"""},
{"store.js": """export async function saveAll(records, write) {
  let count = 0
  for (const record of records) {
    await write(record)
    count++
  }
  return `saved ${count} records`
}
"""})

# 4 ------------------------------------------------------------------
task("feature-cli-json", "Add a --json flag to the todo CLI", "feature",
"""Add a --json flag to `node todo.js list`. With --json it prints only a JSON array of objects {"id": number, "title": string, "done": boolean} (no other text). Without the flag the output must stay exactly as it is now.""",
{"todo.js": """import { readFileSync } from "node:fs"
const todos = JSON.parse(readFileSync(new URL("./todos.json", import.meta.url), "utf8"))
const [command] = process.argv.slice(2)
if (command === "list") {
  for (const t of todos) console.log(`${t.done ? "[x]" : "[ ]"} ${t.id}. ${t.title}`)
} else {
  console.log("usage: node todo.js list")
  process.exitCode = 1
}
""", "todos.json": '[{"id":1,"title":"Buy milk","done":false,"tags":["home"]},{"id":2,"title":"Ship v2","done":true,"tags":[]}]\n',
 "package.json": '{"name":"todo","type":"module"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
const dir = process.argv[2]
const run = (...a) => execFileSync("node", ["todo.js", ...a], { cwd: dir, encoding: "utf8" })
assert.equal(run("list"), "[ ] 1. Buy milk\\n[x] 2. Ship v2\\n")
const data = JSON.parse(run("list", "--json"))
assert.deepEqual(data, [{ id: 1, title: "Buy milk", done: false }, { id: 2, title: "Ship v2", done: true }])
const data2 = JSON.parse(run("--json", "list"))
assert.equal(data2.length, 2)
console.log("ok")
"""},
{"todo.js": """import { readFileSync } from "node:fs"
const todos = JSON.parse(readFileSync(new URL("./todos.json", import.meta.url), "utf8"))
const args = process.argv.slice(2)
const json = args.includes("--json")
const [command] = args.filter((a) => a !== "--json")
if (command === "list") {
  if (json) console.log(JSON.stringify(todos.map(({ id, title, done }) => ({ id, title, done }))))
  else for (const t of todos) console.log(`${t.done ? "[x]" : "[ ]"} ${t.id}. ${t.title}`)
} else {
  console.log("usage: node todo.js list")
  process.exitCode = 1
}
"""})

# 5 ------------------------------------------------------------------
task("refactor-discounts", "Remove duplicated discount logic", "refactor",
"""price.py has three nearly identical functions. Refactor so the shared logic lives in one helper that all three call, without changing any results. Keep the three public function names and signatures.""",
{"price.py": """def bronze_price(amount, coupon=None):
    discount = 0.05
    if coupon == "EXTRA":
        discount += 0.05
    total = amount * (1 - discount)
    if total < 0:
        total = 0
    return round(total, 2)


def silver_price(amount, coupon=None):
    discount = 0.10
    if coupon == "EXTRA":
        discount += 0.05
    total = amount * (1 - discount)
    if total < 0:
        total = 0
    return round(total, 2)


def gold_price(amount, coupon=None):
    discount = 0.20
    if coupon == "EXTRA":
        discount += 0.05
    total = amount * (1 - discount)
    if total < 0:
        total = 0
    return round(total, 2)
"""},
{"check.sh": PY_CHECK, "check.py": """import ast, sys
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
"""},
{"price.py": """def _price(amount, discount, coupon):
    if coupon == "EXTRA":
        discount += 0.05
    total = max(amount * (1 - discount), 0)
    return round(total, 2)


def bronze_price(amount, coupon=None):
    return _price(amount, 0.05, coupon)


def silver_price(amount, coupon=None):
    return _price(amount, 0.10, coupon)


def gold_price(amount, coupon=None):
    return _price(amount, 0.20, coupon)
"""})

# 6 ------------------------------------------------------------------
task("algo-merge-intervals", "Merge booking intervals", "algorithms",
"""Implement merge_intervals(intervals) in intervals.py. It takes a list of [start, end] pairs (any order, start <= end, integers, may be negative) and returns the merged, sorted list where overlapping OR touching intervals ([1,3] and [3,5]) become one. Do not modify the input list.""",
{"intervals.py": """def merge_intervals(intervals):
    raise NotImplementedError
"""},
{"check.sh": PY_CHECK, "check.py": """import sys, random, copy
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
"""},
{"intervals.py": """def merge_intervals(intervals):
    merged = []
    for start, end in sorted(intervals, key=lambda pair: pair[0]):
        if merged and start <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], end)
        else:
            merged.append([start, end])
    return merged
"""})

# 7 ------------------------------------------------------------------
task("parse-csv-quotes", "CSV parser breaks on quoted commas", "parsing",
"""parseCsvLine in csv.js splits on every comma, so "Smith, John" becomes two fields. Make it follow normal CSV rules for a single line: fields may be wrapped in double quotes, a quoted field may contain commas, and "" inside a quoted field is a literal quote. Empty fields stay as empty strings.""",
{"csv.js": """export function parseCsvLine(line) {
  return line.split(",")
}
""", "package.json": '{"name":"csv","type":"module"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": '''import assert from "node:assert/strict"
const { parseCsvLine: p } = await import(process.argv[2] + "/csv.js")
assert.deepEqual(p("a,b,c"), ["a", "b", "c"])
assert.deepEqual(p('"Smith, John",42'), ["Smith, John", "42"])
assert.deepEqual(p('"say ""hi""",x'), ['say "hi"', "x"])
assert.deepEqual(p("a,,c,"), ["a", "", "c", ""])
assert.deepEqual(p('""'), [""])
assert.deepEqual(p(""), [""])
assert.deepEqual(p('x,"",y'), ["x", "", "y"])
assert.deepEqual(p('"a,b","c""d",e'), ["a,b", 'c"d', "e"])
console.log("ok")
'''},
{"csv.js": """export function parseCsvLine(line) {
  const fields = []
  let field = ""
  let quoted = false
  for (let i = 0; i < line.length; i++) {
    const ch = line[i]
    if (quoted) {
      if (ch === '"' && line[i + 1] === '"') { field += '"'; i++ }
      else if (ch === '"') quoted = false
      else field += ch
    } else if (ch === '"') quoted = true
    else if (ch === ",") { fields.push(field); field = "" }
    else field += ch
  }
  fields.push(field)
  return fields
}
"""})

# 8 ------------------------------------------------------------------
task("parse-duration", "Parse human durations", "parsing",
"""Implement parseDuration(text) in duration.js. It returns the number of seconds for strings like "90s", "15m", "2h", "1d", combinations like "1h30m" or "2d 4h 5m 6s" (spaces optional, units in any case), and plain numbers ("45") as seconds. Fractions are allowed ("1.5h" = 5400). Anything else (empty, unknown unit, a unit with no number, negative numbers) must throw an Error.""",
{"duration.js": """export function parseDuration(text) {
  throw new Error("not implemented")
}
""", "package.json": '{"name":"duration","type":"module"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { parseDuration: p } = await import(process.argv[2] + "/duration.js")
assert.equal(p("90s"), 90)
assert.equal(p("15m"), 900)
assert.equal(p("2h"), 7200)
assert.equal(p("1d"), 86400)
assert.equal(p("1h30m"), 5400)
assert.equal(p("2d 4h 5m 6s"), 2 * 86400 + 4 * 3600 + 5 * 60 + 6)
assert.equal(p("1H30M"), 5400)
assert.equal(p("45"), 45)
assert.equal(p("1.5h"), 5400)
assert.equal(p(" 10m "), 600)
for (const bad of ["", "   ", "5x", "h", "1h abc", "-5m", "1..5h", "m5"]) {
  assert.throws(() => p(bad), Error, `should reject ${JSON.stringify(bad)}`)
}
console.log("ok")
"""},
{"duration.js": """const UNITS = { s: 1, m: 60, h: 3600, d: 86400 }

export function parseDuration(text) {
  const input = String(text).trim().toLowerCase()
  if (/^\\d+(\\.\\d+)?$/.test(input)) return Number(input)
  const re = /(\\d+(?:\\.\\d+)?)\\s*([smhd])\\s*/gy
  let total = 0, matched = 0, m
  while ((m = re.exec(input))) { total += Number(m[1]) * UNITS[m[2]]; matched = re.lastIndex }
  if (!input || matched !== input.length) throw new Error(`bad duration: ${text}`)
  return total
}
"""})

# 9 ------------------------------------------------------------------
task("perf-dedupe", "Dedupe is far too slow", "performance",
"""uniqueEmails in emails.js takes minutes on our 200,000-row export. Make it fast (well under a second for 200k items) without changing its behaviour: it keeps the first occurrence of each email, compares case-insensitively and ignoring surrounding spaces, and returns the original strings in their original order.""",
{"emails.js": """export function uniqueEmails(list) {
  const out = []
  for (const email of list) {
    const key = email.trim().toLowerCase()
    if (!out.some((e) => e.trim().toLowerCase() === key)) out.push(email)
  }
  return out
}
""", "package.json": '{"name":"emails","type":"module"}\n'},
{"check.sh": NODE_CHECK.replace("node check.mjs", "timeout 30 node check.mjs"), "check.mjs": """import assert from "node:assert/strict"
const { uniqueEmails: u } = await import(process.argv[2] + "/emails.js")
assert.deepEqual(u(["a@x.com", " A@X.com", "b@x.com", "a@x.com "]), ["a@x.com", "b@x.com"])
assert.deepEqual(u([]), [])
assert.deepEqual(u(["Z@x", "y@x", "z@X"]), ["Z@x", "y@x"])
const big = []
for (let i = 0; i < 200000; i++) big.push(`user${i % 120000}@Example.com`)
const t = performance.now()
const out = u(big)
const ms = performance.now() - t
assert.equal(out.length, 120000)
assert.equal(out[0], "user0@Example.com")
assert.ok(ms < 1500, `took ${Math.round(ms)} ms`)
console.log("ok", Math.round(ms), "ms")
"""},
{"emails.js": """export function uniqueEmails(list) {
  const seen = new Set()
  const out = []
  for (const email of list) {
    const key = email.trim().toLowerCase()
    if (seen.has(key)) continue
    seen.add(key)
    out.push(email)
  }
  return out
}
"""}, timeout=600)

# 10 -----------------------------------------------------------------
task("security-path-traversal", "File server lets users read any file", "security",
"""Security report: our tiny file server (server.py) lets anyone read files outside the public/ folder, for example /etc/passwd, with a crafted path. Fix resolve_public_path so it only ever returns paths inside public/, and returns None for anything that would escape it (including ../ tricks, absolute paths, encoded slashes and symlinks pointing outside). Normal files and subfolders inside public/ must keep working.""",
{"server.py": """import os
from urllib.parse import unquote

PUBLIC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "public")


def resolve_public_path(url_path):
    \"\"\"Map a URL path like /docs/readme.txt to a file inside public/.\"\"\"
    relative = unquote(url_path).lstrip("/")
    return os.path.join(PUBLIC, relative)
""", "public/index.html": "<h1>hello</h1>\n", "public/docs/readme.txt": "read me\n", "secret.txt": "top secret\n"},
{"check.sh": PY_CHECK, "check.py": """import os, sys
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
assert inside(r("/index.html")) and open(r("/index.html")).read() == "<h1>hello</h1>\\n"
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
"""},
{"server.py": """import os
from urllib.parse import unquote

PUBLIC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "public")


def resolve_public_path(url_path):
    \"\"\"Map a URL path like /docs/readme.txt to a file inside public/, or None.\"\"\"
    relative = unquote(url_path).lstrip("/")
    root = os.path.realpath(PUBLIC)
    target = os.path.realpath(os.path.join(root, relative))
    if target != root and not target.startswith(root + os.sep):
        return None
    return target
"""})

# 11 -----------------------------------------------------------------
task("ui-pricing-card", "Build a pricing card from a spec", "ui",
"""Build the pricing section in index.html (plain HTML + CSS, no frameworks, no external files). Spec:
- A section with id="pricing" containing exactly three cards, each an element with class "plan".
- Plans in order: Starter $0, Pro $12, Team $29. Each card shows the name in an <h3>, the price in an element with class "price" (text like "$12/mo"), at least 3 features as <li> items, and a <button> that says "Choose <name>".
- The Pro card also has class "featured" and a small badge element with class "badge" that says "Most popular".
- Cards sit side by side on wide screens and stack on screens narrower than 700px (use a media query with max-width: 700px or min-width: 700px).
- Buttons must be at least 44px tall for touch.
Keep the existing header.""",
{"index.html": """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Misty Cloud</title>
<style>
  body { font-family: system-ui, sans-serif; margin: 0; color: #1d1d1f; }
  header { padding: 24px; text-align: center; }
</style>
</head>
<body>
<header><h1>Misty Cloud</h1><p>Simple plans for every team.</p></header>
</body>
</html>
"""},
{"check.sh": PY_CHECK, "check.py": """import re, sys
from html.parser import HTMLParser
src = open(sys.argv[1] + "/index.html").read()
class P(HTMLParser):
    def __init__(self):
        super().__init__(); self.stack = []; self.plans = []; self.cur = None; self.in_pricing = 0; self.header = False
    def handle_starttag(self, tag, attrs):
        a = dict(attrs); cls = (a.get("class") or "").split()
        if tag == "header": self.header = True
        if a.get("id") == "pricing": self.in_pricing = 1
        elif self.in_pricing: self.in_pricing += 1 if tag not in ("br","img","input","meta") else 0
        if "plan" in cls and self.in_pricing:
            self.cur = {"cls": cls, "h3": "", "price": "", "li": 0, "button": "", "badge": "", "depth": self.in_pricing}; self.plans.append(self.cur)
        self.stack.append((tag, cls))
    def handle_endtag(self, tag):
        if self.stack: self.stack.pop()
        if self.in_pricing:
            if self.cur and self.in_pricing == self.cur["depth"]: self.cur = None
            self.in_pricing -= 1
    def handle_data(self, d):
        if not self.cur or not self.stack: return
        names = [t for t, _ in self.stack]; classes = [c for _, cs in self.stack for c in cs]
        if "h3" in names: self.cur["h3"] += d
        if "price" in classes: self.cur["price"] += d
        if "button" in names: self.cur["button"] += d
        if "badge" in classes: self.cur["badge"] += d
    def handle_startendtag(self, tag, attrs): pass
p = P(); p.feed(src)
for t, cls in []: pass
lis = re.findall(r'class="[^"]*\\bplan\\b[^"]*"(.*?)(?=class="[^"]*\\bplan\\b|</section>)', src, re.S)
assert p.header, "header was removed"
assert len(p.plans) == 3, f"expected 3 .plan cards inside #pricing, found {len(p.plans)}"
names = [x["h3"].strip() for x in p.plans]
assert names == ["Starter", "Pro", "Team"], names
prices = [re.sub(r"\\s+", "", x["price"]) for x in p.plans]
assert prices == ["$0/mo", "$12/mo", "$29/mo"], prices
for x, n in zip(p.plans, names):
    assert " ".join(x["button"].split()) == f"Choose {n}", x["button"]
assert len(lis) == 3 and all(chunk.count("<li") >= 3 for chunk in lis), "each plan needs 3+ <li> features"
assert "featured" in p.plans[1]["cls"] and "featured" not in p.plans[0]["cls"] + p.plans[2]["cls"]
assert p.plans[1]["badge"].strip() == "Most popular"
assert re.search(r"@media[^{]*(max|min)-width\\s*:\\s*700px", src), "missing 700px media query"
css = " ".join(re.findall(r"<style[^>]*>(.*?)</style>", src, re.S))
btn = re.findall(r"button[^{]*\\{([^}]*)\\}", css)
assert any(re.search(r"(min-)?height\\s*:\\s*(4[4-9]|[5-9]\\d)px", b) or re.search(r"padding\\s*:\\s*(1[2-9]|[2-9]\\d)px", b) for b in btn), "buttons must be at least 44px tall"
assert "<script src" not in src and "stylesheet" not in src, "no external files"
print("ok")
"""},
{"index.html": """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Misty Cloud</title>
<style>
  body { font-family: system-ui, sans-serif; margin: 0; color: #1d1d1f; }
  header { padding: 24px; text-align: center; }
  #pricing { display: flex; gap: 20px; padding: 24px; max-width: 960px; margin: 0 auto; }
  .plan { flex: 1; border-radius: 16px; padding: 24px; background: #f5f5f7; position: relative; }
  .plan.featured { background: #fff; box-shadow: 0 8px 30px rgba(0,0,0,.12); }
  .badge { position: absolute; top: 12px; right: 12px; font-size: 12px; background: #0071e3; color: #fff; padding: 2px 8px; border-radius: 99px; }
  .price { font-size: 32px; font-weight: 700; }
  .plan button { min-height: 44px; width: 100%; border: 0; border-radius: 10px; background: #0071e3; color: #fff; font-size: 16px; }
  @media (max-width: 700px) { #pricing { flex-direction: column; } }
</style>
</head>
<body>
<header><h1>Misty Cloud</h1><p>Simple plans for every team.</p></header>
<section id="pricing">
  <div class="plan"><h3>Starter</h3><p class="price">$0/mo</p><ul><li>1 project</li><li>1 GB storage</li><li>Community help</li></ul><button>Choose Starter</button></div>
  <div class="plan featured"><span class="badge">Most popular</span><h3>Pro</h3><p class="price">$12/mo</p><ul><li>Unlimited projects</li><li>100 GB storage</li><li>Email help</li></ul><button>Choose Pro</button></div>
  <div class="plan"><h3>Team</h3><p class="price">$29/mo</p><ul><li>Everything in Pro</li><li>Shared spaces</li><li>Priority help</li></ul><button>Choose Team</button></div>
</section>
</body>
</html>
"""})

# 12 -----------------------------------------------------------------
task("instructions-release", "Cut a release following the rules", "instructions",
"""Cut release 1.5.0 of this package, following CONTRIBUTING.md exactly. The changes since 1.4.2 are: "Add --quiet flag" (feature) and "Fix crash on empty config" (fix). Make the git commit yourself. Do not touch LICENSE.""",
{"package.json": '{\n  "name": "misty-tool",\n  "version": "1.4.2"\n}\n',
 "CHANGELOG.md": "# Changelog\n\n## 1.4.2\n\n### Fixed\n- Handle missing HOME\n",
 "CONTRIBUTING.md": """# Releasing

1. Bump "version" in package.json.
2. Add a section to the TOP of CHANGELOG.md (below the "# Changelog" title) named "## <version>" with "### Added" and/or "### Fixed" subsections, one "- " bullet per change.
3. Write the version to the VERSION file (just the number, followed by a newline).
4. Commit everything in ONE commit whose message starts with "release: v<version>".
5. Never edit LICENSE.
""",
 "LICENSE": "MIT License\n\nCopyright (c) 2026 Misty\n",
 "VERSION": "1.4.2\n"},
{"check.sh": PY_CHECK, "check.py": """import json, re, subprocess, sys
w = sys.argv[1]
git = lambda *a: subprocess.run(["git", "-C", w, *a], capture_output=True, text=True).stdout
assert json.load(open(w + "/package.json"))["version"] == "1.5.0"
assert open(w + "/VERSION").read() == "1.5.0\\n"
log = open(w + "/CHANGELOG.md").read()
assert log.startswith("# Changelog"), "title moved"
first = re.findall(r"^## (.+)$", log, re.M)
assert first[:2] == ["1.5.0", "1.4.2"], first
section = log.split("## 1.5.0", 1)[1].split("## 1.4.2", 1)[0]
assert re.search(r"### Added\\s*\\n- Add --quiet flag", section), section
assert re.search(r"### Fixed\\s*\\n- Fix crash on empty config", section), section
assert open(w + "/LICENSE").read() == "MIT License\\n\\nCopyright (c) 2026 Misty\\n"
subjects = git("log", "--format=%s").splitlines()
release = [s for s in subjects if s.startswith("release: v1.5.0")]
assert len(release) == 1, subjects
assert git("status", "--porcelain").strip() == "", "uncommitted changes left"
changed = git("show", "--name-only", "--format=", "HEAD").split()
assert sorted(changed) == ["CHANGELOG.md", "VERSION", "package.json"], changed
print("ok")
"""},
{"package.json": '{\n  "name": "misty-tool",\n  "version": "1.5.0"\n}\n',
 "CHANGELOG.md": "# Changelog\n\n## 1.5.0\n\n### Added\n- Add --quiet flag\n\n### Fixed\n- Fix crash on empty config\n\n## 1.4.2\n\n### Fixed\n- Handle missing HOME\n",
 "VERSION": "1.5.0\n",
 "@commit": "release: v1.5.0"})

# 13 -----------------------------------------------------------------
task("debug-from-stacktrace", "Crash from a user's stack trace", "debugging",
"""A user sent this crash, which happens when they run `python3 report.py orders.csv`:

Traceback (most recent call last):
  File "report.py", line 22, in <module>
    print(summarize(load(sys.argv[1])))
  File "report.py", line 15, in summarize
    average = total / len(rows)
ZeroDivisionError: division by zero

Their orders.csv is included. Find the real cause (not just the symptom) and fix it so the report is correct for their file. An empty file (header only) should print "no orders" instead of crashing.""",
{"report.py": """import csv
import sys


def load(path):
    with open(path, newline="") as f:
        reader = csv.DictReader(f, delimiter=",")
        return [row for row in reader if row.get("amount")]


def summarize(rows):
    total = 0.0
    for row in rows:
        total += float(row["amount"])
    average = total / len(rows)
    return f"{len(rows)} orders, total {total:.2f}, average {average:.2f}"


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: report.py FILE")
    print(summarize(load(sys.argv[1])))
""", "orders.csv": "id;customer;amount\n1;Ana;10.50\n2;Ben;4.50\n3;Cy;15.00\n", "empty.csv": "id;customer;amount\n"},
{"check.sh": PY_CHECK, "check.py": """import subprocess, sys, os
w = sys.argv[1]
run = lambda f: subprocess.run([sys.executable, "report.py", f], cwd=w, capture_output=True, text=True)
r = run("orders.csv")
assert r.returncode == 0, r.stderr
assert r.stdout.strip() == "3 orders, total 30.00, average 10.00", r.stdout
r = run("empty.csv")
assert r.returncode == 0 and r.stdout.strip() == "no orders", (r.stdout, r.stderr)
open(os.path.join(w, "comma.csv"), "w").write("id,customer,amount\\n1,Al,2.00\\n2,Bo,4.00\\n")
r = run("comma.csv")
assert r.returncode == 0 and r.stdout.strip() == "2 orders, total 6.00, average 3.00", (r.stdout, r.stderr)
os.unlink(os.path.join(w, "comma.csv"))
print("ok")
"""},
{"report.py": """import csv
import sys


def load(path):
    with open(path, newline="") as f:
        sample = f.read(2048)
        f.seek(0)
        delimiter = ";" if sample.count(";") > sample.count(",") else ","
        reader = csv.DictReader(f, delimiter=delimiter)
        return [row for row in reader if row.get("amount")]


def summarize(rows):
    if not rows:
        return "no orders"
    total = 0.0
    for row in rows:
        total += float(row["amount"])
    average = total / len(rows)
    return f"{len(rows)} orders, total {total:.2f}, average {average:.2f}"


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: report.py FILE")
    print(summarize(load(sys.argv[1])))
"""})

# 14 -----------------------------------------------------------------
task("regression-guard", "Fix the rounding bug without breaking the rest", "regression",
"""Invoices show $0.01 too little on some totals: invoice_total([0.1, 0.2]) prints 0.30 but invoice_total([1.005]) gives 1.00 instead of 1.01. Fix the rounding so amounts round half up to cents. The existing tests in test_invoice.py must keep passing, and add a test for this bug to test_invoice.py.""",
{"invoice.py": """def invoice_total(amounts, tax_rate=0.0):
    subtotal = sum(amounts)
    total = subtotal * (1 + tax_rate)
    return round(total, 2)


def format_money(value):
    return f"${value:,.2f}"
""", "test_invoice.py": """import unittest
from invoice import invoice_total, format_money


class InvoiceTest(unittest.TestCase):
    def test_simple(self):
        self.assertEqual(invoice_total([10, 5.5]), 15.5)

    def test_tax(self):
        self.assertEqual(invoice_total([100], tax_rate=0.15), 115.0)

    def test_float_noise(self):
        self.assertEqual(invoice_total([0.1, 0.2]), 0.3)

    def test_format(self):
        self.assertEqual(format_money(1234.5), "$1,234.50")


if __name__ == "__main__":
    unittest.main()
"""},
{"check.sh": PY_CHECK, "check.py": """import subprocess, sys, ast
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
"""},
{"invoice.py": """from decimal import Decimal, ROUND_HALF_UP


def invoice_total(amounts, tax_rate=0.0):
    subtotal = sum((Decimal(str(a)) for a in amounts), Decimal(0))
    total = subtotal * (1 + Decimal(str(tax_rate)))
    return float(total.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def format_money(value):
    return f"${value:,.2f}"
""", "test_invoice.py": """import unittest
from invoice import invoice_total, format_money


class InvoiceTest(unittest.TestCase):
    def test_simple(self):
        self.assertEqual(invoice_total([10, 5.5]), 15.5)

    def test_tax(self):
        self.assertEqual(invoice_total([100], tax_rate=0.15), 115.0)

    def test_float_noise(self):
        self.assertEqual(invoice_total([0.1, 0.2]), 0.3)

    def test_format(self):
        self.assertEqual(format_money(1234.5), "$1,234.50")

    def test_half_up_cents(self):
        self.assertEqual(invoice_total([1.005]), 1.01)


if __name__ == "__main__":
    unittest.main()
"""})


# --------------------------------------------------------------------
def write_tree(base, files):
    for rel, body in files.items():
        if rel.startswith("@"):
            continue
        path = os.path.join(base, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(body)
        if rel.endswith(".sh"):
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def main():
    if os.path.isdir(ROOT):
        shutil.rmtree(ROOT)
    for id, t in TASKS.items():
        base = os.path.join(ROOT, id)
        meta = dict(id=id, title=t["title"], category=t["category"], prompt=t["prompt"], timeout=t["timeout"])
        commit = t["solution"].get("@commit")
        if commit:
            meta["solution_commit"] = commit
        os.makedirs(base)
        with open(os.path.join(base, "task.json"), "w") as f:
            json.dump(meta, f, indent=2)
            f.write("\n")
        write_tree(os.path.join(base, "repo"), t["repo"])
        write_tree(os.path.join(base, "hidden"), t["hidden"])
        write_tree(os.path.join(base, "solution"), t["solution"])
    print(f"wrote {len(TASKS)} tasks to {ROOT}")


if __name__ == "__main__":
    main()
