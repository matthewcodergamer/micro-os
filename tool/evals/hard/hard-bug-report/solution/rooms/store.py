import json
import os

from .model import Booking, format_time, parse_time


class Store:
    def __init__(self, path="rooms.json", bookings=None):
        self.path = path
        self.bookings = [] if bookings is None else bookings
        self.last_id = max((b.id for b in self.bookings), default=0)

    def load(self):
        if os.path.exists(self.path):
            with open(self.path, encoding="utf-8") as file:
                data = json.load(file)
            self.bookings = [
                Booking(item["id"], item["room"], parse_time(item["start"]), parse_time(item["end"]), item["who"])
                for item in data
            ]
            self.last_id = max((b.id for b in self.bookings), default=0)
        return self

    def save(self):
        with open(self.path, "w", encoding="utf-8") as file:
            json.dump(
                [
                    {"id": b.id, "room": b.room, "start": format_time(b.start), "end": format_time(b.end), "who": b.who}
                    for b in self.bookings
                ],
                file,
            )

    def add(self, room, start, end, who):
        self.last_id += 1
        booking = Booking(self.last_id, room, start, end, who)
        self.bookings.append(booking)
        return booking

    def remove(self, id):
        kept = [b for b in self.bookings if b.id != id]
        found = len(kept) < len(self.bookings)
        self.bookings[:] = kept
        return found
