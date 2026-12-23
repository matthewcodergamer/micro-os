from collections import Counter, defaultdict, deque
from decimal import Decimal


def flags(payments):
    """The suspicious payments: a list of (id, reasons), in the order given.

    A payment is a dict with id, card, time (whole seconds), amount (a text
    such as "12.50") and country. The payments come in any order.
    """
    cards = defaultdict(list)
    for i, p in enumerate(payments):
        cards[p["card"]].append((p["time"], i))
    found = {}
    for order in cards.values():
        order.sort()
        ten, hour, day = deque(), deque(), deque()  # the last 10 minutes, hour and day
        countries = Counter()
        top = deque()  # falling amounts of the day: the first is its maximum
        total = Decimal(0)
        for time, i in order:
            p = payments[i]
            amount, country = Decimal(p["amount"]), p["country"]
            while ten and time - ten[0] > 600:
                ten.popleft()
            while hour and time - hour[0][0] > 3600:
                old = hour.popleft()[1]
                countries[old] -= 1
                if not countries[old]:
                    del countries[old]
            while day and time - day[0][0] >= 86400:
                total -= day.popleft()[1]
            while top and time - top[0][0] >= 86400:
                top.popleft()
            reasons = []
            if len(ten) >= 3:
                reasons.append("many")
            if total + amount > 1000:
                reasons.append("sum")
            if day and amount > 5 * top[0][1]:
                reasons.append("jump")
            if countries and country not in countries:
                reasons.append("country")
            if reasons:
                found[i] = (p["id"], reasons)
            ten.append(time)
            hour.append((time, country))
            countries[country] += 1
            day.append((time, amount))
            total += amount
            while top and top[-1][1] <= amount:
                top.pop()
            top.append((time, amount))
    return [found[i] for i in sorted(found)]
