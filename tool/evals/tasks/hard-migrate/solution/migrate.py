import json
import sqlite3
from datetime import datetime
from decimal import ROUND_HALF_UP, Decimal


class MigrationError(Exception):
    pass


NEW = [
    "CREATE TABLE customers(id INTEGER PRIMARY KEY, name TEXT NOT NULL, email TEXT UNIQUE)",
    "CREATE TABLE orders(id INTEGER PRIMARY KEY, customer_id INTEGER NOT NULL REFERENCES customers(id), total_cents INTEGER NOT NULL, created TEXT NOT NULL)",
    "CREATE TABLE order_items(order_id INTEGER NOT NULL REFERENCES orders(id), position INTEGER NOT NULL, sku TEXT NOT NULL, qty INTEGER NOT NULL, price_cents INTEGER NOT NULL, PRIMARY KEY (order_id, position))",
]


def _cents(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"not an amount: {value!r}")
    return int((Decimal(str(value)) * 100).quantize(Decimal(1), rounding=ROUND_HALF_UP))


def _items(text):
    items = json.loads(text)
    if not isinstance(items, list):
        raise ValueError("items is not a list")
    found = []
    for item in items:
        sku, qty = item["sku"], item["qty"]
        if not isinstance(sku, str) or isinstance(qty, bool) or not isinstance(qty, int):
            raise ValueError(f"not an item: {item!r}")
        found.append((sku, qty, _cents(item["price"])))
    return found


def migrate(path):
    db = sqlite3.connect(path, isolation_level=None)
    try:
        if db.execute("PRAGMA user_version").fetchone()[0] >= 2:
            return
        db.execute("BEGIN IMMEDIATE")
        try:
            _move(db)
            db.execute("PRAGMA user_version = 2")
            db.execute("COMMIT")
        except BaseException:
            db.execute("ROLLBACK")
            raise
    finally:
        db.close()


def _move(db):
    orders = []
    for id, name, email, items, total, created in db.execute(
        "SELECT id, customer_name, customer_email, items, total, created FROM orders ORDER BY id"
    ):
        try:
            day = datetime.strptime(created, "%d/%m/%Y").strftime("%Y-%m-%d")
            orders.append((id, name or "", (email or "").strip().lower(), _items(items), _cents(total), day))
        except (ValueError, TypeError, KeyError, ArithmeticError) as error:
            raise MigrationError(f"order {id} cannot be moved: {error}") from error
    db.execute("ALTER TABLE orders RENAME TO old_orders")
    for sql in NEW:
        db.execute(sql)
    db.execute("DROP TABLE old_orders")
    names = {}
    for id, name, email, _, _, day in orders:
        if email and (email not in names or (day, id) > names[email][0]):
            names[email] = ((day, id), name)
    customers = {}
    for id, name, email, items, total, day in orders:
        customer = customers.get(email) if email else None
        if customer is None:
            shown = names[email][1] if email else name
            customer = db.execute("INSERT INTO customers(name, email) VALUES (?, ?)", (shown, email or None)).lastrowid
            if email:
                customers[email] = customer
        db.execute("INSERT INTO orders VALUES (?, ?, ?, ?)", (id, customer, total, day))
        db.executemany("INSERT INTO order_items VALUES (?, ?, ?, ?, ?)", [(id, i, *item) for i, item in enumerate(items)])
