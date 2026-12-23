from datetime import datetime, timedelta


class Conflict(Exception):
    pass


def same_room(a, b):
    return a.strip().casefold() == b.strip().casefold()


def book(store, room, start, end, who):
    room = room.strip()
    if end <= start:
        raise ValueError("the end must be after the start")
    for booking in store.bookings:
        if same_room(booking.room, room) and booking.overlaps(start, end):
            raise Conflict(f"{room} is taken by {booking.who}")
    booking = store.add(room, start, end, who)
    store.save()
    return booking


def cancel(store, id):
    found = store.remove(id)
    if found:
        store.save()
    return found


def day(store, date):
    start = datetime(date.year, date.month, date.day)
    return sorted(
        (b for b in store.bookings if b.overlaps(start, start + timedelta(days=1))),
        key=lambda b: (b.start, b.room),
    )


def report(store, year, month):
    first = datetime(year, month, 1)
    after = datetime(year + month // 12, month % 12 + 1, 1)
    hours, names = {}, {}
    for b in store.bookings:
        if b.overlaps(first, after):
            key = b.room.strip().casefold()
            names.setdefault(key, b.room)
            hours[key] = hours.get(key, 0) + (min(b.end, after) - max(b.start, first)).total_seconds() / 3600
    return sorted(((names[key], total) for key, total in hours.items()), key=lambda item: (-item[1], item[0]))
