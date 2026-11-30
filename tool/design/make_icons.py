"""Misty OS app icons: real objects, not glyphs on coloured tiles.

Each icon is the thing itself (a terminal window, a folder, a calculator, a
notepad, a monitor), drawn flat with a little shading and a soft contact
shadow, in the same spirit as the Papirus icons the Linux apps use (Blender,
GIMP, VLC, ...). Every object fills the same 88 % box so icons line up in
the Dock, on the home screen and in Launchpad. Only System Settings keeps a
tile: a grey plate behind the gear, like macOS.
"""
import math
import os
import sys

import skia

from iconkit import S, Canvas, color, fill, linear, rrect, rrect_path, stroke, font, squircle

OUT = os.path.join(os.path.dirname(__file__), '..', '..', 'build', 'design', 'icons')
os.makedirs(OUT, exist_ok=True)

# The box every object fills (88 % of the canvas, like the Linux icons).
BOX = 0.88
M = S * (1 - BOX) / 2  # 61.4 px margin


def shadow(c, path, dy=16, blur=18, alpha=0.30):
    """Soft contact shadow under an object's silhouette."""
    c.save()
    c.translate(0, dy)
    c.drawPath(path, fill(col=color('#000000', alpha), blur=blur))
    c.restore()


def union(*paths):
    out = paths[0]
    for p in paths[1:]:
        out = skia.Op(out, p, skia.PathOp.kUnion_PathOp)
    return out


def save(cv, name):
    return cv.save(f'{OUT}/{name}.png')


def terminal():
    """A terminal window: light title bar with traffic lights, dark screen."""
    cv = Canvas()
    c = cv.canvas
    x, y, w, h, r = M, 150, S - 2 * M, 724, 84
    body = rrect_path(x, y, w, h, r)
    shadow(c, body)
    c.save()
    c.clipPath(body, doAntiAlias=True)
    c.drawPaint(fill(linear((0, y), (0, y + h), [color('#333337'), color('#18181B')])))
    bar = 128
    c.drawRect(skia.Rect.MakeXYWH(x, y, w, bar),
               fill(linear((0, y), (0, y + bar), [color('#F4F4F6'), color('#D8D8DC')])))
    c.drawRect(skia.Rect.MakeXYWH(x, y + bar - 5, w, 5), fill(col=color('#000000', 0.22)))
    c.restore()
    for i, col in enumerate(['#FF5F57', '#FEBC2E', '#28C840']):
        c.drawCircle(x + 84 + i * 70, y + bar / 2 - 2, 23, fill(col=color(col)))
    f = font(300, 800)
    c.drawString('>_', x + 86, y + bar + 300, f, fill(col=color('#F5F5F7')))
    c.drawPath(body, stroke(6, col=color('#000000', 0.40)))
    return save(cv, 'terminal')


def files():
    """A blue folder with a sheet of paper peeking out."""
    cv = Canvas()
    c = cv.canvas
    x, w = M, S - 2 * M
    y, h = 186, 672
    r = 62
    tab_w, tab_h = 352, 118
    back = union(rrect_path(x, y + tab_h - 44, w, h - tab_h + 44, r),
                 rrect_path(x, y, tab_w, tab_h + 70, 46))
    shadow(c, back)
    c.drawPath(back, fill(linear((0, y), (0, y + h), [color('#2C84F5'), color('#1A63D6')])))
    c.drawRRect(rrect(x + 96, y + tab_h - 4, w - 192, 320, 26), fill(col=color('#DDE6F2')))
    c.drawRRect(rrect(x + 62, y + tab_h + 26, w - 124, 320, 26), fill(col=color('#FFFFFF')))
    fy = y + tab_h + 128
    front = rrect_path(x, fy, w, y + h - fy, r)
    c.drawPath(front, fill(linear((0, fy), (0, y + h), [color('#73BEFF'), color('#3D93F8')])))
    c.drawRRect(rrect(x + 46, fy + 2, w - 92, 7, 3.5), fill(col=color('#FFFFFF', 0.55)))
    return save(cv, 'files')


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


