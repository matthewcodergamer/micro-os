import json, sys
from datetime import datetime, timezone
sys.path.insert(0, sys.argv[1])
from logs import QueryError, search
NOW = datetime(2026, 5, 1, 12, tzinfo=timezone.utc)
L = [
 {"id": 0, "time": "2026-05-01T11:59:00Z", "level": "warn", "service": "api", "ms": 120, "msg": "Slow request"},
 {"id": 1, "time": "2026-05-01T11:45:00Z", "level": "error", "service": "api", "ms": 9, "msg": "Time out while calling bank"},
 {"id": 2, "time": "2026-05-01T06:30:00-05:00", "level": "info", "service": "web", "ms": "120", "msg": "said \"hi\" and left"},
 {"id": 3, "time": "2026-04-30T12:00:00Z", "level": "debug", "service": "web-2", "msg": "cache or disk"},
 {"id": 4, "time": "never", "level": "error", "msg": "back\\slash"},
 {"id": 5, "level": "info", "service": "api", "ok": True},
 {"id": 6, "time": "2026-05-01T12:00:01Z", "level": "warn", "service": "API", "ms": 1000.5, "msg": "from the future"}]
T = [json.dumps(x) for x in L]
T.insert(2, "not json"); T.insert(4, "[1, 2]"); T.insert(5, ""); T.insert(6, "7")
def q(query, *want):
    got = [x["id"] for x in search(T, query, NOW)]
    assert got == list(want), (query, got, list(want))
ALL = (0, 1, 2, 3, 4, 5, 6)
q("", *ALL); q("   ", *ALL)
q("service=api", 0, 1, 5); q("service = api", 0, 1, 5); q("service != api", 2, 3, 4, 6); q("service~API", 0, 1, 5, 6); q("service=web-2", 3)
q("ms<100", 1); q("ms >= 120", 0, 2, 6); q("ms=120.0", 0, 2); q("ms!=120", 1, 3, 4, 5, 6); q('ms="120"', 0, 2)
q("level>=warn", 0, 1, 4, 6); q("level<info", 3); q("level != error", 0, 2, 3, 5, 6)
q("slow", 0); q('"time out"', 1); q('msg~"TIME OUT"', 1); q('"said \\"hi\\""', 2); q('"back\\\\s"', 4); q('"and"', 2); q('"or"', 3); q("ca", 1, 3)
q("last 15m", 0, 1); q("last 14m", 0); q("last 30m", 0, 1, 2); q("LAST 24h", 0, 1, 2, 3); q("last 1d", 0, 1, 2, 3); q("last 60s", 0)
q("not last 1d", 4, 5, 6); q("not service=api", 2, 3, 4, 6)
q("level=error or level=warn and service=api", 0, 1, 4); q("(level=error or level=warn) and service=api", 0, 1)
q("not level=error service=api", 0, 5); q("NOT (level=error Or service=api)", 2, 3, 6); q("not not slow", 0)
q("service=api level=error or slow", 0, 1); q("service=api and last 2m", 0); q("(((slow)))", 0); q("missing=1"); q("missing!=1", *ALL); q("missing<1"); q("not missing=1", *ALL)
q("service>api", 2, 3); q('service=""')
def bad(query, position):
    try: search(T, query, NOW)
    except QueryError as e: assert isinstance(e, ValueError) and e.position == position, (query, e.position, position); return
    raise AssertionError(f"{query!r} should be refused")
bad("(slow", 5); bad("slow)", 4); bad("service=", 8); bad("service= and slow", 9); bad("and slow", 0); bad("slow or", 7)
bad("=api", 0); bad("a = = b", 4); bad('msg ~ "open', 6); bad("last", 4); bad("last week", 5); bad("last 15", 5); bad("()", 1); bad("not", 3)
print("ok")
