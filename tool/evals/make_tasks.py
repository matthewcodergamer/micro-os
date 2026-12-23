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



# ==================================================================== hard
# Multi-step tasks: several asks in one message, causes in a different file
# from the symptom, long specs. These are where weaker models stop early.

# 15 -----------------------------------------------------------------
task("multi-ask-inventory", "Four asks in one message", "multi-step",
"""A few things for the inventory tool, all in one go:
1. The order total is wrong when an item has a quantity of more than 1: fix it.
2. Add a `--low-stock N` option to `node cli.js report` that lists only items with stock below N (default 5 when the option is given without a number is NOT needed; N is always given).
3. Rename the function `calc` in lib/totals.js to `orderTotal` everywhere it is used.
4. Add a test file test/totals.test.mjs that checks orderTotal with a quantity above 1 (use node:test and node:assert).
Keep `node cli.js report` without options exactly as it is now.""",
{"package.json": '{"name":"inventory","type":"module","scripts":{"test":"node --test"}}\n',
 "lib/totals.js": """export function calc(items) {
  let total = 0
  for (const item of items) total += item.price
  return Math.round(total * 100) / 100
}
""",
 "lib/stock.js": """export const stock = [
  { sku: "A1", name: "Cable", stock: 12, price: 4.5 },
  { sku: "B2", name: "Charger", stock: 3, price: 19.99 },
  { sku: "C3", name: "Case", stock: 0, price: 9.0 },
  { sku: "D4", name: "Stand", stock: 7, price: 24.0 },
]
""",
 "cli.js": """import { stock } from "./lib/stock.js"
import { calc } from "./lib/totals.js"

const [command] = process.argv.slice(2)
if (command === "report") {
  for (const item of stock) console.log(`${item.sku} ${item.name}: ${item.stock}`)
} else if (command === "total") {
  console.log(calc([{ price: 4.5, qty: 2 }, { price: 19.99, qty: 1 }]))
} else {
  console.log("usage: node cli.js report|total")
  process.exitCode = 1
}
"""},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import fs from "node:fs"
const dir = process.argv[2]
const run = (...a) => execFileSync("node", ["cli.js", ...a], { cwd: dir, encoding: "utf8" })
const totals = await import(dir + "/lib/totals.js")
assert.equal(typeof totals.orderTotal, "function", "orderTotal is exported")
assert.equal(totals.calc, undefined, "calc is renamed, not kept")
assert.equal(totals.orderTotal([{ price: 4.5, qty: 2 }, { price: 19.99, qty: 1 }]), 28.99)
assert.equal(totals.orderTotal([{ price: 1.1, qty: 3 }]), 3.3)
assert.equal(totals.orderTotal([{ price: 5 }]), 5, "items without qty count once")
assert.equal(run("total").trim(), "28.99")
assert.equal(run("report"), "A1 Cable: 12\\nB2 Charger: 3\\nC3 Case: 0\\nD4 Stand: 7\\n")
assert.equal(run("report", "--low-stock", "5"), "B2 Charger: 3\\nC3 Case: 0\\n")
assert.equal(run("report", "--low-stock", "8"), "B2 Charger: 3\\nC3 Case: 0\\nD4 Stand: 7\\n")
const cliSrc = fs.readFileSync(dir + "/cli.js", "utf8")
assert.ok(!/\\bcalc\\b/.test(cliSrc), "cli.js still uses calc")
const testFile = dir + "/test/totals.test.mjs"
assert.ok(fs.existsSync(testFile), "test/totals.test.mjs exists")
const t = fs.readFileSync(testFile, "utf8")
assert.match(t, /node:test/)
assert.match(t, /orderTotal/)
execFileSync("node", ["--test"], { cwd: dir, stdio: "pipe" })
console.log("ok")
"""},
{"lib/totals.js": """export function orderTotal(items) {
  let total = 0
  for (const item of items) total += item.price * (item.qty ?? 1)
  return Math.round(total * 100) / 100
}
""",
 "cli.js": """import { stock } from "./lib/stock.js"
import { orderTotal } from "./lib/totals.js"

const args = process.argv.slice(2)
const [command] = args
if (command === "report") {
  const at = args.indexOf("--low-stock")
  const limit = at >= 0 ? Number(args[at + 1]) : null
  for (const item of stock) {
    if (limit !== null && !(item.stock < limit)) continue
    console.log(`${item.sku} ${item.name}: ${item.stock}`)
  }
} else if (command === "total") {
  console.log(orderTotal([{ price: 4.5, qty: 2 }, { price: 19.99, qty: 1 }]))
} else {
  console.log("usage: node cli.js report|total")
  process.exitCode = 1
}
""",
 "test/totals.test.mjs": """import test from "node:test"
import assert from "node:assert/strict"
import { orderTotal } from "../lib/totals.js"

test("quantity multiplies the price", () => {
  assert.equal(orderTotal([{ price: 2.5, qty: 4 }]), 10)
})
"""}, timeout=900)

# 16 -----------------------------------------------------------------
task("debug-cache-stampede", "The cache calls the API many times", "debugging",
"""Our `getUser` cache in cache.js is supposed to call the API once per user id, but under load we see dozens of identical API calls for the same id at the same moment, and when the API fails once, that user stays broken forever. Fix both problems: concurrent calls for the same id must share one API call, a failed call must not be cached (the next call retries), and successful results stay cached.""",
{"cache.js": """const cache = new Map()

export async function getUser(id, api) {
  if (cache.has(id)) return cache.get(id)
  const result = api(id)
  cache.set(id, await result.catch((e) => e))
  return cache.get(id)
}

export function clear() {
  cache.clear()
}
""", "package.json": '{"name":"cache","type":"module"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { getUser, clear } = await import(process.argv[2] + "/cache.js")
let calls = 0
const api = async (id) => { calls++; await new Promise((r) => setTimeout(r, 20)); return { id, name: "user" + id } }
const results = await Promise.all(Array.from({ length: 20 }, () => getUser(7, api)))
assert.equal(calls, 1, `expected 1 API call, got ${calls}`)
assert.ok(results.every((r) => r.name === "user7"))
await getUser(7, api)
assert.equal(calls, 1, "cached after success")
clear(); calls = 0
let fail = true
const flaky = async (id) => { calls++; await new Promise((r) => setTimeout(r, 5)); if (fail) throw new Error("down"); return { id } }
await assert.rejects(() => getUser(1, flaky), /down/)
fail = false
const ok = await getUser(1, flaky)
assert.deepEqual(ok, { id: 1 })
assert.equal(calls, 2, "the failure was not cached")
clear(); calls = 0
const both = await Promise.allSettled([getUser(2, flaky), getUser(3, flaky)])
assert.equal(calls, 2, "different ids are separate calls")
assert.ok(both.every((r) => r.status === "fulfilled"))
console.log("ok")
"""},
{"cache.js": """const cache = new Map()

export function getUser(id, api) {
  if (cache.has(id)) return cache.get(id)
  const pending = Promise.resolve()
    .then(() => api(id))
    .catch((error) => {
      cache.delete(id)
      throw error
    })
  cache.set(id, pending)
  return pending
}

export function clear() {
  cache.clear()
}
"""})

