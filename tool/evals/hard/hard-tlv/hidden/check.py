import math, os, random, sys, time, tracemalloc
sys.path.insert(0, os.path.abspath(sys.argv[1]))
from wire import WireError, decode, encode
problems = []


def expect(what, got, want):
    if got != want or type(got) is not type(want):
        problems.append(f"{what}: got {got!r}, expected {want!r}")


def run(fn, *args):
    try:
        return fn(*args)
    except Exception as error:
        return error


def raises(what, kind, fn, *args):
    got = run(fn, *args)
    if not isinstance(got, kind):
        problems.append(f"{what}: got {got!r}, expected {kind.__name__}")


def bad(what, data, offset):
    got = run(decode, bytes(data))
    if not isinstance(got, WireError):
        problems.append(f"{what}: got {str(got)[:80]!r} ({type(got).__name__}), expected WireError")
    elif getattr(got, "offset", None) != offset:
        problems.append(f"{what}: offset {getattr(got, 'offset', None)}, expected {offset}")


for value, data in [
    (None, b"\0"), (False, b"\1"), (True, b"\2"), (0, b"\3\0"), (-1, b"\3\1"), (1, b"\3\2"), (-2, b"\3\3"), (63, b"\3\x7e"), (64, b"\3\x80\1"), (-64, b"\3\x7f"),
    (1.5, b"\4\x3f\xf8\0\0\0\0\0\0"), ("é", b"\5\2\xc3\xa9"), (b"\0\xff", b"\6\2\0\xff"), ([1, [], None], b"\7\3\3\2\7\0\0"), ({}, b"\x08\0"),
    ({"b": 1, "a": 2, "": 3}, b"\x08\3\5\0\3\6\5\1a\3\4\5\1b\3\2"),
]:
    expect(f"encode({value!r})", run(encode, value), data)
    expect(f"decode({data!r})", run(decode, data), value)
expect("a tuple", run(encode, (1, 2)), encode([1, 2]))
expect("a bytearray", run(encode, bytearray(b"ab")), b"\6\2ab")
expect("a memoryview", run(encode, memoryview(b"ab")), b"\6\2ab")
expect("a large length", run(encode, "x" * 300), b"\5\xac\2" + b"x" * 300)
expect("keys sorted by their UTF-8 bytes", list(run(decode, run(encode, {"\U0001f600": 1, "\uffee": 2, "z": 3, "Z": 4}))), ["Z", "z", "\uffee", "\U0001f600"])
for number in (2**63, -(2**63), 2**64 - 1, 10**60, -(10**60), 2**4000):
    expect("a big int", run(decode, run(encode, number)), number)
for number in (0.0, -0.0, math.inf, -math.inf, 5e-324, 1e308):
    expect("a float", math.copysign(1, run(decode, run(encode, number))) if number == 0 else run(decode, run(encode, number)), math.copysign(1, number) if number == 0 else number)
if not isinstance(run(decode, b"\4\x7f\xf0\0\0\0\0\0\1"), float):
    problems.append("a NaN with other bits is refused")
for value in ({1, 2}, object(), 1j, [1, {2}], {"a": object()}):
    raises("another type", TypeError, encode, value)
raises("a key that is no str", TypeError, encode, {1: 2})
raises("mixed keys", TypeError, encode, {"a": 1, 2: 2})
raises("a lone surrogate", ValueError, encode, "\ud800")
raises("a lone surrogate in a key", ValueError, encode, {"\ud800": 1})
if not issubclass(WireError, ValueError):
    problems.append("WireError is not a ValueError")

bad("nothing", b"", 0)
bad("an unknown tag", b"\x09", 0)
bad("an unknown tag inside", b"\7\2\0\xff", 3)
bad("bytes after the value", b"\0\0", 1)
bad("no varint", b"\3", 1)
bad("half a varint", b"\3\x80", 2)
bad("half a float", b"\4\0\0\0", 4)
bad("half a text", b"\5\5abc", 5)
bad("half a list", b"\7\2\0", 3)
bad("half a dict", b"\x08\1\5\1a", 5)
bad("a varint that is too long", b"\3\x80\0", 1)
bad("another one", b"\3\xff\x80\0", 1)
bad("a length that is too long", b"\5\x81\0a", 1)
bad("a count that is too long", b"\7\x80\x80\0", 1)
bad("invalid UTF-8", b"\5\2a\xff", 2)
bad("a surrogate in UTF-8", b"\5\3\xed\xa0\x80", 2)
bad("an overlong character", b"\5\2\xc0\x80", 2)
bad("a key that is not text", b"\x08\1\3\2\0", 2)
bad("keys out of order", b"\x08\2\5\1b\0\5\1a\0", 6)
bad("a key twice", b"\x08\2\5\1a\0\5\1a\0", 6)
nested = []
for _ in range(99):
    nested = [nested]
expect("100 levels", run(decode, run(encode, nested)), nested)
raises("101 levels", ValueError, encode, [nested])
bad("101 levels", b"\7\1" * 100 + b"\7\0", 200)
bad("very many levels", b"\7\1" * 200000, 200)
bad("101 levels of dicts", b"\x08\1\5\0" * 100 + b"\x08\0", 400)
for tag in (5, 6, 7, 8):
    data = bytes([tag]) + b"\xff\xff\xff\xff\xff\x7f" + b"\0"
    tracemalloc.start(); begun = time.time()
    got = run(decode, data)
    peak = tracemalloc.get_traced_memory()[1]; tracemalloc.stop()
    if not isinstance(got, WireError) or peak > 20e6 or time.time() - begun > 2:
        problems.append(f"a huge length with tag {tag}: {got!r}, {peak / 1e6:.0f} MB, {time.time() - begun:.1f} s")
begun = time.time()
got = run(decode, b"\3" + b"\xff" * 200000 + b"\1")
if time.time() - begun > 8:
    problems.append(f"a very long number takes {time.time() - begun:.0f} s")

rng = random.Random(3)


def make(depth=0):
    kind = rng.randrange(8 if depth < 4 else 6)
    if kind < 2: return rng.choice([None, True, False])
    if kind == 2: return rng.choice([1, -1]) * rng.getrandbits(rng.randrange(1, 90))
    if kind == 3: return rng.random()
    if kind == 4: return "".join(rng.choice("aé日😀\0") for _ in range(rng.randrange(6)))
    if kind == 5: return rng.randbytes(rng.randrange(6))
    if kind == 6: return [make(depth + 1) for _ in range(rng.randrange(5))]
    return {str(rng.randrange(20)): make(depth + 1) for _ in range(rng.randrange(5))}


odd = 0
for _ in range(1500):
    value = make(); data = run(encode, value)
    if run(decode, data) != value: odd += 1; continue
    broken = bytearray(data)
    for _ in range(rng.randrange(1, 3)):
        if broken: broken[rng.randrange(len(broken))] = rng.randrange(256)
    got = run(decode, bytes(broken))
    if isinstance(got, WireError): continue
    # Whatever is accepted is exactly what encode writes (NaN keeps no bits).
    if isinstance(got, Exception) or got == got and run(encode, got) != bytes(broken): odd += 1
if odd:
    problems.append(f"{odd} of 1500 random values or damaged messages are handled wrongly")
if problems:
    print("\n".join(problems[:12])); sys.exit(1)
print("ok")
