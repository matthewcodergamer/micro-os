import csv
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
