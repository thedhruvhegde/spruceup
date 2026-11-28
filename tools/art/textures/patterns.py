#!/usr/bin/env python3
"""Pattern library generator: 24+ tileable print textures + data/patterns.json.

    python3 tools/art/textures/patterns.py            # write PNGs + data/patterns.json, run the seamless test
    python3 tools/art/textures/patterns.py --check    # only verify (files exist, json up to date, seamless)

Each print is drawn on a torus (every shape is stamped at the 9 wrap offsets)
at 4x resolution and downsampled to 256 px, so it tiles without seams. Prints
are WHITE with an alpha mask: in Roblox a Texture's Color3 tints the print and
the part colour shows through as the base (tintable = true). "rainbow" is the
one full-colour print (tintable = false).

The seamless test tiles each PNG 2x2 and compares the seam rows/columns with the
interior: a seam may not be a stronger or longer edge than any edge inside the
tile (a cut-off shape or a gradient makes a seam edge that has no twin inside). A deliberately non-tileable control image must FAIL the same test.

`coverage` (mean alpha) feeds the cheap fallback used while assetId is 0: the
Builder tints the slot colour toward the print colour by coverage * 0.6
(src/shared/Catalog/Patterns.luau).
"""
from __future__ import annotations

import json
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[3]
OUT_DIR = ROOT / "art" / "textures" / "patterns"
DATA = ROOT / "data" / "patterns.json"
N = 256
K = 4
S = N * K  # drawing canvas
PHASE = 7 * K + 2  # 7.5 output pixels


class Canvas:
    """Grey-level alpha canvas with toroidal stamping."""

    def __init__(self):
        self.im = Image.new("L", (S, S), 0)
        self.d = ImageDraw.Draw(self.im)

    def _wrap(self, fn, *pts_sets):
        for ox in (-S, 0, S):
            for oy in (-S, 0, S):
                fn(ox, oy)

    def poly(self, pts, a=255):
        self._wrap(lambda ox, oy: self.d.polygon([(x + ox, y + oy) for x, y in pts], fill=a))

    def ellipse(self, cx, cy, rx, ry, a=255):
        self._wrap(lambda ox, oy: self.d.ellipse((cx - rx + ox, cy - ry + oy, cx + rx + ox, cy + ry + oy), fill=a))

    def rect(self, x0, y0, x1, y1, a=255):
        self._wrap(lambda ox, oy: self.d.rectangle((x0 + ox, y0 + oy, x1 + ox, y1 + oy), fill=a))

    def line(self, pts, w, a=255):
        self._wrap(lambda ox, oy: self.d.line([(x + ox, y + oy) for x, y in pts], fill=a, width=int(w), joint="curve"))

    def arc(self, cx, cy, r, start, end, w, a=255):
        self._wrap(lambda ox, oy: self.d.arc((cx - r + ox, cy - r + oy, cx + r + ox, cy + r + oy), start, end,
                                             fill=a, width=int(w)))

    def result(self):
        # roll by a non-pixel-aligned phase (toroidal, so still tileable) so no print
        # edge lands exactly on the tile border, then downsample with antialiasing
        a = np.roll(np.asarray(self.im), (PHASE, PHASE), axis=(0, 1))
        return Image.fromarray(a).resize((N, N), Image.LANCZOS)


def rot(pts, cx, cy, ang):
    c, s = math.cos(ang), math.sin(ang)
    return [(cx + (x - cx) * c - (y - cy) * s, cy + (x - cx) * s + (y - cy) * c) for x, y in pts]


def star_pts(cx, cy, r1, r2, n=5, ang=-math.pi / 2):
    pts = []
    for i in range(2 * n):
        r = r1 if i % 2 == 0 else r2
        a = ang + i * math.pi / n
        pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


# ---------------------------------------------------------------- prints

def p_stripes(c):
    for i in range(2):
        c.rect(i * S / 2, 0, i * S / 2 + S / 4 - 1, S)


def p_pinstripe(c):
    for i in range(8):
        c.rect(i * S / 8, 0, i * S / 8 + S / 80, S)


