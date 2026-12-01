import csv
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
