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
            rows.append({"what": row["description"], "amount_cents": to_cents(row["amount"])})
    return rows


def load_entries(manual_path, bank_path):
    return load_manual(manual_path) + load_bank(bank_path)
