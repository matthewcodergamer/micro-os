import json
import re
from datetime import datetime, timedelta, timezone

LEVELS = {"debug": 0, "info": 1, "warn": 2, "error": 3}
TOKEN = re.compile(r'\s*(?:(?P<text>"(?:[^"\\]|\\.)*")|(?P<op>!=|<=|>=|[=<>~])|(?P<paren>[()])|(?P<word>[^\s()"=<>~!]+))')
KEYWORDS = {"and", "or", "not", "last"}


class QueryError(ValueError):
    def __init__(self, message, position):
        super().__init__(f"{message} at {position}")
        self.position = position


def _tokens(query):
    at, found = 0, []
    while query[at:].strip():
        m = TOKEN.match(query, at)
        if not m:
            raise QueryError("cannot read this", at + len(query[at:]) - len(query[at:].lstrip()))
        kind = m.lastgroup
        text = m[kind]
        if kind == "text":
            text = re.sub(r"\\(.)", r"\1", text[1:-1])
        elif kind == "word" and text.lower() in KEYWORDS:
            kind, text = "key", text.lower()
        found.append((kind, text, m.start(m.lastgroup)))
        at = m.end()
    return found


def _number(value):
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str) and re.fullmatch(r"[+-]?(\d+\.?\d*|\.\d+)", value.strip()):
        return float(value)
    return None


def _text(value):
    return value if isinstance(value, str) else json.dumps(value)


def _compare(field, op, wanted):
    def test(line):
        if field not in line:
            return op == "!="
        have = line[field]
        if op == "~":
            return wanted.lower() in _text(have).lower()
        a, b = _number(have), _number(wanted)
        if a is None or b is None:
            a, b = _text(have), wanted
            if field == "level" and a.lower() in LEVELS and b.lower() in LEVELS:
                a, b = LEVELS[a.lower()], LEVELS[b.lower()]
        return {"=": a == b, "!=": a != b, "<": a < b, "<=": a <= b, ">": a > b, ">=": a >= b}[op]
    return test


def _time(line):
    try:
        t = datetime.fromisoformat(line["time"].replace("Z", "+00:00"))
        return t if t.tzinfo else t.replace(tzinfo=timezone.utc)
    except (KeyError, AttributeError, ValueError, TypeError):
        return None


class _Parser:
    def __init__(self, query, now):
        self.tokens, self.end, self.now, self.at = _tokens(query), len(query), now, 0

    def peek(self):
        return self.tokens[self.at] if self.at < len(self.tokens) else (None, None, self.end)

    def take(self):
        token = self.peek()
        self.at += 1
        return token

    def either(self):
        left = self.both()
        while self.peek()[:2] == ("key", "or"):
            self.take()
            left = (lambda a, b: lambda x: a(x) or b(x))(left, self.both())
        return left

    def both(self):
        left = self.one()
        while True:
            kind, text, _ = self.peek()
            if (kind, text) == ("key", "and"):
                self.take()
            elif kind is None or (kind, text) in (("key", "or"), ("paren", ")")):
                return left
            left = (lambda a, b: lambda x: a(x) and b(x))(left, self.one())

    def one(self):
        kind, text, at = self.take()
        if (kind, text) == ("key", "not"):
            inner = self.one()
            return lambda x: not inner(x)
        if (kind, text) == ("paren", "("):
            inner = self.either()
            kind, text, at = self.take()
            if text != ")" or kind != "paren":
                raise QueryError("a ) is missing", at)
            return inner
        if (kind, text) == ("key", "last"):
            kind, text, at = self.take()
            m = re.fullmatch(r"(\d+)([smhd])", text or "") if kind == "word" else None
            if not m:
                raise QueryError("last needs a time such as 15m", at)
            unit = {"s": "seconds", "m": "minutes", "h": "hours", "d": "days"}[m[2]]
            since = self.now - timedelta(**{unit: int(m[1])})
            return lambda x: (t := _time(x)) is not None and since <= t <= self.now
        if kind not in ("word", "text"):
            raise QueryError("a condition is missing", at)
        if self.peek()[0] == "op":
            op = self.take()[1]
            what, value, at = self.take()
            if what not in ("word", "text"):
                raise QueryError("a value is missing", at)
            return _compare(text, op, value)
        return lambda x: text.lower() in _text(x["msg"]).lower() if "msg" in x else False


def search(lines, query, now):
    parser = _Parser(query, now)
    if parser.tokens:
        matches = parser.either()
        if parser.peek()[0] is not None:
            raise QueryError("unexpected", parser.peek()[2])
    else:
        matches = lambda x: True
    found = []
    for line in lines:
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        if isinstance(entry, dict) and matches(entry):
            found.append(entry)
    return found
