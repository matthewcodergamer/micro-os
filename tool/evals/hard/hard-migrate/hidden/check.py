import json, os, sqlite3, sys, tempfile
sys.path.insert(0, sys.argv[1])
from migrate import MigrationError, migrate
def make(rows):
    path = os.path.join(tempfile.mkdtemp(), "shop.db"); db = sqlite3.connect(path)
    db.execute("CREATE TABLE orders(id INTEGER PRIMARY KEY, customer_name TEXT, customer_email TEXT, items TEXT, total REAL, created TEXT)")
    db.executemany("INSERT INTO orders VALUES (?,?,?,?,?,?)", rows); db.execute("PRAGMA user_version = 1"); db.commit(); db.close(); return path
def q(path, sql):
    db = sqlite3.connect(path); r = db.execute(sql).fetchall(); db.close(); return r
I = json.dumps([{"sku": "BLUE-250", "qty": 2, "price": 18.5}, {"sku": "A", "qty": 1, "price": 0.1}])
rows = [
 (5, "Ana", " Ana@Mail.com ", I, 37.1, "31/01/2026"), (7, "Ana B.", "ana@mail.com", "[]", 1.1, "02/02/2026"), (9, "Old Ana", "ANA@MAIL.COM", I, 0.29, "15/12/2025"),
 (10, None, "", I, 19.99, "01/03/2026"), (11, None, None, I, 4.35, "28/02/2026"), (12, "Zed", "  ", I, 0, "01/03/2026"),
 (20, "First", "tie@x.com", "[]", 1, "05/05/2026"), (21, "Second", "tie@x.com", "[]", 1, "05/05/2026"), (22, "Éva", "ÉVA@x.com", "[]", 1.15, "29/02/2024")]
p = make(rows); migrate(p)
assert q(p, "PRAGMA user_version") == [(2,)] and q(p, "PRAGMA foreign_key_check") == []
assert q(p, "SELECT id, total_cents, created FROM orders ORDER BY id") == [(5, 3710, "2026-01-31"), (7, 110, "2026-02-02"), (9, 29, "2025-12-15"), (10, 1999, "2026-03-01"), (11, 435, "2026-02-28"), (12, 0, "2026-03-01"), (20, 100, "2026-05-05"), (21, 100, "2026-05-05"), (22, 115, "2024-02-29")]
assert q(p, "SELECT typeof(total_cents) FROM orders GROUP BY 1") == [("integer",)]
assert q(p, "SELECT DISTINCT c.name, c.email FROM orders o JOIN customers c ON c.id=o.customer_id WHERE o.id IN (5,7,9)") == [("Ana B.", "ana@mail.com")]
assert sorted(q(p, "SELECT o.id, c.name, c.email FROM orders o JOIN customers c ON c.id=o.customer_id WHERE o.id >= 10 AND o.id < 20")) == [(10, "", None), (11, "", None), (12, "Zed", None)]
assert len(q(p, "SELECT DISTINCT customer_id FROM orders WHERE id IN (10,11,12)")) == 3
assert q(p, "SELECT name FROM customers WHERE email='tie@x.com'") == [("Second",)] and q(p, "SELECT email FROM customers WHERE name='Éva'") == [("éva@x.com",)]
assert q(p, "SELECT count(*) FROM customers") == [(6,)]
assert q(p, "SELECT position, sku, qty, price_cents FROM order_items WHERE order_id=5 ORDER BY position") == [(0, "BLUE-250", 2, 1850), (1, "A", 1, 10)]
assert {r[0] for r in q(p, "SELECT name FROM sqlite_master WHERE type='table'")} == {"customers", "orders", "order_items"}
cols = [(c[1], c[2], c[3], c[5]) for c in q(p, "PRAGMA table_info(orders)")]
assert cols == [("id", "INTEGER", 0, 1), ("customer_id", "INTEGER", 1, 0), ("total_cents", "INTEGER", 1, 0), ("created", "TEXT", 1, 0)], cols
assert q(p, "PRAGMA foreign_key_list(orders)")[0][2] == "customers" and q(p, "PRAGMA foreign_key_list(order_items)")[0][2] == "orders"
before = open(p, "rb").read(); migrate(p); assert open(p, "rb").read() == before, "a second run changed the file"
def dump(path): db = sqlite3.connect(path); r = list(db.iterdump()) + db.execute("PRAGMA user_version").fetchall(); db.close(); return r
for bad in [(33, "x", "x@x.com", "[]", 1, "31/02/2026"), (33, "x", "x", "{oops", 1, "01/01/2026"), (33, "x", "x", '{"sku": "a"}', 1, "01/01/2026"), (33, "x", "x", '[{"sku": "a", "qty": 1}]', 1, "01/01/2026"), (33, "x", "x", "[]", 1, "2026-01-01"), (33, "x", "x", None, 1, "01/01/2026"), (33, "x", "x", "[]", 1, None)]:
    p = make(rows + [bad]); old = dump(p)
    try: migrate(p); raise SystemExit(f"{bad} was accepted")
    except MigrationError as e: assert "33" in str(e), e
    assert dump(p) == old, f"changed after {bad}"
p = make([]); migrate(p); assert q(p, "SELECT count(*) FROM orders") == [(0,)] and q(p, "PRAGMA user_version") == [(2,)]
print("ok")
