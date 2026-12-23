import argparse
from datetime import datetime

from . import service
from .model import parse_time
from .store import Store


def main(argv=None):
    parser = argparse.ArgumentParser(prog="rooms")
    commands = parser.add_subparsers(dest="command", required=True)
    book = commands.add_parser("book")
    book.add_argument("room")
    book.add_argument("start", type=parse_time)
    book.add_argument("end", type=parse_time)
    book.add_argument("--who", default="someone")
    show = commands.add_parser("list")
    show.add_argument("date", type=lambda text: datetime.strptime(text, "%Y-%m-%d").date())
    cancel = commands.add_parser("cancel")
    cancel.add_argument("id", type=int)
    report = commands.add_parser("report")
    report.add_argument("month", type=lambda text: datetime.strptime(text, "%Y-%m"))
    args = parser.parse_args(argv)

    store = Store().load()
    if args.command == "book":
        try:
            booking = service.book(store, args.room, args.start, args.end, args.who)
        except (service.Conflict, ValueError) as error:
            print(f"Not booked: {error}")
            return 1
        print(f"Booked {booking.room} as number {booking.id}")
    elif args.command == "list":
        for b in service.day(store, args.date):
            print(f"{b.id}  {b.start:%H:%M}-{b.end:%H:%M}  {b.room}  {b.who}")
    elif args.command == "cancel":
        if not service.cancel(store, args.id):
            print(f"There is no booking {args.id}")
            return 1
        print("Cancelled")
    elif args.command == "report":
        for room, hours in service.report(store, args.month.year, args.month.month):
            print(f"{room}: {hours:g} h")
    return 0