# 17 -----------------------------------------------------------------
task("bug-in-another-file", "Report totals are 100x too big", "debugging",
"""The monthly report (python3 report.py) shows totals 100 times too large for some rows, but only for rows imported from the bank CSV, not for manual entries. Find the real cause and fix it there (do not patch the report's output). All existing tests in tests/ must still pass.""",
{"report.py": """from ledger.load import load_entries
from ledger.money import format_money


def monthly_total(entries):
    return sum(e["amount_cents"] for e in entries)


if __name__ == "__main__":
    entries = load_entries("data/manual.json", "data/bank.csv")
    print(format_money(monthly_total(entries)))
""",
 "ledger/__init__.py": "",
 "ledger/money.py": """def to_cents(text):
    \"\"\"'12.34' -> 1234, '12' -> 1200, '-3.5' -> -350.\"\"\"
    text = text.strip()
    negative = text.startswith("-")
    if negative:
        text = text[1:]
    whole, _, frac = text.partition(".")
    frac = (frac + "00")[:2]
    cents = int(whole or "0") * 100 + int(frac)
    return -cents if negative else cents


def format_money(cents):
    sign = "-" if cents < 0 else ""
    cents = abs(cents)
    return f"{sign}${cents // 100:,}.{cents % 100:02d}"
""",
 "ledger/load.py": """import csv
import json

from .money import to_cents


def load_manual(path):
    with open(path) as f:
        return [{"what": e["what"], "amount_cents": to_cents(e["amount"])} for e in json.load(f)]


def load_bank(path):
    rows = []
    with open(path, newline="") as f:
        for row in csv.DictReader(f):
            # The bank exports amounts in cents already? Convert to be safe.
            rows.append({"what": row["description"], "amount_cents": to_cents(row["amount"]) * 100 // 100 * 100 // 100 if False else int(float(row["amount"]) * 100) * 100})
    return rows


def load_entries(manual_path, bank_path):
    return load_manual(manual_path) + load_bank(bank_path)
""",
 "data/manual.json": '[{"what": "Rent", "amount": "-950.00"}, {"what": "Salary", "amount": "2500"}]\n',
 "data/bank.csv": "date,description,amount\n2026-11-02,Groceries,-82.45\n2026-11-09,Refund,15.10\n",
 "tests/__init__.py": "",
 "tests/test_money.py": """import unittest
from ledger.money import to_cents, format_money


class MoneyTest(unittest.TestCase):
    def test_to_cents(self):
        self.assertEqual(to_cents("12.34"), 1234)
        self.assertEqual(to_cents("12"), 1200)
        self.assertEqual(to_cents("-3.5"), -350)

    def test_format(self):
        self.assertEqual(format_money(123456), "$1,234.56")
        self.assertEqual(format_money(-5), "-$0.05")
"""},
{"check.sh": PY_CHECK, "check.py": """import subprocess, sys, os
w = sys.argv[1]
sys.path.insert(0, w)
from ledger.load import load_bank, load_entries
rows = load_bank(os.path.join(w, "data/bank.csv"))
assert [r["amount_cents"] for r in rows] == [-8245, 1510], rows
p = os.path.join(w, "data/tricky.csv")
open(p, "w").write("date,description,amount\\n2026-11-01,Coffee,4.10\\n2026-11-02,Fee,-0.29\\n")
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
"""},
{"ledger/load.py": """import csv
import json

from .money import to_cents


def load_manual(path):
    with open(path) as f:
        return [{"what": e["what"], "amount_cents": to_cents(e["amount"])} for e in json.load(f)]


def load_bank(path):
    rows = []
    with open(path, newline="") as f:
        for row in csv.DictReader(f):
            rows.append({"what": row["description"], "amount_cents": to_cents(row["amount"])})
    return rows


def load_entries(manual_path, bank_path):
    return load_manual(manual_path) + load_bank(bank_path)
"""})

