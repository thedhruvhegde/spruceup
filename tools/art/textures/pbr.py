#!/usr/bin/env python3
"""PBR texture library: tileable colour, normal and roughness maps for MaterialVariants.

    python3 tools/art/textures/pbr.py            # write art/textures/pbr/<set>_{color,normal,roughness}.png
                                                 # and the "pbr" block of data/materials.json
    python3 tools/art/textures/pbr.py --check    # verify files, json and the seamless test

Every signal is built from integer-frequency sinusoids, toroidal Voronoi cells
or toroidally stamped shapes, so each map tiles perfectly. Colour maps are
mostly neutral (D-006: MaterialVariant colour maps are tinted by the part
colour), carrying only the grain, weave or vein contrast. Normal maps are
derived from a height field with wrap-around gradients (OpenGL convention,
+Y up, which is what Roblox SurfaceAppearance / MaterialVariant expect).
The seamless test is the same one the print library uses
(tools/art/textures/patterns.py: a 2x2 tiling may not create a seam edge
stronger or longer than any edge inside the tile).

Every set is registered in data/materials.json "pbr" with assetIds 0 for
color/normal/roughness; Materials.ensureVariants only creates a
MaterialVariant once a colorMap assetId is set.
"""
from __future__ import annotations

import json
import math
import sys
from collections import OrderedDict
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from patterns import seamless  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "art" / "textures" / "pbr"
DATA = ROOT / "data" / "materials.json"
N = 256
U = np.linspace(0, 1, N, endpoint=False)
X, Y = np.meshgrid(U, U)


def waves(seed: int, octaves: int = 5, base: int = 2, gain: float = 0.55, aniso: tuple = (1, 1)) -> np.ndarray:
    """Tileable fBm from integer-frequency sinusoids (aniso stretches x/y frequencies)."""
    rng = np.random.default_rng(seed)
    out = np.zeros((N, N))
    amp = 1.0
    for o in range(octaves):
        f = base * (2 ** o)
        for _ in range(4):
            fx = int(rng.integers(-f, f + 1)) * aniso[0]
            fy = int(rng.integers(-f, f + 1)) * aniso[1]
            if fx == 0 and fy == 0:
                fx = f
            out += amp * np.sin(2 * np.pi * (fx * X + fy * Y) + rng.uniform(0, 2 * np.pi))
        amp *= gain
    out -= out.min()
    return out / (out.max() or 1)


def voronoi(seed: int, cells: int) -> tuple[np.ndarray, np.ndarray]:
    """Toroidal Voronoi: distance to nearest and edge distance (f2 - f1)."""
    rng = np.random.default_rng(seed)
    pts = rng.random((cells, 2))
    d1 = np.full((N, N), 9.0)
    d2 = np.full((N, N), 9.0)
    for px, py in pts:
        dx = np.abs(X - px)
        dy = np.abs(Y - py)
        dx = np.minimum(dx, 1 - dx)
        dy = np.minimum(dy, 1 - dy)
        dd = np.sqrt(dx * dx + dy * dy)
        d2 = np.where(dd < d1, d1, np.minimum(d2, dd))
        d1 = np.minimum(d1, dd)
    return d1, d2 - d1


def norm01(a):
    a = a - a.min()
    return a / (a.max() or 1)


# ---------------------------------------------------------------- material height/colour/roughness

def wood(seed, rings=14, warp=0.18, tint=(1.0, 0.97, 0.92), contrast=0.35, planks=0):
    # grain runs along Y: slow warping noise, ring bands across X, fine streaks along Y
    n = waves(seed, 3, 1)
    fine = waves(seed + 1, 3, 6, aniso=(4, 1))
    g = np.sin(2 * np.pi * (rings * X + (0.8 + 3 * warp) * (n - 0.5))) * 0.5 + 0.5
    grain = 0.7 * g ** 3 + 0.3 * fine
    height = grain * 0.6 + fine * 0.4
    if planks:
        seam = np.zeros((N, N))
        for i in range(planks):
            yy = i / planks
            seam += np.exp(-((np.minimum(np.abs(Y - yy), 1 - np.abs(Y - yy))) * N / 1.2) ** 2)
        height = height * (1 - 0.8 * np.clip(seam, 0, 1))
        grain = grain * (1 - 0.5 * np.clip(seam, 0, 1))
    v = 0.78 + contrast * (grain - 0.5) * 0.8
    col = np.stack([v * tint[0], v * tint[1], v * tint[2]], -1)
    rough = 0.55 + 0.25 * (1 - grain)
    return col, height, rough


def painted(seed):
    n = waves(seed, 5, 2)
    brush = waves(seed + 3, 3, 16, aniso=(1, 8))
    v = 0.86 + 0.04 * (n - 0.5) + 0.03 * (brush - 0.5)
    col = np.stack([v, v, v * 0.99], -1)
    return col, 0.3 * n + 0.2 * brush, 0.45 + 0.1 * n