def p_plaid(c):
    for i in range(2):
        c.rect(i * S / 2, 0, i * S / 2 + S / 5, S, 120)
    im2 = Canvas()
    for i in range(2):
        im2.rect(0, i * S / 2, S, i * S / 2 + S / 5, 120)
    for i in range(2):
        im2.rect(0, i * S / 2 + S * 0.33, S, i * S / 2 + S * 0.33 + S / 60, 255)
        c.rect(i * S / 2 + S * 0.33, 0, i * S / 2 + S * 0.33 + S / 60, S, 255)
    a = np.maximum(np.asarray(c.im, np.int32), 0) + np.asarray(im2.im, np.int32)
    c.im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def p_gingham(c):
    v, h = Canvas(), Canvas()
    for i in range(4):
        v.rect(i * S / 4, 0, i * S / 4 + S / 8 - 1, S, 128)
        h.rect(0, i * S / 4, S, i * S / 4 + S / 8 - 1, 128)
    a = np.asarray(v.im, np.int32) + np.asarray(h.im, np.int32)
    c.im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def p_polka(c):
    r = S / 14
    for (x, y) in ((S / 4, S / 4), (3 * S / 4, 3 * S / 4), (3 * S / 4, S / 4), (S / 4, 3 * S / 4)):
        if (x < S / 2) == (y < S / 2):
            c.ellipse(x, y, r, r)
    c.ellipse(0, 0, r, r)
    c.ellipse(S / 2, S / 2, r, r)


def flower(c, cx, cy, r):
    for i in range(5):
        a = i * 2 * math.pi / 5 - math.pi / 2
        c.ellipse(cx + math.cos(a) * r * 0.62, cy + math.sin(a) * r * 0.62, r * 0.42, r * 0.42)
    c.ellipse(cx, cy, r * 0.28, r * 0.28, 0)


def p_floral(c):
    flower(c, S / 4, S / 4, S / 7)
    flower(c, 3 * S / 4, 3 * S / 4, S / 7)
    for (x, y) in ((3 * S / 4, S / 4), (S / 4, 3 * S / 4)):
        c.ellipse(x - S / 30, y, S / 26, S / 60)
        c.ellipse(x + S / 30, y, S / 26, S / 60)


def p_damask(c):
    for (cx, cy) in ((S / 2, S / 2), (0, 0)):
        pts = [(cx, cy - S * 0.22), (cx + S * 0.13, cy), (cx, cy + S * 0.22), (cx - S * 0.13, cy)]
        c.poly(pts)
        c.ellipse(cx, cy, S * 0.07, S * 0.07, 0)
        c.ellipse(cx, cy, S * 0.035, S * 0.035)
        for sx in (-1, 1):
            c.arc(cx + sx * S * 0.17, cy - S * 0.12, S * 0.07, 0, 360, S / 60)
            c.arc(cx + sx * S * 0.17, cy + S * 0.12, S * 0.07, 0, 360, S / 60)
        c.ellipse(cx, cy - S * 0.27, S * 0.025, S * 0.025)
        c.ellipse(cx, cy + S * 0.27, S * 0.025, S * 0.025)


def p_chevron(c):
    band = S / 8
    for k in range(-1, 5):
        y = k * S / 4
        pts = [(0, y), (S / 2, y + S / 4), (S, y), (S, y + band), (S / 2, y + S / 4 + band), (0, y + band)]
        c.poly(pts)


def p_herringbone(c):
    w, h = S / 4, S / 16
    for col in range(4):
        x0 = col * w
        for row in range(-2, 18):
            y = row * S / 8 + (S / 16 if col % 2 else 0)
            if col % 2 == 0:
                pts = [(x0, y), (x0 + w, y + w * 0.5), (x0 + w, y + w * 0.5 + h), (x0, y + h)]
            else:
                pts = [(x0, y + w * 0.5), (x0 + w, y), (x0 + w, y + h), (x0, y + w * 0.5 + h)]
            c.poly(pts)


HOUND = ["11110001", "11100010", "11000100", "11111000", "00001111", "00010111", "00100011", "01000001"]


def p_houndstooth(c):
    u = S / 16
    for ty in range(2):
        for tx in range(2):
            for j, row in enumerate(HOUND):
                for i, ch in enumerate(row):
                    if ch == "1":
                        x, y = tx * S / 2 + i * u, ty * S / 2 + j * u
                        c.rect(x, y, x + u - 1, y + u - 1)


def p_star(c):
    for (x, y, r) in ((S / 4, S / 4, S / 9), (3 * S / 4, 3 * S / 4, S / 9), (3 * S / 4, S / 4, S / 22),
                      (S / 4, 3 * S / 4, S / 22)):
        c.poly(star_pts(x, y, r, r * 0.45))


