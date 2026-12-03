"""make_background.py - draw Ianitor's desktop background (decided 28 Nov 2026: 5B 6A 8A 9C; drawn by script, no text).

    python make_background.py [<out folder>]

Writes background.png (1920 x 1080) and background-2560.png (2560 x 1440): dark slate with a soft cool glow, one open
doorway in a single amber line, bright light inside it, and a short fan of light on the floor. Everything important sits
inside the middle 4:3 area; the left half stays empty for the text ianitor-notae.ps1 draws at boot; the top 5% and the
bottom 15% stay empty for Cairo's menu bar and dock. Drawn at 2x and scaled down for smooth edges; a +-1 level dither
keeps the dark gradient from banding. Needs Pillow and numpy.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SLATE = np.array([0x17, 0x1C, 0x27], float)      # 8A
AMBER = (0xE8, 0xA3, 0x3D)
LIGHT_WALL = np.array([0xE6, 0xE9, 0xF0], float)   # Ianitor Light: a shade under the windows' #EEF0F5 bars
LIGHT_GOLD = (0x8A, 0x64, 0x10)                    # Ianitor Light's accent (852A)
GOLD = np.array([0xF6, 0xC7, 0x6A], float)       # the light at the arch's sides
WHITE = np.array([0xFF, 0xF6, 0xE2], float)      # the light's centre

# placement as fractions of the screen (9C: inside the 4:3 middle, x 12.5%..87.5%)
CX, CY, DOOR_H = 0.63, 0.45, 0.42                # doorway centre and height
DOOR_W = 0.50                                    # width as a share of its height
LINE = 0.0105                                    # outline width as a share of the screen height
FLOOR_END = 0.80                                 # the floor light fades out by here (dock zone starts at 0.85)


def arch(size, left, top, right, bottom, grow=0.0):
    """A doorway mask: a half circle on a rectangle, grown outwards by `grow` on the sides and top (not at the bottom)."""
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    l, t, r_ = left - grow, top - grow, right + grow
    rad = (r_ - l) / 2
    d.ellipse((l, t, r_, t + 2 * rad), fill=255)
    d.rectangle((l, t + rad, r_, bottom), fill=255)
    return m


def render(w, h, scale=2, light=False):
    """light=True: the Ianitor Light desktop (858B, 3 Dec 2026): the same frame and door on a pale wall, with Ianitor
    Light's gold #8A6410 for the frame, so dark desktop text reads on it."""
    SLATE = LIGHT_WALL if light else globals()["SLATE"]
    AMBER = LIGHT_GOLD if light else globals()["AMBER"]
    W, H = w * scale, h * scale
    yy, xx = np.mgrid[0:H, 0:W].astype(float)

    # 1. background: slate, a little lighter and cooler towards the doorway, even at the edges
    cx, cy = CX * W, CY * H
    d = np.sqrt(((xx - cx) / W) ** 2 + ((yy - cy) / H) ** 2)
    lift = np.clip(1 - d / 0.55, 0, 1) ** 2 * 10.0                   # up to +10 levels near the door
    tint = np.array([0.55, 0.65, 0.9]) * (-0.6 if light else 1.0)   # light: the wall dims a touch towards the door
    img = SLATE + lift[..., None] * tint                            # cool lift, never brown

    dh = DOOR_H * H
    dw = DOOR_W * dh
    left, right = cx - dw / 2, cx + dw / 2
    top, bottom = cy - dh / 2, cy + dh / 2
    r = dw / 2                                                       # round top
    lw = LINE * H

    # 2. warm glow right around the doorway (small, clean)
    glow = arch((W, H), left, top, right, bottom, grow=lw)
    glow = np.asarray(glow.filter(ImageFilter.GaussianBlur(dw * 0.28)), float) / 255 * 0.15
    img = img * (1 - glow[..., None]) + np.array(AMBER, float) * glow[..., None]

    # 3. floor light: a fan widening downwards from the threshold, fading out before the dock
    fy0, fy1 = bottom, FLOOR_END * H
    t = np.clip((yy - fy0) / (fy1 - fy0), 0, 1)
    half = dw / 2 * (1 + 1.1 * t)                                    # widens to about 2x the door at its end
    inside = (yy >= fy0) & (yy <= fy1) & (np.abs(xx - cx) <= half)
    edge = np.clip((half - np.abs(xx - cx)) / (dw * 0.18), 0, 1)     # soft sides
    floor = inside * edge * (1 - t) ** 1.8 * 0.55
    floor_img = Image.fromarray((floor * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(scale * 3))
    floor = np.asarray(floor_img, float) / 255
    img = img * (1 - floor[..., None]) + GOLD * floor[..., None]

    # 4. the light inside the arch: near-white in the middle, pale gold towards the sides and top
    m = np.asarray(arch((W, H), left, top, right, bottom), float) / 255
    u = np.abs(xx - cx) / (dw / 2)                                   # 0 in the middle, 1 at the sides
    v = np.clip((yy - top) / dh, 0, 1)                               # 0 at the top, 1 at the threshold
    k = np.clip(1 - (u ** 2 * 0.75 + (1 - v) ** 2 * 0.35), 0, 1)     # brightest low in the middle
    light = GOLD + (WHITE - GOLD) * k[..., None]
    img = img * (1 - m[..., None]) + light * m[..., None]

    # 5. frame and door (Erlend, 28 Nov: "the double portal outline ... Door and Frame analogue"): the lit opening is the
    #    door; around it a dark gap, then the amber frame. Both stay open at the threshold.
    gap = lw * 1.5
    inner = np.asarray(arch((W, H), left, top, right, bottom, grow=gap), float) / 255
    outer = np.asarray(arch((W, H), left, top, right, bottom, grow=gap + lw), float) / 255
    dark_gap = inner * (1 - m)
    img = img * (1 - dark_gap[..., None]) + (SLATE * 0.85) * dark_gap[..., None]     # a shade darker than the wall
    ring = outer * (1 - inner)
    img = img * (1 - ring[..., None]) + np.array(AMBER, float) * ring[..., None]
    out = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")

    small = out.resize((w, h), Image.LANCZOS)
    a = np.asarray(small, float)
    rng = np.random.default_rng(7)                                   # fixed seed: the same picture every run
    a += rng.uniform(-0.5, 0.5, a.shape)                             # +-1 level dither against banding
    return Image.fromarray(np.clip(np.round(a), 0, 255).astype(np.uint8), "RGB")


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent
    render(1920, 1080).save(out / "background.png", optimize=True)
    render(2560, 1440).save(out / "background-2560.png", optimize=True)
    render(1920, 1080, light=True).save(out / "background-light.png", optimize=True)
    render(2560, 1440, light=True).save(out / "background-light-2560.png", optimize=True)
    print("wrote background.png, background-2560.png, background-light.png and background-light-2560.png in", out)


if __name__ == "__main__":
    main()
