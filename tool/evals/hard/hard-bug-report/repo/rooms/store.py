import json
import os

from .model import Booking, format_time, parse_time


class Store:
    def __init__(self, path="rooms.json", bookings=[]):
        self.path = path
        self.bookings = bookings

    def load(self):
        if os.path.exists(self.path):
            with open(self.path) as file:
                for item in json.load(file):
                    self.bookings.append(
                        Booking(item["id"], item["room"], parse_time(item["start"]), parse_time(item["end"]), item["who"])
                    )
        return self

    def save(self):
        with open(self.path, "w") as file:
            json.dump(
                [
                    {"id": b.id, "room": b.room, "start": format_time(b.start), "end": format_time(b.end), "who": b.who}
                    for b in self.bookings
                ],
                file,
            )

    def add(self, room, start, end, who):
        booking = Booking(len(self.bookings) + 1, room, start, end, who)
        self.bookings.append(booking)
        return booking

    def remove(self, id):
        for booking in self.bookings:
            if booking.id == id:
                self.bookings.remove(booking)
