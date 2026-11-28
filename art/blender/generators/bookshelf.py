"""Bookshelf: frame with a rounded crown and plinth, shelves, seeded rows of books."""
from lib.geo import Shape

FAMILY = "bookshelf"
CLASS = "hero"  # a 6.5-stud focal piece with ~25 books
SLOTS = ["frame", "shelves", "books"]
DEFAULTS = dict(w=3.0, d=1.5, h=6.5, fill=0.8)
FLAVORS = {
    "cozy": dict(colors={"frame": "#C98B5A", "shelves": "#F3E6C8", "books": "#B5523B"}, params={}),
    "arcane": dict(colors={"frame": "#3E4A8C", "shelves": "#8FA3D9", "books": "#5FD3C7"}, params=dict(fill=0.9)),
    "modern": dict(colors={"frame": "#E8E4DE", "shelves": "#B9B4AC", "books": "#2F6F73"}, params=dict(fill=0.6)),
}


def build(p, rng):
    s = Shape()
    w, d, h = p["w"], p["d"], p["h"]
    base = 0.3
    n = max(2, int(h // 1.6))
    inner = h - base - 0.3
    s.box("frame", -w / 2 + 0.05, -d / 2 + 0.1, 0, w / 2 - 0.05, d / 2, base, bevel=0.05, segs=1)
    for sx in (-1, 1):
        x0 = -w / 2 if sx < 0 else w / 2 - 0.22
        s.box("frame", x0, -d / 2, 0, x0 + 0.22, d / 2, h - 0.3, bevel=0.05, segs=1)
    s.box("frame", -w / 2, -d / 2, h - 0.34, w / 2, d / 2, h, round_=0.14)
    s.box("frame", -w / 2 + 0.22, d / 2 - 0.12, base, w / 2 - 0.22, d / 2, h - 0.3, bevel=0.03, segs=1)
    shelves = []
    for i in range(1, n):
        z = base + i * inner / n
        s.box("shelves", -w / 2 + 0.22, -d / 2 + 0.02, z - 0.08, w / 2 - 0.22, d / 2 - 0.12, z + 0.08, bevel=0.03, segs=1)
        shelves.append(z + 0.08)
    for i in range(n):
        z = base + i * inner / n + (0.08 if i else 0)
        avail = min(inner / n - 0.3, 1.25)
        x = -w / 2 + 0.3
        stop = -w / 2 + 0.3 + (w - 0.6) * p["fill"] * (0.75 + 0.25 * rng.random())
        while x + 0.24 < stop:
            bw = rng.choice((0.28, 0.32, 0.38))
            bh = avail * rng.uniform(0.7, 0.98)
            s.box("books", x, -d / 2 + 0.22, z, x + bw, d / 2 - 0.15, z + bh, bevel=0.03, segs=1)
            x += bw + 0.02
        if rng.random() < 0.6 and stop + 0.62 < w / 2 - 0.25:
            s.box("books", stop + 0.05, -d / 2 + 0.25, z, stop + 0.6, d / 2 - 0.2, z + 0.16, bevel=0.03, segs=1)
    mounts = [(f"shelf_{i + 1}", (0, 0, z), ["book", "decor_small", "plant_small", "candle"], (w - 0.6, d - 0.4))
              for i, z in enumerate(shelves)]
    return s, mounts, []
