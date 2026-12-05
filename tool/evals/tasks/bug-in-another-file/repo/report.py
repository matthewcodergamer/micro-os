from ledger.load import load_entries
from ledger.money import format_money


def monthly_total(entries):
    return sum(e["amount_cents"] for e in entries)


if __name__ == "__main__":
    entries = load_entries("data/manual.json", "data/bank.csv")
    print(format_money(monthly_total(entries)))