def heart(c, cx, cy, r):
    c.ellipse(cx - r * 0.5, cy - r * 0.2, r * 0.55, r * 0.55)
    c.ellipse(cx + r * 0.5, cy - r * 0.2, r * 0.55, r * 0.55)
    c.poly([(cx - r * 1.02, cy - r * 0.05), (cx + r * 1.02, cy - r * 0.05), (cx, cy + r * 1.05)])


def p_heart(c):
    heart(c, S / 4, S / 4, S / 9)
    heart(c, 3 * S / 4, 3 * S / 4, S / 9)


def p_check(c):
    for i in range(2):
        for j in range(2):
            if (i + j) % 2 == 0:
                c.rect(i * S / 2, j * S / 2, (i + 1) * S / 2 - 1, (j + 1) * S / 2 - 1)


def p_wave(c):
    for row in range(4):
        y0 = row * S / 4
        pts = [(x, y0 + math.sin(x / S * 4 * math.pi) * S / 18) for x in np.linspace(0, S, 160)]
        c.line(pts, S / 22)


def leaf(c, cx, cy, L, ang):
    pts = []
    for t in np.linspace(0, math.pi, 30):
        pts.append((cx + (t / math.pi - 0.5) * L, cy - math.sin(t) * L * 0.28))
    for t in np.linspace(math.pi, 0, 30):
        pts.append((cx + (t / math.pi - 0.5) * L, cy + math.sin(t) * L * 0.28))
    c.poly(rot(pts, cx, cy, ang))
    vein = rot([(cx - L * 0.45, cy), (cx + L * 0.45, cy)], cx, cy, ang)
    c.line(vein, S / 160, 0)


def p_leaf(c):
    leaf(c, S / 4, S / 4, S / 3, -0.6)
    leaf(c, 3 * S / 4, 3 * S / 4, S / 3, 0.6)
    leaf(c, 3 * S / 4, S / 4, S / 5, 2.2)
    leaf(c, S / 4, 3 * S / 4, S / 5, -2.2)


def p_geometric(c):
    u = S / 4
    for i in range(4):
        for j in range(4):
            x, y = i * u, j * u
            if (i + j) % 2 == 0:
                c.poly([(x, y), (x + u, y), (x, y + u)])
            else:
                c.poly([(x + u / 2, y + u * 0.15), (x + u * 0.85, y + u / 2), (x + u / 2, y + u * 0.85),
                        (x + u * 0.15, y + u / 2)], 170)


def p_terrazzo(c):
    rng = random.Random(11)
    for _ in range(70):
        cx, cy = rng.uniform(0, S), rng.uniform(0, S)
        r = rng.uniform(S / 60, S / 22)
        n = rng.randint(4, 7)
        pts = [(cx + math.cos(a) * r * rng.uniform(0.6, 1.2), cy + math.sin(a) * r * rng.uniform(0.6, 1.2))
               for a in sorted(rng.uniform(0, 2 * math.pi) for _ in range(n))]
        c.poly(pts, rng.choice((150, 200, 255)))


def p_leopard(c):
    rng = random.Random(5)
    for gx in range(4):
        for gy in range(4):
            cx = (gx + 0.5) * S / 4 + rng.uniform(-S / 20, S / 20)
            cy = (gy + 0.5) * S / 4 + rng.uniform(-S / 20, S / 20)
            rx, ry = rng.uniform(S / 16, S / 11), rng.uniform(S / 18, S / 12)
            c.ellipse(cx, cy, rx * 0.55, ry * 0.55, 140)
            st = rng.uniform(0, 360)
            c._wrap(lambda ox, oy: c.d.arc((cx - rx + ox, cy - ry + oy, cx + rx + ox, cy + ry + oy), st, st + 250,
                                           fill=255, width=int(S / 40)))


def periodic_noise(seed, cells):
    rng = np.random.default_rng(seed)
    g = rng.random((cells, cells))
    im = Image.fromarray((g * 255).astype(np.uint8)).resize((S, S), Image.BICUBIC)
    big = Image.new("L", (3 * S, 3 * S))
    for i in range(3):
        for j in range(3):
            big.paste(im, (i * S, j * S))
    big = big.filter(ImageFilter.GaussianBlur(S / 24))
    return np.asarray(big.crop((S, S, 2 * S, 2 * S)), np.float32) / 255


def p_camo(c):
    a = periodic_noise(3, 6)
    b = periodic_noise(9, 5)
    out = np.where(a > 0.56, 255, np.where(b > 0.55, 130, 0)).astype(np.uint8)
    c.im = Image.fromarray(out)


