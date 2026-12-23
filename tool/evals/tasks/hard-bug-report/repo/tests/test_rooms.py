import os
import tempfile
import unittest
from datetime import datetime

from rooms import service
from rooms.store import Store


class RoomsTest(unittest.TestCase):
    def test_books_a_room(self):
        with tempfile.TemporaryDirectory() as folder:
            store = Store(os.path.join(folder, "rooms.json"), [])
            booking = service.book(store, "Blue", datetime(2026, 3, 2, 9), datetime(2026, 3, 2, 10), "Ana")
            self.assertEqual(booking.id, 1)


if __name__ == "__main__":
    unittest.main()
