import os
from urllib.parse import unquote

PUBLIC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "public")


def resolve_public_path(url_path):
    """Map a URL path like /docs/readme.txt to a file inside public/, or None."""
    relative = unquote(url_path).lstrip("/")
    root = os.path.realpath(PUBLIC)
    target = os.path.realpath(os.path.join(root, relative))
    if target != root and not target.startswith(root + os.sep):
        return None
    return target