# 18 -----------------------------------------------------------------
task("spec-slugify", "Implement a detailed spec exactly", "instructions",
"""Implement slugify(text, options) in slug.py following ALL of these rules:
1. Lowercase the result.
2. Accented Latin letters become plain letters (é -> e, ñ -> n, ü -> u, ß -> ss).
3. "&" becomes the word "and" (surrounded by separators as needed).
4. Any run of characters that are not a-z or 0-9 becomes a single separator.
5. No separator at the start or end.
6. options may contain "separator" (default "-").
7. options may contain "max_length": the result is cut to at most that many characters, but only at a separator boundary (never in the middle of a word); if even the first word is longer, cut that word to max_length.
8. If the result would be empty, return "n-a" (using the separator, e.g. "n_a" with "_").
options may be omitted.""",
{"slug.py": """def slugify(text, options=None):
    raise NotImplementedError
"""},
{"check.sh": PY_CHECK, "check.py": """import sys
sys.path.insert(0, sys.argv[1])
from slug import slugify as s
assert s("Hello World") == "hello-world"
assert s("  Crème Brûlée!! ") == "creme-brulee"
assert s("Straße & Café") == "strasse-and-cafe"
assert s("A&B") == "a-and-b"
assert s("100% organic --- milk") == "100-organic-milk"
assert s("Hello World", {"separator": "_"}) == "hello_world"
assert s("one two three four", {"max_length": 13}) == "one-two-three"
assert s("one two three four", {"max_length": 12}) == "one-two"
assert s("supercalifragilistic word", {"max_length": 5}) == "super"
assert s("¡¿!!") == "n-a"
assert s("", {"separator": "_"}) == "n_a"
assert s("Ñandú Über") == "nandu-uber"
assert s("x", None) == "x"
print("ok")
"""},
{"slug.py": """import re
import unicodedata


def slugify(text, options=None):
    options = options or {}
    sep = options.get("separator", "-")
    max_length = options.get("max_length")
    text = (text or "").replace("ß", "ss").replace("&", " and ")
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode("ascii").lower()
    words = [w for w in re.split(r"[^a-z0-9]+", text) if w]
    if not words:
        return f"n{sep}a"
    slug = sep.join(words)
    if max_length is not None and len(slug) > max_length:
        if len(words[0]) > max_length:
            return words[0][:max_length]
        kept = []
        for w in words:
            candidate = sep.join(kept + [w])
            if len(candidate) > max_length:
                break
            kept.append(w)
        slug = sep.join(kept)
    return slug
"""})

