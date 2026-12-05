#!/usr/bin/env python3
"""Draws the browser edition's icons (web/icons, web/favicon.png) from the
same artwork as the Android launcher icon (tool/bootstrap_android.sh)."""
import os
from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "web")
BG = (16, 21, 34, 255)
BLUE = (102, 183, 255, 255)


def icon(size, maskable=False, rounded=False):
    s = 4  # supersample
    W = size * s
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if rounded:
        d.rounded_rectangle([0, 0, W - 1, W - 1], radius=int(W * 0.225), fill=BG)
    else:
        d.rectangle([0, 0, W, W], fill=BG)
    # The vector is drawn on a 108-unit canvas; maskable icons keep it in the
    # 80 % safe zone, the others fill a little more.
    scale = W / 108 * (0.92 if maskable else 1.18)
    off = (W - 108 * scale) / 2

    def pt(x, y):
        return (off + x * scale, off + y * scale)

    d.rounded_rectangle([*pt(24, 24), *pt(84, 80)], radius=5 * scale, outline=(255, 255, 255, 255), width=max(1, int(4 * scale)))
    d.polygon([pt(37, 43), pt(47, 52), pt(37, 61), pt(41, 65), pt(55, 52), pt(41, 39)], fill=BLUE)
    d.rectangle([*pt(59, 62), *pt(75, 67)], fill=(255, 255, 255, 255))
    d.rectangle([*pt(32, 88), *pt(76, 92)], fill=BLUE)
    return img.resize((size, size), Image.LANCZOS)


os.makedirs(os.path.join(ROOT, "icons"), exist_ok=True)
icon(180).save(os.path.join(ROOT, "icons", "apple-touch-icon.png"))
icon(192).save(os.path.join(ROOT, "icons", "Icon-192.png"))
icon(512).save(os.path.join(ROOT, "icons", "Icon-512.png"))
icon(192, maskable=True).save(os.path.join(ROOT, "icons", "Icon-maskable-192.png"))
icon(512, maskable=True).save(os.path.join(ROOT, "icons", "Icon-maskable-512.png"))
icon(64, rounded=True).save(os.path.join(ROOT, "favicon.png"))
print("wrote web icons")
