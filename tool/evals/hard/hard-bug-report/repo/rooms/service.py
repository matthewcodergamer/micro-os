from datetime import timedelta


class Conflict(Exception):
    pass


def same_room(a, b):
    return a == b


def book(store, room, start, end, who):
    room = room.strip()
    if end < start:
        raise ValueError("the end must be after the start")
    for booking in store.bookings:
        if same_room(booking.room, room) and booking.overlaps(start, end):
            raise Conflict(f"{room} is taken by {booking.who}")
    booking = store.add(room, start, end, who)
    store.save()
    return booking


def cancel(store, id):
    store.remove(id)
    store.save()


def day(store, date):
    return sorted(
        (b for b in store.bookings if b.start.date() == date),
        key=lambda b: (b.start, b.room),
    )


def report(store, year, month):
    hours = {}
    for b in store.bookings:
        if b.start.year == year and b.start.month == month:
            hours[b.room] = hours.get(b.room, 0) + (b.end - b.start).seconds / 3600
    return sorted(hours.items(), key=lambda item: item[1])
