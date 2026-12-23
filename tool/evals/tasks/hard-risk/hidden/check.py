import random, sys, time
sys.path.insert(0, sys.argv[1])
from decimal import Decimal
from risk import flags

def slow(payments):
    """The suspicious payments: a list of (id, reasons), in the order given.

    A payment is a dict with id, card, time (whole seconds), amount (a text
    such as "12.50") and country. The payments come in any order.
    """
    out = []
    for i, p in enumerate(payments):
        before = [
            q for j, q in enumerate(payments)
            if q["card"] == p["card"] and (q["time"], j) < (p["time"], i)
        ]
        reasons = []
        if sum(1 for q in before if p["time"] - q["time"] <= 600) >= 3:
            reasons.append("many")
        day = [Decimal(q["amount"]) for q in before if p["time"] - q["time"] < 86400]
        if sum(day) + Decimal(p["amount"]) > 1000:
            reasons.append("sum")
        if day and Decimal(p["amount"]) > 5 * max(day):
            reasons.append("jump")
        recent = {q["country"] for q in before if p["time"] - q["time"] <= 3600}
        if recent and p["country"] not in recent:
            reasons.append("country")
        if reasons:
            out.append((p["id"], reasons))
    return out


def make(rng, n, cards, span, amounts):
    return [dict(id=f"p{i % (n - 1)}", card=rng.choice(cards), time=rng.randrange(span) // rng.choice([1, 300]) * rng.choice([1, 300]), amount=rng.choice(amounts), country=rng.choice(["JM", "JM", "JM", "US"])) for i in range(n)]


assert flags([]) == []
P = lambda id, time, amount="1.00", country="JM", card="a": dict(id=id, card=card, time=time, amount=amount, country=country)
edges = [
    [P("a", 0), P("b", 0), P("c", 0), P("d", 600), P("e", 601)],
    [P("d", 5), P("c", 5), P("b", 5), P("a", 5)],
    [P("a", 0, "999.99"), P("b", 10, "0.01"), P("c", 20, "0.01"), P("d", 86400, "0.02"), P("e", 86399, "1000.00")],
    [P("a", 0, "10"), P("b", 1, "50"), P("c", 2, "250.01"), P("d", 86401, "1250.05"), P("e", 86402, "1300")],
    [P("a", 0, country="US"), P("b", 3600), P("c", 7200, country="US"), P("d", 7201, country="FR"), P("e", 99999, country="US")],
    [P("a", 100, "0.00"), P("b", 101, "0.01"), P("c", 102, "0.00")],
    [P("a", 0, "0.1"), P("b", 1, "0.2"), P("c", 2, "999.7"), P("d", 3, "0.10")],
    [P("a", -50), P("b", -700), P("c", 0), P("d", -10), P("e", -20)],
]
for given in edges:
    copy = [dict(p) for p in given]
    got = flags(given)
    assert got == slow(copy), f"{given} gives {got}, not {slow(copy)}"
    assert given == copy, "it changed the payments"
rng = random.Random(7)
for k in range(250):
    given = make(rng, rng.randrange(2, 60), "ab"[: rng.randrange(1, 3)], rng.choice([900, 5000, 100000, 300000]), ["0.00", "1.10", "5.50", "5.51", "27.50", "199.99", "333.33", "1000"])
    got, want = flags(given), slow(given)
    assert got == want, f"differs on {given}: {got}, not {want}"
# A small taste first, so a slow answer fails in seconds, not minutes.
small = make(rng, 6000, ["x"], 86400 * 3, ["1.10", "5.50", "27.51", "0.01"])
t = time.time()
flags(small)
assert time.time() - t < 2, f"6000 payments on 1 card took {time.time() - t:.0f} s; 200000 would take far too long"
for cards in (["x"], [f"c{i}" for i in range(5000)]):
    big = make(rng, 200000, cards, 86400 * 3, ["1.10", "5.50", "27.51", "0.01"])
    t = time.time()
    flags(big)
    assert time.time() - t < 12, f"200000 payments on {len(cards)} card(s) took {time.time() - t:.0f} s"
print("ok")
