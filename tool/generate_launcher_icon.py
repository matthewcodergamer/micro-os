#!/usr/bin/env python3
"""Build the Misty OS launcher icon assets from the approved icon layers.

The icon is drawn by ``tool/design/make_app_icon.py`` as the two layers an
Android adaptive icon is made of (108 dp each, only the middle 72 dp visible
through the launcher's mask):

* ``tool/design/brand/misty-app-icon/background.png`` sky and misty hills
* ``tool/design/brand/misty-app-icon/foreground.png`` cloud and mist lines

``playstore-icon-512.png`` in the repository root is the same icon as the
store (and a squircle launcher) shows it. This script only resamples; it
never redraws, so the installed APK shows exactly the approved art.

Outputs (consumed by ``flutter_launcher_icons.yaml``):

* ``misty_icon.png``        legacy launcher icon (the visible icon, opaque)
* ``misty_foreground.png`` adaptive foreground (transparent, full 108 dp)
* ``misty_background.png`` adaptive background (opaque, full 108 dp)
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
LAYERS = ROOT / "tool" / "design" / "brand" / "misty-app-icon"
STORE_ICON = ROOT / "playstore-icon-512.png"
OUT = ROOT / "assets" / "icon"
SIZE = 1024


def main() -> None:
    for required in (LAYERS / "background.png", LAYERS / "foreground.png", STORE_ICON):
        if not required.exists():
            raise SystemExit(f"Approved icon layer missing: {required}")

    OUT.mkdir(parents=True, exist_ok=True)

    background = Image.open(LAYERS / "background.png").convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)
    foreground = Image.open(LAYERS / "foreground.png").convert("RGBA").resize((SIZE, SIZE), Image.LANCZOS)
    legacy = Image.open(STORE_ICON).convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)

    background.save(OUT / "misty_background.png", optimize=True)
    foreground.save(OUT / "misty_foreground.png", optimize=True)
    legacy.save(OUT / "misty_icon.png", optimize=True)

    print(f"Launcher layers written to {OUT}")


if __name__ == "__main__":
    main()
