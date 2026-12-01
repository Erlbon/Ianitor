"""make_icon.py - Ianitor's doorway icon (decision 6A: the doorway doubles as the icon), for Cairo's dock, the desktop
shortcut "IanitorPE menu" and the menu panel's window. Same shape as make_background.py: amber frame, dark gap, lit opening.

    python make_icon.py [<out folder>]      -> ianitor.ico (16..256 px) and ianitor-icon.png (256 px preview)
Needs Pillow and numpy.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

SLATE = (0x17, 0x1C, 0x27)
AMBER = (0xE8, 0xA3, 0x3D)
GOLD = np.array([0xF6, 0xC7, 0x6A], float)
WHITE = np.array([0xFF, 0xF6, 0xE2], float)


def arch(d, l, t, r, b, fill):
    rad = (r - l) / 2
    d.ellipse((l, t, r, t + 2 * rad), fill=fill)
    d.rectangle((l, t + rad, r, b), fill=fill)


def render(size, scale=4):
    S = size * scale
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((0, 0, S - 1, S - 1), radius=S * 0.18, fill=SLATE + (255,))
    # the doorway: a little taller than wide, standing on the bottom margin
    small = size <= 24
    w, h = S * (0.62 if small else 0.56), S * 0.76
    l, r = (S - w) / 2, (S + w) / 2
    t, b = S * 0.10, S * 0.10 + h
    line = S * (0.11 if small else 0.075)
    gap = S * (0.0 if small else 0.045)
    arch(d, l, t, r, b, AMBER + (255,))                                       # frame
    arch(d, l + line, t + line, r - line, b, SLATE + (255,))                  # dark gap
    il, it, ir = l + line + gap, t + line + gap, r - line - gap               # lit opening
    mask = Image.new("L", (S, S), 0)
    arch(ImageDraw.Draw(mask), il, it, ir, b, 255)
    yy, xx = np.mgrid[0:S, 0:S].astype(float)
    u = np.abs(xx - S / 2) / ((ir - il) / 2)
    v = np.clip((yy - it) / (b - it), 0, 1)
    k = np.clip(1 - (u ** 2 * 0.75 + (1 - v) ** 2 * 0.35), 0, 1)
    light = GOLD + (WHITE - GOLD) * k[..., None]
    lit = Image.fromarray(np.dstack([light, np.full((S, S), 255.0)]).clip(0, 255).astype(np.uint8), "RGBA")
    im.paste(lit, (0, 0), mask)
    return im.resize((size, size), Image.LANCZOS)


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent
    sizes = [16, 24, 32, 48, 64, 128, 256]
    imgs = [render(s) for s in sizes]
    # bitmap frames, not PNG: in the WinPE VM (28 Nov) Cairo drew a blank icon for every PNG-only .ico (ours, Dossier's)
    # and the right one for the BMP ones (DMDE, Partition Expert)
    imgs[-1].save(out / "ianitor.ico", format="ICO", sizes=[(s, s) for s in sizes], append_images=imgs[:-1],
                  bitmap_format="bmp")
    imgs[-1].save(out / "ianitor-icon.png")
    strip = Image.new("RGBA", (sum(sizes) + 10 * len(sizes), 256), (40, 44, 52, 255))
    x = 0
    for s, i in zip(sizes, imgs):
        strip.paste(i, (x, 256 - s), i)
        x += s + 10
    strip.save(out / "ianitor-icon-sizes.png")
    print("wrote", out / "ianitor.ico")


if __name__ == "__main__":
    main()
