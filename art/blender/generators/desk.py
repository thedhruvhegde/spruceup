"""Desk: rounded top, drawer pedestal with ball knobs, round legs and a foot rail."""
from lib.geo import Shape

FAMILY = "desk"
CLASS = "standard"
SLOTS = ["top", "body", "legs", "handles"]
DEFAULTS = dict(w=4.5, d=2.5, h=2.75, drawers=2, side=1)
FLAVORS = {
    "office": dict(colors={"top": "#B9C1CA", "body": "#E3E7EB", "legs": "#3A3F46", "handles": "#3E6FB0"},
                   params={}),
    "rustic": dict(colors={"top": "#A0703F", "body": "#A0703F", "legs": "#4A3222", "handles": "#6E8B4E"},
                   params=dict(drawers=3)),
    "kids": dict(colors={"top": "#FFD166", "body": "#F25C54", "legs": "#2D5D7B", "handles": "#3FA7D6"},
                 params=dict(w=3.5, side=-1)),
}


def build(p, rng):
    s = Shape()
    w, d, h, side = p["w"], p["d"], p["h"], p["side"]
    t = 0.3
    s.box("top", -w / 2, -d / 2, h - t, w / 2, d / 2, h, round_=0.14)
    pw = min(1.5, w * 0.36)
    px0, px1 = (w / 2 - pw, w / 2 - 0.08) if side > 0 else (-w / 2 + 0.08, -w / 2 + pw)
    s.box("body", px0, -d / 2 + 0.15, 0.12, px1, d / 2 - 0.1, h - t, bevel=0.1)
    rows = p["drawers"]
    rh = (h - t - 0.35) / rows
    for i in range(rows):
        y = 0.25 + i * rh
        s.box("body", px0 + 0.1, -d / 2 + 0.06, y + 0.05, px1 - 0.1, -d / 2 + 0.17, y + rh - 0.05, bevel=0.05, segs=1)
        s.sphere("handles", (px0 + px1) / 2, -d / 2 + 0.12, y + rh / 2, 0.22, segs=8)
    lx = -w / 2 + 0.35 if side > 0 else w / 2 - 0.35
    for sy in (-1, 1):
        s.cyl("legs", lx, sy * (d / 2 - 0.4), 0, h - t, 0.3, segs=10)
    s.cyl("legs", lx, 0.45, -d / 2 + 0.4, d / 2 - 0.4, 0.18, segs=8, axis="y")
    mounts = [("top", (-0.5 * side, 0, h), ["lamp_small", "book", "decor_small", "plant_small", "screen"],
               (w - pw - 0.5, d - 0.5))]
    return s, mounts, []
