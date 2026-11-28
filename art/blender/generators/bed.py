"""Bed: rounded frame on feet, padded headboard, mattress, rolled blanket, plump pillows."""
from lib.geo import Shape

FAMILY = "bed"
CLASS = "hero"
SLOTS = ["frame", "mattress", "blanket", "pillow"]
DEFAULTS = dict(w=6.0, d=7.5, h=3.5, headboard="round", pillows=0)
FLAVORS = {
    "cozy": dict(colors={"frame": "#C98B5A", "mattress": "#F3E6C8", "blanket": "#E9D3B4", "pillow": "#F3E6C8"},
                 params={}),
    "kids": dict(colors={"frame": "#3FA7D6", "mattress": "#FFF4E0", "blanket": "#FFD166", "pillow": "#F25C54"},
                 params=dict(w=4.0, headboard="arch")),
    "japanese": dict(colors={"frame": "#C9A97A", "mattress": "#EFE6D2", "blanket": "#B5423B", "pillow": "#F7F1E3"},
                     params=dict(h=2.5, headboard="low")),
}


def build(p, rng):
    s = Shape()
    w, d, h = p["w"], p["d"], p["h"]
    lh = 0.3
    fh = min(1.2, 0.35 * h)
    mt = min(h - 0.5, fh + 0.8)
    for sx in (-1, 1):
        for sy in (-1, 1):
            s.cyl("frame", sx * (w / 2 - 0.35), sy * (d / 2 - 0.35), 0, lh + 0.05, 0.42, segs=10)
    s.box("frame", -w / 2, -d / 2, lh, w / 2, d / 2, fh, round_=0.22)
    s.box("mattress", -w / 2 + 0.15, -d / 2 + 0.15, fh - 0.05, w / 2 - 0.15, d / 2 - 0.45, mt, round_=0.25)
    s.box("blanket", -w / 2 + 0.08, -d / 2 + 0.08, mt - 0.12, w / 2 - 0.08, -d / 2 + d * 0.62, mt + 0.08,
          round_=0.08)
    s.cyl("blanket", -d / 2 + d * 0.62, mt + 0.03, -w / 2 + 0.1, w / 2 - 0.1, 0.34, segs=12, axis="x")
    n = p["pillows"] or (2 if w >= 5 else 1)
    pw = (w - 0.8 - (n - 1) * 0.25) / n
    for i in range(n):
        x0 = -w / 2 + 0.4 + i * (pw + 0.25)
        tilt = 0.05 * rng.random()
        s.box("pillow", x0, d / 2 - 1.7, mt - 0.05, x0 + pw, d / 2 - 0.55, mt + 0.42 + tilt, round_=0.2)
    if p["headboard"] == "low":
        s.box("frame", -w / 2, d / 2 - 0.45, lh, w / 2, d / 2, min(h, mt + 0.9), round_=0.2)
    else:
        r = min(0.9, (h - lh) / 2) if p["headboard"] == "round" else min(w / 2 - 0.05, (h - lh) / 2)
        s.box("frame", -w / 2, d / 2 - 0.45, lh, w / 2, d / 2, h, round_=r)
    return s, [], []