# 19 -----------------------------------------------------------------
task("refactor-split-module", "Split a module without breaking callers", "refactor",
"""shapes.py has grown too big. Split it into a package `shapes/` with modules `shapes/circle.py` (Circle) and `shapes/polygon.py` (Rectangle, Square), keeping every existing import working (`from shapes import Circle, Rectangle, Square, total_area` and `import shapes; shapes.Circle`). Square must stay a subclass of Rectangle. Delete the old shapes.py. The existing tests must keep passing unchanged.""",
{"shapes.py": """import math


class Circle:
    def __init__(self, r):
        self.r = r

    def area(self):
        return math.pi * self.r ** 2


class Rectangle:
    def __init__(self, w, h):
        self.w, self.h = w, h

    def area(self):
        return self.w * self.h


class Square(Rectangle):
    def __init__(self, side):
        super().__init__(side, side)


def total_area(shapes):
    return sum(s.area() for s in shapes)
""",
 "test_shapes.py": """import unittest
import math
import shapes
from shapes import Circle, Rectangle, Square, total_area


class ShapesTest(unittest.TestCase):
    def test_areas(self):
        self.assertAlmostEqual(Circle(1).area(), math.pi)
        self.assertEqual(Rectangle(2, 3).area(), 6)
        self.assertEqual(Square(4).area(), 16)

    def test_total(self):
        self.assertAlmostEqual(total_area([Square(1), Rectangle(1, 2)]), 3)

    def test_module_access(self):
        self.assertIs(shapes.Circle, Circle)
        self.assertTrue(issubclass(Square, Rectangle))


if __name__ == "__main__":
    unittest.main()
"""},
{"check.sh": PY_CHECK, "check.py": """import os, subprocess, sys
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
"""},
{"shapes/__init__.py": """from .circle import Circle
from .polygon import Rectangle, Square


def total_area(shapes):
    return sum(s.area() for s in shapes)


__all__ = ["Circle", "Rectangle", "Square", "total_area"]
""",
 "shapes/circle.py": """import math


class Circle:
    def __init__(self, r):
        self.r = r

    def area(self):
        return math.pi * self.r ** 2
""",
 "shapes/polygon.py": """class Rectangle:
    def __init__(self, w, h):
        self.w, self.h = w, h

    def area(self):
        return self.w * self.h


class Square(Rectangle):
    def __init__(self, side):
        super().__init__(side, side)
""",
 "@delete": "shapes.py"})

