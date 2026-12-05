import sys
sys.path.insert(0, sys.argv[1])
from slug import slugify as s
assert s("Hello World") == "hello-world"
assert s("  Crème Brûlée!! ") == "creme-brulee"
assert s("Straße & Café") == "strasse-and-cafe"
assert s("A&B") == "a-and-b"
assert s("100% organic --- milk") == "100-organic-milk"
assert s("Hello World", {"separator": "_"}) == "hello_world"
assert s("one two three four", {"max_length": 13}) == "one-two-three"
assert s("one two three four", {"max_length": 12}) == "one-two"
assert s("supercalifragilistic word", {"max_length": 5}) == "super"
assert s("¡¿!!") == "n-a"
assert s("", {"separator": "_"}) == "n_a"
assert s("Ñandú Über") == "nandu-uber"
assert s("x", None) == "x"
print("ok")
