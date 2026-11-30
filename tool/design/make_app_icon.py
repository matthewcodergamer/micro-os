"""The Misty OS app icon: a soft cloud with two mist lines over misty hills.

Android draws launcher icons from two 108 dp layers and shows only the
middle 72 dp through the device's mask, so the art is drawn as layers:

* background: sky, sun glow and misty hills, full bleed
* foreground: the cloud and mist lines, inside the 66 dp safe zone

Outputs (committed, so CI needs only Pillow):

* tool/design/brand/misty-app-icon/background.png  (1024 = 108 dp)
* tool/design/brand/misty-app-icon/foreground.png  (1024 = 108 dp)
* playstore-icon-512.png  the visible 72 dp, as the store and the shell show it
* tool/design/brand/misty-app-icon/ios-1024.png    opaque, for the iOS build

tool/generate_launcher_icon.py turns the layers into the launcher assets.
"""
import os

import skia

from iconkit import color, fill, linear

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
OUT = os.path.join(HERE, 'brand', 'misty-app-icon')
os.makedirs(OUT, exist_ok=True)

S = 1024                       # 108 dp
VISIBLE = S * 72 / 108         # what the launcher mask shows
V0 = (S - VISIBLE) / 2


def radial(center, radius, colors, stops=None):
    return skia.GradientShader.MakeRadial(center, radius, colors, stops)


def wave(y_left, points, y_bottom=S):
    path = skia.Path()
    path.moveTo(0, y_left)
    prev = (0, y_left)
    for x, y in points:
        mid = ((prev[0] + x) / 2, (prev[1] + y) / 2)
        path.quadTo(prev[0], prev[1], mid[0], mid[1])
        prev = (x, y)
    path.lineTo(S, prev[1])
    path.lineTo(S, y_bottom)
    path.lineTo(0, y_bottom)
    path.close()
    return path


def background(c):
    c.drawPaint(fill(linear((0, 0), (0, S), [color('#2F6EF2'), color('#5C9DFF'), color('#B7DBFF')],
                            [0.0, 0.55, 1.0])))
    glow = skia.Paint(Shader=radial((700, 330), 300, [color('#FFFFFF', 0.42), color('#FFFFFF', 0.0)]))
    c.drawCircle(700, 330, 300, glow)
    far = wave(735, [(180, 700), (360, 742), (560, 690), (760, 735), (940, 705), (1024, 720)])
    c.drawPath(far, fill(col=color('#A8C9F8', 0.95)))
    mist = skia.Paint(Color=color('#FFFFFF', 0.38), MaskFilter=skia.MaskFilter.MakeBlur(skia.kNormal_BlurStyle, 22))
    c.drawRect(skia.Rect.MakeXYWH(-40, 760, S + 80, 50), mist)
    near = wave(830, [(220, 800), (430, 845), (640, 805), (860, 846), (1024, 815)])
    c.drawPath(near, fill(linear((0, 790), (0, S), [color('#86B6F4'), color('#6FA3EC')])))


def cloud_path():
    p = skia.Path()
    for cx, cy, r in ((512, 452, 132), (392, 505, 90), (634, 498, 100)):
        p.addCircle(cx, cy, r)
    base = skia.Path()
    base.addRRect(skia.RRect.MakeRectXY(skia.Rect.MakeLTRB(322, 478, 712, 590), 56, 56))
    return skia.Op(p, base, skia.PathOp.kUnion_PathOp)


def foreground(c):
    cloud = cloud_path()
    c.save()
    c.translate(0, 20)
    c.drawPath(cloud, skia.Paint(Color=color('#163F9E', 0.30),
                                 MaskFilter=skia.MaskFilter.MakeBlur(skia.kNormal_BlurStyle, 26),
                                 AntiAlias=True))
    c.restore()
    c.drawPath(cloud, fill(linear((0, 320), (0, 590), [color('#FFFFFF'), color('#F3F8FF'), color('#DCEAFE')],
                                  [0.0, 0.6, 1.0])))
    # A soft highlight on the top-left of the big puff.
    hi = skia.Paint(Shader=radial((470, 390), 120, [color('#FFFFFF', 0.9), color('#FFFFFF', 0.0)]), AntiAlias=True)
    c.save()
    c.clipPath(cloud, doAntiAlias=True)
    c.drawCircle(470, 390, 120, hi)
    c.restore()
    for x0, x1, y, h, alpha in ((352, 672, 636, 28, 0.92), (414, 610, 688, 24, 0.68)):
        bar = skia.RRect.MakeRectXY(skia.Rect.MakeLTRB(x0, y, x1, y + h), h / 2, h / 2)
        c.save()
        c.translate(0, 8)
        c.drawRRect(bar, skia.Paint(Color=color('#163F9E', 0.18),
                                    MaskFilter=skia.MaskFilter.MakeBlur(skia.kNormal_BlurStyle, 10),
                                    AntiAlias=True))
        c.restore()
        c.drawRRect(bar, fill(col=color('#FFFFFF', alpha)))


def render(draw, opaque=False):
    surface = skia.Surface(S, S)
    c = surface.getCanvas()
    c.clear(skia.ColorWHITE if opaque else skia.ColorTRANSPARENT)
    draw(c)
    return surface.makeImageSnapshot()


def save(image, path, size=None, crop=None):
    if crop is not None:
        x, y, w, h = crop
        surface = skia.Surface(int(size), int(size))
        c = surface.getCanvas()
        c.drawImageRect(image, skia.Rect.MakeXYWH(x, y, w, h), skia.Rect.MakeWH(size, size),
                        skia.SamplingOptions(skia.FilterMode.kLinear, skia.MipmapMode.kLinear))
        image = surface.makeImageSnapshot()
    image.save(path, skia.kPNG)
    print(path)


if __name__ == '__main__':
    bg = render(background, opaque=True)
    fg = render(foreground)
    save(bg, os.path.join(OUT, 'background.png'))
    save(fg, os.path.join(OUT, 'foreground.png'))
    full = render(lambda c: (background(c), foreground(c)), opaque=True)
    crop = (V0, V0, VISIBLE, VISIBLE)
    save(full, os.path.join(ROOT, 'playstore-icon-512.png'), size=512, crop=crop)
    save(full, os.path.join(OUT, 'ios-1024.png'), size=1024, crop=crop)
