# rooms

Books meeting rooms from the command line.

    python3 -m rooms book "Blue" 2026-03-02T09:00 2026-03-02T10:00 --who Ana
    python3 -m rooms list 2026-03-02
    python3 -m rooms cancel 3
    python3 -m rooms report 2026-03

Bookings are kept in rooms.json in the current folder. Times are local. A
booking may end exactly when the next one starts. `report` prints the booked
hours of a month per room, most used first; a booking over midnight at the end
of a month counts for each month with the part that lies in it.

Tests: `python3 -m unittest`