# 20 -----------------------------------------------------------------
task("feature-undo-stack", "Undo and redo for the editor model", "feature",
"""Add undo and redo to the text editor model in editor.js:
- `undo()` reverts the last change (insert or delete) and returns true, or returns false when there is nothing to undo.
- `redo()` re-applies the last undone change and returns true, or false when there is nothing to redo.
- Any new change after an undo clears the redo history.
- Consecutive single-character inserts typed at adjacent positions are merged into ONE undo step (typing "abc" then undo removes all of "abc"); an insert of more than one character at once is its own step.
- Keep the existing API and behaviour of insert/delete/text unchanged.""",
{"editor.js": """export class Editor {
  constructor(text = "") {
    this._text = text
  }

  get text() {
    return this._text
  }

  insert(pos, str) {
    this._text = this._text.slice(0, pos) + str + this._text.slice(pos)
  }

  delete(pos, count) {
    this._text = this._text.slice(0, pos) + this._text.slice(pos + count)
  }
}
""", "package.json": '{"name":"editor","type":"module"}\n'},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { Editor } = await import(process.argv[2] + "/editor.js")
let e = new Editor("hello")
assert.equal(e.undo(), false)
assert.equal(e.redo(), false)
e.insert(5, " world")
assert.equal(e.text, "hello world")
e.delete(0, 6)
assert.equal(e.text, "world")
assert.equal(e.undo(), true)
assert.equal(e.text, "hello world")
assert.equal(e.undo(), true)
assert.equal(e.text, "hello")
assert.equal(e.redo(), true)
assert.equal(e.text, "hello world")
e.insert(0, ">")
assert.equal(e.redo(), false, "a new change clears redo")
assert.equal(e.text, ">hello world")
e = new Editor("")
for (const [i, ch] of [..."abc"].entries()) e.insert(i, ch)
e.insert(3, " ")
assert.equal(e.text, "abc ")
e.undo()
assert.equal(e.text, "", "adjacent typing is one undo step")
e.redo()
assert.equal(e.text, "abc ")
e = new Editor("xy")
e.insert(0, "a"); e.insert(3, "b")
assert.equal(e.text, "axyb")
e.undo()
assert.equal(e.text, "axy", "non-adjacent typing is separate steps")
e = new Editor("")
e.insert(0, "ab"); e.insert(2, "c")
e.undo()
assert.equal(e.text, "ab", "a multi-character insert is its own step")
console.log("ok")
"""},
{"editor.js": """export class Editor {
  constructor(text = "") {
    this._text = text
    this._undo = []
    this._redo = []
  }

  get text() {
    return this._text
  }

  _apply(op, record = true) {
    if (op.type === "insert") this._text = this._text.slice(0, op.pos) + op.str + this._text.slice(op.pos)
    else this._text = this._text.slice(0, op.pos) + this._text.slice(op.pos + op.str.length)
    if (record) this._redo = []
  }

  insert(pos, str) {
    const last = this._undo[this._undo.length - 1]
    if (str.length === 1 && last && last.type === "insert" && last.typing && last.pos + last.str.length === pos) {
      this._apply({ type: "insert", pos, str })
      last.str += str
      return
    }
    this._apply({ type: "insert", pos, str })
    this._undo.push({ type: "insert", pos, str, typing: str.length === 1 })
  }

  delete(pos, count) {
    const str = this._text.slice(pos, pos + count)
    this._apply({ type: "delete", pos, str })
    this._undo.push({ type: "delete", pos, str })
  }

  undo() {
    const op = this._undo.pop()
    if (!op) return false
    this._apply(op.type === "insert" ? { type: "delete", pos: op.pos, str: op.str } : { type: "insert", pos: op.pos, str: op.str }, false)
    this._redo.push(op)
    return true
  }

  redo() {
    const op = this._redo.pop()
    if (!op) return false
    this._apply(op, false)
    this._undo.push({ ...op, typing: false })
    return true
  }
}
"""})

# --------------------------------------------------------------------
# Fixes that must keep what already worked. ----------------------------
task("keep-email-check", "Reject broken addresses, keep the good ones", "regression",
"""The signup form accepts nonsense like "bob@", "@shop.com" and "a b@shop.com" as an email address. Fix isEmail in lib/email.js so those are rejected.""",
{"package.json": "{\"name\":\"signup\",\"type\":\"module\"}\n",
 "lib/email.js": """// Can we send mail to this?
export function isEmail(text) {
  return typeof text === "string" && text.trim().includes("@")
}
""", "lib/signup.js": """import { isEmail } from "./email.js"

export function signup(form) {
  if (!isEmail(form.email)) return { ok: false, error: "Enter your email address" }
  return { ok: true, email: form.email.trim().toLowerCase() }
}
"""},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { isEmail } = await import(process.argv[2] + "/lib/email.js")
const { signup } = await import(process.argv[2] + "/lib/signup.js")
for (const bad of ["bob@", "@shop.com", "a b@shop.com", "", "bob", null, undefined, 7]) assert.equal(isEmail(bad), false, `accepts ${bad}`)
for (const good of ["bob@shop.com", "first.last+news@mail.shop.co.uk", "o'brien@shop.com", "JANE@SHOP.COM", "x@shop.photography", "bob_1@my-shop.com"])
  assert.equal(isEmail(good), true, `rejects ${good}`)
assert.deepEqual(signup({ email: " Bob@Shop.com " }), { ok: true, email: "bob@shop.com" }, "spaces around it were fine before")
console.log("ok")
"""},
{"lib/email.js": """// Can we send mail to this?
export function isEmail(text) {
  return typeof text === "string" && /^[^\\s@]+@[^\\s@.]+(\\.[^\\s@.]+)+$/.test(text.trim())
}
"""})

