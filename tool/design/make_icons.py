"""Misty OS app icons: flat, simple, macOS-like.

One clean white symbol on a soft two-tone squircle. No gloss, glow, rims or
3D effects. Third-party apps (Chrome, GIMP, VLC, ...) keep their own icons;
only Misty's built-in apps are drawn here.
"""
import math
import os
import sys

import skia

from iconkit import S, Icon, color, fill, linear, rrect, stroke, font, text_centered

OUT = os.path.join(os.path.dirname(__file__), '..', '..', 'build', 'design', 'icons')
os.makedirs(OUT, exist_ok=True)

WHITE = color('#FFFFFF')


def base(top, bottom):
    ic = Icon()
    c = ic.background(linear((0, 0), (0, S), [color(top), color(bottom)]))
    return ic, c


def done(ic, name):
    ic.finish(gloss=0.0, rim=0.0, shade=0.0)
    return ic.save(f'{OUT}/{name}.png')


def terminal():
    """Like the macOS Terminal icon: a black screen in a light metal bezel."""
    ic, c = base('#E4E4E8', '#9C9CA3')
    from iconkit import squircle
    screen = squircle(S, inset=86)
    c.drawPath(screen, fill(linear((0, 86), (0, S - 86), [color('#2E2E31'), color('#141416')])))
    c.drawPath(screen, stroke(10, col=color('#000000', 0.55)))
    f = font(250, 700)
    c.drawString('>_', 214, 420, f, fill(col=color('#F5F5F7')))
    return done(ic, 'terminal')


def folder_glyph(c, x, y, w, h, col):
    r = w * 0.09
    tab_w, tab_h = w * 0.42, h * 0.16
    body = skia.Path()
    body.addRRect(rrect(x, y + tab_h * 0.75, w, h - tab_h * 0.75, r))
    tab = skia.Path()
    tab.addRRect(rrect(x, y, tab_w, tab_h * 2, r * 0.8))
    shape = skia.Op(body, tab, skia.PathOp.kUnion_PathOp)
    c.drawPath(shape, fill(col=col))


def files():
    ic, c = base('#5AC8FA', '#0A84FF')
    folder_glyph(c, 232, 300, 560, 430, WHITE)
    # the front flap, a hairline lighter step like macOS folders
    c.drawRRect(rrect(232, 392, 560, 18, 9), fill(col=color('#0A84FF', 0.22)))
    return done(ic, 'files')


def sparkle(cx, cy, rx, ry, pinch=0.14):
    p = skia.Path()
    k = pinch
    p.moveTo(cx, cy - ry)
    p.cubicTo(cx + rx * k, cy - ry * k, cx + rx * k, cy - ry * k, cx + rx, cy)
    p.cubicTo(cx + rx * k, cy + ry * k, cx + rx * k, cy + ry * k, cx, cy + ry)
    p.cubicTo(cx - rx * k, cy + ry * k, cx - rx * k, cy + ry * k, cx - rx, cy)
    p.cubicTo(cx - rx * k, cy - ry * k, cx - rx * k, cy - ry * k, cx, cy - ry)
    p.close()
    return p


def aihub():
    """A chat bubble with a prompt: AI agents that work in your terminal."""
    ic, c = base('#FFFFFF', '#E9E9EE')
    bubble = skia.Path()
    bubble.addRRect(rrect(196, 236, 632, 470, 120))
    tail = skia.Path()
    tail.moveTo(330, 650)
    tail.lineTo(286, 812)
    tail.lineTo(470, 690)
    tail.close()
    shape = skia.Op(bubble, tail, skia.PathOp.kUnion_PathOp)
    c.drawPath(shape, fill(linear((0, 236), (0, 812), [color('#2C2C2E'), color('#111113')])))
    f = font(230, 700)
    c.drawString('>_', 318, 560, f, fill(col=color('#FFFFFF')))
    # a small spark: the "AI" part, in a warm accent
    c.drawPath(sparkle(744, 262, 74, 84), fill(col=color('#FF9F0A')))
    ic.finish(gloss=0.0, rim=0.0, shade=0.0)
    from iconkit import squircle
    ic.canvas.drawPath(squircle(S, inset=3), stroke(6, col=color('#000000', 0.08)))
    return ic.save(f'{OUT}/aihub.png')


