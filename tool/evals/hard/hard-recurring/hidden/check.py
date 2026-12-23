import sys, time
from datetime import datetime, timedelta, timezone
sys.path.insert(0, sys.argv[1])
from recur import occurrences
U = timezone.utc
def d(s): return datetime.fromisoformat(s).replace(tzinfo=U)
def got(rule, a, b): return [x.strftime("%m-%dT%H:%M") for x, _ in occurrences(rule, d(a), d(b))]
NY = {"start": "2026-03-02T09:00", "tz": "America/New_York", "minutes": 60}
assert got({**NY, "every": "day"}, "2026-03-06", "2026-03-10") == ["03-06T14:00", "03-07T14:00", "03-08T13:00", "03-09T13:00"]
r = occurrences({**NY, "every": "day"}, d("2026-03-02"), d("2026-03-03"))
assert r == [(d("2026-03-02T14:00"), d("2026-03-02T15:00"))] and all(x.utcoffset() == timedelta(0) for p in r for x in p)
# skipped and doubled wall times
G = {"start": "2026-03-07T02:30", "tz": "America/New_York", "minutes": 30, "every": "day"}
assert got(G, "2026-03-07", "2026-03-10") == ["03-07T07:30", "03-08T07:30", "03-09T06:30"]
F = {"start": "2026-10-31T01:30", "tz": "America/New_York", "minutes": 90, "every": "day"}
assert got(F, "2026-10-31", "2026-11-03") == ["10-31T05:30", "11-01T05:30", "11-02T06:30"]
assert occurrences(F, d("2026-11-01T00:00"), d("2026-11-02T00:00"))[0][1] == d("2026-11-01T07:00")
H = {"start": "2026-10-03T02:10", "tz": "Australia/Lord_Howe", "minutes": 10, "every": "day"}
assert got(H, "2026-10-02", "2026-10-05") == ["10-02T15:40", "10-03T15:40", "10-04T15:10"]
# weeks
W = {**NY, "start": "2026-03-04T09:00", "every": "week", "days": ["fr", "mo", "we"]}
assert got(W, "2026-03-01", "2026-03-12") == ["03-04T14:00", "03-06T14:00", "03-09T13:00", "03-11T13:00"]
assert got({**W, "interval": 2}, "2026-03-01", "2026-03-24") == ["03-04T14:00", "03-06T14:00", "03-16T13:00", "03-18T13:00", "03-20T13:00"]
assert got({**NY, "every": "week"}, "2026-03-01", "2026-03-17") == ["03-02T14:00", "03-09T13:00", "03-16T13:00"]
S = {**NY, "start": "2026-03-08T09:00", "every": "week", "days": ["mo", "su"], "interval": 2}
assert got(S, "2026-03-01", "2026-03-31") == ["03-08T13:00", "03-16T13:00", "03-22T13:00", "03-30T13:00"]
# months
M = {"start": "2026-01-31T12:00", "tz": "UTC", "minutes": 60, "every": "month"}
assert got(M, "2026-01-01", "2026-08-01") == ["01-31T12:00", "03-31T12:00", "05-31T12:00", "07-31T12:00"]
assert got({**M, "interval": 3}, "2026-01-01", "2027-02-01") == ["01-31T12:00", "07-31T12:00", "10-31T12:00", "01-31T12:00"]
# until, except: local dates
L = {"start": "2026-06-01T23:30", "tz": "America/Jamaica", "minutes": 60, "every": "day", "until": "2026-06-04", "except": ["2026-06-02"]}
assert got(L, "2026-05-01", "2026-07-01") == ["06-02T04:30", "06-04T04:30", "06-05T04:30"]
# the edges of the window
D = {"start": "2026-06-01T10:00", "tz": "UTC", "minutes": 60, "every": "day"}
assert got(D, "2026-06-02T11:00", "2026-06-03T10:00") == []
assert got(D, "2026-06-02T10:59", "2026-06-03T10:01") == ["06-02T10:00", "06-03T10:00"]
assert got({**D, "minutes": 60 * 50}, "2026-06-05T00:00", "2026-06-05T01:00") == ["06-03T10:00", "06-04T10:00"]
K = {"start": "2026-06-01T00:30", "tz": "Pacific/Kiritimati", "minutes": 30, "every": "day"}
assert got(K, "2026-06-01T00:00", "2026-06-02T12:00") == ["06-01T10:30", "06-02T10:30"]
assert got(D, "2026-05-01", "2026-05-20") == []
assert occurrences(D, datetime(2026, 6, 1, 6, tzinfo=timezone(timedelta(hours=-5))), datetime(2026, 6, 2, 5, tzinfo=timezone(timedelta(hours=-5)))) == []
t = time.time(); assert len(got({**D, "start": "1990-01-01T10:00"}, "2026-06-01", "2026-06-11")) == 10; assert time.time() - t < 3
print("ok")
