#!/usr/bin/env python3
"""Spruce Up catalog generator (Catalog & Materials agent).

Deterministic: running it twice produces byte-identical data/items/*.json.

    python3 tools/catalog/generate.py           # write data/items/, prune stale files
    python3 tools/catalog/generate.py --check   # exit 1 if data/items/ is out of date

Model
  FAMILIES   one entry per furniture family: category, procedural builder key
             (asset.fallback, implemented in src/shared/Catalog/Procedural/),
             default footprint/height, color slots mapped to palette roles,
             material options, functional tags, mount points, light def.
  FLAVORS    one entry per theme flavor: a palette (roles -> hex) and theme tags.
  ITEMS      (family, flavor, overrides) rows. themeTags = family tags merged
             with flavor tags merged with per-item extras (max weight wins).
  VARIANTS   premium cosmetic variants: copy of a base item with new colors /
             name / unlock. themeTags, footprint, height, surfaces, category and
             tags are identical to the base (validator-enforced, pay never wins).

Tag vocabulary: TAGS below is the single source; it is mirrored to
tools/catalog/TAGS.md on every run. Every item themeTag must be in TAGS, and
every TAGS entry must be carried by >= MIN_FREE_CARRIERS strictly free items
in >= 2 categories, so the Scoring agent's theme requiredTags stay reachable.
"""
from __future__ import annotations

import copy
import json
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "data" / "items"
TAGS_MD = Path(__file__).resolve().parent / "TAGS.md"
MIN_FREE_CARRIERS = 2
MAX_THEME_TAGS = 7

# --------------------------------------------------------------------------- tags
# tag -> (group, description). Ids must match ^[a-z][a-z0-9_]*$, so the decades
# are spelled "seventies" / "eighties" (not "70s" / "80s").
TAGS: dict[str, tuple[str, str]] = {
    # mood / style
    "cozy": ("style", "warm, snug, inviting"),
    "soft": ("style", "plump, cushioned, fabric-forward"),
    "warm": ("style", "warm palette or warm glow"),
    "rustic": ("style", "farmhouse, cabin, rough-hewn"),
    "classic": ("style", "traditional, timeless furniture"),
    "vintage": ("style", "old-fashioned, antique, heirloom"),
    "modern": ("style", "clean slabs, thin legs, big radii"),
    "minimal": ("style", "few parts, calm, uncluttered"),
    "luxury": ("style", "rich, opulent, fancy"),
    "colorful": ("style", "bright multi-hue"),
    "cute": ("style", "adorable, round, friendly"),
    "pastel": ("style", "soft light tints"),
    "glow": ("style", "emits or suggests light"),
    # genre
    "fantasy": ("genre", "fairy tale, enchanted"),
    "arcane": ("genre", "wizardry, spells, magic study"),
    "medieval": ("genre", "castle, knights, banners"),
    "scifi": ("genre", "future tech, capsules, panel lines"),
    "space": ("genre", "planets, stars, astronauts"),
    "tech": ("genre", "computers, gadgets, screens"),
    "science": ("genre", "labs, experiments"),
    "neon": ("genre", "neon tubes and cyber glow"),
    "spooky": ("genre", "haunted, eerie"),
    "gothic": ("genre", "dark ornate, cathedral, vampire"),
    "halloween": ("genre", "pumpkins, trick-or-treat"),
    "villain": ("genre", "evil lair, henchmen, red-and-black"),
    "pirate": ("genre", "ships, maps, treasure"),
    "treasure": ("genre", "chests, gold, loot"),
    "kids": ("genre", "children's room"),
    "toys": ("genre", "toys and play things"),
    "retro": ("genre", "any past decade revival"),
    "seventies": ("genre", "1970s: orange, mustard, shag, lava lamps"),
    "eighties": ("genre", "1980s: arcades, teal-and-pink, synth"),
    "japanese": ("genre", "tatami, shoji, paper lanterns"),
    "zen": ("genre", "calm, balanced, meditative"),
    "industrial": ("genre", "factory, loft, exposed metal"),
    "office": ("genre", "workplace, cubicle, break room"),
    "bakery": ("genre", "bakery shop or baking"),
    "pastry": ("genre", "cakes, cupcakes, sweets"),
    "candy": ("genre", "candy-colored, sugary"),
    # place / nature
    "nature": ("nature", "outdoorsy, natural materials"),
    "forest": ("nature", "woodland, moss, trees"),
    "plants": ("nature", "potted or living plants"),
    "floral": ("nature", "flowers and floral motifs"),
    "garden": ("nature", "garden furniture and topiary"),
    "beach": ("nature", "sand, surf, seaside"),
    "tropical": ("nature", "palms, bright island colors"),
    "ocean": ("nature", "sea, nautical"),
    "underwater": ("nature", "under the sea: coral, fish, bubbles"),
    # season
    "winter": ("season", "snow, frost, cold-weather comfort"),
    "holiday": ("season", "winter holidays: trees, gifts"),
    "festive": ("season", "party, celebration, string lights"),
    "autumn": ("season", "fall leaves, harvest"),
    "spring": ("season", "blossoms, fresh greens"),
    "summer": ("season", "sunny, vacation"),
    # material / finish
    "wood": ("material", "visible wood"),
    "dark_wood": ("material", "walnut, ebony, dark stained wood"),
    "stone": ("material", "stone or masonry"),
    "metal": ("material", "visible metal"),
    "chrome": ("material", "shiny polished metal"),
    "gold": ("material", "gold or brass"),
    "velvet": ("material", "plush velvet fabric"),
    "glass": ("material", "glass or crystal-clear"),
    "crystal": ("material", "crystals, gems"),
    "pipes": ("material", "exposed pipes"),
    "bones": ("material", "skulls and bones"),
    "fire": ("material", "open flame, hearth"),
    # object / activity
    "candlelight": ("object", "candles and candle-style flames"),
    "books": ("object", "books and bookshelves"),
    "kitchen": ("object", "kitchen furniture and appliances"),
    "bath": ("object", "bathroom fixtures"),
    "sleep": ("object", "beds and bedtime"),
    "study": ("object", "desks, reading, learning"),
    "art": ("object", "paintings, posters, easels"),
    "music": ("object", "instruments, records"),
    "sports": ("object", "balls, trophies, gym gear"),
    "gaming": ("object", "arcades and games"),
    "plush": ("object", "stuffed toys, plushy cushions"),
    "globe": ("object", "globes and planets"),
    "clock": ("object", "clocks"),
    "mirror": ("object", "mirrors"),
    "rug": ("object", "rugs and mats"),
}

# --------------------------------------------------------------------------- flavors
ROLES = ("main", "soft", "accent", "dark", "light", "glow")


def pal(*hexes: str) -> dict[str, str]:
    assert len(hexes) == len(ROLES)
    return dict(zip(ROLES, hexes))


FLAVORS: dict[str, dict] = {
    "cozy": dict(adj="Cozy", pal=pal("#C98B5A", "#E9D3B4", "#B5523B", "#5A3B28", "#F3E6C8", "#FFB25A"),
                 tags={"cozy": 1.0, "soft": 0.5, "warm": 0.5}),
    "rustic": dict(adj="Rustic", pal=pal("#A0703F", "#D8C3A0", "#6E8B4E", "#4A3222", "#EBDCC0", "#FFB868"),
                   tags={"rustic": 1.0, "wood": 0.7, "cozy": 0.4}),
    "fantasy": dict(adj="Enchanted", pal=pal("#6A4C9C", "#B9A3E0", "#E8C25A", "#3A2A55", "#EDE3FF", "#B48CFF"),
                    tags={"fantasy": 1.0, "arcane": 0.4}),
    "arcane": dict(adj="Arcane", pal=pal("#3E4A8C", "#8FA3D9", "#5FD3C7", "#22284A", "#DDE6FF", "#7FE6FF"),
                   tags={"arcane": 1.0, "fantasy": 0.5}),
    "scifi": dict(adj="Orbital", pal=pal("#E6ECF2", "#A9C6D9", "#2EC4E6", "#3B4654", "#F7FAFC", "#5CE1FF"),
                  tags={"scifi": 1.0, "tech": 0.5, "chrome": 0.3}),
    "neon": dict(adj="Neon", pal=pal("#2A2140", "#4B3B73", "#FF4FD8", "#15101F", "#8C7AE6", "#FF4FD8"),
                 tags={"neon": 1.0, "glow": 0.6, "scifi": 0.4, "eighties": 0.3}),
    "modern": dict(adj="Sleek", pal=pal("#E8E4DE", "#B9B4AC", "#2F6F73", "#2E2E33", "#F6F4F0", "#FFE2B8"),
                   tags={"modern": 1.0, "minimal": 0.5}),
    "minimal": dict(adj="Simple", pal=pal("#F2F0EC", "#DAD6CF", "#9AA59A", "#3A3A3A", "#FFFFFF", "#FFF1DA"),
                    tags={"minimal": 1.0, "modern": 0.5, "zen": 0.3}),
    "luxury": dict(adj="Regal", pal=pal("#1F5C4B", "#2E7D66", "#D4A93A", "#1B1E24", "#F2E6C7", "#FFD58A"),
                   tags={"luxury": 1.0, "gold": 0.6, "velvet": 0.4}),
    "spooky": dict(adj="Creepy", pal=pal("#3A2E3F", "#6B5878", "#8BC34A", "#17131A", "#CFC3D6", "#9CFF6A"),
                   tags={"spooky": 1.0, "halloween": 0.4, "gothic": 0.3}),
    "gothic": dict(adj="Gothic", pal=pal("#4A1F2E", "#7A2E45", "#B89B5E", "#1C1014", "#D9C9C1", "#FF9A4A"),
                   tags={"gothic": 1.0, "spooky": 0.5, "dark_wood": 0.5}),
    "nature": dict(adj="Mossy", pal=pal("#6E8B4E", "#A9C47F", "#C9A15A", "#4A3A24", "#E4EED3", "#FFD98A"),
                   tags={"nature": 1.0, "forest": 0.5, "wood": 0.4}),
    "kids": dict(adj="Playful", pal=pal("#F25C54", "#FFD166", "#3FA7D6", "#2D5D7B", "#FFF4E0", "#FFE08A"),
                 tags={"kids": 1.0, "colorful": 0.8, "cute": 0.4}),
    "seventies": dict(adj="Groovy", pal=pal("#D9822B", "#E8B04B", "#8E5A2E", "#4E3420", "#F2DDB0", "#FFB04A"),
                      tags={"retro": 1.0, "seventies": 1.0, "vintage": 0.3}),
    "eighties": dict(adj="Radical", pal=pal("#2BC4B6", "#F59BC4", "#FFDE59", "#2A2A4A", "#F4F0FF", "#FF5FA8"),
                     tags={"retro": 0.8, "eighties": 1.0, "colorful": 0.5, "neon": 0.3}),
    "classic": dict(adj="Classic", pal=pal("#7A2E35", "#E8D9C0", "#C9A15A", "#3D2A22", "#F5EDE0", "#FFC57A"),
                    tags={"classic": 1.0, "vintage": 0.5}),
    "beach": dict(adj="Beachy", pal=pal("#F1DDB0", "#8FD3D8", "#F28C6B", "#8A6B4A", "#FFF8EA", "#FFE3A8"),
                  tags={"beach": 1.0, "summer": 0.6, "tropical": 0.4}),
    "ocean": dict(adj="Coral", pal=pal("#2F7FB5", "#7FC8E8", "#F2866B", "#1E3F5A", "#DFF3FA", "#6FE0FF"),
                  tags={"ocean": 1.0, "underwater": 0.6, "beach": 0.3}),
    "japanese": dict(adj="Zen", pal=pal("#C9A97A", "#EFE6D2", "#B5423B", "#3E342C", "#F7F1E3", "#FFD9A0"),
                     tags={"japanese": 1.0, "zen": 0.7, "minimal": 0.4}),
    "industrial": dict(adj="Factory", pal=pal("#6B6F73", "#9AA0A6", "#B5652E", "#2F3236", "#D9D6D0", "#FFC170"),
                       tags={"industrial": 1.0, "metal": 0.6, "pipes": 0.3}),
    "winter": dict(adj="Frosty", pal=pal("#B8322F", "#F4F1EA", "#2F7D4A", "#3B2A22", "#FFFFFF", "#FFD08A"),
                   tags={"winter": 1.0, "holiday": 0.6, "festive": 0.5, "cozy": 0.3}),
    "autumn": dict(adj="Harvest", pal=pal("#C4622D", "#E8B98A", "#8E3B2A", "#4E3420", "#F4E2C8", "#FFAE5A"),
                   tags={"autumn": 1.0, "cozy": 0.5, "rustic": 0.3}),
    "spring": dict(adj="Blossom", pal=pal("#F2A7B5", "#CDE8B8", "#F7D774", "#6E8B4E", "#FFF5F0", "#FFF0B8"),
                   tags={"spring": 1.0, "floral": 0.5, "garden": 0.4, "pastel": 0.4}),
    "bakery": dict(adj="Sugar", pal=pal("#F6C9D0", "#FFF0DA", "#A86A4A", "#6B4A3A", "#FFFFFF", "#FFDDA8"),
                   tags={"bakery": 1.0, "pastry": 0.6, "pastel": 0.5, "candy": 0.3}),
    "villain": dict(adj="Sinister", pal=pal("#2A2A30", "#4A4A55", "#D7263D", "#121216", "#9A9AA8", "#FF3B3B"),
                    tags={"villain": 1.0, "tech": 0.3, "science": 0.3}),
    "office": dict(adj="Office", pal=pal("#B9C1CA", "#E3E7EB", "#3E6FB0", "#3A3F46", "#F6F7F9", "#F4F8FF"),
                   tags={"office": 1.0, "study": 0.4, "modern": 0.3}),
    "space": dict(adj="Cosmic", pal=pal("#232B5A", "#4C5AA8", "#FFD25A", "#12162E", "#C8D0FF", "#8FA8FF"),
                  tags={"space": 1.0, "scifi": 0.6, "glow": 0.3}),
    "pirate": dict(adj="Pirate", pal=pal("#7A4E2A", "#D9C08A", "#B8322F", "#3A2414", "#F0E2C0", "#FFB25A"),
                   tags={"pirate": 1.0, "treasure": 0.5, "ocean": 0.3, "rustic": 0.3}),
    "medieval": dict(adj="Castle", pal=pal("#8A8478", "#B9AE98", "#7A2E35", "#4A4238", "#E3DCCB", "#FFAA55"),
                     tags={"medieval": 1.0, "stone": 0.4, "fantasy": 0.4}),
    "halloween": dict(adj="Jack-o'", pal=pal("#E8742A", "#F2A65A", "#5B8C3A", "#2A1F2E", "#FFE0B0", "#FFA23A"),
                      tags={"halloween": 1.0, "spooky": 0.6, "autumn": 0.4}),
    "sports": dict(adj="Champion", pal=pal("#E8582F", "#F4F1EA", "#2F5DA8", "#2A2A2A", "#FFFFFF", "#FFE7A8"),
                   tags={"sports": 1.0, "colorful": 0.3}),
    "music": dict(adj="Rockin'", pal=pal("#B5332E", "#E8C28A", "#2A2A2A", "#3A2A22", "#F4E8D8", "#FFD27A"),
                  tags={"music": 1.0, "retro": 0.3}),
    "art": dict(adj="Studio", pal=pal("#E8E2D6", "#F2C14E", "#3E7CB1", "#5A4632", "#FFFFFF", "#FFF0D0"),
                tags={"art": 1.0, "colorful": 0.4}),
}

