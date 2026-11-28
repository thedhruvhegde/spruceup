#!/usr/bin/env python3
"""Spruce Up data validator (catalog validator + theme linter, M0 subset).

Runs in CI on every PR. Exits non-zero on any error.

Checks (M0):
  items/     required fields, enums, footprint on the 0.5-stud grid, slot
             consistency, rotations subset, variant integrity (a premium variant
             MUST share themeTags with its base -- brief pillar 6), unique ids.
  themes/    fields, template exists, palette/mood ranges sane, every required
             tag reachable with FREE items (brief section 10 / 12).
  templates/ polygon closed & on-grid, slots on existing walls.
  *.json     scoring weights sum to 1.

Later milestones extend this (generator sidecars, art/manifest.json,
top-quartile-with-free-items via the Luau Theme Match engine).
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"
GRID = 0.5
ID_RE = re.compile(r"^[a-z][a-z0-9_]*$")
HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")

CATEGORIES = {"seating", "beds", "tables", "storage", "lighting", "rugs", "wall_decor",
              "plants", "textiles", "kitchen_bath", "props", "structure"}
SURFACES = {"floor", "wall", "ceiling", "mount"}
MATERIALS = {"wood", "metal", "glass", "fabric", "stone", "brick", "plaster", "tile",
             "marble", "leather", "plastic", "neon"}
RARITIES = {"common", "uncommon", "rare", "epic", "limited"}
UNLOCKS = {"free", "coins", "level", "gamepass", "product_pack", "event", "judge_tier"}
ASSET_STATUS = {"procedural", "pending", "approved", "rejected"}

errors: list[str] = []


def err(where: str, msg: str) -> None:
    errors.append(f"{where}: {msg}")


def load_dir(sub: str) -> dict[str, tuple[Path, dict]]:
    out: dict[str, tuple[Path, dict]] = {}
    for p in sorted((DATA / sub).glob("*.json")):
        try:
            d = json.loads(p.read_text())
        except json.JSONDecodeError as e:
            err(str(p), f"invalid JSON: {e}")
            continue
        did = d.get("id")
        if not isinstance(did, str) or not ID_RE.match(did):
            err(str(p), f"bad id {did!r}")
            continue
        if p.stem != did:
            err(str(p), f"file name must equal id ({did})")
        if did in out:
            err(str(p), f"duplicate id {did}")
        out[did] = (p, d)
    return out


def on_grid(v: float) -> bool:
    return abs(v / GRID - round(v / GRID)) < 1e-9


def check_item(p: Path, d: dict) -> None:
    w = p.name
    for f in ("name", "family", "category", "footprint", "height", "surfaces", "rotations",
              "colorSlots", "defaultColors", "materialOptions", "mountPoints", "tags",
              "themeTags", "rarity", "unlock", "cost", "asset"):
        if f not in d:
            err(w, f"missing {f}")
    if errors and errors[-1].startswith(w + ": missing"):
        return
    if d["category"] not in CATEGORIES:
        err(w, f"unknown category {d['category']}")
    fp = d["footprint"]
    if not (isinstance(fp, list) and len(fp) == 2 and all(isinstance(x, (int, float)) and x > 0 and on_grid(x) for x in fp)):
        err(w, "footprint must be [w, d] > 0 on the 0.5-stud grid")
    if not (isinstance(d["height"], (int, float)) and 0 < d["height"] <= 20):
        err(w, "height out of range (0, 20]")
    if not set(d["surfaces"]) <= SURFACES or not d["surfaces"]:
        err(w, "bad surfaces")
    if not set(d["rotations"]) <= {0, 90, 180, 270} or not d["rotations"]:
        err(w, "rotations must be a non-empty subset of 0/90/180/270")
    slots = d["colorSlots"]
    if len(set(slots)) != len(slots) or not all(ID_RE.match(s) for s in slots):
        err(w, "colorSlots must be unique snake_case")
    for s, c in d["defaultColors"].items():
        if s not in slots:
            err(w, f"defaultColors has unknown slot {s}")
        if not HEX_RE.match(c):
            err(w, f"bad color {c}")
    for s in slots:
        if s not in d["defaultColors"]:
            err(w, f"slot {s} missing default color")
    for s, mats in d["materialOptions"].items():
        if s not in slots:
            err(w, f"materialOptions has unknown slot {s}")
        if not set(mats) <= MATERIALS:
            err(w, f"unknown material in slot {s}")
    for mp in d["mountPoints"]:
        if not ID_RE.match(mp.get("name", "")) or len(mp.get("offset", [])) != 3 or not mp.get("accepts"):
            err(w, f"bad mount point {mp}")
    for t, v in d["themeTags"].items():
        if not ID_RE.match(t) or not (0 < v <= 1):
            err(w, f"themeTag {t}={v} must be snake_case with weight in (0, 1]")
    if d["rarity"] not in RARITIES:
        err(w, "bad rarity")
    if d["unlock"].get("type") not in UNLOCKS:
        err(w, "bad unlock type")
    if d["asset"].get("status") not in ASSET_STATUS or not d["asset"].get("fallback"):
        err(w, "asset needs status and procedural fallback")
    if "light" in d and d["category"] != "lighting" and "light_source" not in d.get("tags", []):
        err(w, "a non-lighting item may define light only if tagged light_source")


def check_variants(items: dict) -> None:
    for iid, (p, d) in items.items():
        base_id = d.get("variantOf")
        if not base_id:
            continue
        if base_id not in items:
            err(p.name, f"variantOf unknown item {base_id}")
            continue
        base = items[base_id][1]
        for f in ("themeTags", "footprint", "height", "surfaces", "category", "tags"):
            if d.get(f) != base.get(f):
                err(p.name, f"premium variant must match base on {f} (pay never wins)")
        if base["unlock"]["type"] not in ("free", "coins", "level"):
            err(p.name, "a variant's base item must be obtainable without Robux")


def check_template(p: Path, d: dict) -> None:
    poly = d.get("floorPolygon", [])
    if len(poly) < 3 or not all(isinstance(v, list) and len(v) == 2 and all(isinstance(c, int) for c in v) for v in poly):
        err(p.name, "floorPolygon must be >=3 integer grid vertices")
        return
    area2 = sum(poly[i][0] * poly[(i + 1) % len(poly)][1] - poly[(i + 1) % len(poly)][0] * poly[i][1] for i in range(len(poly)))
    if area2 <= 0:
        err(p.name, "floorPolygon must be counter-clockwise")
    for s in d.get("slots", []):
        wi = s.get("wallIndex", 0)
        if not 1 <= wi <= len(poly):
            err(p.name, f"slot on nonexistent wall {wi}")
            continue
        a, b = poly[wi - 1], poly[wi % len(poly)]
        length = ((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2) ** 0.5  # works for diagonal walls
        if s["offset"] + s["width"] > length:
            err(p.name, f"slot overruns wall {wi}")
    if set(d.get("sizes", {})) != {"S", "M", "L"}:
        err(p.name, "sizes must define S, M, L")


def check_theme(p: Path, d: dict, items: dict, templates: dict) -> None:
    w = p.name
    if d.get("template") not in templates:
        err(w, f"unknown template {d.get('template')}")
    for k in ("requiredTags", "bonusTags"):
        for t, v in d.get(k, {}).items():
            if not (0 < v <= 1):
                err(w, f"{k}.{t} weight must be in (0, 1]")
    for t, v in d.get("offThemeTags", {}).items():
        if not (-1 <= v < 0):
            err(w, f"offThemeTags.{t} must be in [-1, 0)")
    overlap = set(d.get("requiredTags", {})) & set(d.get("offThemeTags", {}))
    if overlap:
        err(w, f"tags both required and off-theme: {overlap}")
    pal = d.get("palette", {})
    for lo, hi in pal.get("hueRanges", []):
        if not (0 <= lo <= 360 and 0 <= hi <= 360):
            err(w, "hue range out of 0..360")
    for key in ("brightness", "warmth"):
        lo, hi = d.get("mood", {}).get(key, [0, 0])
        if not (0 <= lo < hi <= 1):
            err(w, f"mood.{key} must be 0 <= lo < hi <= 1")
    lo, hi = pal.get("saturation", [0, 0])
    if not (0 <= lo < hi <= 1):
        err(w, "palette.saturation must be 0 <= lo < hi <= 1")
    if not 1 <= d.get("difficulty", 0) <= 5:
        err(w, "difficulty must be 1..5")
    free_tags = set()
    for _, it in items.values():
        if it.get("unlock", {}).get("type") in ("free", "coins", "level"):
            free_tags |= set(it.get("themeTags", {}))
    missing = set(d.get("requiredTags", {})) - free_tags
    if missing:
        err(w, f"required tags not reachable with free/earnable items: {sorted(missing)}")
    for mb in d.get("moodBoard", []):
        if mb not in items:
            err(w, f"moodBoard references unknown item {mb}")


def check_scoring() -> None:
    s = json.loads((DATA / "scoring.json").read_text())
    total = sum(s["weights"].values())
    if abs(total - 1.0) > 1e-9:
        err("scoring.json", f"weights sum to {total}, expected 1.0")
    t = s["peer"]["trust"]
    if not (0 < t["min"] <= t["initial"] <= t["max"]):
        err("scoring.json", "trust bounds inconsistent")
    if sum(s["craft"]["checks"].values()) != 100:
        err("scoring.json", "craft checks must sum to 100")


def main() -> int:
    items = load_dir("items")
    templates = load_dir("templates")
    themes = load_dir("themes")
    for p, d in items.values():
        check_item(p, d)
    check_variants(items)
    for p, d in templates.values():
        check_template(p, d)
    for p, d in themes.values():
        check_theme(p, d, items, templates)
    check_scoring()
    for e in errors:
        print("ERROR", e)
    print(f"validated {len(items)} items, {len(themes)} themes, {len(templates)} templates: "
          f"{'OK' if not errors else str(len(errors)) + ' error(s)'}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
