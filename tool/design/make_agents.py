"""AI Hub agent icons from the brands' real marks (see brand/README.md)."""
import os

import skia
from PIL import Image

from iconkit import S, Icon, color, fill, linear, font, text_centered, squircle, stroke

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


def plate(top, bottom, name, draw, frame=False):
    ic = Icon()
    c = ic.background(linear((0, 0), (0, S), [color(top), color(bottom)]))
    draw(c)
    ic.finish(gloss=0.0, rim=0.0, shade=0.0)
    if frame:
        ic.canvas.drawPath(squircle(S, inset=3), stroke(6, col=color('#000000', 0.08)))
    return ic.save(os.path.join(OUT, f'agent_{name}.png'))


def claude():
    dom = svg_dom('claude.svg', 'fill="#D97757"')
    return plate('#FBFAF6', '#EFECE3', 'claude', lambda c: draw_svg(c, dom, 192, 192, 640), frame=True)


def gemini():
    svg = open(os.path.join(HERE, 'brand', 'googlegemini.svg')).read()
    svg = svg.replace('<title>', '<defs><linearGradient id="g" x1="0" y1="0" x2="24" y2="24" '
                      'gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#1A73E8"/>'
                      '<stop offset="0.55" stop-color="#8E6CEF"/><stop offset="1" stop-color="#E8577D"/>'
                      '</linearGradient></defs><title>', 1)
    svg = svg.replace('<path ', '<path fill="url(#g)" ', 1)
    dom = skia.SVGDOM.MakeFromStream(skia.MemoryStream(svg.encode(), True))
    return plate('#FFFFFF', '#EEF0F5', 'gemini', lambda c: draw_svg(c, dom, 212, 212, 600), frame=True)


def codex():
    def draw(c):
        text_centered(c, 'Cx', S / 2, S / 2 + 118, font(340, 700), fill(col=color('#FFFFFF')))
    return plate('#3A3A3C', '#0B0B0C', 'codex', draw)


def opencode():
    """The official icon, cropped to its squircle so it matches the others."""
    src = Image.open(os.path.join(HERE, 'brand', 'opencode-icon.png')).convert('RGBA')
    bbox = src.split()[3].point(lambda a: 255 if a > 8 else 0).getbbox()
    art = src.crop(bbox).resize((S, S), Image.LANCZOS)
    out = os.path.join(OUT, 'agent_opencode.png')
    art.save(out)
    return out


if __name__ == '__main__':
    for fn in (claude, gemini, codex, opencode):
        print(fn())
