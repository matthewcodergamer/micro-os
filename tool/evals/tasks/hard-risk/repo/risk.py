from decimal import Decimal


def flags(payments):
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