def p_argyle(c):
    u = S / 2
    for i in range(2):
        for j in range(2):
            cx, cy = i * u + u / 2, j * u + u / 2
            a = 255 if (i + j) % 2 == 0 else 120
            c.poly([(cx, cy - u / 2), (cx + u / 2, cy), (cx, cy + u / 2), (cx - u / 2, cy)], a)
    for k in range(-2, 3):
        c.line([(k * u, 0), (k * u + S, S)], S / 120)
        c.line([(k * u + S, 0), (k * u, S)], S / 120)


def p_scales(c):
    r = S / 8
    for row in range(9):
        y = row * r
        off = (r if row % 2 else 0)
        for col in range(5):
            x = col * 2 * r + off
            c.arc(x, y, r, 0, 180, S / 60)


def cloud(c, cx, cy, r):
    for (dx, dy, rr) in ((0, 0, 0.55), (-0.55, 0.15, 0.4), (0.55, 0.15, 0.42), (-0.25, -0.25, 0.42),
                         (0.28, -0.2, 0.45)):
        c.ellipse(cx + dx * r, cy + dy * r, rr * r, rr * r)
    c.rect(cx - 0.9 * r, cy + 0.15 * r, cx + 0.9 * r, cy + 0.5 * r)


def p_cloud(c):
    cloud(c, S / 4, S / 4, S / 6)
    cloud(c, 3 * S / 4, 3 * S / 4, S / 6)


def p_grid(c):
    for i in range(4):
        c.rect(i * S / 4, 0, i * S / 4 + S / 100, S)
        c.rect(0, i * S / 4, S, i * S / 4 + S / 100)


RAINBOW = ["#F25C54", "#F7A541", "#FFD166", "#7BC67B", "#3FA7D6", "#8C6BC8"]


def rainbow_rgba():
    """Full-colour diagonal rainbow bands (not tintable)."""
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    band = S / 6
    for k in range(-12, 13):
        col = RAINBOW[k % 6]
        rgb = tuple(int(col[i:i + 2], 16) for i in (1, 3, 5))
        x = k * band
        for ox in (-S, 0, S):
            d.polygon([(x + ox, 0), (x + band + ox, 0), (x + band - S + ox, S), (x - S + ox, S)], fill=(*rgb, 255))
    return Image.fromarray(np.roll(np.asarray(im), (PHASE, PHASE), axis=(0, 1))).resize((N, N), Image.LANCZOS)


# id, label, function, studsPerTile, default print colour
PRINTS = [
    ("stripes", "Stripes", p_stripes, 2.0, "#FFFFFF"),
    ("pinstripe", "Pinstripe", p_pinstripe, 2.0, "#2E2E33"),
    ("plaid", "Plaid", p_plaid, 3.0, "#B8322F"),
    ("gingham", "Gingham", p_gingham, 2.0, "#FFFFFF"),
    ("polka", "Polka dots", p_polka, 2.0, "#FFFFFF"),
    ("floral", "Floral", p_floral, 3.0, "#F2A7B5"),
    ("damask", "Damask", p_damask, 3.0, "#D4A93A"),
    ("chevron", "Chevron", p_chevron, 3.0, "#FFFFFF"),
    ("herringbone", "Herringbone", p_herringbone, 2.0, "#3A3A3A"),
    ("houndstooth", "Houndstooth", p_houndstooth, 2.0, "#2A2A2A"),
    ("star", "Stars", p_star, 2.5, "#FFD25A"),
    ("heart", "Hearts", p_heart, 2.5, "#F25C54"),
    ("check", "Check", p_check, 2.0, "#FFFFFF"),
    ("wave", "Waves", p_wave, 3.0, "#3FA7D6"),
    ("leaf", "Leaves", p_leaf, 3.0, "#6E8B4E"),
    ("geometric", "Geometric", p_geometric, 3.0, "#2F6F73"),
    ("terrazzo", "Terrazzo", p_terrazzo, 3.0, "#F28C6B"),
    ("leopard", "Cute leopard", p_leopard, 3.0, "#5A3B28"),
    ("camo", "Pastel camo", p_camo, 4.0, "#A9C47F"),
    ("argyle", "Argyle", p_argyle, 3.0, "#3E4A8C"),
    ("scales", "Scales", p_scales, 2.0, "#5FD3C7"),
    ("cloud", "Clouds", p_cloud, 3.0, "#FFFFFF"),
    ("rainbow", "Rainbow", None, 4.0, "#FFFFFF"),
    ("grid", "Grid", p_grid, 2.0, "#2E2E33"),
]


