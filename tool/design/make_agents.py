"""Coding-agent icons from the brands' real marks (see brand/README.md)."""
import os

import skia
from PIL import Image

from iconkit import S, color, fill, linear, font, text_centered

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', '..', 'build', 'design', 'icons')
os.makedirs(OUT, exist_ok=True)


def svg_dom(path, fill_attr):
    text = open(os.path.join(HERE, 'brand', path)).read().replace('<path ', f'<path {fill_attr} ', 1)
    return skia.SVGDOM.MakeFromStream(skia.MemoryStream(text.encode(), True))


def draw_svg(canvas, dom, x, y, size, defs=''):
    dom.setContainerSize(skia.Size(24, 24))
    canvas.save()
    canvas.translate(x, y)
    canvas.scale(size / 24, size / 24)
    dom.render(canvas)
    canvas.restore()


BOX = 0.88
M = S * (1 - BOX) / 2


def bare(name, draw, shadow=True):
    """A logo on its own (no tile), filling the same 88 % box as Misty's
    object icons, with the same soft contact shadow."""
    surface = skia.Surface(S, S)
    c = surface.getCanvas()
    c.clear(skia.ColorTRANSPARENT)
    if shadow:
        layer = skia.Surface(S, S)
        lc = layer.getCanvas()
        lc.clear(skia.ColorTRANSPARENT)
        draw(lc)
        img = layer.makeImageSnapshot()
        p = skia.Paint(ImageFilter=skia.ImageFilters.DropShadowOnly(0, 14, 14, 14, color('#000000', 0.26)))
        c.drawImage(img, 0, 0, skia.SamplingOptions(), p)
    draw(c)
    out = os.path.join(OUT, f'agent_{name}.png')
    surface.makeImageSnapshot().save(out, skia.kPNG)
    return out


def claude():
    """Claude's spark in its terracotta."""
    dom = svg_dom('claude.svg', 'fill="#D97757"')
    return bare('claude', lambda c: draw_svg(c, dom, M + 20, M + 20, S - 2 * M - 40))


def gemini():
    """Gemini's four-point sparkle with its blue-to-rose gradient."""
    svg = open(os.path.join(HERE, 'brand', 'googlegemini.svg')).read()
    svg = svg.replace('<title>', '<defs><linearGradient id="g" x1="0" y1="0" x2="24" y2="24" '
                      'gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#1A73E8"/>'
                      '<stop offset="0.55" stop-color="#8E6CEF"/><stop offset="1" stop-color="#E8577D"/>'
                      '</linearGradient></defs><title>', 1)
    svg = svg.replace('<path ', '<path fill="url(#g)" ', 1)
    dom = skia.SVGDOM.MakeFromStream(skia.MemoryStream(svg.encode(), True))
    return bare('gemini', lambda c: draw_svg(c, dom, M + 30, M + 30, S - 2 * M - 60))


def codex():
    """Codex CLI: a prompt on a black disc (no official mark is bundled)."""
    def draw(c):
        c.drawCircle(S / 2, S / 2, S / 2 - M, fill(linear((0, M), (0, S - M), [color('#3A3A3D'), color('#0B0B0C')])))
        text_centered(c, '>_', S / 2 + 6, S / 2 + 104, font(330, 800), fill(col=color('#FFFFFF')))
    return bare('codex', draw)


def opencode():
    """The official OpenCode app icon, scaled into the shared 88 % box."""
    src = Image.open(os.path.join(HERE, 'brand', 'opencode-icon.png')).convert('RGBA')
    bbox = src.split()[3].point(lambda a: 255 if a > 8 else 0).getbbox()
    side = int(round(S * BOX))
    art = src.crop(bbox).resize((side, side), Image.LANCZOS)
    tmp = os.path.join(OUT, '_opencode_art.png')
    art.save(tmp)
    img = skia.Image.open(tmp)
    off = (S - side) / 2
    return bare('opencode', lambda c: c.drawImage(img, off, off, skia.SamplingOptions(skia.FilterMode.kLinear)))


if __name__ == '__main__':
    for fn in (claude, gemini, codex, opencode):
        print(fn())