def circle(cx, cy, r):
    p = skia.Path()
    p.addCircle(cx, cy, r)
    return p


def settings():
    """A graphite gear on a light grey plate."""
    cv = Canvas()
    c = cv.canvas
    plate = squircle(S, inset=M)
    shadow(c, plate)
    c.drawPath(plate, fill(linear((0, M), (0, S - M), [color('#E9E9EC'), color('#A9A9AE')])))
    cx = cy = S / 2
    gear = skia.Op(gear_path(cx, cy, 330, 268, 12, 0.50, 20), circle(cx, cy, 196),
                   skia.PathOp.kDifference_PathOp)
    c.save()
    c.translate(0, 6)
    c.drawPath(gear, fill(col=color('#000000', 0.25), blur=8))
    c.restore()
    c.drawPath(gear, fill(linear((0, cy - 330), (0, cy + 330), [color('#6B6B70'), color('#3A3A3D')])))
    ring = skia.Op(circle(cx, cy, 178), circle(cx, cy, 92), skia.PathOp.kDifference_PathOp)
    c.drawPath(ring, fill(linear((0, cy - 178), (0, cy + 178), [color('#D9D9DD'), color('#9E9EA4')])))
    for i in range(6):
        a = i * math.pi / 3
        c.save()
        c.translate(cx, cy)
        c.rotate(math.degrees(a))
        c.drawRRect(rrect(-17, -160, 34, 80, 17), fill(col=color('#7A7A80')))
        c.restore()
    c.drawPath(circle(cx, cy, 70), fill(linear((0, cy - 70), (0, cy + 70), [color('#5C5C61'), color('#38383B')])))
    c.drawPath(plate, stroke(5, col=color('#000000', 0.10)))
    return save(cv, 'settings')


def calculator():
    """A graphite calculator: dark display and round keys, orange operators."""
    cv = Canvas()
    c = cv.canvas
    x, y, w, h, r = 200, M + 4, 624, S - 2 * M - 8, 108
    body = rrect_path(x, y, w, h, r)
    shadow(c, body)
    c.drawPath(body, fill(linear((0, y), (0, y + h), [color('#4C4C50'), color('#2A2A2D')])))
    dx, dy, dw, dh = x + 56, y + 62, w - 112, 190
    c.drawRRect(rrect(dx, dy, dw, dh, 42), fill(col=color('#161618')))
    f = font(140, 400)
    txt = '128'
    c.drawString(txt, dx + dw - 46 - f.measureText(txt), dy + dh - 46, f, fill(col=color('#FFFFFF')))
    gx, gy = x + 56, dy + dh + 40
    gw, gh = w - 112, y + h - 54 - gy
    cw, ch = gw / 4, gh / 4
    rad = min(cw, ch) * 0.41
    for row in range(4):
        for col in range(4):
            cx, cy = gx + cw * (col + 0.5), gy + ch * (row + 0.5)
            key = '#FF9F0A' if col == 3 else ('#A5A5AA' if row == 0 else '#68686D')
            c.drawCircle(cx, cy, rad, fill(col=color(key)))
    c.drawPath(body, stroke(5, col=color('#000000', 0.35)))
    return save(cv, 'calculator')


def notes():
    """A notepad: yellow binding strip on ruled white paper."""
    cv = Canvas()
    c = cv.canvas
    x, y, w, h, r = 170, M + 4, 684, S - 2 * M - 8, 70
    page = rrect_path(x, y, w, h, r)
    shadow(c, page)
    c.save()
    c.clipPath(page, doAntiAlias=True)
    c.drawPaint(fill(linear((0, y), (0, y + h), [color('#FFFFFF'), color('#F0F0F2')])))
    top = 214
    c.drawRect(skia.Rect.MakeXYWH(x, y, w, top),
               fill(linear((0, y), (0, y + top), [color('#FFE15A'), color('#FFC800')])))
    c.drawRect(skia.Rect.MakeXYWH(x, y + top - 6, w, 6), fill(col=color('#000000', 0.10)))
    c.restore()
    for i in range(5):
        ly = y + top + 112 + i * 108
        lw = w - 150 - (180 if i == 4 else 0)
        c.drawRRect(rrect(x + 75, ly, lw, 10, 5), fill(col=color('#D1D1D6')))
    c.drawPath(page, stroke(5, col=color('#000000', 0.12)))
    return save(cv, 'notes')


