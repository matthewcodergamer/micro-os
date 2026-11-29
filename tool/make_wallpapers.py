"""Regenerate the blurred "glass" copies of every wallpaper.

The shell paints assets/wallpapers/blur/<id>.jpg behind the menu bar, Dock,
widgets and panels, aligned with the full-size wallpaper, which reads as
frosted glass without a live BackdropFilter.

    python3 tool/make_wallpapers.py
"""
import os

from PIL import Image, ImageEnhance, ImageFilter

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
WALL = os.path.join(ROOT, 'assets', 'wallpapers')
BLUR = os.path.join(WALL, 'blur')
os.makedirs(BLUR, exist_ok=True)

for name in sorted(os.listdir(WALL)):
    if not name.endswith('.jpg'):
        continue
    full = Image.open(os.path.join(WALL, name)).convert('RGB')
    width = 360
    height = round(full.height * width / full.width)
    small = full.resize((width, height), Image.LANCZOS)
    glass = ImageEnhance.Color(small.filter(ImageFilter.GaussianBlur(9))).enhance(1.35)
    glass.save(os.path.join(BLUR, name), 'JPEG', quality=88, optimize=True)
    print(f'{name}: {width}x{height}')
