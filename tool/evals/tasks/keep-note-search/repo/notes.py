def search(notes, query):
    """The notes whose title or body contains the query, in order."""
    q = query.lower()
    return [n for n in notes if q in n["title"].lower() or q in (n.get("body") or "").lower()]
