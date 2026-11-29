import math
import os
import sys
import skia
from iconkit import *

OUT = os.path.join(os.path.dirname(__file__), '..', '..', 'build', 'design', 'icons')
os.makedirs(OUT, exist_ok=True)


def folder_base(c, x=92, y=176, w=840, h=680):
    R = 64
    tab_w, tab_h = w * 0.40, 92
    # back panel with tab
    back = skia.Path()
    back.addRRect(rrect(x, y + tab_h * 0.6, w, h - tab_h * 0.6, R))
    tab = skia.Path()
    tab.moveTo(x + R, y)
    tab.lineTo(x + tab_w - 40, y)
    tab.cubicTo(x + tab_w - 6, y, x + tab_w + 10, y + tab_h * 0.6, x + tab_w + 60, y + tab_h * 0.6)
    tab.lineTo(x + R, y + tab_h * 0.6)
    tab.close()
    tabr = skia.Path(); tabr.addRRect(rrect(x, y, tab_w, tab_h * 1.6, R * 0.8))
    back = skia.Op(back, tab, skia.PathOp.kUnion_PathOp)
    back = skia.Op(back, tabr, skia.PathOp.kUnion_PathOp)
    c.drawPath(back, fill(col=color('#4FA8F2')))
    # front panel: flat, a touch lighter, like a macOS folder
    fy = y + tab_h + 46
    front = rrect(x, fy, w, h - (fy - y), R)
    c.drawRRect(front, fill(linear((0, fy), (0, y + h), [color('#8ACFFF'), color('#6CBDF9')])))
    return (x, fy, w, y + h - fy)


def engrave(c, path_fn, box, stroke_w=None):
    """A flat symbol in a deeper blue, like the macOS folder glyphs."""
    x, y, w, h = box
    cx, cy = x + w / 2, y + h / 2 + 6
    path_fn(c, cx, cy, fill(col=color('#3D93E0')), stroke_w, color('#3D93E0'))


def sym_home(c, cx, cy, p, sw, col):
    path = skia.Path()
    path.moveTo(cx, cy - 150)
    path.lineTo(cx + 150, cy - 20)
    path.lineTo(cx + 112, cy - 20)
    path.lineTo(cx + 112, cy + 120)
    path.lineTo(cx + 34, cy + 120)
    path.lineTo(cx + 34, cy + 30)
    path.lineTo(cx - 34, cy + 30)
    path.lineTo(cx - 34, cy + 120)
    path.lineTo(cx - 112, cy + 120)
    path.lineTo(cx - 112, cy - 20)
    path.lineTo(cx - 150, cy - 20)
    path.close()
    r = skia.Path()
    skia.Paint(PathEffect=skia.CornerPathEffect.Make(16)).getFillPath(path, r)
    c.drawPath(r, p)


def sym_code(c, cx, cy, p, sw, col):
    s = stroke(40, col=col)
    l = skia.Path(); l.moveTo(cx - 70, cy - 90); l.lineTo(cx - 160, cy); l.lineTo(cx - 70, cy + 90)
    r = skia.Path(); r.moveTo(cx + 70, cy - 90); r.lineTo(cx + 160, cy); r.lineTo(cx + 70, cy + 90)
    c.drawPath(l, s); c.drawPath(r, s)
    c.drawLine(cx + 30, cy - 120, cx - 30, cy + 120, s)


def sym_download(c, cx, cy, p, sw, col):
    s = stroke(40, col=col)
    c.drawCircle(cx, cy, 128, stroke(30, col=col))
    c.drawLine(cx, cy - 70, cx, cy + 60, s)
    a = skia.Path(); a.moveTo(cx - 56, cy + 8); a.lineTo(cx, cy + 66); a.lineTo(cx + 56, cy + 8)
    c.drawPath(a, s)


def sym_phone(c, cx, cy, p, sw, col):
    c.drawRRect(rrect(cx - 84, cy - 140, 168, 280, 36), stroke(28, col=col))
    c.drawRRect(rrect(cx - 34, cy + 92, 68, 14, 7), fill(col=col))


def sym_docs(c, cx, cy, p, sw, col):
    path = skia.Path()
    path.moveTo(cx - 100, cy - 140); path.lineTo(cx + 40, cy - 140); path.lineTo(cx + 110, cy - 70)
    path.lineTo(cx + 110, cy + 140); path.lineTo(cx - 100, cy + 140); path.close()
    c.drawPath(path, stroke(26, col=col))
    for i in range(3):
        c.drawLine(cx - 56, cy - 20 + i * 52, cx + 66, cy - 20 + i * 52, stroke(22, col=col))


def sym_pictures(c, cx, cy, p, sw, col):
    c.drawRRect(rrect(cx - 150, cy - 110, 300, 220, 30), stroke(26, col=col))
    m = skia.Path(); m.moveTo(cx - 120, cy + 84); m.lineTo(cx - 30, cy - 10); m.lineTo(cx + 30, cy + 44)
    m.lineTo(cx + 64, cy + 14); m.lineTo(cx + 124, cy + 84); m.close()
    c.drawPath(m, p)
    c.drawCircle(cx + 70, cy - 46, 26, p)


def sym_music(c, cx, cy, p, sw, col):
    c.drawCircle(cx - 70, cy + 92, 46, p)
    c.drawCircle(cx + 86, cy + 62, 46, p)
    s = stroke(30, col=col, cap=skia.Paint.kButt_Cap)
    c.drawLine(cx - 30, cy + 92, cx - 30, cy - 120, s)
    c.drawLine(cx + 126, cy + 62, cx + 126, cy - 150, s)
    beam = skia.Path(); beam.moveTo(cx - 45, cy - 110); beam.lineTo(cx + 141, cy - 160); beam.lineTo(cx + 141, cy - 100); beam.lineTo(cx - 45, cy - 50); beam.close()
    c.drawPath(beam, p)


def sym_desktop(c, cx, cy, p, sw, col):
    c.drawRRect(rrect(cx - 150, cy - 120, 300, 190, 24), stroke(26, col=col))
    c.drawLine(cx, cy + 74, cx, cy + 120, stroke(26, col=col))
    c.drawLine(cx - 70, cy + 128, cx + 70, cy + 128, stroke(26, col=col))


def sym_none(c, cx, cy, p, sw, col):
    pass


SYMBOLS = dict(home=sym_home, projects=sym_code, downloads=sym_download, phone=sym_phone,
               documents=sym_docs, pictures=sym_pictures, music=sym_music, desktop=sym_desktop,
               generic=sym_none)


def folder(kind):
    cv = Canvas()
    box = folder_base(cv.canvas)
    engrave(cv.canvas, SYMBOLS[kind], box)
    return cv.save(f'{OUT}/folder_{kind}.png')


if __name__ == '__main__':
    kinds = sys.argv[1:] or list(SYMBOLS)
    for k in kinds:
        print(folder(k))
