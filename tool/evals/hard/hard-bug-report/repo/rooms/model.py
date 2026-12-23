from dataclasses import dataclass
from datetime import datetime


@dataclass
class Booking:
    id: int
    room: str
    start: datetime
    end: datetime
    who: str

    def overlaps(self, start, end):
        return self.start <= end and start <= self.end


def parse_time(text):
    return datetime.strptime(text, "%Y-%m-%dT%H:%M")


def format_time(time):
    return time.strftime("%Y-%m-%dT%I:%M")
