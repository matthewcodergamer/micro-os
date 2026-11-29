"""Shared helpers for rendering the Misty OS icon set with Skia."""
import math
import os
import skia

S = 1024
INTER = os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'fonts', 'Inter-Variable.ttf')


def color(hexstr, alpha=1.0):
    hexstr = hexstr.lstrip('#')
    r, g, b = int(hexstr[0:2], 16), int(hexstr[2:4], 16), int(hexstr[4:6], 16)
    return skia.Color(r, g, b, int(round(alpha * 255)))


def squircle(size=S, n=5.0, inset=0.0, cx=None, cy=None, w=None, h=None):
    """Superellipse |x|^n + |y|^n = 1, close to the continuous-corner icon shape."""
    w = (size - 2 * inset) if w is None else w
    h = (size - 2 * inset) if h is None else h
    cx = size / 2 if cx is None else cx
    cy = size / 2 if cy is None else cy
    a, b = w / 2, h / 2
    path = skia.Path()
    steps = 1440
    for i in range(steps + 1):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = cx + a * math.copysign(abs(c) ** (2 / n), c)
        y = cy + b * math.copysign(abs(s) ** (2 / n), s)
        if i == 0:
            path.moveTo(x, y)
        else:
            path.lineTo(x, y)
    path.close()
    return path


def linear(p0, p1, colors, positions=None):
    return skia.GradientShader.MakeLinear(
        points=[skia.Point(*p0), skia.Point(*p1)],
        colors=colors,
        positions=positions,
    )


def radial(center, radius, colors, positions=None):
    return skia.GradientShader.MakeRadial(
        center=skia.Point(*center), radius=radius, colors=colors, positions=positions)


def fill(shader=None, col=None, aa=True, blur=None, shadow=None):
    p = skia.Paint(AntiAlias=aa)
    if shader is not None:
        p.setShader(shader)
    if col is not None:
        p.setColor(col)
    if blur:
        p.setMaskFilter(skia.MaskFilter.MakeBlur(skia.kNormal_BlurStyle, blur))
    if shadow:
        dx, dy, sigma, c = shadow
        p.setImageFilter(skia.ImageFilters.DropShadow(dx, dy, sigma, sigma, c))
    return p


def stroke(width, col=None, shader=None, cap=skia.Paint.kRound_Cap, join=skia.Paint.kRound_Join, blur=None):
    p = skia.Paint(AntiAlias=True, Style=skia.Paint.kStroke_Style, StrokeWidth=width)
    p.setStrokeCap(cap)
    p.setStrokeJoin(join)
    if col is not None:
        p.setColor(col)
    if shader is not None:
        p.setShader(shader)
    if blur:
        p.setMaskFilter(skia.MaskFilter.MakeBlur(skia.kNormal_BlurStyle, blur))
    return p


def rrect(x, y, w, h, r):
    return skia.RRect.MakeRectXY(skia.Rect.MakeXYWH(x, y, w, h), r, r)


def rrect_path(x, y, w, h, r):
    p = skia.Path()
    p.addRRect(rrect(x, y, w, h, r))
    return p


def font(size, weight=600):
    """Inter at a given weight (it is a variable font: 'wght' and 'opsz' axes)."""
    tf = skia.Typeface.MakeFromFile(INTER)
    wght = 0x77676874  # 'wght'
    opsz = 0x6F70737A  # 'opsz'
    coords = skia.FontArguments.VariationPosition.Coordinates([
        skia.FontArguments.VariationPosition.Coordinate(wght, float(weight)),
        skia.FontArguments.VariationPosition.Coordinate(opsz, 32.0),
    ])
    args = skia.FontArguments()
    args.setVariationDesignPosition(skia.FontArguments.VariationPosition(coords))
    tf = tf.makeClone(args)
    f = skia.Font(tf, size)
    f.setEdging(skia.Font.Edging.kAntiAlias)
    f.setSubpixel(True)
    return f


def text_centered(canvas, text, cx, baseline, f, paint):
    width = f.measureText(text)
    canvas.drawString(text, cx - width / 2, baseline, f, paint)


class Icon:
    """A full-bleed app icon: squircle background + artwork, clipped."""

    def __init__(self, size=S):
        self.size = size
        self.surface = skia.Surface(size, size)
        self.canvas = self.surface.getCanvas()
        self.canvas.clear(skia.ColorTRANSPARENT)
        self.shape = squircle(size)

    def background(self, shader):
        c = self.canvas
        c.save()
        c.clipPath(self.shape, doAntiAlias=True)
        c.drawPaint(fill(shader))
        return c  # caller draws artwork; call finish() to restore

    def finish(self, gloss=0.10, rim=0.22, shade=0.10):
        c = self.canvas
        s = self.size
        # Soft top-down sheen and a gentle darkening toward the bottom edge.
        if gloss:
            c.drawPaint(fill(linear((0, 0), (0, s * 0.55),
                                    [skia.Color(255, 255, 255, int(255 * gloss)), skia.Color(255, 255, 255, 0)])))
        if shade:
            c.drawPaint(fill(linear((0, s * 0.6), (0, s),
                                    [skia.Color(0, 0, 0, 0), skia.Color(0, 0, 0, int(255 * shade))])))
        c.restore()
        # Fine inner rim: brighter at the top, fading out at the bottom.
        if rim:
            inner = squircle(s, inset=s * 0.006)
            p = stroke(s * 0.008, shader=linear((0, 0), (0, s), [
                skia.Color(255, 255, 255, int(255 * rim)),
                skia.Color(255, 255, 255, int(255 * rim * 0.25)),
                skia.Color(255, 255, 255, int(255 * rim * 0.45)),
            ], [0.0, 0.6, 1.0]))
            c.save()
            c.clipPath(self.shape, doAntiAlias=True)
            c.drawPath(inner, p)
            c.restore()

    def save(self, path):
        img = self.surface.makeImageSnapshot()
        img.save(path, skia.kPNG)
        return path


class Canvas:
    """A transparent canvas (folder icons, glyphs) without the squircle."""

    def __init__(self, size=S):
        self.size = size
        self.surface = skia.Surface(size, size)
        self.canvas = self.surface.getCanvas()
        self.canvas.clear(skia.ColorTRANSPARENT)

    def save(self, path):
        self.surface.makeImageSnapshot().save(path, skia.kPNG)
        return path