# --------------------------------------------------------------------------- families
TOP_ACCEPTS = ["lamp_small", "book", "decor_small", "plant_small", "candle", "food", "screen", "clock_small"]
SHELF_ACCEPTS = ["book", "decor_small", "plant_small", "candle", "lamp_small"]
SEAT_ACCEPTS = ["pillow", "throw", "plush"]


def r2(v: float) -> float:
    return round(v * 2) / 2  # 0.5-stud grid


def mp(name: str, x: float, y: float, z: float, accepts: list[str], maxfp: tuple[float, float] | None = None) -> dict:
    d = {"name": name, "offset": [round(x, 2), round(y, 2), round(z, 2)], "accepts": accepts}
    if maxfp:
        d["maxFootprint"] = [max(0.5, r2(maxfp[0])), max(0.5, r2(maxfp[1]))]
    return d


def m_none(w, d, h):
    return []


def m_sofa(w, d, h):
    return [mp("seat_left", -w / 4, 0.53 * h, 0.2, SEAT_ACCEPTS), mp("seat_right", w / 4, 0.53 * h, 0.2, SEAT_ACCEPTS)]


def m_seat(w, d, h):
    return [mp("seat", 0, 0.5 * h, 0, SEAT_ACCEPTS)]


def m_throne(w, d, h):
    return [mp("seat", 0, 0.35 * h, -0.1 * d, SEAT_ACCEPTS)]


def m_bench(w, d, h):
    return [mp("seat", 0, 0.9 * h, 0, SEAT_ACCEPTS)]


def m_bed(w, d, h):
    top = min(h, min(1.2, 0.35 * h) + 0.8)  # mattress top, matches Procedural bed builder
    head_z = d / 2 - 1.2
    pts = [mp("pillow_left", -w / 4, top, head_z, ["pillow", "plush"]),
           mp("pillow_right", w / 4, top, head_z, ["pillow", "plush"])] if w >= 5 else [
        mp("pillow", 0, top, head_z, ["pillow", "plush"])]
    pts.append(mp("blanket", 0, top, -d / 6, ["throw", "plush"]))
    return pts


def m_top(w, d, h):
    if w >= 4:
        return [mp("top_left", -w / 4, h, 0, TOP_ACCEPTS, (w / 2 - 0.5, d - 0.5)),
                mp("top_right", w / 4, h, 0, TOP_ACCEPTS, (w / 2 - 0.5, d - 0.5))]
    return [mp("top", 0, h, 0, TOP_ACCEPTS, (w - 0.5, d - 0.5))]


def m_top_one(w, d, h):
    return [mp("top", 0, h, 0, TOP_ACCEPTS, (w - 0.5, d - 0.5))]