def desktop():
    """A desktop monitor showing a mountain valley, on a silver stand."""
    cv = Canvas()
    c = cv.canvas
    x, w = M, S - 2 * M
    y, h = 128, 610
    body = rrect_path(x, y, w, h, 52)
    neck = skia.Path()
    neck.moveTo(440, y + h - 10)
    neck.lineTo(584, y + h - 10)
    neck.lineTo(614, 868)
    neck.lineTo(410, 868)
    neck.close()
    base = rrect_path(318, 852, 388, 42, 21)
    shadow(c, union(body, neck, base))
    c.drawPath(neck, fill(linear((0, y + h), (0, 868), [color('#B9B9BE'), color('#E1E1E5')])))
    c.drawPath(base, fill(linear((0, 852), (0, 894), [color('#E6E6EA'), color('#B4B4B9')])))
    c.drawPath(body, fill(linear((0, y), (0, y + h), [color('#E9E9ED'), color('#C4C4C9')])))
    bx, by, bw, bh = x + 18, y + 18, w - 36, h - 36 - 74
    c.drawRRect(rrect(bx, by, bw, bh, 36), fill(col=color('#111113')))
    sx, sy, sw, sh = bx + 18, by + 18, bw - 36, bh - 36
    screen = rrect_path(sx, sy, sw, sh, 20)
    c.save()
    c.clipPath(screen, doAntiAlias=True)
    c.drawPaint(fill(linear((0, sy), (0, sy + sh), [color('#3E8EF7'), color('#9CCBFF'), color('#FFD7B0')],
                            [0.0, 0.62, 1.0])))
    far = skia.Path()
    far.moveTo(sx, sy + sh * 0.70)
    for px, py in [(0.12, 0.46), (0.26, 0.60), (0.40, 0.38), (0.55, 0.58), (0.70, 0.42), (0.86, 0.56), (1.0, 0.48)]:
        far.lineTo(sx + sw * px, sy + sh * py)
    far.lineTo(sx + sw, sy + sh)
    far.lineTo(sx, sy + sh)
    far.close()
    c.drawPath(far, fill(linear((0, sy + sh * 0.38), (0, sy + sh), [color('#7D8FE0'), color('#5566C2')])))
    near = skia.Path()
    near.moveTo(sx, sy + sh * 0.80)
    for px, py in [(0.18, 0.66), (0.34, 0.78), (0.52, 0.64), (0.72, 0.80), (0.88, 0.70), (1.0, 0.76)]:
        near.lineTo(sx + sw * px, sy + sh * py)
    near.lineTo(sx + sw, sy + sh)
    near.lineTo(sx, sy + sh)
    near.close()
    c.drawPath(near, fill(linear((0, sy + sh * 0.64), (0, sy + sh), [color('#3F9E5E'), color('#2A7A45')])))
    c.restore()
    c.drawPath(body, stroke(5, col=color('#000000', 0.16)))
    return save(cv, 'desktop')


