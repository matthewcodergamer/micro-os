#!/usr/bin/env python3
"""Draws assets/icons/apps/weather.png: a sky-blue rounded square with a sun
behind a cloud, in the flat style of Misty's other app icons (512 px, the
artwork filling 88 % of the box, soft baked-in shadow)."""
import os
from PIL import Image, ImageDraw, ImageFilter

S = 4
W = 512 * S
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "icons", "apps", "weather.png")

img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
m = int(W * 0.06)
box = [m, m, W - m, W - m]
radius = int((W - 2 * m) * 0.225)

shadow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle([box[0], box[1] + 14 * S, box[2], box[3] + 14 * S], radius, fill=(0, 0, 0, 80))
img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(12 * S)))

sky = Image.new("RGBA", (W, W))
top, bottom = (54, 133, 232), (120, 196, 250)
draw = ImageDraw.Draw(sky)
for y in range(W):
    t = y / W
    draw.line([(0, y), (W, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,))
mask = Image.new("L", (W, W), 0)
ImageDraw.Draw(mask).rounded_rectangle(box, radius, fill=255)
img.paste(sky, (0, 0), mask)

d = ImageDraw.Draw(img)
cx, cy, r = int(W * 0.38), int(W * 0.38), int(W * 0.15)
glow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([cx - r * 1.5, cy - r * 1.5, cx + r * 1.5, cy + r * 1.5], fill=(255, 224, 102, 110))
img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(18 * S)))
d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 206, 46, 255))

cloud = Image.new("RGBA", (W, W), (0, 0, 0, 0))
c = ImageDraw.Draw(cloud)
base_y = int(W * 0.66)
for (x, y, rr) in [(0.40, 0.58, 0.11), (0.53, 0.52, 0.14), (0.66, 0.59, 0.10)]:
    c.ellipse([W * (x - rr), W * (y - rr), W * (x + rr), W * (y + rr)], fill=(255, 255, 255, 255))
c.rounded_rectangle([W * 0.29, W * 0.56, W * 0.76, base_y + W * 0.03], radius=int(W * 0.06), fill=(255, 255, 255, 255))
cs = Image.new("RGBA", (W, W), (0, 0, 0, 0))
cs.paste((40, 90, 160, 70), (0, 6 * S), cloud.split()[3])
img.alpha_composite(cs.filter(ImageFilter.GaussianBlur(8 * S)))
img.alpha_composite(cloud)

img.resize((512, 512), Image.LANCZOS).save(OUT)
print("wrote", os.path.normpath(OUT))
