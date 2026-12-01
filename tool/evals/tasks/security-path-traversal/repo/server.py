import os
from urllib.parse import unquote

PUBLIC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "public")


def resolve_public_path(url_path):
    """Map a URL path like /docs/readme.txt to a file inside public/."""
    relative = unquote(url_path).lstrip("/")
    return os.path.join(PUBLIC, relative)
