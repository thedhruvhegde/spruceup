"""Sofa: plinth, rolled arms, rounded back, plump seat and back cushions, bun or tapered feet."""
from lib.geo import Shape

FAMILY = "sofa_box"
CLASS = "hero"
SLOTS = ["frame", "cushion", "legs"]
DEFAULTS = dict(w=7.0, d=3.5, h=3.0, arm=0.7, back=0.7, cushions=0, puff=0.28, legs="bun")
FLAVORS = {
    "cozy": dict(colors={"frame": "#C98B5A", "cushion": "#E9D3B4", "legs": "#5A3B28"}, params={}),
    "modern": dict(colors={"frame": "#2F6F73", "cushion": "#E8E4DE", "legs": "#2E2E33"},
                   params=dict(legs="tapered", puff=0.18, arm=0.55)),
    "seventies": dict(colors={"frame": "#D9822B", "cushion": "#E8B04B", "legs": "#4E3420"},
                      params=dict(puff=0.34, arm=0.85)),
}


def build(p, rng):
    s = Shape()
    w, d, h = p["w"], p["d"], p["h"]
    lh = 0.35
    aw, bt = p["arm"], p["back"]
    n = p["cushions"] or (3 if w >= 8 else 2 if w >= 5 else 1)
    for sx in (-1, 1):
        for sy in (-1, 1):
            x, y = sx * (w / 2 - 0.45), sy * (d / 2 - 0.45)
            if p["legs"] == "bun":
                s.sphere("legs", x, y, 0.2, 0.42, segs=10, squash=0.9)
            else:
                s.cone("legs", x, y, 0, lh + 0.05, 0.18, 0.3, segs=8, bevel=0.03)
    base_top = 0.4 * h
    s.box("frame", -w / 2 + 0.05, -d / 2 + 0.05, lh, w / 2 - 0.05, d / 2 - 0.05, base_top, round_=0.2)
    s.box("frame", -w / 2 + 0.05, d / 2 - bt, lh, w / 2 - 0.05, d / 2, h, round_=bt * 0.45)
    for sx in (-1, 1):
        x0 = -w / 2 if sx < 0 else w / 2 - aw
        s.box("frame", x0, -d / 2, lh, x0 + aw, d / 2 - 0.1, 0.72 * h, round_=aw * 0.45)
    inner = w - 2 * aw
    cw = inner / n
    for i in range(n):
        x0 = -w / 2 + aw + i * cw
        puff = p["puff"] * (0.9 + 0.2 * rng.random())
        s.box("cushion", x0 + 0.03, -d / 2 + 0.08, base_top - 0.05, x0 + cw - 0.03, d / 2 - bt + 0.05,
              0.56 * h, round_=puff)
        s.box("cushion", x0 + 0.06, d / 2 - bt - 0.6, 0.55 * h, x0 + cw - 0.06, d / 2 - bt + 0.05, 0.94 * h,
              round_=puff)
    mounts = [("seat", (0, -0.2, 0.56 * h), ["pillow", "throw", "plush"], (w - 2 * aw, d - bt))]
    return s, mounts, []
