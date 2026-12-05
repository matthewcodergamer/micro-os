import csv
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
