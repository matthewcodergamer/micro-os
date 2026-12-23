import calendar
from datetime import datetime, timedelta

MONTHS = {n: i for i, n in enumerate("jan feb mar apr may jun jul aug sep oct nov dec".split(), 1)}
DAYS = {n: i for i, n in enumerate("sun mon tue wed thu fri sat".split())}
FIELDS = [(0, 59, {}), (0, 23, {}), (1, 31, {}), (1, 12, MONTHS), (0, 7, DAYS)]


def field(text, low, high, names):
    def number(s):
        if s.lower() in names:
            return names[s.lower()]
        if not (s.isascii() and s.isdigit()) or not low <= int(s) <= high:
            raise ValueError(f"invalid value {s!r}")
        return int(s)

    out = set()
    for part in text.split(","):
        span, slash, step = part.partition("/")
        if slash and (not (step.isascii() and step.isdigit()) or int(step) == 0):
            raise ValueError(f"invalid step {part!r}")
        if span == "*":
            a, b = low, high
        elif "-" in span:
            a, b = (number(s) for s in span.split("-", 1))
            if a > b:
                raise ValueError(f"invalid range {part!r}")
        else:
            a = number(span)
            b = high if slash else a
        out.update(range(a, b + 1, int(step) if slash else 1))
    return out


def next_run(expr, after):
    """The first time the cron line [expr] runs after [after]."""
    parts = expr.split()
    if len(parts) != 5:
        raise ValueError("a cron line has five fields")
    minutes, hours, days, months, weekdays = (field(p, *f) for p, f in zip(parts, FIELDS))
    weekdays = {d % 7 for d in weekdays}
    either = not parts[2].startswith("*") and not parts[4].startswith("*")
    start = after.replace(second=0, microsecond=0) + timedelta(minutes=1)
    year, month = start.year, start.month
    for _ in range(12 * 40):
        if month in months:
            for day in range(1, calendar.monthrange(year, month)[1] + 1):
                if (year, month, day) < (start.year, start.month, start.day):
                    continue
                a, b = day in days, (calendar.weekday(year, month, day) + 1) % 7 in weekdays
                if not (a or b if either else a and b):
                    continue
                for h in sorted(hours):
                    for m in sorted(minutes):
                        run = datetime(year, month, day, h, m)
                        if run >= start:
                            return run
        month += 1
        if month > 12:
            year, month = year + 1, 1
    return None