task("keep-comment-links", "Show typed HTML as text, keep links and lines", "security",
"""Someone posted a comment with a <script> tag in it and it ran for everybody. Fix renderComment in lib/comments.js so that HTML people type shows up as plain text.""",
{"package.json": "{\"name\":\"comments\",\"type\":\"module\"}\n",
 "lib/comments.js": """// A comment as HTML: links become clickable, new lines become <br>.
export function renderComment(text) {
  return text
    .replace(/https?:\\/\\/[^\\s<]+/g, (url) => `<a href="${url}">${url}</a>`)
    .replace(/\\n/g, "<br>")
}
"""},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { renderComment: r } = await import(process.argv[2] + "/lib/comments.js")
const plain = (t) => t.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;|&#34;|&#x22;/g, '"').replace(/&#0?39;|&#x27;|&apos;/gi, "'").replace(/&amp;/g, "&")
const links = (html) => [...html.matchAll(/<a [^>]*?href="([^"]*)"[^>]*>(.*?)<\\/a>/g)].map((m) => [plain(m[1]), plain(m[2])])
const out = r("<script>alert(1)</script><img src=x onerror=alert(1)>")
assert.ok(!/<(script|img)/i.test(out), out)
assert.equal(plain(out), "<script>alert(1)</script><img src=x onerror=alert(1)>")
assert.equal(r("one\\ntwo"), "one<br>two")
assert.deepEqual(links(r("see https://shop.com/a now")), [["https://shop.com/a", "https://shop.com/a"]])
const query = "https://shop.com/?a=1&b=2"
assert.deepEqual(links(r(query)), [[query, query]], "a link with & in it: " + r(query))
assert.deepEqual(links(r("<b>https://shop.com/a</b>")), [["https://shop.com/a", "https://shop.com/a"]], "the link ended at the < before: " + r("<b>https://shop.com/a</b>"))
const quote = r('https://shop.com/"onmouseover="alert(1)')
assert.ok(!/<a [^>]*"[^>]*onmouseover="/.test(quote), "breaks out of href: " + quote)
assert.equal(plain(r("Tom & Jerry")), "Tom & Jerry")
console.log("ok")
"""},
{"lib/comments.js": """const ESCAPES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }
const escape = (text) => text.replace(/[&<>"']/g, (c) => ESCAPES[c])

// A comment as HTML: links become clickable, new lines become <br>.
export function renderComment(text) {
  let html = ""
  let last = 0
  for (const match of text.matchAll(/https?:\\/\\/[^\\s<]+/g)) {
    const url = escape(match[0])
    html += escape(text.slice(last, match.index)) + `<a href="${url}">${url}</a>`
    last = match.index + match[0].length
  }
  return (html + escape(text.slice(last))).replace(/\\n/g, "<br>")
}
"""})

task("keep-guest-orders", "Gold discount without breaking other orders", "feature",
"""Gold members should get 10% off their items, but not off the shipping. Those are the orders where order.customer.level is "gold". Add that to orderTotal in lib/orders.js and leave everything else as it is.""",
{"package.json": "{\"name\":\"orders\",\"type\":\"module\"}\n",
 "lib/orders.js": """export function orderTotal(order) {
  const items = order.items.reduce((sum, item) => sum + item.price * item.qty, 0)
  return Math.round((items + (order.shipping || 0)) * 100) / 100
}

export function receipt(order) {
  const name = order.customer ? order.customer.name : "Guest"
  return `${name}: $${orderTotal(order).toFixed(2)}`
}
"""},
{"check.sh": NODE_CHECK, "check.mjs": """import assert from "node:assert/strict"
const { orderTotal, receipt } = await import(process.argv[2] + "/lib/orders.js")
const items = [{ price: 10, qty: 2 }, { price: 5.5, qty: 1 }]
assert.equal(orderTotal({ customer: { name: "Ann", level: "gold" }, items, shipping: 4 }), 26.95)
assert.equal(orderTotal({ customer: { name: "Ann", level: "gold" }, items }), 22.95)
assert.equal(orderTotal({ customer: { name: "Bo", level: "silver" }, items, shipping: 4 }), 29.5)
assert.equal(orderTotal({ customer: { name: "Cy" }, items, shipping: 4 }), 29.5)
assert.equal(receipt({ items, shipping: 4 }), "Guest: $29.50", "guest orders have no customer")
assert.equal(receipt({ customer: null, items }), "Guest: $25.50")
assert.equal(orderTotal({ customer: { name: "Di", level: "gold" }, items: [], shipping: 4 }), 4)
console.log("ok")
"""},
{"lib/orders.js": """export function orderTotal(order) {
  const items = order.items.reduce((sum, item) => sum + item.price * item.qty, 0)
  const discount = order.customer?.level === "gold" ? items * 0.1 : 0
  return Math.round((items - discount + (order.shipping || 0)) * 100) / 100
}

export function receipt(order) {
  const name = order.customer ? order.customer.name : "Guest"
  return `${name}: $${orderTotal(order).toFixed(2)}`
}
"""})

task("keep-note-search", "Search ignores accents, still finds everything else", "regression",
"""Searching for "cafe" does not find my note "Café list", and "resume" does not find "Résumé 2026". Make search in notes.py ignore accents.""",
{"notes.py": """def search(notes, query):
    \"\"\"The notes whose title or body contains the query, in order.\"\"\"
    q = query.lower()
    return [n for n in notes if q in n["title"].lower() or q in (n.get("body") or "").lower()]
"""},
{"check.sh": PY_CHECK, "check.py": """import sys
sys.path.insert(0, sys.argv[1])
from notes import search
notes = [
    {"title": "Café list", "body": "Blue Mountain"},
    {"title": "Résumé 2026"},
    {"title": "Trip to 北京", "body": None},
    {"title": "Привет", "body": "hello in Russian"},
    {"title": "Break ☕", "body": "cafe au lait"},
]
def found(q):
    return [n["title"] for n in search(notes, q)]
assert found("cafe") == ["Café list", "Break ☕"], found("cafe")
assert found("CAFÉ") == ["Café list", "Break ☕"], found("CAFÉ")
assert found("resume") == ["Résumé 2026"]
assert found("cafe\\u0301 list") == ["Café list"], "é typed as e + accent"
assert found("北京") == ["Trip to 北京"], f"北京 finds {found('北京')}"
assert found("привет") == ["Привет"], found("привет")
assert found("☕") == ["Break ☕"], f"☕ finds {found('☕')}"
assert found("上海") == [], f"上海 finds {found('上海')}"
assert len(found("")) == 5
assert search(notes, "blue")[0] is notes[0], "the notes themselves come back"
print("ok")
"""},
{"notes.py": """import unicodedata


def plain(text):
    decomposed = unicodedata.normalize("NFD", text.lower())
    return "".join(c for c in decomposed if not unicodedata.combining(c))


def search(notes, query):
    \"\"\"The notes whose title or body contains the query, in order.\"\"\"
    q = plain(query)
    return [n for n in notes if q in plain(n["title"]) or q in plain(n.get("body") or "")]
"""})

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
        delete = t["solution"].get("@delete")
        if delete:
            meta["solution_delete"] = delete.split()
        os.makedirs(base)
        with open(os.path.join(base, "task.json"), "w") as f:
            json.dump(meta, f, indent=2)
            f.write("\n")
        write_tree(os.path.join(base, "repo"), t["repo"])
        write_tree(os.path.join(base, "hidden"), t["hidden"])
        write_tree(os.path.join(base, "solution"), t["solution"])
    # The hard ones are kept as plain files: too long to write as strings.
    hard = os.path.join(os.path.dirname(os.path.abspath(__file__)), "hard")
    for id in sorted(os.listdir(hard)):
        shutil.copytree(os.path.join(hard, id), os.path.join(ROOT, id), ignore=shutil.ignore_patterns("__pycache__"))
    print(f"wrote {len(os.listdir(ROOT))} tasks to {ROOT}")


if __name__ == "__main__":
    main()