def m_shelves(w, d, h):
    n = max(2, int(h // 1.6))
    out = []
    inner = h - 0.3
    for i in range(n):
        y = 0.15 + i * inner / n + 0.15
        out.append(mp(f"shelf_{i + 1}", 0, y, 0, SHELF_ACCEPTS, (w - 0.5, d - 0.5)))
    out.append(mp("top", 0, h, 0, SHELF_ACCEPTS, (w - 0.5, d - 0.5)))
    return out


def m_wall_shelf(w, d, h):
    return [mp("shelf", 0, h, 0, SHELF_ACCEPTS, (w - 0.5, d))]


def m_mantel(w, d, h):
    return [mp("mantel", 0, h, 0, ["candle", "decor_small", "plant_small", "book", "clock_small"], (w - 1, d - 0.5))]


def m_counter(w, d, h):
    acc = ["food", "kitchen_item", "plant_small", "decor_small", "candle", "lamp_small"]
    if w >= 4:
        return [mp("top_left", -w / 4, h, 0, acc, (w / 2 - 0.5, d - 0.5)), mp("top_right", w / 4, h, 0, acc, (w / 2 - 0.5, d - 0.5))]
    return [mp("top", 0, h, 0, acc, (w - 0.5, d - 0.5))]


def m_lid(w, d, h):
    return [mp("lid", 0, h, 0, ["decor_small", "candle", "plant_small", "book", "plush"], (w - 0.5, d - 0.5))]


# light presets per light family
def L(kind: str, b: float, r: float, shadows: bool = False) -> dict:
    return {"kind": kind, "brightness": b, "range": r, "shadows": shadows}


FAMILIES: dict[str, dict] = {
    # ---- seating
    "sofa": dict(cat="seating", fb="sofa_box", fp=(7.0, 3.5), h=3.0, noun="Sofa",
                 slots={"frame": "main", "cushion": "soft", "legs": "dark"},
                 mats={"frame": ["fabric", "leather", "wood"], "cushion": ["fabric", "leather"], "legs": ["wood", "metal"]},
                 tags=["seat", "focal_candidate"], tt={"soft": 0.6}, clear=[1.5, 0, 0, 0], mounts=m_sofa),
    "armchair": dict(cat="seating", fb="armchair", fp=(3.0, 3.0), h=3.0, noun="Armchair",
                     slots={"frame": "main", "cushion": "soft", "legs": "dark"},
                     mats={"frame": ["fabric", "leather", "wood"], "cushion": ["fabric", "leather"], "legs": ["wood", "metal"]},
                     tags=["seat", "focal_candidate"], tt={"soft": 0.5}, clear=[1.5, 0, 0, 0], mounts=m_seat),
    "chair": dict(cat="seating", fb="chair", fp=(2.0, 2.0), h=3.5, noun="Chair",
                  slots={"frame": "main", "seat": "soft", "legs": "dark"},
                  mats={"frame": ["wood", "metal", "plastic"], "seat": ["fabric", "leather", "wood", "plastic"], "legs": ["wood", "metal"]},
                  tags=["seat"], tt={}, clear=[1.0, 0, 0, 0], mounts=m_none),
    "stool": dict(cat="seating", fb="stool", fp=(1.5, 1.5), h=2.5, noun="Stool",
                  slots={"seat": "main", "legs": "dark"},
                  mats={"seat": ["wood", "leather", "plastic", "metal"], "legs": ["wood", "metal"]},
                  tags=["seat"], tt={}, mounts=m_none),
    "bench": dict(cat="seating", fb="bench", fp=(4.5, 1.5), h=2.0, noun="Bench",
                  slots={"seat": "main", "legs": "dark"},
                  mats={"seat": ["wood", "stone", "metal"], "legs": ["wood", "metal", "stone"]},
                  tags=["seat"], tt={}, clear=[1.0, 0, 0, 0], mounts=m_bench),
    "bean_bag": dict(cat="seating", fb="bean_bag", fp=(3.0, 3.0), h=2.0, noun="Bean Bag",
                     slots={"bag": "main", "patch": "accent"},
                     mats={"bag": ["fabric", "leather"], "patch": ["fabric"]},
                     tags=["seat", "plush"], tt={"soft": 0.8, "plush": 0.5}, mounts=m_none),
    "throne": dict(cat="seating", fb="throne", fp=(3.5, 3.0), h=5.5, noun="Throne",
                   slots={"frame": "main", "cushion": "soft", "trim": "accent"},
                   mats={"frame": ["wood", "metal", "stone"], "cushion": ["fabric", "leather"], "trim": ["metal", "wood"]},
                   tags=["seat", "focal_candidate"], tt={"luxury": 0.4}, clear=[1.5, 0, 0, 0], mounts=m_throne),
    "ottoman": dict(cat="seating", fb="ottoman", fp=(2.0, 2.0), h=1.5, noun="Ottoman",
                    slots={"top": "soft", "base": "main", "legs": "dark"},
                    mats={"top": ["fabric", "leather"], "base": ["fabric", "leather", "wood"], "legs": ["wood", "metal"]},
                    tags=["seat"], tt={"soft": 0.6}, mounts=lambda w, d, h: [mp("top", 0, h, 0, ["throw", "pillow", "decor_small"], (w - 0.5, d - 0.5))]),
    # ---- beds
    "bed": dict(cat="beds", fb="bed", fp=(6.0, 7.5), h=3.5, noun="Bed",
                slots={"frame": "main", "mattress": "light", "blanket": "soft", "pillow": "light"},
                mats={"frame": ["wood", "metal", "fabric"], "mattress": ["fabric"], "blanket": ["fabric"], "pillow": ["fabric"]},
                tags=["bed", "focal_candidate"], tt={"sleep": 1.0, "soft": 0.4}, clear=[1.0, 0, 1.0, 1.0], mounts=m_bed),
    # ---- tables
    "desk": dict(cat="tables", fb="desk", fp=(4.5, 2.5), h=2.75, noun="Desk",
                 slots={"top": "main", "body": "main", "legs": "dark", "handles": "accent"},
                 mats={"top": ["wood", "metal", "glass", "plastic"], "body": ["wood", "metal", "plastic"], "legs": ["wood", "metal"], "handles": ["metal", "wood"]},
                 tags=["table_surface", "desk"], tt={"study": 1.0}, clear=[1.5, 0, 0, 0], mounts=m_top),
    "table": dict(cat="tables", fb="table", fp=(6.0, 3.5), h=2.75, noun="Table",
                  slots={"top": "main", "legs": "dark"},
                  mats={"top": ["wood", "stone", "glass", "marble", "metal"], "legs": ["wood", "metal"]},
                  tags=["table_surface"], tt={}, clear=[1.0, 1.0, 1.0, 1.0], mounts=m_top),
    "table_round": dict(cat="tables", fb="table_round", fp=(3.0, 3.0), h=2.75, noun="Round Table",
                        slots={"top": "main", "pedestal": "dark"},
                        mats={"top": ["wood", "marble", "glass", "metal", "stone"], "pedestal": ["wood", "metal", "stone"]},
                        tags=["table_surface"], tt={}, clear=[1.0, 1.0, 1.0, 1.0], mounts=m_top_one),
    # ---- storage
    "bookshelf": dict(cat="storage", fb="bookshelf", fp=(3.0, 1.5), h=6.5, noun="Bookshelf",
                      slots={"frame": "main", "shelves": "light", "books": "accent"},
                      mats={"frame": ["wood", "metal"], "shelves": ["wood", "metal", "glass"], "books": ["fabric", "leather"]},
                      tags=["storage", "shelf", "book"], tt={"books": 1.0, "study": 0.5}, clear=[1.5, 0, 0, 0], mounts=m_shelves),
    "dresser": dict(cat="storage", fb="dresser", fp=(4.0, 2.0), h=3.5, noun="Dresser",
                    slots={"body": "main", "drawers": "light", "handles": "accent"},
                    mats={"body": ["wood", "metal", "plastic"], "drawers": ["wood", "metal", "plastic"], "handles": ["metal", "wood"]},
                    tags=["storage", "table_surface"], tt={}, clear=[1.5, 0, 0, 0], mounts=m_top),
    "wardrobe": dict(cat="storage", fb="wardrobe", fp=(4.0, 2.0), h=7.5, noun="Wardrobe",
                     slots={"body": "main", "doors": "light", "handles": "accent"},
                     mats={"body": ["wood", "metal"], "doors": ["wood", "glass", "metal"], "handles": ["metal", "wood"]},
                     tags=["storage", "focal_candidate"], tt={}, clear=[2.0, 0, 0, 0], mounts=m_none),
    "nightstand": dict(cat="storage", fb="nightstand", fp=(2.0, 1.5), h=2.25, noun="Nightstand",
                       slots={"body": "main", "drawer": "light", "handle": "accent"},
                       mats={"body": ["wood", "metal", "plastic"], "drawer": ["wood", "metal", "plastic"], "handle": ["metal", "wood"]},
                       tags=["storage", "table_surface"], tt={"sleep": 0.4}, mounts=m_top_one),
    "chest": dict(cat="storage", fb="chest", fp=(3.0, 2.0), h=2.0, noun="Chest",
                  slots={"body": "main", "lid": "main", "bands": "accent"},
                  mats={"body": ["wood", "metal"], "lid": ["wood", "metal", "leather"], "bands": ["metal"]},
                  tags=["storage"], tt={"treasure": 0.5}, mounts=m_lid),
    "crate": dict(cat="storage", fb="crate", fp=(2.0, 2.0), h=2.0, noun="Crate",
                  slots={"box": "main", "slats": "dark"},
                  mats={"box": ["wood", "metal", "plastic"], "slats": ["wood", "metal"]},
                  tags=["storage"], tt={"rustic": 0.4}, mounts=m_lid),
    # ---- lighting
    "floor_lamp": dict(cat="lighting", fb="floor_lamp", fp=(1.5, 1.5), h=6.0, noun="Floor Lamp",
                       slots={"base": "dark", "pole": "dark", "shade": "light", "bulb": "glow"},
                       mats={"base": ["metal", "wood", "stone"], "pole": ["metal", "wood"], "shade": ["fabric", "glass", "metal"], "bulb": ["glass"]},
                       tags=["light", "lamp_floor"], tt={}, light=L("point", 1.2, 14), mounts=m_none),
    "table_lamp": dict(cat="lighting", fb="table_lamp", fp=(1.0, 1.0), h=1.75, noun="Table Lamp",
                       slots={"base": "main", "shade": "light", "bulb": "glow"},
                       mats={"base": ["metal", "wood", "glass", "stone", "plastic"], "shade": ["fabric", "glass"], "bulb": ["glass"]},
                       tags=["light", "lamp_small"], tt={}, light=L("point", 1.0, 10), mounts=m_none),
    "ceiling_lamp": dict(cat="lighting", fb="ceiling_lamp", fp=(2.0, 2.0), h=2.5, noun="Pendant Light",
                         slots={"canopy": "dark", "cord": "dark", "shade": "main", "bulb": "glow"},
                         mats={"canopy": ["metal"], "cord": ["metal", "fabric"], "shade": ["metal", "glass", "fabric"], "bulb": ["glass"]},
                         tags=["light", "lamp_ceiling"], tt={}, light=L("point", 1.5, 18, True), surf=["ceiling"], mounts=m_none),
    "chandelier": dict(cat="lighting", fb="chandelier", fp=(3.5, 3.5), h=3.0, noun="Chandelier",
                       slots={"frame": "accent", "candles": "light", "flames": "glow"},
                       mats={"frame": ["metal", "wood"], "candles": ["plastic", "glass"], "flames": ["glass"]},
                       tags=["light", "lamp_ceiling", "focal_candidate"], tt={"luxury": 0.4}, light=L("point", 1.8, 20, True), surf=["ceiling"], mounts=m_none),
    "paper_lantern": dict(cat="lighting", fb="paper_lantern", fp=(2.0, 2.0), h=2.5, noun="Paper Lantern",
                          slots={"shade": "light", "ribs": "accent", "cord": "dark"},
                          mats={"shade": ["fabric", "plastic"], "ribs": ["wood", "metal"], "cord": ["fabric", "metal"]},
                          tags=["light", "lamp_ceiling"], tt={}, light=L("point", 1.2, 14), surf=["ceiling"], emissive=["shade"], mounts=m_none),
    "sconce": dict(cat="lighting", fb="sconce", fp=(1.0, 1.0), h=1.5, noun="Wall Sconce",
                   slots={"plate": "dark", "arm": "accent", "shade": "light", "bulb": "glow"},
                   mats={"plate": ["metal", "wood"], "arm": ["metal"], "shade": ["glass", "fabric", "metal"], "bulb": ["glass"]},
                   tags=["light", "lamp_wall"], tt={}, light=L("spot", 1.0, 10), surf=["wall"], mounts=m_none),
    "light_strip": dict(cat="lighting", fb="light_strip", fp=(6.0, 0.5), h=0.5, noun="Light Strip",
                        slots={"housing": "dark", "glow": "glow"},
                        mats={"housing": ["metal", "plastic"], "glow": ["neon", "glass"]},
                        tags=["light", "lamp_wall"], tt={"glow": 0.6}, light=L("surface", 1.0, 8), surf=["wall", "ceiling"], mounts=m_none),
    "neon_sign": dict(cat="lighting", fb="neon_sign", fp=(4.0, 0.5), h=2.0, noun="Neon Sign",
                      slots={"backing": "dark", "tube": "glow"},
                      mats={"backing": ["plastic", "metal", "wood", "glass"], "tube": ["neon"]},
                      tags=["light", "lamp_wall", "wall_art", "sign"], tt={"neon": 1.0, "glow": 0.6}, light=L("surface", 1.5, 10), surf=["wall"], mounts=m_none),
    "string_lights": dict(cat="lighting", fb="string_lights", fp=(8.0, 0.5), h=1.0, noun="String Lights",
                          slots={"wire": "dark", "bulbs": "glow"},
                          mats={"wire": ["plastic", "metal"], "bulbs": ["glass", "neon"]},
                          tags=["light", "lamp_wall"], tt={"festive": 0.6, "glow": 0.5}, light=L("point", 0.8, 10), surf=["wall", "ceiling"], mounts=m_none),
    "candle_cluster": dict(cat="lighting", fb="candle_cluster", fp=(1.0, 1.0), h=1.0, noun="Candles",
                           slots={"wax": "light", "holder": "accent"},
                           mats={"wax": ["plastic"], "holder": ["metal", "stone"]},
                           tags=["candle", "lamp_small"], tt={"candlelight": 1.0}, light=L("point", 1.2, 10), mounts=m_none),
    "candelabra": dict(cat="lighting", fb="candelabra", fp=(1.5, 1.0), h=2.5, noun="Candelabra",
                       slots={"stand": "accent", "candles": "light", "flames": "glow"},
                       mats={"stand": ["metal", "wood"], "candles": ["plastic"], "flames": ["glass"]},
                       tags=["candle", "lamp_small", "light"], tt={"candlelight": 1.0}, light=L("point", 1.2, 12), mounts=m_none),
    "lantern": dict(cat="lighting", fb="lantern", fp=(1.0, 1.0), h=1.5, noun="Lantern",
                    slots={"frame": "dark", "glass": "glow", "handle": "dark"},
                    mats={"frame": ["metal", "wood"], "glass": ["glass", "fabric"], "handle": ["metal"]},
                    tags=["light", "lamp_small"], tt={"candlelight": 0.6}, light=L("point", 1.0, 10), mounts=m_none),
    "fireplace": dict(cat="lighting", fb="fireplace", fp=(5.0, 2.0), h=5.0, noun="Fireplace",
                      slots={"surround": "main", "mantel": "dark", "firebox": "dark", "fire": "glow"},
                      mats={"surround": ["stone", "brick", "marble", "plaster"], "mantel": ["wood", "stone", "marble"], "firebox": ["brick", "stone", "metal"], "fire": ["neon"]},
                      tags=["light", "fireplace", "focal_candidate"], tt={"fire": 1.0, "cozy": 0.6, "stone": 0.4, "warm": 0.6}, light=L("point", 1.8, 16, True), mounts=m_mantel),
    "lava_lamp": dict(cat="lighting", fb="lava_lamp", fp=(1.0, 1.0), h=2.0, noun="Lava Lamp",
                      slots={"base": "dark", "glass": "soft", "blobs": "glow"},
                      mats={"base": ["metal", "plastic"], "glass": ["glass"], "blobs": ["neon", "plastic"]},
                      tags=["light", "lamp_small"], tt={"glow": 0.5}, light=L("point", 0.8, 8), mounts=m_none),
    # ---- rugs
    "rug_rect": dict(cat="rugs", fb="rug_rect", fp=(6.0, 4.0), h=0.1, noun="Rug",
                     slots={"field": "main", "border": "accent"},
                     mats={"field": ["fabric"], "border": ["fabric"]},
                     tags=["rug"], tt={"rug": 1.0, "soft": 0.3}, mounts=m_none),
    "rug_round": dict(cat="rugs", fb="rug_round", fp=(5.0, 5.0), h=0.1, noun="Round Rug",
                      slots={"field": "main", "border": "accent"},
                      mats={"field": ["fabric"], "border": ["fabric"]},
                      tags=["rug"], tt={"rug": 1.0, "soft": 0.3}, mounts=m_none),
    # ---- wall decor
    "mirror": dict(cat="wall_decor", fb="mirror", fp=(2.5, 0.5), h=4.0, noun="Mirror",
                   slots={"frame": "accent", "glass": "light"},
                   mats={"frame": ["wood", "metal", "plastic"], "glass": ["glass"]},
                   tags=["mirror", "wall_art"], tt={"mirror": 1.0, "glass": 0.4}, surf=["wall"], mounts=m_none),
    "frame": dict(cat="wall_decor", fb="frame", fp=(2.5, 0.5), h=3.0, noun="Painting",
                  slots={"frame": "accent", "canvas": "soft", "paint": "main"},
                  mats={"frame": ["wood", "metal"], "canvas": ["fabric"], "paint": ["fabric"]},
                  tags=["wall_art"], tt={"art": 0.8}, surf=["wall"], mounts=m_none),
    "poster": dict(cat="wall_decor", fb="poster", fp=(2.5, 0.5), h=3.5, noun="Poster",
                   slots={"paper": "light", "print": "main", "accent": "accent"},
                   mats={"paper": ["plastic"], "print": ["plastic"], "accent": ["plastic"]},
                   tags=["wall_art"], tt={"art": 0.6}, surf=["wall"], mounts=m_none),
    "clock_wall": dict(cat="wall_decor", fb="clock_wall", fp=(1.5, 0.5), h=1.5, noun="Wall Clock",
                       slots={"rim": "accent", "face": "light", "hands": "dark"},
                       mats={"rim": ["wood", "metal", "plastic"], "face": ["plastic", "glass"], "hands": ["metal"]},
                       tags=["clock", "wall_art"], tt={"clock": 1.0}, surf=["wall"], mounts=m_none),
    "tapestry": dict(cat="wall_decor", fb="tapestry", fp=(4.0, 0.5), h=5.0, noun="Tapestry",
                     slots={"fabric": "main", "pattern": "accent", "rod": "dark"},
                     mats={"fabric": ["fabric"], "pattern": ["fabric"], "rod": ["wood", "metal"]},
                     tags=["wall_art"], tt={"art": 0.5, "soft": 0.3}, surf=["wall"], mounts=m_none),
    "wall_shelf": dict(cat="wall_decor", fb="wall_shelf", fp=(3.0, 1.0), h=1.0, noun="Wall Shelf",
                       slots={"board": "main", "brackets": "dark"},
                       mats={"board": ["wood", "glass", "metal"], "brackets": ["metal", "wood"]},
                       tags=["shelf"], tt={}, surf=["wall"], mounts=m_wall_shelf),
    # ---- plants
    "plant_pot": dict(cat="plants", fb="plant_pot", fp=(1.0, 1.0), h=1.5, noun="Potted Plant",
                      slots={"pot": "accent", "leaves": "main"},
                      mats={"pot": ["stone", "plastic", "metal", "tile"], "leaves": ["plastic"]},
                      tags=["plant", "plant_small"], tt={"plants": 1.0, "nature": 0.4}, mounts=m_none, fixed_pal={"leaves": "#5E9B4A"}),
    "plant_tall": dict(cat="plants", fb="plant_tall", fp=(2.0, 2.0), h=5.0, noun="Tall Plant",
                       slots={"pot": "accent", "trunk": "dark", "leaves": "main"},
                       mats={"pot": ["stone", "plastic", "metal", "tile"], "trunk": ["wood"], "leaves": ["plastic"]},
                       tags=["plant"], tt={"plants": 1.0, "nature": 0.5}, mounts=m_none, fixed_pal={"leaves": "#4E8F44"}),
    "tree_cone": dict(cat="plants", fb="tree_cone", fp=(3.5, 3.5), h=8.0, noun="Tree",
                      slots={"pot": "accent", "tree": "main", "ornaments": "glow"},
                      mats={"pot": ["stone", "wood", "metal"], "tree": ["plastic"], "ornaments": ["glass", "metal", "plastic"]},
                      tags=["plant", "focal_candidate"], tt={"plants": 0.8}, mounts=m_none, fixed_pal={"tree": "#2F7D4A"}),
    "hanging_plant": dict(cat="plants", fb="hanging_plant", fp=(1.5, 1.5), h=3.0, noun="Hanging Plant",
                          slots={"cord": "dark", "pot": "accent", "leaves": "main"},
                          mats={"cord": ["fabric", "metal"], "pot": ["stone", "plastic", "metal"], "leaves": ["plastic"]},
                          tags=["plant"], tt={"plants": 1.0, "nature": 0.4}, surf=["ceiling"], mounts=m_none, fixed_pal={"leaves": "#5E9B4A"}),
    "coral": dict(cat="plants", fb="coral", fp=(2.0, 2.0), h=2.5, noun="Coral",
                  slots={"rock": "dark", "branches": "accent"},
                  mats={"rock": ["stone"], "branches": ["plastic", "stone"]},
                  tags=["plant"], tt={"underwater": 1.0, "ocean": 0.6, "plants": 0.4}, mounts=m_none),
    "flower_vase": dict(cat="plants", fb="flower_vase", fp=(1.0, 1.0), h=2.0, noun="Flower Vase",
                        slots={"vase": "accent", "stems": "dark", "blooms": "main"},
                        mats={"vase": ["glass", "stone", "plastic", "metal"], "stems": ["plastic"], "blooms": ["fabric", "plastic"]},
                        tags=["plant", "plant_small", "decor_small"], tt={"floral": 1.0, "plants": 0.5}, mounts=m_none, fixed_pal={"stems": "#4E8F44"}),
    # ---- textiles
    "pillow": dict(cat="textiles", fb="pillow", fp=(1.5, 1.0), h=1.0, noun="Pillow",
                   slots={"fabric": "soft", "trim": "accent"},
                   mats={"fabric": ["fabric", "leather"], "trim": ["fabric"]},
                   tags=["pillow"], tt={"soft": 1.0, "plush": 0.4}, mounts=m_none),
    "throw": dict(cat="textiles", fb="throw", fp=(2.0, 1.5), h=0.5, noun="Throw Blanket",
                  slots={"fabric": "main", "stripe": "light"},
                  mats={"fabric": ["fabric"], "stripe": ["fabric"]},
                  tags=["throw"], tt={"soft": 1.0, "cozy": 0.5}, mounts=m_none),
    "curtain": dict(cat="textiles", fb="curtain", fp=(4.0, 0.5), h=9.0, noun="Curtains",
                    slots={"rod": "dark", "fabric": "main", "tieback": "accent"},
                    mats={"rod": ["metal", "wood"], "fabric": ["fabric"], "tieback": ["fabric", "metal"]},
                    tags=["curtain"], tt={"soft": 0.5}, surf=["wall"], mounts=m_none),
    "floor_cushion": dict(cat="textiles", fb="floor_cushion", fp=(2.0, 2.0), h=0.5, noun="Floor Cushion",
                          slots={"fabric": "soft", "tuft": "accent"},
                          mats={"fabric": ["fabric", "leather"], "tuft": ["fabric"]},
                          tags=["seat", "pillow"], tt={"soft": 1.0}, mounts=m_none),
    # ---- kitchen & bath
    "counter": dict(cat="kitchen_bath", fb="counter", fp=(4.0, 2.5), h=3.25, noun="Kitchen Counter",
                    slots={"base": "main", "top": "light", "handles": "accent"},
                    mats={"base": ["wood", "metal", "plastic"], "top": ["marble", "stone", "wood", "tile"], "handles": ["metal", "wood"]},
                    tags=["table_surface", "appliance"], tt={"kitchen": 1.0}, clear=[1.5, 0, 0, 0], mounts=m_counter),
    "fridge": dict(cat="kitchen_bath", fb="fridge", fp=(3.0, 2.5), h=7.0, noun="Fridge",
                   slots={"body": "main", "handle": "accent"},
                   mats={"body": ["metal", "plastic"], "handle": ["metal"]},
                   tags=["appliance"], tt={"kitchen": 1.0}, clear=[2.0, 0, 0, 0], mounts=m_none),
    "stove": dict(cat="kitchen_bath", fb="stove", fp=(3.0, 2.5), h=3.25, noun="Stove",
                  slots={"body": "main", "top": "dark", "knobs": "accent"},
                  mats={"body": ["metal", "plastic"], "top": ["metal", "glass"], "knobs": ["metal", "plastic"]},
                  tags=["appliance"], tt={"kitchen": 1.0}, clear=[1.5, 0, 0, 0],
                  mounts=lambda w, d, h: [mp("top", 0, h, 0, ["kitchen_item", "food"], (w - 0.5, d - 0.5))]),
    "sink": dict(cat="kitchen_bath", fb="sink", fp=(2.5, 2.0), h=3.25, noun="Sink",
                 slots={"basin": "light", "stand": "main", "faucet": "accent"},
                 mats={"basin": ["marble", "stone", "tile", "metal"], "stand": ["wood", "stone", "metal", "marble"], "faucet": ["metal"]},
                 tags=["sink", "appliance"], tt={"bath": 0.6, "kitchen": 0.4}, clear=[1.5, 0, 0, 0], mounts=m_none),
    "bathtub": dict(cat="kitchen_bath", fb="bathtub", fp=(6.0, 3.0), h=2.5, noun="Bathtub",
                    slots={"tub": "light", "feet": "accent", "water": "soft"},
                    mats={"tub": ["marble", "metal", "stone", "tile"], "feet": ["metal"], "water": ["glass"]},
                    tags=["bath", "focal_candidate"], tt={"bath": 1.0}, clear=[1.0, 0, 0, 0], mounts=m_none),
    # ---- props
    "books": dict(cat="props", fb="books", fp=(1.5, 1.0), h=1.0, noun="Book Stack",
                  slots={"cover_a": "main", "cover_b": "accent", "cover_c": "soft"},
                  mats={"cover_a": ["leather", "fabric"], "cover_b": ["leather", "fabric"], "cover_c": ["leather", "fabric"]},
                  tags=["book", "decor_small"], tt={"books": 1.0, "study": 0.4}, mounts=m_none),
    "globe": dict(cat="props", fb="globe", fp=(1.0, 1.0), h=1.5, noun="Globe",
                  slots={"stand": "dark", "sphere": "main"},
                  mats={"stand": ["wood", "metal"], "sphere": ["plastic", "glass"]},
                  tags=["decor_small"], tt={"globe": 1.0, "study": 0.5}, mounts=m_none),
    "crystal": dict(cat="props", fb="crystal", fp=(1.0, 1.0), h=1.5, noun="Crystal Cluster",
                    slots={"rock": "dark", "crystals": "glow"},
                    mats={"rock": ["stone"], "crystals": ["glass", "neon"]},
                    tags=["decor_small"], tt={"crystal": 1.0, "arcane": 0.5, "glow": 0.3}, mounts=m_none),
    "bones": dict(cat="props", fb="bones", fp=(1.5, 1.0), h=1.0, noun="Skull & Bones",
                  slots={"bone": "light"},
                  mats={"bone": ["plastic", "stone"]},
                  tags=["decor_small"], tt={"bones": 1.0, "spooky": 0.6}, mounts=m_none),
    "pumpkin": dict(cat="props", fb="pumpkin", fp=(1.5, 1.5), h=1.5, noun="Pumpkin",
                    slots={"pumpkin": "main", "stem": "accent"},
                    mats={"pumpkin": ["plastic"], "stem": ["wood", "plastic"]},
                    tags=["decor_small"], tt={"autumn": 0.6, "halloween": 0.6}, mounts=m_none),
    "gift": dict(cat="props", fb="gift", fp=(1.0, 1.0), h=1.0, noun="Gift Box",
                 slots={"box": "main", "ribbon": "accent"},
                 mats={"box": ["plastic", "fabric"], "ribbon": ["fabric"]},
                 tags=["decor_small"], tt={"festive": 0.8, "holiday": 0.6}, mounts=m_none),
    "snowman": dict(cat="props", fb="snowman", fp=(2.0, 2.0), h=4.0, noun="Snowman",
                    slots={"snow": "light", "hat": "dark", "scarf": "main"},
                    mats={"snow": ["plastic"], "hat": ["fabric"], "scarf": ["fabric"]},
                    tags=["focal_candidate"], tt={"winter": 1.0, "holiday": 0.5, "cute": 0.4}, mounts=m_none),
    "cauldron": dict(cat="props", fb="cauldron", fp=(2.0, 2.0), h=2.0, noun="Cauldron",
                     slots={"pot": "dark", "brew": "glow", "legs": "dark"},
                     mats={"pot": ["metal"], "brew": ["neon", "glass"], "legs": ["metal"]},
                     tags=["focal_candidate"], tt={"arcane": 0.7, "spooky": 0.5}, mounts=m_none),
    "aquarium": dict(cat="props", fb="aquarium", fp=(3.0, 1.5), h=2.5, noun="Aquarium",
                     slots={"frame": "dark", "water": "soft", "fish": "accent", "sand": "light"},
                     mats={"frame": ["metal", "wood", "plastic"], "water": ["glass"], "fish": ["plastic"], "sand": ["stone"]},
                     tags=["focal_candidate"], tt={"underwater": 1.0, "ocean": 0.7}, mounts=m_none),
    "cake_stand": dict(cat="props", fb="cake_stand", fp=(1.0, 1.0), h=1.5, noun="Cake Stand",
                       slots={"stand": "light", "cake": "main", "frosting": "soft"},
                       mats={"stand": ["glass", "metal", "plastic"], "cake": ["plastic"], "frosting": ["plastic"]},
                       tags=["food", "decor_small"], tt={"pastry": 1.0, "bakery": 0.7}, mounts=m_none),
    "surfboard": dict(cat="props", fb="surfboard", fp=(1.5, 0.5), h=6.0, noun="Surfboard",
                      slots={"board": "main", "stripe": "accent"},
                      mats={"board": ["plastic", "wood"], "stripe": ["plastic"]},
                      tags=["wall_art"], tt={"beach": 1.0, "sports": 0.5, "summer": 0.5}, surf=["floor", "wall"], mounts=m_none),
    "guitar": dict(cat="props", fb="guitar", fp=(1.5, 0.5), h=4.0, noun="Guitar",
                   slots={"body": "main", "neck": "dark"},
                   mats={"body": ["wood", "plastic"], "neck": ["wood"]},
                   tags=["music_item"], tt={"music": 1.0}, surf=["floor", "wall"], mounts=m_none),
    "trophy": dict(cat="props", fb="trophy", fp=(1.0, 1.0), h=1.5, noun="Trophy",
                   slots={"cup": "accent", "base": "dark"},
                   mats={"cup": ["metal"], "base": ["wood", "stone", "marble"]},
                   tags=["decor_small"], tt={"sports": 0.8, "gold": 0.5}, mounts=m_none),
    "easel": dict(cat="props", fb="easel", fp=(2.0, 2.0), h=5.0, noun="Easel",
                  slots={"frame": "dark", "canvas": "light", "paint": "main"},
                  mats={"frame": ["wood"], "canvas": ["fabric"], "paint": ["fabric"]},
                  tags=["focal_candidate"], tt={"art": 1.0}, mounts=m_none),
    "toy_blocks": dict(cat="props", fb="toy_blocks", fp=(1.5, 1.5), h=1.0, noun="Toy Blocks",
                       slots={"block_a": "main", "block_b": "soft", "block_c": "accent"},
                       mats={"block_a": ["wood", "plastic"], "block_b": ["wood", "plastic"], "block_c": ["wood", "plastic"]},
                       tags=["toy", "decor_small"], tt={"toys": 1.0, "kids": 0.6, "colorful": 0.5}, mounts=m_none),
    "record_player": dict(cat="props", fb="record_player", fp=(1.5, 1.5), h=1.0, noun="Record Player",
                          slots={"base": "main", "record": "dark", "arm": "accent"},
                          mats={"base": ["wood", "plastic"], "record": ["plastic"], "arm": ["metal"]},
                          tags=["music_item", "decor_small"], tt={"music": 1.0, "vintage": 0.5}, mounts=m_none),
    "arcade": dict(cat="props", fb="arcade", fp=(2.5, 2.5), h=6.0, noun="Arcade Cabinet",
                   slots={"cabinet": "main", "screen": "glow", "buttons": "accent"},
                   mats={"cabinet": ["wood", "plastic", "metal"], "screen": ["neon", "glass"], "buttons": ["plastic"]},
                   tags=["focal_candidate", "screen_large"], tt={"gaming": 1.0, "eighties": 0.6, "retro": 0.5, "tech": 0.3}, clear=[1.5, 0, 0, 0], mounts=m_none),
    "computer": dict(cat="props", fb="computer", fp=(2.0, 1.5), h=1.5, noun="Computer",
                     slots={"monitor": "main", "screen": "glow", "keyboard": "dark"},
                     mats={"monitor": ["plastic", "metal"], "screen": ["neon", "glass"], "keyboard": ["plastic"]},
                     tags=["screen", "decor_small"], tt={"tech": 1.0, "office": 0.5}, mounts=m_none),
    "console": dict(cat="props", fb="console", fp=(4.0, 2.0), h=3.5, noun="Control Console",
                    slots={"body": "main", "panel": "glow", "buttons": "accent"},
                    mats={"body": ["metal", "plastic"], "panel": ["neon", "glass"], "buttons": ["plastic", "metal"]},
                    tags=["focal_candidate", "screen_large"], tt={"tech": 0.8, "scifi": 0.5}, clear=[1.5, 0, 0, 0], mounts=m_none),
    "telescope": dict(cat="props", fb="telescope", fp=(2.0, 2.0), h=4.5, noun="Telescope",
                      slots={"tripod": "dark", "tube": "main", "trim": "accent"},
                      mats={"tripod": ["wood", "metal"], "tube": ["metal", "wood"], "trim": ["metal"]},
                      tags=["focal_candidate"], tt={"space": 0.8, "study": 0.4, "science": 0.4}, mounts=m_none),
    "plush": dict(cat="props", fb="plush", fp=(1.0, 1.0), h=1.5, noun="Plush Bear",
                  slots={"body": "main", "belly": "light", "eyes": "dark"},
                  mats={"body": ["fabric"], "belly": ["fabric"], "eyes": ["plastic"]},
                  tags=["plush", "toy", "decor_small"], tt={"plush": 1.0, "toys": 0.7, "cute": 0.6, "soft": 0.5}, mounts=m_none),
    "ball": dict(cat="props", fb="ball", fp=(1.0, 1.0), h=1.0, noun="Ball",
                 slots={"ball": "main", "stripe": "light"},
                 mats={"ball": ["plastic", "leather"], "stripe": ["plastic", "leather"]},
                 tags=["toy", "decor_small"], tt={"sports": 1.0, "toys": 0.4}, mounts=m_none),
    "dumbbell": dict(cat="props", fb="dumbbell", fp=(1.5, 0.5), h=0.5, noun="Dumbbells",
                     slots={"bar": "dark", "plates": "main"},
                     mats={"bar": ["metal"], "plates": ["metal", "plastic"]},
                     tags=["decor_small"], tt={"sports": 1.0, "metal": 0.4}, mounts=m_none),
    "tombstone": dict(cat="props", fb="tombstone", fp=(2.0, 1.0), h=2.5, noun="Tombstone",
                      slots={"stone": "main", "moss": "accent"},
                      mats={"stone": ["stone", "marble"], "moss": ["plastic"]},
                      tags=["focal_candidate"], tt={"spooky": 1.0, "stone": 0.6, "halloween": 0.4}, mounts=m_none),
    "clock_tall": dict(cat="props", fb="clock_tall", fp=(2.0, 1.5), h=7.0, noun="Grandfather Clock",
                       slots={"case": "main", "face": "light", "pendulum": "accent"},
                       mats={"case": ["wood"], "face": ["plastic", "glass"], "pendulum": ["metal"]},
                       tags=["clock", "focal_candidate"], tt={"clock": 1.0, "vintage": 0.6, "classic": 0.4}, clear=[1.0, 0, 0, 0], mounts=m_none),
    # ---- structure
    "column": dict(cat="structure", fb="column", fp=(1.5, 1.5), h=10.0, noun="Column",
                   slots={"base": "dark", "shaft": "main", "capital": "dark"},
                   mats={"base": ["stone", "marble", "wood", "plaster"], "shaft": ["stone", "marble", "wood", "plaster"], "capital": ["stone", "marble", "wood", "plaster"]},
                   tags=["structure"], tt={"stone": 0.6}, mounts=m_none),
    "partition": dict(cat="structure", fb="partition", fp=(4.0, 0.5), h=7.0, noun="Screen Divider",
                      slots={"frame": "dark", "panel": "light"},
                      mats={"frame": ["wood", "metal"], "panel": ["fabric", "glass", "plaster"]},
                      tags=["structure"], tt={}, mounts=m_none),
    "platform": dict(cat="structure", fb="platform", fp=(6.0, 6.0), h=0.5, noun="Floor Platform",
                     slots={"deck": "main", "edge": "dark"},
                     mats={"deck": ["wood", "stone", "tile", "metal"], "edge": ["wood", "metal", "stone"]},
                     tags=["structure"], tt={}, mounts=m_none),
    "arch": dict(cat="structure", fb="arch", fp=(6.0, 1.0), h=10.0, noun="Archway",
                 slots={"pillars": "main", "keystone": "accent"},
                 mats={"pillars": ["stone", "brick", "wood", "plaster", "marble"], "keystone": ["stone", "metal", "marble"]},
                 tags=["structure", "focal_candidate"], tt={"stone": 0.5}, mounts=m_none),
    "railing": dict(cat="structure", fb="railing", fp=(4.0, 0.5), h=3.0, noun="Railing",
                    slots={"posts": "dark", "rail": "main"},
                    mats={"posts": ["metal", "wood"], "rail": ["metal", "wood"]},
                    tags=["structure"], tt={}, mounts=m_none),
    "pipe_column": dict(cat="structure", fb="pipe_column", fp=(1.5, 1.0), h=10.0, noun="Pipe Run",
                        slots={"pipes": "main", "joints": "accent", "valve": "accent"},
                        mats={"pipes": ["metal"], "joints": ["metal"], "valve": ["metal"]},
                        tags=["structure"], tt={"pipes": 1.0, "industrial": 0.6, "metal": 0.6}, surf=["floor", "wall"], mounts=m_none),
    "beam": dict(cat="structure", fb="beam", fp=(8.0, 1.0), h=1.0, noun="Ceiling Beam",
                 slots={"beam": "main", "brackets": "dark"},
                 mats={"beam": ["wood", "metal"], "brackets": ["metal", "wood"]},
                 tags=["structure"], tt={"wood": 0.5}, surf=["ceiling"], mounts=m_none),
}

# Light colors: candles & fires stay warm regardless of flavor.
WARM_FLAME = "#FFB25A"
FLAME_FAMILIES = {"candle_cluster", "candelabra", "fireplace", "chandelier", "lantern"}

# --------------------------------------------------------------------------- items
# (family, flavor, overrides). Overrides: id, name, fp, h, extra (themeTags),
# unlock ("free" | ("coins", n) | ("level", n)), colors (slot -> hex), rarity.
ITEMS: list[tuple[str, str, dict]] = [
    # seating
    ("sofa", "modern", dict(name="Sleek Slab Sofa", extra={"chrome": 0.3})),
    ("sofa", "seventies", dict(name="Groovy Corduroy Sofa", extra={"soft": 0.8})),
    ("sofa", "luxury", dict(name="Regal Chesterfield", extra={"velvet": 0.8, "classic": 0.4})),
    ("sofa", "scifi", dict(name="Orbital Lounge Pod", extra={"chrome": 0.6, "space": 0.4})),
    ("sofa", "gothic", dict(name="Gothic Fainting Couch", extra={"velvet": 0.7, "vintage": 0.4})),
    ("armchair", "classic", dict(name="Classic Wingback", extra={"books": 0.2, "study": 0.3})),
    ("armchair", "rustic", dict(name="Rustic Log Armchair", extra={"wood": 1.0, "cozy": 0.6, "forest": 0.4})),
    ("armchair", "kids", dict(name="Bubblegum Armchair", extra={"plush": 0.4})),
    ("armchair", "spooky", dict(name="Haunted Armchair", extra={"velvet": 0.4})),
    ("armchair", "cozy", dict(name="Snuggle Armchair", extra={"plush": 0.4})),
    ("chair", "rustic", dict(name="Farmhouse Chair", extra={"wood": 1.0, "kitchen": 0.3})),
    ("chair", "modern", dict(name="Sleek Dining Chair", extra={"chrome": 0.4})),
    ("chair", "scifi", dict(name="Hover Chair", extra={"chrome": 0.6})),
    ("chair", "office", dict(name="Swivel Office Chair", extra={"tech": 0.3})),
    ("chair", "bakery", dict(name="Café Chair", extra={"kitchen": 0.3})),
    ("chair", "villain", dict(name="Henchman Break Chair", extra={"office": 0.4, "metal": 0.4})),
    ("stool", "industrial", dict(name="Factory Bar Stool", extra={"chrome": 0.3})),
    ("stool", "kids", dict(name="Mushroom Stool", extra={"nature": 0.3, "fantasy": 0.3, "toys": 0.3})),
    ("bench", "japanese", dict(name="Zen Garden Bench", extra={"wood": 0.6})),
    ("bench", "spring", dict(name="Blossom Garden Bench", extra={"garden": 0.9, "wood": 0.4})),
    ("bean_bag", "eighties", dict(name="Radical Bean Bag", extra={"kids": 0.4})),
    ("bean_bag", "seventies", dict(name="Groovy Bean Bag")),
    ("throne", "villain", dict(name="Sinister Throne", extra={"luxury": 0.6, "gold": 0.3}, h=6.0)),
    ("throne", "fantasy", dict(name="Enchanted Throne", extra={"gold": 0.6, "medieval": 0.4})),
    ("ottoman", "luxury", dict(name="Regal Tufted Ottoman", extra={"velvet": 0.8})),
    ("ottoman", "cozy", dict(name="Knit Pouf", fp=(2.0, 2.0), h=1.5, extra={"plush": 0.3})),
    # beds
    ("bed", "cozy", dict(name="Cozy Quilt Bed", extra={"wood": 0.4})),
    ("bed", "rustic", dict(name="Log Cabin Bed", extra={"wood": 1.0, "forest": 0.4})),
    ("bed", "fantasy", dict(name="Enchanted Canopy Bed", h=6.0, extra={"luxury": 0.3})),
    ("bed", "scifi", dict(name="Orbital Sleep Pod", extra={"space": 0.5, "chrome": 0.4})),
    ("bed", "kids", dict(name="Playful Single Bed", fp=(4.0, 7.5), extra={"toys": 0.3})),
    ("bed", "spooky", dict(name="Coffin Bed", fp=(4.0, 7.5), extra={"gothic": 0.7, "dark_wood": 0.5, "bones": 0.3})),
    ("bed", "luxury", dict(name="Regal Four-Poster", h=6.0, extra={"velvet": 0.6, "gold": 0.5})),
    ("bed", "japanese", dict(name="Zen Futon", fp=(4.5, 7.0), h=1.5)),
    ("bed", "ocean", dict(name="Shipwreck Hammock Bed", fp=(4.0, 7.5), extra={"pirate": 0.4})),
    ("bed", "winter", dict(name="Frosty Snowdrift Bed", extra={"soft": 0.6})),
    # tables
    ("desk", "office", dict(name="Office Desk", extra={"tech": 0.3})),
    ("desk", "arcane", dict(name="Wizard's Writing Desk", extra={"books": 0.5, "dark_wood": 0.5})),
    ("desk", "modern", dict(name="Sleek Floating Desk", extra={"office": 0.3})),
    ("desk", "kids", dict(name="Crayon Desk", fp=(3.5, 2.0), h=2.25, extra={"art": 0.3})),
    ("desk", "villain", dict(name="Evil Mastermind Desk", extra={"office": 0.5, "luxury": 0.3})),
    ("table", "rustic", dict(name="Farmhouse Dining Table", extra={"wood": 1.0, "kitchen": 0.4})),
    ("table", "modern", dict(name="Sleek Dining Table", extra={"glass": 0.4})),
    ("table", "japanese", dict(name="Low Chabudai Table", fp=(4.0, 3.0), h=1.25, extra={"wood": 0.5})),
    ("table", "industrial", dict(name="Factory Workbench", fp=(5.0, 2.5), extra={"pipes": 0.4})),
    ("table", "luxury", dict(name="Regal Coffee Table", fp=(4.0, 2.5), h=1.5, extra={"stone": 0.3})),
    ("table", "villain", dict(name="Break Room Table", fp=(5.0, 3.0), extra={"office": 0.5, "kitchen": 0.4})),
    ("table_round", "bakery", dict(name="Café Table", fp=(2.5, 2.5), extra={"kitchen": 0.3})),
    ("table_round", "cozy", dict(name="Cozy Side Table", fp=(2.0, 2.0), h=2.25, extra={"wood": 0.4})),
    ("table_round", "spring", dict(name="Garden Bistro Table", extra={"garden": 0.8, "metal": 0.3})),
    ("table_round", "spooky", dict(name="Séance Table", extra={"candlelight": 0.3, "arcane": 0.3})),
    # storage
    ("bookshelf", "cozy", dict(name="Cozy Bookshelf", extra={"wood": 0.5})),
    ("bookshelf", "arcane", dict(name="Arcane Tome Shelf", extra={"dark_wood": 0.5, "candlelight": 0.2})),
    ("bookshelf", "modern", dict(name="Sleek Cube Shelf")),
    ("bookshelf", "gothic", dict(name="Gothic Library Shelf", h=8.0, extra={"dark_wood": 0.8})),
    ("bookshelf", "kids", dict(name="Rainbow Bookshelf", h=4.5, extra={"toys": 0.3})),
    ("dresser", "classic", dict(name="Classic Vanity Dresser", extra={"wood": 0.5, "mirror": 0.4})),
    ("dresser", "seventies", dict(name="Groovy Lowboy", h=3.0)),
    ("dresser", "office", dict(name="Filing Cabinet", fp=(2.0, 2.0), h=4.5, extra={"metal": 0.5})),
    ("wardrobe", "rustic", dict(name="Rustic Armoire", extra={"wood": 1.0})),
    ("wardrobe", "fantasy", dict(name="Enchanted Wardrobe", extra={"dark_wood": 0.4})),
    ("wardrobe", "luxury", dict(name="Regal Mirrored Armoire", extra={"classic": 0.4, "mirror": 0.4})),
    ("nightstand", "cozy", dict(name="Cozy Nightstand", extra={"wood": 0.5})),
    ("nightstand", "scifi", dict(name="Orbital Bedside Unit", extra={"chrome": 0.4})),
    ("nightstand", "japanese", dict(name="Zen Bedside Box")),
    ("chest", "pirate", dict(name="Treasure Chest", extra={"gold": 0.5, "treasure": 1.0})),
    ("chest", "medieval", dict(name="Castle Strongbox", extra={"metal": 0.4})),
    ("crate", "industrial", dict(name="Shipping Crate")),
    ("crate", "beach", dict(name="Driftwood Crate", extra={"wood": 0.6, "rustic": 0.4})),
    # lighting
    ("floor_lamp", "cozy", dict(name="Cozy Floor Lamp", extra={"warm": 0.6})),
    ("floor_lamp", "modern", dict(name="Arc Floor Lamp", extra={"chrome": 0.5})),
    ("floor_lamp", "luxury", dict(name="Regal Torchiere", extra={"gold": 0.8})),
    ("table_lamp", "cozy", dict(name="Cozy Table Lamp")),
    ("table_lamp", "office", dict(name="Study Desk Lamp", extra={"study": 0.8, "metal": 0.4})),
    ("table_lamp", "arcane", dict(name="Crystal Orb Lamp", extra={"crystal": 0.7, "glow": 0.4})),
    ("table_lamp", "kids", dict(name="Star Night-Light", extra={"space": 0.3, "sleep": 0.4})),
    ("ceiling_lamp", "modern", dict(name="Sleek Globe Pendant", extra={"chrome": 0.4, "globe": 0.5})),
    ("ceiling_lamp", "industrial", dict(name="Factory Cage Pendant", extra={"vintage": 0.3})),
    ("ceiling_lamp", "scifi", dict(name="Orbital Ring Light", extra={"glow": 0.5})),
    ("ceiling_lamp", "villain", dict(name="Interrogation Lamp", extra={"office": 0.3})),
    ("chandelier", "luxury", dict(name="Regal Chandelier", extra={"crystal": 0.5})),
    ("chandelier", "gothic", dict(name="Gothic Candle Wheel", extra={"candlelight": 1.0, "medieval": 0.4})),
    ("paper_lantern", "japanese", dict(name="Washi Paper Lantern", extra={"warm": 0.4})),
    ("paper_lantern", "spring", dict(name="Blossom Lantern", extra={"festive": 0.4})),
    ("sconce", "gothic", dict(name="Gothic Torch Sconce", extra={"candlelight": 0.7, "fire": 0.5})),
    ("sconce", "classic", dict(name="Classic Brass Sconce", extra={"gold": 0.4})),
    ("sconce", "scifi", dict(name="Orbital Wall Light")),
    ("light_strip", "scifi", dict(name="Orbital LED Strip")),
    ("light_strip", "neon", dict(name="Neon Glow Strip")),
    ("neon_sign", "neon", dict(name="Neon Lightning Sign")),
    ("neon_sign", "eighties", dict(name="Radical Wave Sign", extra={"gaming": 0.3})),
    ("neon_sign", "bakery", dict(name="Fresh Bakes Sign", extra={"pastry": 0.6})),
    ("string_lights", "cozy", dict(name="Fairy String Lights")),
    ("string_lights", "winter", dict(name="Holiday String Lights", extra={"holiday": 1.0})),
    ("string_lights", "beach", dict(name="Tiki String Lights", extra={"festive": 0.6})),
    ("candle_cluster", "gothic", dict(id="candles_gothic", name="Gothic Pillar Candles", extra={"candlelight": 1.0})),
    ("candle_cluster", "winter", dict(id="candles_holiday", name="Holiday Candles", extra={"candlelight": 1.0})),
    ("candelabra", "gothic", dict(name="Gothic Candelabra", extra={"candlelight": 1.0, "gold": 0.3})),
    ("candelabra", "classic", dict(name="Classic Candlestick", extra={"candlelight": 1.0, "gold": 0.4})),
    ("lantern", "rustic", dict(name="Rustic Oil Lantern", extra={"candlelight": 0.8})),
    ("lantern", "pirate", dict(name="Ship's Lantern", extra={"candlelight": 0.6})),
    ("lantern", "halloween", dict(id="lantern_jack", name="Jack-o'-Lantern", extra={"candlelight": 0.5})),
    ("fireplace", "rustic", dict(name="Fieldstone Hearth", extra={"winter": 0.4, "candlelight": 0.3})),
    ("fireplace", "classic", dict(name="Classic Marble Fireplace", extra={"luxury": 0.3})),
    ("lava_lamp", "seventies", dict(name="Groovy Lava Lamp", extra={"glow": 0.6})),
    # rugs
    ("rug_rect", "cozy", dict(name="Cozy Woven Rug")),
    ("rug_rect", "modern", dict(name="Sleek Stripe Rug")),
    ("rug_rect", "seventies", dict(name="Groovy Shag Rug", extra={"soft": 0.8})),
    ("rug_rect", "classic", dict(name="Classic Medallion Rug", extra={"luxury": 0.3})),
    ("rug_rect", "japanese", dict(name="Tatami Mat", fp=(6.0, 3.0))),
    ("rug_rect", "ocean", dict(name="Bubble Bath Mat", fp=(3.0, 2.0), extra={"bath": 0.8})),
    ("rug_rect", "villain", dict(name="Red Carpet Runner", fp=(3.0, 8.0), extra={"luxury": 0.4})),
    ("rug_round", "kids", dict(name="Playful Dot Rug")),
    ("rug_round", "spring", dict(name="Blossom Round Rug", extra={"floral": 0.8})),
    ("rug_round", "ocean", dict(name="Coral Reef Rug")),
    ("rug_round", "space", dict(name="Cosmic Galaxy Rug")),
    ("rug_round", "autumn", dict(name="Harvest Braided Rug")),
    # wall decor
    ("mirror", "classic", dict(name="Classic Gilt Mirror", extra={"gold": 0.4})),
    ("mirror", "modern", dict(name="Sleek Round Mirror", extra={"bath": 0.5})),
    ("mirror", "gothic", dict(name="Gothic Arched Mirror", h=5.0)),
    ("frame", "classic", dict(name="Classic Landscape Painting")),
    ("frame", "fantasy", dict(name="Enchanted Portrait")),
    ("frame", "spooky", dict(name="Skeleton Portrait", extra={"gothic": 0.4, "bones": 0.6})),
    ("frame", "ocean", dict(name="Seascape Painting", extra={"beach": 0.4})),
    ("poster", "eighties", dict(name="Radical Synthwave Poster")),
    ("poster", "space", dict(name="Cosmic Planets Poster")),
    ("poster", "sports", dict(name="Champion Team Poster")),
    ("poster", "music", dict(name="Rockin' Band Poster")),
    ("clock_wall", "modern", dict(name="Sleek Wall Clock")),
    ("clock_wall", "classic", dict(name="Classic Station Clock", extra={"vintage": 0.4})),
    ("clock_wall", "kids", dict(name="Playful Cat Clock")),
    ("tapestry", "medieval", dict(name="Castle Banner")),
    ("tapestry", "seventies", dict(name="Groovy Macramé", extra={"plants": 0.2, "nature": 0.3})),
    ("wall_shelf", "rustic", dict(name="Rustic Plank Shelf", extra={"wood": 0.8})),
    ("wall_shelf", "modern", dict(name="Sleek Floating Shelf")),
    # plants
    ("plant_pot", "cozy", dict(name="Cozy Succulent")),
    ("plant_pot", "modern", dict(name="Snake Plant", h=2.5)),
    ("plant_pot", "spooky", dict(name="Wilted Plant", extra={"plants": 0.6})),
    ("plant_pot", "japanese", dict(name="Bonsai Tree", fp=(1.5, 1.0))),
    ("plant_pot", "beach", dict(name="Potted Cactus", extra={"summer": 0.4})),
    ("plant_tall", "nature", dict(name="Mossy Fiddle-Leaf Fig")),
    ("plant_tall", "beach", dict(name="Potted Palm", extra={"tropical": 1.0})),
    ("plant_tall", "modern", dict(name="Sleek Olive Tree")),
    ("tree_cone", "winter", dict(name="Holiday Tree", extra={"holiday": 1.0, "festive": 0.8, "glow": 0.3})),
    ("tree_cone", "spring", dict(name="Topiary Cone", fp=(2.0, 2.0), h=5.0, extra={"garden": 1.0, "classic": 0.3})),
    ("hanging_plant", "nature", dict(name="Mossy Hanging Ivy")),
    ("hanging_plant", "seventies", dict(name="Groovy Macramé Planter")),
    ("coral", "ocean", dict(name="Coral Cluster")),
    ("coral", "kids", dict(name="Candy Coral", extra={"candy": 0.6, "underwater": 1.0})),
    ("flower_vase", "spring", dict(name="Blossom Bouquet")),
    ("flower_vase", "classic", dict(name="Classic Rose Vase", extra={"luxury": 0.2})),
    ("flower_vase", "autumn", dict(name="Harvest Sunflowers")),
    ("flower_vase", "gothic", dict(name="Black Rose Vase", extra={"spooky": 0.6})),
    # textiles
    ("pillow", "cozy", dict(name="Cozy Knit Pillow")),
    ("pillow", "luxury", dict(name="Velvet Tassel Pillow", extra={"velvet": 1.0})),
    ("pillow", "kids", dict(name="Star Pillow", extra={"plush": 0.6})),
    ("pillow", "seventies", dict(name="Groovy Floor Pillow")),
    ("pillow", "gothic", dict(name="Gothic Velvet Pillow", extra={"velvet": 0.8})),
    ("pillow", "beach", dict(name="Tropical Pillow", extra={"tropical": 0.6})),
    ("throw", "cozy", dict(name="Chunky Knit Throw")),
    ("throw", "winter", dict(name="Plaid Holiday Throw")),
    ("throw", "autumn", dict(name="Harvest Plaid Throw")),
    ("curtain", "classic", dict(name="Classic Drapes")),
    ("curtain", "gothic", dict(name="Gothic Velvet Drapes", extra={"velvet": 0.8})),
    ("curtain", "modern", dict(name="Sleek Sheer Curtains")),
    ("curtain", "kids", dict(name="Playful Star Curtains")),
    ("floor_cushion", "japanese", dict(name="Zabuton Cushion", extra={"rug": 0.3})),
    ("floor_cushion", "arcane", dict(name="Meditation Cushion", extra={"zen": 0.4})),
    # kitchen & bath
    ("counter", "rustic", dict(name="Farmhouse Counter", extra={"wood": 0.6})),
    ("counter", "modern", dict(name="Sleek Kitchen Island", extra={"stone": 0.3})),
    ("counter", "bakery", dict(name="Pastry Counter", extra={"pastry": 0.6})),
    ("counter", "villain", dict(name="Break Room Counter", extra={"office": 0.4})),
    ("fridge", "seventies", dict(name="Groovy Retro Fridge", extra={"vintage": 0.5})),
    ("fridge", "modern", dict(name="Sleek Steel Fridge", extra={"chrome": 0.8})),
    ("stove", "rustic", dict(name="Cast-Iron Stove", extra={"metal": 0.5, "fire": 0.3})),
    ("stove", "bakery", dict(name="Bakery Oven", extra={"pastry": 0.5})),
    ("sink", "classic", dict(name="Pedestal Sink")),
    ("sink", "modern", dict(name="Sleek Vessel Sink", extra={"chrome": 0.4})),
    ("bathtub", "classic", dict(name="Clawfoot Tub", extra={"vintage": 0.5})),
    ("bathtub", "luxury", dict(name="Regal Soaking Tub", extra={"stone": 0.3})),
    ("bathtub", "ocean", dict(name="Bubble Bath Tub", extra={"underwater": 0.4})),
    # props
    ("books", "cozy", dict(name="Cozy Paperbacks")),
    ("books", "arcane", dict(name="Spellbook Stack", extra={"candlelight": 0.2})),
    ("books", "classic", dict(name="Classic Leather Tomes", extra={"vintage": 0.5})),
    ("books", "office", dict(name="Binder Stack")),
    ("globe", "classic", dict(name="Classic Desk Globe", extra={"vintage": 0.4})),
    ("globe", "space", dict(name="Ringed Planet Model")),
    ("globe", "pirate", dict(name="Explorer's Globe")),
    ("crystal", "arcane", dict(name="Arcane Crystal Cluster")),
    ("crystal", "fantasy", dict(name="Fairy Geode")),
    ("crystal", "space", dict(name="Meteorite Crystal")),
    ("bones", "spooky", dict(name="Skull & Crossbones")),
    ("bones", "pirate", dict(name="Pirate Skull", extra={"treasure": 0.3})),
    ("bones", "arcane", dict(name="Alchemist's Skull", extra={"science": 0.3})),
    ("pumpkin", "halloween", dict(name="Carved Pumpkin")),
    ("pumpkin", "autumn", dict(name="Harvest Pumpkin Pile", fp=(2.0, 1.5))),
    ("gift", "winter", dict(name="Holiday Gift Box")),
    ("gift", "kids", dict(name="Birthday Present", extra={"toys": 0.3})),
    ("snowman", "winter", dict(name="Indoor Snowman")),
    ("cauldron", "spooky", dict(name="Bubbling Cauldron", extra={"halloween": 0.6})),
    ("cauldron", "arcane", dict(name="Potion Cauldron", extra={"science": 0.4})),
    ("aquarium", "ocean", dict(name="Reef Aquarium")),
    ("aquarium", "villain", dict(name="Shark Tank", extra={"ocean": 0.5})),
    ("cake_stand", "bakery", dict(name="Layer Cake Stand")),
    ("cake_stand", "kids", dict(name="Cupcake Tower", extra={"candy": 0.8, "festive": 0.3})),
    ("cake_stand", "spring", dict(name="Petit Four Stand", extra={"bakery": 0.6})),
    ("surfboard", "beach", dict(name="Longboard Surfboard")),
    ("surfboard", "eighties", dict(name="Radical Surfboard")),
    ("guitar", "music", dict(name="Acoustic Guitar")),
    ("guitar", "eighties", dict(name="Radical Electric Guitar")),
    ("trophy", "sports", dict(name="Champion Trophy")),
    ("trophy", "luxury", dict(name="Golden Award", extra={"gold": 1.0})),
    ("easel", "art", dict(name="Painter's Easel")),
    ("easel", "kids", dict(name="Chalkboard Easel")),
    ("toy_blocks", "kids", dict(name="Alphabet Blocks")),
    ("toy_blocks", "eighties", dict(name="Puzzle Cube Pile", extra={"gaming": 0.5})),
    ("record_player", "seventies", dict(name="Groovy Record Player")),
    ("record_player", "music", dict(name="Studio Turntable")),
    ("arcade", "eighties", dict(name="Radical Arcade Cabinet")),
    ("arcade", "neon", dict(name="Neon Racer Cabinet")),
    ("computer", "office", dict(name="Office Computer")),
    ("computer", "eighties", dict(name="Retro Home Computer", extra={"gaming": 0.5})),
    ("computer", "villain", dict(name="Doom Terminal")),
    ("console", "villain", dict(name="Doomsday Console", extra={"science": 0.6})),
    ("console", "space", dict(name="Starship Helm")),
    ("console", "scifi", dict(name="Lab Analyzer", extra={"science": 0.8})),
    ("telescope", "space", dict(name="Brass Telescope", extra={"gold": 0.3})),
    ("telescope", "pirate", dict(name="Spyglass Stand")),
    ("plush", "kids", dict(name="Plush Bear")),
    ("plush", "spooky", dict(name="Plush Ghost", extra={"halloween": 0.6, "kids": 0.4})),
    ("plush", "ocean", dict(name="Plush Octopus", extra={"kids": 0.4})),
    ("ball", "sports", dict(name="Soccer Ball")),
    ("ball", "kids", dict(name="Bouncy Ball")),
    ("ball", "beach", dict(name="Beach Ball", extra={"toys": 0.4})),
    ("dumbbell", "sports", dict(name="Gym Dumbbells")),
    ("tombstone", "spooky", dict(name="Mossy Tombstone")),
    ("tombstone", "gothic", dict(name="Gothic Grave Marker")),
    ("clock_tall", "classic", dict(name="Grandfather Clock")),
    ("clock_tall", "gothic", dict(name="Midnight Clock", extra={"dark_wood": 0.8})),
    # theme-fit free items requested by the theme linter (one per weak required tag)
    ("plant_pot", "neon", dict(name="Neon Grow Pod", free=True, extra={"plants": 1.0, "scifi": 0.6})),
    ("hanging_plant", "neon", dict(name="Glowing Alien Fern", free=True, extra={"plants": 1.0, "scifi": 0.6})),
    ("plant_tall", "neon", dict(name="Bioluminescent Palm", free=True, extra={"plants": 1.0, "scifi": 0.5})),
    ("bench", "beach", dict(name="Driftwood Bench", free=True, extra={"rustic": 0.8, "ocean": 0.5, "wood": 0.6})),
    ("lantern", "beach", dict(name="Driftwood Lantern", free=True, extra={"rustic": 0.7, "ocean": 0.5, "candlelight": 0.4})),
    ("wall_shelf", "beach", dict(name="Driftwood Shelf", free=True, extra={"rustic": 0.8, "ocean": 0.4})),
    ("counter", "classic", dict(id="counter_grandma", name="Grandma's Floral Hutch", free=True, extra={"floral": 0.8, "vintage": 0.7})),
    ("curtain", "spring", dict(id="curtain_kitchen_floral", name="Floral Kitchen Curtains", fp=(3.0, 0.5), h=5.0, free=True, extra={"floral": 1.0, "kitchen": 0.6, "vintage": 0.5})),
    ("table_round", "classic", dict(id="table_round_tablecloth", name="Rose Tablecloth Table", free=True, extra={"floral": 0.8, "kitchen": 0.6})),
    ("toy_blocks", "winter", dict(id="toy_train_holiday", name="Holiday Toy Train", free=True, extra={"toys": 1.0, "kids": 0.4})),
    ("plush", "winter", dict(id="plush_nutcracker", name="Plush Nutcracker", free=True, extra={"toys": 0.9, "festive": 0.6})),
    ("wall_shelf", "winter", dict(id="wall_shelf_toys", name="Holiday Toy Shelf", free=True, extra={"toys": 1.0, "holiday": 0.8})),
    ("wall_shelf", "villain", dict(id="wall_shelf_mugs", name="Henchman Mug Shelf", free=True, extra={"kitchen": 1.0, "office": 0.6})),
    ("gift", "winter", dict(id="gift_toy_sack", name="Sack of Toys", fp=(1.5, 1.5), h=1.5, free=True, extra={"toys": 1.0, "holiday": 0.8, "festive": 0.6})),
    ("fridge", "villain", dict(name="Doom Fridge", free=True, extra={"office": 0.6})),
    ("stove", "villain", dict(name="Henchman Microwave Stove", free=True, extra={"office": 0.6})),
    ("counter", "villain", dict(id="counter_villain_coffee", name="Evil Coffee Bar", fp=(3.0, 2.5), free=True, extra={"office": 0.7})),
    # structure
    ("column", "classic", dict(name="Marble Column", extra={"luxury": 0.4})),
    ("column", "medieval", dict(name="Castle Pillar")),
    ("partition", "japanese", dict(name="Shoji Screen")),
    ("partition", "classic", dict(name="Folding Screen")),
    ("platform", "modern", dict(name="Sleek Raised Platform")),
    ("platform", "japanese", dict(name="Tatami Platform", extra={"wood": 0.4, "rug": 0.4})),
    ("arch", "fantasy", dict(name="Enchanted Archway", extra={"stone": 0.6})),
    ("arch", "medieval", dict(name="Castle Archway")),
    ("railing", "industrial", dict(name="Factory Railing")),
    ("pipe_column", "industrial", dict(name="Steam Pipe Run")),
    ("pipe_column", "villain", dict(name="Lair Coolant Pipes", extra={"science": 0.4})),
    ("beam", "rustic", dict(name="Rustic Ceiling Beam")),
]

# Premium cosmetic variants: base id -> (suffix, name, colors by role/flavor, unlock).
VARIANTS: list[tuple[str, str, str, str, dict]] = [
    # (base id, variant suffix, name, palette flavor, unlock)
    ("sofa_modern", "midnight", "Sleek Slab Sofa (Midnight)", "space", {"type": "product_pack", "packKey": "midnight_lounge"}),
    ("armchair_classic", "velvet", "Classic Wingback (Velvet)", "luxury", {"type": "product_pack", "packKey": "velvet_lounge"}),
    ("bed_cozy", "starry", "Cozy Quilt Bed (Starry Night)", "space", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("bed_kids", "dino", "Playful Single Bed (Dino)", "nature", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("desk_arcane", "moonlit", "Wizard's Writing Desk (Moonlit)", "space", {"type": "gamepass", "passKey": "vip"}),
    ("bookshelf_cozy", "cherry", "Cozy Bookshelf (Cherry)", "classic", {"type": "product_pack", "packKey": "reading_nook"}),
    ("floor_lamp_cozy", "brass", "Cozy Floor Lamp (Brass)", "luxury", {"type": "product_pack", "packKey": "reading_nook"}),
    ("neon_sign_neon", "sunset", "Neon Lightning Sign (Sunset)", "eighties", {"type": "gamepass", "passKey": "vip"}),
    ("rug_rect_cozy", "sage", "Cozy Woven Rug (Sage)", "nature", {"type": "product_pack", "packKey": "reading_nook"}),
    ("plant_tall_nature", "variegated", "Mossy Fiddle-Leaf Fig (Variegated)", "spring", {"type": "product_pack", "packKey": "greenhouse"}),
    ("pillow_cozy", "heart", "Cozy Knit Pillow (Heart)", "bakery", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("throne_fantasy", "dragon", "Enchanted Throne (Dragon)", "gothic", {"type": "gamepass", "passKey": "vip"}),
    ("arcade_eighties", "gold", "Radical Arcade Cabinet (Gold)", "luxury", {"type": "product_pack", "packKey": "arcade_night"}),
    ("chandelier_luxury", "crystal", "Regal Chandelier (Ice)", "winter", {"type": "product_pack", "packKey": "midnight_lounge"}),
    ("bathtub_classic", "rose", "Clawfoot Tub (Rose Gold)", "bakery", {"type": "product_pack", "packKey": "spa_day"}),
]

# Hand-authored originals kept verbatim (ids referenced by themes and tests).
LEGACY: list[dict] = [
    {
        "id": "candle_cluster", "name": "Candle Cluster", "family": "candle", "category": "lighting",
        "footprint": [1.0, 1.0], "height": 1.0, "surfaces": ["floor", "mount"], "rotations": [0, 90, 180, 270],
        "colorSlots": ["wax", "holder"], "defaultColors": {"wax": "#F3E6C8", "holder": "#8A6A3A"},
        "materialOptions": {"holder": ["metal", "stone"]}, "mountPoints": [], "tags": ["candle", "lamp_small"],
        "themeTags": {"candlelight": 1.0, "cozy": 0.5, "arcane": 0.3},
        "light": {"kind": "point", "defaultColor": "#FFB25A", "defaultBrightness": 1.2, "defaultRange": 10, "castsShadows": False},
        "rarity": "common", "unlock": {"type": "free"}, "cost": {"coins": 0},
        "asset": {"status": "procedural", "fallback": "candle_cluster"},
    },
    {
        "id": "sofa_round_cozy", "name": "Puffy Sofa", "family": "sofa", "category": "seating",
        "footprint": [6.0, 3.0], "height": 3.0, "surfaces": ["floor"], "rotations": [0, 90, 180, 270],
        "clearance": [1.5, 0, 0, 0], "colorSlots": ["frame", "cushion", "legs"],
        "defaultColors": {"frame": "#C98B5A", "cushion": "#E9D3B4", "legs": "#5A3B28"},
        "materialOptions": {"frame": ["wood", "leather", "fabric"], "cushion": ["fabric", "leather"], "legs": ["wood", "metal"]},
        "mountPoints": [
            {"name": "seat_left", "offset": [-1.5, 1.6, 0.2], "accepts": ["pillow", "throw"]},
            {"name": "seat_right", "offset": [1.5, 1.6, 0.2], "accepts": ["pillow", "throw"]},
        ],
        "tags": ["seat", "focal_candidate"], "themeTags": {"cozy": 1.0, "soft": 0.8, "classic": 0.4},
        "rarity": "common", "unlock": {"type": "free"}, "cost": {"coins": 0},
        "asset": {"status": "procedural", "fallback": "sofa_box"},
    },
    {
        "id": "sofa_round_cozy_velvet", "name": "Puffy Sofa (Velvet Edition)", "family": "sofa", "category": "seating",
        "footprint": [6.0, 3.0], "height": 3.0, "surfaces": ["floor"], "rotations": [0, 90, 180, 270],
        "clearance": [1.5, 0, 0, 0], "colorSlots": ["frame", "cushion", "legs"],
        "defaultColors": {"frame": "#6B2E4A", "cushion": "#8E3B62", "legs": "#2A1A12"},
        "materialOptions": {"frame": ["fabric"], "cushion": ["fabric"], "legs": ["wood", "metal"]},
        "mountPoints": [
            {"name": "seat_left", "offset": [-1.5, 1.6, 0.2], "accepts": ["pillow", "throw"]},
            {"name": "seat_right", "offset": [1.5, 1.6, 0.2], "accepts": ["pillow", "throw"]},
        ],
        "tags": ["seat", "focal_candidate"], "themeTags": {"cozy": 1.0, "soft": 0.8, "classic": 0.4},
        "rarity": "rare", "unlock": {"type": "product_pack", "packKey": "velvet_lounge"}, "cost": {"coins": 0},
        "variantOf": "sofa_round_cozy", "asset": {"status": "procedural", "fallback": "sofa_box"},
    },
]

MOUNTABLE_TAGS = {"lamp_small", "book", "decor_small", "plant_small", "candle", "food", "screen", "pillow", "throw", "plush", "kitchen_item"}
FIELD_ORDER = ["id", "name", "family", "category", "footprint", "height", "surfaces", "rotations", "clearance",
               "colorSlots", "defaultColors", "materialOptions", "mountPoints", "tags", "themeTags", "light",
               "rarity", "unlock", "cost", "variantOf", "asset"]


def h32(s: str) -> int:
    return zlib.crc32(s.encode())


def merge_tags(*dicts: dict[str, float]) -> dict[str, float]:
    out: dict[str, float] = {}
    for d in dicts:
        for k, v in d.items():
            out[k] = max(out.get(k, 0.0), v)
    ranked = sorted(out.items(), key=lambda kv: (-kv[1], kv[0]))[:MAX_THEME_TAGS]
    return {k: round(min(1.0, v), 2) for k, v in sorted(ranked, key=lambda kv: (-kv[1], kv[0]))}


def pick_unlock(item_id: str, index_in_family: int) -> tuple[dict, dict, str]:
    """Deterministic economy spread: ~65% free, ~22% coins, ~13% level."""
    if index_in_family == 0:
        return {"type": "free"}, {"coins": 0}, "common"
    roll = h32(item_id) % 100
    if roll < 62:
        return {"type": "free"}, {"coins": 0}, "common"
    if roll < 86:
        coins = 50 + (h32(item_id + "c") % 10) * 25
        return {"type": "coins", "coins": coins}, {"coins": coins}, "uncommon"
    level = 2 + h32(item_id + "l") % 14
    return {"type": "level", "level": level}, {"coins": 0}, "rare"


def ordered(d: dict) -> dict:
    return {k: d[k] for k in FIELD_ORDER if k in d}


def build_item(fam_key: str, flavor: str, ov: dict, index_in_family: int) -> dict:
    fam = FAMILIES[fam_key]
    fl = FLAVORS[flavor]
    iid = ov.get("id", f"{fam_key}_{flavor}")
    w, d = ov.get("fp", fam["fp"])
    h = ov.get("h", fam["h"])
    slots = list(fam["slots"].keys())
    colors = {}
    for s, role in fam["slots"].items():
        c = fl["pal"][role]
        if s in fam.get("fixed_pal", {}) and flavor not in ("spooky", "gothic", "kids", "winter", "spring", "autumn", "space", "neon", "seventies"):
            c = fam["fixed_pal"][s]
        colors[s] = c
    colors.update(ov.get("colors", {}))
    tags = list(fam["tags"])
    surfaces = list(fam.get("surf", ["floor"]))
    if any(t in MOUNTABLE_TAGS for t in tags) and "mount" not in surfaces:
        surfaces.append("mount")
    item: dict = {
        "id": iid,
        "name": ov.get("name", f"{fl['adj']} {fam['noun']}"),
        "family": fam_key,
        "category": fam["cat"],
        "footprint": [float(w), float(d)],
        "height": float(h),
        "surfaces": surfaces,
        "rotations": [0, 90, 180, 270],
        "colorSlots": slots,
        "defaultColors": colors,
        "materialOptions": {s: list(m) for s, m in fam["mats"].items()},
        "mountPoints": fam["mounts"](w, d, h),
        "tags": tags,
        "themeTags": merge_tags(fam["tt"], fl["tags"], ov.get("extra", {})),
    }
    if fam.get("clear"):
        item["clearance"] = [float(x) for x in fam["clear"]]
    if fam.get("light"):
        lt = fam["light"]
        color = WARM_FLAME if fam_key in FLAME_FAMILIES else fl["pal"]["glow"]
        item["light"] = {"kind": lt["kind"], "defaultColor": color, "defaultBrightness": lt["brightness"],
                         "defaultRange": lt["range"], "castsShadows": lt["shadows"]}
    if ov.get("free"):
        unlock, cost, rarity = {"type": "free"}, {"coins": 0}, "common"
    else:
        unlock, cost, rarity = ov.get("unlock_rule") or pick_unlock(iid, index_in_family)
    item["rarity"] = ov.get("rarity", rarity)
    item["unlock"] = unlock
    item["cost"] = cost
    item["asset"] = {"status": "procedural", "fallback": fam["fb"]}
    return ordered(item)


def build_variant(base: dict, suffix: str, name: str, flavor: str, unlock: dict) -> dict:
    v = copy.deepcopy(base)
    v["id"] = f"{base['id']}_{suffix}"
    v["name"] = name
    fam = FAMILIES[base["family"]]
    p = FLAVORS[flavor]["pal"]
    v["defaultColors"] = {s: p[role] for s, role in fam["slots"].items()}
    v["rarity"] = "epic" if unlock["type"] == "gamepass" else "rare"
    v["unlock"] = unlock
    v["cost"] = {"coins": 0}
    v["variantOf"] = base["id"]
    if "light" in v:
        v["light"] = dict(v["light"])
        if base["family"] not in FLAME_FAMILIES:
            v["light"]["defaultColor"] = p["glow"]
    return ordered(v)


def ensure_free_coverage(items: list[dict]) -> None:
    """Flip carriers to free until every vocab tag has MIN_FREE_CARRIERS strictly free items."""
    for tag in TAGS:
        carriers = [it for it in items if tag in it["themeTags"] and "variantOf" not in it]
        free = [it for it in carriers if it["unlock"]["type"] == "free"]

        def ok() -> bool:
            return len(free) >= MIN_FREE_CARRIERS and len({i["category"] for i in free}) >= 2

        def make_free(it: dict) -> None:
            it["unlock"] = {"type": "free"}
            it["cost"] = {"coins": 0}
            it["rarity"] = "common"
            free.append(it)

        for it in sorted(carriers, key=lambda i: (-i["themeTags"][tag], i["id"])):
            if ok():
                break
            if it["unlock"]["type"] == "free":
                continue
            cats = {i["category"] for i in free}
            if len(free) < MIN_FREE_CARRIERS or it["category"] not in cats:
                make_free(it)


def generate() -> list[dict]:
    items: list[dict] = [ordered(copy.deepcopy(x)) for x in LEGACY]
    seen_family: dict[str, int] = {}
    for fam_key, flavor, ov in ITEMS:
        idx = seen_family.get(fam_key, 0)
        seen_family[fam_key] = idx + 1
        items.append(build_item(fam_key, flavor, ov, idx))
    ensure_free_coverage(items)
    by_id = {it["id"]: it for it in items}
    for base_id, suffix, name, flavor, unlock in VARIANTS:
        base = by_id[base_id]
        if base["unlock"]["type"] not in ("free", "coins", "level"):
            raise SystemExit(f"variant base {base_id} not earnable")
        items.append(build_variant(base, suffix, name, flavor, unlock))
    return items


def check(items: list[dict]) -> list[str]:
    problems = []
    ids = [it["id"] for it in items]
    dupes = {i for i in ids if ids.count(i) > 1}
    if dupes:
        problems.append(f"duplicate ids {sorted(dupes)}")
    for it in items:
        for t in it["themeTags"]:
            if t not in TAGS:
                problems.append(f"{it['id']}: themeTag {t} not in vocabulary")
    for tag in TAGS:
        free = [it for it in items if tag in it["themeTags"] and it["unlock"]["type"] == "free"]
        cats = {it["category"] for it in free}
        if len(free) < MIN_FREE_CARRIERS or len(cats) < 2:
            problems.append(f"tag {tag}: only {len(free)} free carriers in {len(cats)} categories")
    return problems


def dump(it: dict) -> str:
    return json.dumps(it, indent=2, ensure_ascii=False) + "\n"


def write_tags_md(items: list[dict]) -> str:
    lines = ["# Catalog theme-tag vocabulary", "",
             "Generated by `tools/catalog/generate.py` (do not edit by hand). Theme `requiredTags`,",
             "`bonusTags` and `offThemeTags` should use these keys. Every tag is carried by at least",
             f"{MIN_FREE_CARRIERS} strictly free items in 2+ categories.", "",
             "Weights are 0..1 per item. Decades are spelled `seventies` and `eighties` because ids must",
             "start with a letter.", "",
             "| Tag | Group | Meaning | Free items | All items | Categories |", "|---|---|---|---|---|---|"]
    for tag, (group, desc) in TAGS.items():
        carriers = [it for it in items if tag in it["themeTags"]]
        free = [it for it in carriers if it["unlock"]["type"] == "free"]
        cats = sorted({it["category"] for it in carriers})
        lines.append(f"| `{tag}` | {group} | {desc} | {len(free)} | {len(carriers)} | {', '.join(cats)} |")
    lines += ["", "## Functional tags (`ItemDef.tags`, used by mount points and Craft)", ""]
    ftags: dict[str, int] = {}
    for it in items:
        for t in it["tags"]:
            ftags[t] = ftags.get(t, 0) + 1
    lines.append(", ".join(f"`{t}` ({n})" for t, n in sorted(ftags.items())))
    lines += ["", "## Items per category", ""]
    cats: dict[str, int] = {}
    for it in items:
        cats[it["category"]] = cats.get(it["category"], 0) + 1
    lines.append(", ".join(f"{c}: {n}" for c, n in sorted(cats.items())) + f" (total {len(items)})")
    return "\n".join(lines) + "\n"


def main() -> int:
    check_only = "--check" in sys.argv
    items = generate()
    problems = check(items)
    for p in problems:
        print("ERROR", p)
    if problems:
        return 1
    want = {f"{it['id']}.json": dump(it) for it in items}
    want_md = write_tags_md(items)
    stale = [p for p in OUT.glob("*.json") if p.name not in want]
    if check_only:
        diff = [n for n, s in want.items() if not (OUT / n).exists() or (OUT / n).read_text() != s]
        if diff or stale or not TAGS_MD.exists() or TAGS_MD.read_text() != want_md:
            print(f"out of date: {len(diff)} changed, {len(stale)} stale")
            return 1
        print(f"catalog up to date ({len(items)} items)")
        return 0
    OUT.mkdir(parents=True, exist_ok=True)
    for p in stale:
        p.unlink()
    for n, s in want.items():
        (OUT / n).write_text(s)
    TAGS_MD.write_text(want_md)
    cats: dict[str, int] = {}
    for it in items:
        cats[it["category"]] = cats.get(it["category"], 0) + 1
    print(f"wrote {len(items)} items ({sum(1 for i in items if 'variantOf' in i)} premium variants), pruned {len(stale)}")
    print(", ".join(f"{c}={n}" for c, n in sorted(cats.items())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