def launchpad():
    """Nine coloured app tiles."""
    cv = Canvas()
    c = cv.canvas
    pad, gap = M + 30, 44
    cell = (S - 2 * pad - 2 * gap) / 3
    tiles = [('#FF7A75', '#E5484D'), ('#FFB54D', '#FF9500'), ('#FFE066', '#FFC800'),
             ('#66E596', '#2DBE5B'), ('#62DBEA', '#1CB2C6'), ('#62AEFF', '#1E7BF2'),
             ('#9895FF', '#5E5CE6'), ('#CC93FF', '#A34CF0'), ('#FF93C9', '#EE4F98')]
    for i, (top, bottom) in enumerate(tiles):
        tx = pad + (i % 3) * (cell + gap)
        ty = pad + (i // 3) * (cell + gap)
        tile = rrect_path(tx, ty, cell, cell, cell * 0.28)
        shadow(c, tile, dy=8, blur=10, alpha=0.22)
        c.drawPath(tile, fill(linear((0, ty), (0, ty + cell), [color(top), color(bottom)])))
    return save(cv, 'launchpad')


def trash(full=False):
    """A frosted bin with ribs; the full one has crumpled paper inside."""
    cv = Canvas()
    c = cv.canvas
    top_w, bottom_w = 600, 500
    y0, y1 = 210, S - M - 6
    cx = S / 2
    body = skia.Path()
    body.moveTo(cx - top_w / 2, y0)
    body.lineTo(cx + top_w / 2, y0)
    body.lineTo(cx + bottom_w / 2, y1 - 40)
    body.quadTo(cx + bottom_w / 2 - 6, y1, cx + bottom_w / 2 - 46, y1)
    body.lineTo(cx - bottom_w / 2 + 46, y1)
    body.quadTo(cx - bottom_w / 2 + 6, y1, cx - bottom_w / 2, y1 - 40)
    body.close()
    shadow(c, body)
    if full:
        papers = [(cx - 150, y0 - 30, 150, '#FFFFFF'), (cx + 40, y0 - 60, 165, '#F2F4F7'),
                  (cx + 170, y0 - 10, 120, '#E8EBF0'), (cx - 30, y0 - 90, 120, '#FAFAFA')]
        for px, py, r, col in papers:
            blob = skia.Path()
            for i in range(9):
                a = i * 2 * math.pi / 9
                rr = r * (0.82 + 0.18 * ((i * 37) % 5) / 4)
                pt = (px + rr * math.cos(a), py + rr * 0.8 * math.sin(a))
                if i == 0:
                    blob.moveTo(*pt)
                else:
                    blob.lineTo(*pt)
            blob.close()
            rounded = skia.Path()
            skia.Paint(PathEffect=skia.CornerPathEffect.Make(40)).getFillPath(blob, rounded)
            c.drawPath(rounded, fill(col=color(col)))
            c.drawPath(rounded, stroke(4, col=color('#000000', 0.10)))
    c.save()
    c.clipPath(body, doAntiAlias=True)
    c.drawPaint(fill(linear((0, y0), (0, y1), [color('#E9EDF2', 0.93), color('#B9C1CC', 0.93)])))
    for i in range(1, 7):
        t = i / 7
        xt = cx - top_w / 2 + top_w * t
        xb = cx - bottom_w / 2 + bottom_w * t
        rib = skia.Path()
        rib.moveTo(xt, y0)
        rib.lineTo(xb, y1)
        c.drawPath(rib, stroke(14, col=color('#FFFFFF', 0.55)))
        c.drawPath(rib, stroke(5, col=color('#7D8794', 0.35)))
    c.restore()
    c.drawPath(body, stroke(6, col=color('#000000', 0.22)))
    rim = rrect_path(cx - top_w / 2 - 34, y0 - 34, top_w + 68, 68, 34)
    c.drawPath(rim, fill(linear((0, y0 - 34), (0, y0 + 34), [color('#F7F9FB'), color('#C3CAD3')])))
    c.drawPath(rim, stroke(5, col=color('#000000', 0.20)))
    return save(cv, 'trash_full' if full else 'trash')


ALL = dict(terminal=terminal, files=files, settings=settings, calculator=calculator,
           notes=notes, desktop=desktop, launchpad=launchpad,
           trash=trash, trash_full=lambda: trash(True))

if __name__ == '__main__':
    for name in (sys.argv[1:] or list(ALL)):
        print(ALL[name]())
