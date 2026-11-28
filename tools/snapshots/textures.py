"""2D rasteriser for the game's SurfaceGui decor specs (PIL, no Blender).

Decor/WallSpec returns a Spec = { shapes = { FracShape }, gradient? } where every
shape is a centre-anchored Frame in fractions of the face (x right, y DOWN,
rotation clockwise in degrees, z = ZIndex - 1). Decor/Render turns each shape
into a Frame (UICorner 0.5 for "circle"), the gradient into one UIGradient
Frame at ZIndex 0. This module draws the same thing into an image.
"""
from __future__ import annotations

import math

from PIL import Image, ImageDraw


def hex_rgb8(h: str | None, default: str = "#FFFFFF") -> tuple[int, int, int]:
    h = (h or default).lstrip("#")
    if len(h) != 6:
        h = default.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))  # type: ignore[return-value]


def _rot(pts, cx, cy, deg):
    if not deg:
        return pts
    t = math.radians(deg)
    c, s = math.cos(t), math.sin(t)
    return [(cx + (x - cx) * c - (y - cy) * s, cy + (x - cx) * s + (y - cy) * c) for x, y in pts]


def draw_spec(img: Image.Image, spec: dict, rect: tuple[float, float, float, float] | None = None):
    """Draw a WallSpec Spec into img (RGB). rect = pixel box the fractions refer to."""
    W, H = img.size
    x0, y0, x1, y1 = rect or (0, 0, W, H)
    pw, ph = x1 - x0, y1 - y0
    grad = spec.get("gradient")
    if grad:
        top, bot = hex_rgb8(grad["top"]), hex_rgb8(grad["bottom"])
        dr = ImageDraw.Draw(img)
        for j in range(int(y0), int(math.ceil(y1))):
            t = (j - y0) / max(ph - 1, 1)
            col = tuple(int(round(top[k] + (bot[k] - top[k]) * t)) for k in range(3))
            dr.line([(x0, j), (x1, j)], fill=col)
    shapes = list(spec.get("shapes") or [])
    shapes.sort(key=lambda s: s.get("z") or 0)  # stable: same order as the Frames
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    base = img.convert("RGBA")
    for s in shapes:
        col = hex_rgb8(s.get("color"))
        a = int(round(255 * (1 - float(s.get("transparency") or 0))))
        cx, cy = x0 + s["x"] * pw, y0 + s["y"] * ph
        w, h = s["w"] * pw, s["h"] * ph
        shape = Image.new("RGBA", img.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(shape)
        if s.get("kind") == "circle":
            r = min(w, h) / 2
            if not s.get("rotation"):
                d.rounded_rectangle([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], radius=r, fill=(*col, a))
            else:
                pts = []
                for k in range(40):
                    t = 2 * math.pi * k / 40
                    pts.append((cx + w / 2 * math.cos(t), cy + h / 2 * math.sin(t)))
                d.polygon(_rot(pts, cx, cy, s["rotation"]), fill=(*col, a))
        else:
            pts = [(cx - w / 2, cy - h / 2), (cx + w / 2, cy - h / 2), (cx + w / 2, cy + h / 2), (cx - w / 2, cy + h / 2)]
            d.polygon(_rot(pts, cx, cy, s.get("rotation") or 0), fill=(*col, a))
        base = Image.alpha_composite(base, shape)
    img.paste(base.convert("RGB"))
    return img


def wall_texture(wall: dict, ppu: int = 24) -> Image.Image:
    """Whole inner face of a wall as seen from inside: x = Decor 'along' (viewer-left
    to right), y down from the top of the tallest point. The Decor panels cover
    0..decorHeight; above that the shell wall is plain paint."""
    W = wall["length"]
    Hmax = max(h for _, h in wall["profile"])
    Hd = wall["decorHeight"]
    iw, ih = max(8, int(W * ppu)), max(8, int(Hmax * ppu))
    img = Image.new("RGB", (iw, ih), hex_rgb8(wall["paint"]))
    top = (Hmax - Hd) * ppu
    sub = Image.new("RGB", (iw, max(1, int(round(Hd * ppu)))), hex_rgb8(wall["paint"]))
    draw_spec(sub, wall["spec"])
    img.paste(sub, (0, int(round(top))))
    return img


def floor_texture(floor: dict, ppu: int = 24) -> Image.Image:
    """Floor seen from above: x = +X, y = +Z (row 0 = bbox.z0), like the Top-face SurfaceGui."""
    bb = floor["bbox"]
    W, D = bb["x1"] - bb["x0"], bb["z1"] - bb["z0"]
    iw, ih = max(8, int(W * ppu)), max(8, int(D * ppu))
    img = Image.new("RGB", (iw, ih), hex_rgb8(floor["baseColor"]))
    if floor.get("pattern"):
        draw_spec(img, floor["pattern"])
    dr = ImageDraw.Draw(img)
    for x0, z0, x1, z1, col in floor.get("details") or []:
        dr.rectangle([(x0 - bb["x0"]) * ppu, (z0 - bb["z0"]) * ppu, (x1 - bb["x0"]) * ppu - 1, (z1 - bb["z0"]) * ppu - 1],
                     fill=hex_rgb8(col))
    return img


def canvas_image(cv: dict) -> Image.Image:
    n = cv["size"]
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    px = img.load()
    for y, row in enumerate(cv["rows"]):
        for x, h in enumerate(row):
            if h:
                px[x, y] = (*hex_rgb8(h), 255)
    return img
