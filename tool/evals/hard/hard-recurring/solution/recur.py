from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

DAYS = ["mo", "tu", "we", "th", "fr", "sa", "su"]


def _dates(rule, first):
    every, step = rule["every"], rule.get("interval", 1)
    if every == "day":
        day = first
        while True:
            yield day
            day += timedelta(days=step)
    elif every == "week":
        days = sorted({DAYS.index(d) for d in rule.get("days") or [DAYS[first.weekday()]]})
        monday = first - timedelta(days=first.weekday())
        while True:
            for d in days:
                if monday + timedelta(days=d) >= first:
                    yield monday + timedelta(days=d)
            monday += timedelta(weeks=step)
    elif every == "month":
        month = first.year * 12 + first.month - 1
        while True:
            try:
                yield date(month // 12, month % 12 + 1, first.day)
            except ValueError:
                pass
            month += step
    else:
        raise ValueError(f"unknown every: {every}")


def _utc(local, zone):
    # fold=0 is the first of two, and for a skipped time the offset before the
    # gap, which lands exactly the gap's length later.
    return local.replace(tzinfo=zone, fold=0).astimezone(timezone.utc)


def occurrences(rule, start, end):
    zone = ZoneInfo(rule["tz"])
    begin = datetime.fromisoformat(rule["start"])
    length = timedelta(minutes=rule["minutes"])
    until = date.fromisoformat(rule["until"]) if rule.get("until") else None
    skipped = {date.fromisoformat(d) for d in rule.get("except") or []}
    found = []
    last = end.astimezone(zone).date() + timedelta(days=2)
    for day in _dates(rule, begin.date()):
        if day > last or (until and day > until):
            break
        if day in skipped:
            continue
        a = _utc(datetime.combine(day, begin.time()), zone)
        b = a + length
        if a < end and b > start:
            found.append((a, b))
    return found