def gear_path(cx, cy, R, r, teeth, tooth_frac=0.5, corner=18):
    path = skia.Path()
    pts = []
    pitch = 2 * math.pi / teeth
    for i in range(teeth):
        a0 = i * pitch - math.pi / 2
        tw = pitch * tooth_frac
        for (ang, rad) in ((a0 - tw * 0.62, r), (a0 - tw * 0.40, R), (a0 + tw * 0.40, R), (a0 + tw * 0.62, r)):
            pts.append((cx + rad * math.cos(ang), cy + rad * math.sin(ang)))
    path.moveTo(*pts[0])
    for p in pts[1:]:
        path.lineTo(*p)
    path.close()
    rounded = skia.Path()
    skia.Paint(PathEffect=skia.CornerPathEffect.Make(corner)).getFillPath(path, rounded)
    return rounded


def settings():
    ic, c = base('#AEAEB2', '#636366')
    cx = cy = 512
    g = gear_path(cx, cy, 318, 256, 10, 0.52, 22)
    hole = skia.Path()
    hole.addCircle(cx, cy, 104)
    c.drawPath(skia.Op(g, hole, skia.PathOp.kDifference_PathOp), fill(col=WHITE))
    return done(ic, 'settings')


def calculator():
    ic, c = base('#FFAE3D', '#FF8A00')
    f = font(300, 700)
    for i, sym in enumerate(['+', '−', '×', '=']):
        x = 344 + (i % 2) * 336
        y = 344 + (i // 2) * 336
        text_centered(c, sym, x, y + 108, f, fill(col=WHITE))
    return done(ic, 'calculator')


def notes():
    ic, c = base('#FFFFFF', '#ECECF1')
    c.drawRect(skia.Rect.MakeXYWH(0, 0, S, 300), fill(col=color('#FFD60A')))
    for i in range(3):
        y = 444 + i * 136
        c.drawRRect(rrect(176, y, S - 352 - (200 if i == 2 else 0), 30, 15), fill(col=color('#C7C7CC')))
    # a hairline frame so the white icon reads on white wallpapers
    ic.finish(gloss=0.0, rim=0.0, shade=0.0)
    from iconkit import squircle
    ic.canvas.drawPath(squircle(S, inset=3), stroke(6, col=color('#000000', 0.08)))
    return ic.save(f'{OUT}/notes.png')


def desktop():
    ic, c = base('#7D7AFF', '#4B48D6')
    # monitor outline
    c.drawRRect(rrect(222, 268, 580, 380, 52), stroke(52, col=WHITE))
    # a window inside, filled
    c.drawRRect(rrect(318, 362, 248, 168, 22), fill(col=WHITE))
    # stand
    c.drawRRect(rrect(482, 652, 60, 92, 0), fill(col=WHITE))
    c.drawRRect(rrect(372, 728, 280, 52, 26), fill(col=WHITE))
    return done(ic, 'desktop')


def launchpad():
    ic, c = base('#7C7C80', '#3A3A3C')
    pad, gap = 268, 58
    cell = (S - 2 * pad - 2 * gap) / 3
    for i in range(9):
        x = pad + (i % 3) * (cell + gap)
        y = pad + (i // 3) * (cell + gap)
        c.drawRRect(rrect(x, y, cell, cell, cell * 0.28), fill(col=WHITE))
    return done(ic, 'launchpad')


def plate():
    """The light squircle that third-party logos sit on, so every icon in
    the Dock and on the home screen has the same shape and size."""
    ic, c = base('#FFFFFF', '#ECECF1')
    ic.finish(gloss=0.0, rim=0.0, shade=0.0)
    from iconkit import squircle
    ic.canvas.drawPath(squircle(S, inset=3), stroke(6, col=color('#000000', 0.08)))
    return ic.save(f'{OUT}/plate.png')


ALL = dict(plate=plate, terminal=terminal, files=files, aihub=aihub, settings=settings,
           calculator=calculator, notes=notes, desktop=desktop, launchpad=launchpad)

if __name__ == '__main__':
    for name in (sys.argv[1:] or list(ALL)):
        print(ALL[name]())