def weave(seed, freq=48, slub=0.15):
    wx = np.sin(2 * np.pi * freq * X) * 0.5 + 0.5
    wy = np.sin(2 * np.pi * freq * Y) * 0.5 + 0.5
    checker = (np.sin(np.pi * freq * X) * np.sin(np.pi * freq * Y)) > 0
    h = np.where(checker, wx, wy)
    n = waves(seed, 4, 4)
    h = h * (1 - slub) + n * slub
    v = 0.8 + 0.12 * (h - 0.5)
    col = np.stack([v, v, v * 0.98], -1)
    return col, h, 0.85 + 0.1 * (1 - h)


def velvet(seed):
    n = waves(seed, 5, 2)
    crush = waves(seed + 9, 4, 3, aniso=(2, 1))
    h = 0.6 * n + 0.4 * crush
    v = 0.74 + 0.16 * (crush - 0.5)
    col = np.stack([v, v, v], -1)
    return col, h * 0.6, 0.55 + 0.3 * crush


def knit(seed, cols=16, rows=24):
    # rows of V stitches: |sin| chevrons
    cx = (X * cols) % 1.0
    cy = (Y * rows + np.abs(cx - 0.5) * 1.2) % 1.0
    st = np.sin(np.pi * cy) ** 0.6
    loops = np.sin(np.pi * cx) ** 0.5
    h = st * loops
    n = waves(seed, 3, 4)
    v = 0.76 + 0.2 * (h - 0.5) + 0.04 * (n - 0.5)
    col = np.stack([v, v, v], -1)
    return col, h, 0.9 - 0.1 * h


def leather(seed):
    d1, edge = voronoi(seed, 260)
    pores = np.clip(edge * N / 3.0, 0, 1)
    n = waves(seed, 4, 2)
    h = 0.7 * pores + 0.3 * n
    v = 0.74 + 0.12 * (h - 0.5)
    col = np.stack([v, v * 0.98, v * 0.96], -1)
    return col, h, 0.4 + 0.25 * (1 - pores)


def marble(seed):
    t = waves(seed, 5, 1)
    veins = np.abs(np.sin(2 * np.pi * (2 * X + 1 * Y + 2.2 * t)))
    fine = np.abs(np.sin(2 * np.pi * (6 * X - 3 * Y + 3.0 * waves(seed + 1, 4, 2))))
    v = 0.92 - 0.35 * (1 - veins) ** 6 - 0.12 * (1 - fine) ** 10
    col = np.stack([v, v, v * 1.0], -1)
    return col, 0.1 * t, 0.18 + 0.1 * (1 - veins) ** 4


def terrazzo(seed):
    rng = np.random.default_rng(seed)
    h = np.zeros((N, N))
    col = np.full((N, N, 3), 0.86)
    for _ in range(140):
        px, py, r = rng.random(), rng.random(), rng.uniform(0.008, 0.03)
        dx = np.minimum(np.abs(X - px), 1 - np.abs(X - px))
        dy = np.minimum(np.abs(Y - py), 1 - np.abs(Y - py))
        m = (dx / r) ** 2 + (dy / (r * rng.uniform(0.6, 1.4))) ** 2 < 1
        shade = rng.choice([0.45, 0.6, 0.7, 0.95, 0.35])
        col[m] = shade
        h[m] = 0.3
    n = waves(seed, 4, 4)
    col *= (0.96 + 0.08 * n)[..., None]
    return col, h + 0.1 * n, 0.25 + 0.1 * n


def brick(seed, rows=8, cols=4, mortar=0.06):
    yy = Y * rows
    row = np.floor(yy)
    xx = (X * cols + 0.5 * (row % 2)) % 1.0
    fy = yy % 1.0
    m = np.minimum(np.minimum(fy, 1 - fy) * rows / rows, np.minimum(xx, 1 - xx) / 2) < mortar / 2
    n = waves(seed, 4, 4)
    per = waves(seed + 2, 2, rows)
    h = np.where(m, 0.0, 0.7 + 0.3 * n)
    v = np.where(m, 0.9, 0.7 + 0.12 * (per - 0.5) + 0.06 * (n - 0.5))
    col = np.stack([v, v, v], -1)
    return col, h, np.where(m, 0.95, 0.75 + 0.1 * n)


def plaster(seed):
    n = waves(seed, 6, 2)
    s = waves(seed + 4, 3, 6)
    h = 0.7 * n + 0.3 * s
    v = 0.86 + 0.06 * (h - 0.5)
    col = np.stack([v, v, v], -1)
    return col, h * 0.5, 0.8 + 0.1 * n


def tile(seed, k=4, grout=0.035):
    fx = (X * k) % 1.0
    fy = (Y * k) % 1.0
    edge = np.minimum(np.minimum(fx, 1 - fx), np.minimum(fy, 1 - fy))
    g = edge < grout / 2
    bevel = np.clip(edge / 0.06, 0, 1)
    n = waves(seed, 3, 2)
    h = np.where(g, 0.0, 0.6 + 0.4 * bevel)
    v = np.where(g, 0.62, 0.92 + 0.04 * (n - 0.5))
    col = np.stack([v, v, v], -1)
    return col, h, np.where(g, 0.9, 0.15 + 0.1 * n)


