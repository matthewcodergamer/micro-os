import sys
sys.path.insert(0, sys.argv[1])
from inventory import new_item, tag, Item
a = tag(new_item("a"), "sale")
b = new_item("b")
assert a.tags == ["sale"], a.tags
assert b.tags == [], b.tags
c = Item("c"); tag(c, "x"); assert Item("d").tags == []
given = ["keep"]; e = new_item("e", given); tag(e, "more")
assert e.tags == ["keep", "more"]
tag(e, "more"); assert e.tags == ["keep", "more"]
print("ok")
