"""Floor lamp: weighted base, pole with a bead, tapered drum shade, bulb (emissive)."""
from lib.geo import Shape

FAMILY = "floor_lamp"
CLASS = "small"
SLOTS = ["base", "pole", "shade", "bulb"]
DEFAULTS = dict(w=1.5, d=1.5, h=6.0, taper=0.75)
FLAVORS = {
    "cozy": dict(colors={"base": "#5A3B28", "pole": "#5A3B28", "shade": "#F3E6C8", "bulb": "#FFB25A"}, params={}),
    "modern": dict(colors={"base": "#2E2E33", "pole": "#2E2E33", "shade": "#F6F4F0", "bulb": "#FFE2B8"},
                   params=dict(taper=1.0)),
    "luxury": dict(colors={"base": "#D4A93A", "pole": "#D4A93A", "shade": "#1F5C4B", "bulb": "#FFD58A"},
                   params=dict(taper=0.6)),
}


def build(p, rng):
    s = Shape()
    w, d, h = p["w"], p["d"], p["h"]
    m = min(w, d)
    s.cyl("base", 0, 0, 0, 0.2, m * 0.8, segs=12)
    s.cyl("base", 0, 0, 0.2, 0.34, m * 0.5, segs=12, bevel=0.0)
    s.cyl("pole", 0, 0, 0.34, h - 0.2, 0.18, segs=8, bevel=0.0)
    s.sphere("pole", 0, 0, h * 0.45, 0.32, segs=6)
    s.sphere("bulb", 0, 0, h - 1.5, 0.5, segs=8)
    s.cone("shade", 0, 0, h - 1.65, h - 0.1, m, m * p["taper"], segs=12, bevel=0.04)
    return s, [], [("bulb", (0, 0, h - 1.5))]