def render_print(fn):
    if fn is None:
        return rainbow_rgba()
    c = Canvas()
    fn(c)
    a = c.result()
    white = Image.new("L", (N, N), 255)
    return Image.merge("RGBA", (white, white, white, a))


# ---------------------------------------------------------------- seamless test

def _edge_stats(arr, axis):
    """Per-line mean abs difference and strong-edge fraction between consecutive columns (axis=1) or rows."""
    d = np.abs(np.diff(arr, axis=axis))
    if axis == 1:
        means, fracs = d.mean(axis=(0, 2)), (d.max(axis=2) > 64).mean(axis=0)
    else:
        means, fracs = d.mean(axis=(1, 2)), (d.max(axis=2) > 64).mean(axis=1)
    return means, fracs


def seamless(img: Image.Image) -> tuple[bool, str]:
    """Tile 2x2; the seam must not be a stronger or longer edge than any edge inside the tile."""
    a = np.asarray(img.convert("RGBA"), np.float32)
    rgb = a[..., :3] * (a[..., 3:4] / 255) + 0  # premultiplied so transparent pixels compare equal
    rgb = np.concatenate([rgb, a[..., 3:4]], axis=2)
    t = np.concatenate([np.concatenate([rgb, rgb], 1), np.concatenate([rgb, rgb], 1)], 0)
    out = []
    ok = True
    for axis in (1, 0):
        means, fracs = _edge_stats(t, axis)
        seam = N - 1
        interior = np.delete(np.arange(len(means)), [seam])
        lim_m = means[interior].max() + 2.0
        lim_f = fracs[interior].max() + 0.02
        good = means[seam] <= lim_m and fracs[seam] <= lim_f
        ok &= bool(good)
        out.append(f"{'x' if axis == 1 else 'y'} seam {means[seam]:.1f}/{lim_m:.1f} {fracs[seam]:.2f}/{lim_f:.2f}")
    return ok, "; ".join(out)


def control_image():
    """A non-tileable control: a left-to-right gradient with a shape cut by the border."""
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for x in range(N):
        d.line([(x, 0), (x, N)], fill=(255, 255, 255, int(255 * x / N)))
    d.ellipse((N - 40, 60, N + 40, 140), fill=(255, 255, 255, 255))
    return im


# ---------------------------------------------------------------- main

def build(write: bool) -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    entries, fails = [], 0
    ok_c, det_c = seamless(control_image())
    if ok_c:
        print("FAIL control image passed the seamless test (test too weak):", det_c)
        fails += 1
    for pid, label, fn, spt, col in PRINTS:
        img = render_print(fn)
        ok, detail = seamless(img)
        if not ok:
            fails += 1
        print(f"{'ok  ' if ok else 'FAIL'} {pid:12s} {detail}")
        path = OUT_DIR / f"{pid}.png"
        if write:
            img.save(path, optimize=True)
        elif not path.exists():
            print("FAIL missing", path)
            fails += 1
        alpha = np.asarray(img, np.float32)[..., 3] / 255
        entries.append({
            "id": pid,
            "name": label,
            "file": f"art/textures/patterns/{pid}.png",
            "assetId": 0,
            "studsPerTile": spt,
            "tintable": fn is not None,
            "defaultColor": col,
            "coverage": round(float(alpha.mean()), 3),
        })
    data = {
        "version": 1,
        "notes": ("Generated by tools/art/textures/patterns.py; do not edit by hand. assetId stays 0 until a human "
                  "uploads art/textures/patterns/*.png. With assetId 0 the Builder only tints the slot colour toward "
                  "the print colour by coverage * fallbackStrength and sets Pattern* attributes (Catalog/Patterns)."),
        "fallbackStrength": 0.6,
        "scale": [0.5, 2.0],
        "patterns": entries,
    }
    text = json.dumps(data, indent=2) + "\n"
    if write:
        DATA.write_text(text)
    elif not DATA.exists() or DATA.read_text() != text:
        print("FAIL data/patterns.json is out of date: run tools/art/textures/patterns.py")
        fails += 1
    print(f"patterns: {len(entries)} prints, {fails} failures")
    return fails


if __name__ == "__main__":
    sys.exit(1 if build("--check" not in sys.argv) else 0)
