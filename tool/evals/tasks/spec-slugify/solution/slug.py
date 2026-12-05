import re
import unicodedata


def slugify(text, options=None):
    options = options or {}
    sep = options.get("separator", "-")
    max_length = options.get("max_length")
    text = (text or "").replace("ß", "ss").replace("&", " and ")
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode("ascii").lower()
    words = [w for w in re.split(r"[^a-z0-9]+", text) if w]
    if not words:
        return f"n{sep}a"
    slug = sep.join(words)
    if max_length is not None and len(slug) > max_length:
        if len(words[0]) > max_length:
            return words[0][:max_length]
        kept = []
        for w in words:
            candidate = sep.join(kept + [w])
            if len(candidate) > max_length:
                break
            kept.append(w)
        slug = sep.join(kept)
    return slug