def carpet(seed):
    pile = waves(seed, 3, 32)
    tufts = waves(seed + 5, 2, 64)
    n = waves(seed + 9, 4, 2)
    h = 0.5 * pile + 0.3 * tufts + 0.2 * n
    v = 0.76 + 0.14 * (h - 0.5)
    col = np.stack([v, v, v], -1)
    return col, h, 0.95 - 0.05 * h


# id -> (label, function, baseMaterial (Enum name), studsPerTile, applies to)
SETS = OrderedDict([
    ("oak", ("Oak", lambda: wood(11, 12, tint=(1.0, 0.96, 0.9)), "Wood", 4, "woods.oak")),
    ("walnut", ("Walnut", lambda: wood(12, 16, 0.25, (0.97, 0.95, 0.93), 0.5), "Wood", 4, "woods.walnut")),
    ("pine", ("Pine planks", lambda: wood(13, 9, 0.22, (1.0, 0.97, 0.9), 0.4, planks=4), "WoodPlanks", 6, "woods.pine")),
    ("ebony", ("Ebony", lambda: wood(14, 22, 0.12, (1, 1, 1), 0.28), "Wood", 4, "woods.ebony")),
    ("birch", ("Birch", lambda: wood(15, 8, 0.1, (1.0, 0.99, 0.96), 0.22), "Wood", 4, "woods.birch")),
    ("painted", ("Painted wood", lambda: painted(16), "SmoothPlastic", 4, "woods.painted")),
    ("linen", ("Linen", lambda: weave(21), "Fabric", 2, "materials.fabric")),
    ("velvet", ("Velvet", lambda: velvet(22), "Fabric", 3, "roles.velvet")),
    ("knit", ("Knit", lambda: knit(23), "Fabric", 2, "roles.knit")),
    ("leather", ("Leather", lambda: leather(24), "Leather", 2, "materials.leather")),
    ("marble", ("Marble", lambda: marble(25), "Marble", 6, "materials.marble")),
    ("terrazzo", ("Terrazzo", lambda: terrazzo(26), "Concrete", 4, "roles.terrazzo")),
    ("brick", ("Brick", lambda: brick(27), "Brick", 6, "materials.brick")),
    ("plaster", ("Plaster", lambda: plaster(28), "Plaster", 6, "materials.plaster")),
    ("tile", ("Tile", lambda: tile(29), "CeramicTiles", 4, "materials.tile")),
    ("carpet", ("Carpet", lambda: carpet(30), "Carpet", 4, "roles.carpet")),
])


def normal_from_height(h: np.ndarray, strength: float = 4.0) -> np.ndarray:
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5
    nx, ny, nz = -dx * strength, dy * strength, np.ones_like(h) * (1.0 / N * 64)
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    n = np.stack([nx / ln, ny / ln, nz / ln], -1)
    return (n * 0.5 + 0.5)


def to_img(a: np.ndarray) -> Image.Image:
    a = np.clip(a, 0, 1)
    if a.ndim == 2:
        return Image.fromarray((a * 255).astype(np.uint8), "L").convert("RGBA")
    return Image.fromarray((a * 255).astype(np.uint8), "RGB").convert("RGBA")


def build(write: bool) -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    fails = 0
    entries = OrderedDict()
    for sid, (label, fn, enum, spt, applies) in SETS.items():
        col, h, rough = fn()
        maps = {"color": to_img(col), "normal": to_img(normal_from_height(norm01(h))), "roughness": to_img(rough)}
        files = {}
        for kind, img in maps.items():
            ok, detail = seamless(img)
            if not ok:
                fails += 1
                print(f"FAIL {sid}_{kind}: {detail}")
            path = OUT / f"{sid}_{kind}.png"
            if write:
                img.convert("RGB" if kind != "roughness" else "L").save(path, optimize=True)
            elif not path.exists():
                fails += 1
                print("FAIL missing", path)
            files[kind] = f"art/textures/pbr/{sid}_{kind}.png"
        entries[sid] = OrderedDict([
            ("label", label), ("baseMaterial", enum), ("variant", f"SpruceUp_PBR_{sid}"), ("studsPerTile", spt),
            ("appliesTo", applies), ("files", files),
            ("assetIds", OrderedDict([("color", 0), ("normal", 0), ("roughness", 0)])),
        ])
        print(f"ok   {sid}")
    data = json.loads(DATA.read_text(), object_pairs_hook=OrderedDict)
    if write:
        data["pbr"] = entries
        DATA.write_text(json.dumps(data, indent=2) + "\n")
    elif data.get("pbr") != json.loads(json.dumps(entries)):
        print("FAIL data/materials.json pbr block is out of date: run tools/art/textures/pbr.py")
        fails += 1
    print(f"pbr: {len(entries)} sets x 3 maps, {fails} failures")
    return fails


if __name__ == "__main__":
    sys.exit(1 if build("--check" not in sys.argv) else 0)
