import unicodedata


def plain(text):
    decomposed = unicodedata.normalize("NFD", text.lower())
    return "".join(c for c in decomposed if not unicodedata.combining(c))


def search(notes, query):
    """The notes whose title or body contains the query, in order."""
    q = plain(query)
    return [n for n in notes if q in plain(n["title"]) or q in plain(n.get("body") or "")]
