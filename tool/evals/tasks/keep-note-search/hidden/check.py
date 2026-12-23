import sys
sys.path.insert(0, sys.argv[1])
from notes import search
notes = [
    {"title": "Café list", "body": "Blue Mountain"},
    {"title": "Résumé 2026"},
    {"title": "Trip to 北京", "body": None},
    {"title": "Привет", "body": "hello in Russian"},
    {"title": "Break ☕", "body": "cafe au lait"},
]
def found(q):
    return [n["title"] for n in search(notes, q)]
assert found("cafe") == ["Café list", "Break ☕"], found("cafe")
assert found("CAFÉ") == ["Café list", "Break ☕"], found("CAFÉ")
assert found("resume") == ["Résumé 2026"]
assert found("cafe\u0301 list") == ["Café list"], "é typed as e + accent"
assert found("北京") == ["Trip to 北京"], f"北京 finds {found('北京')}"
assert found("привет") == ["Привет"], found("привет")
assert found("☕") == ["Break ☕"], f"☕ finds {found('☕')}"
assert found("上海") == [], f"上海 finds {found('上海')}"
assert len(found("")) == 5
assert search(notes, "blue")[0] is notes[0], "the notes themselves come back"
print("ok")
