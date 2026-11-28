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
FLAME_FAMILIES = {"candle_cluster", "candelabra", "fireplace", "chandelier", "lantern", "holiday_tree"}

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

WAVE_MARKS = {"items_w1": len(ITEMS), "variants_w1": len(VARIANTS)}

# =========================================================================== wave 2
# Content agent, wave 2 (docs/WAVE2.md). Everything below only APPENDS: wave-1
# families, flavors, items and variants keep their order, so every wave-1 id,
# unlock and colour stays byte-identical. New items use the wave-2 procedural
# family keys, with the slot contract in src/shared/Catalog/Procedural/Families.luau
# (checked by check_slot_contract below).

TAGS.update({
    "robots": ("genre", "robots, droids, friendly machines"),
    "coffee": ("object", "coffee, cafés, espresso bars"),
    "disco": ("genre", "mirror balls, dance floors, roller rinks"),
})

FLAVORS.update({
    "fairy": dict(adj="Fairy", pal=pal("#8FC9A0", "#F6D6E8", "#F2B84B", "#4E6B4A", "#FFF6FA", "#FFE89A"),
                  tags={"fantasy": 1.0, "cute": 0.5, "forest": 0.4, "pastel": 0.3}),
    "disco": dict(adj="Disco", pal=pal("#B9B6C9", "#6A3FA0", "#F2C14E", "#1E1730", "#EDE8FF", "#FF6FD0"),
                  tags={"disco": 1.0, "seventies": 0.5, "festive": 0.5, "glow": 0.4}),
    "robot": dict(adj="Robo", pal=pal("#C9D3DC", "#7FA3BF", "#F2A33A", "#2E3742", "#EEF3F7", "#6FE8FF"),
                  tags={"robots": 1.0, "scifi": 0.5, "tech": 0.5}),
    "cafe": dict(adj="Café", pal=pal("#8A5A3C", "#E8D5BC", "#3F6E5A", "#3B2A20", "#F6EEE2", "#FFC98A"),
                 tags={"coffee": 1.0, "cozy": 0.5, "kitchen": 0.3}),
    "desert": dict(adj="Desert", pal=pal("#D9A066", "#F0D9B5", "#6E9B5A", "#7A4E2E", "#FBF1E0", "#FFC46A"),
                   tags={"summer": 0.7, "rustic": 0.6, "nature": 0.5}),
    "valentine": dict(adj="Sweetheart", pal=pal("#E86A8A", "#F8C8D4", "#C23B5A", "#6B2A3A", "#FFF0F3", "#FF9AB8"),
                      tags={"cute": 0.7, "pastel": 0.6, "festive": 0.5, "floral": 0.3}),
    "jazz": dict(adj="Jazz", pal=pal("#5A1F3A", "#8E3B62", "#D4A93A", "#1A1218", "#E8D9C0", "#FFB86A"),
                 tags={"music": 0.8, "luxury": 0.6, "velvet": 0.5}),
    "yacht": dict(adj="Yacht", pal=pal("#F4F4F0", "#2F5D8A", "#C9A15A", "#1E2E44", "#FFFFFF", "#FFE9B8"),
                  tags={"ocean": 0.8, "luxury": 0.6, "modern": 0.3}),
    "candy": dict(adj="Gumdrop", pal=pal("#FF7EB6", "#B8F2E6", "#FFD166", "#7A4E9A", "#FFF5FB", "#FF9AE0"),
                  tags={"candy": 1.0, "colorful": 0.6, "cute": 0.4}),
})

ROLE_MATS = {
    "main": ["wood", "metal", "plastic", "fabric"],
    "soft": ["fabric", "leather"],
    "accent": ["metal", "wood", "plastic"],
    "dark": ["metal", "wood"],
    "light": ["fabric", "plastic", "glass"],
    "glow": ["neon", "glass"],
}


def fam2(cat: str, fp: tuple[float, float], h: float, noun: str, slots: list[tuple[str, str]], tags: list[str],
         tt: dict, mats: dict | None = None, **kw) -> dict:
    """Wave-2 family: slots in builder order, materials default from the palette role."""
    m = {s: list(ROLE_MATS[role]) for s, role in slots}
    m.update(mats or {})
    d = dict(cat=cat, fp=fp, h=h, noun=noun, slots=dict(slots), mats=m, tags=tags, tt=tt, mounts=kw.pop("mounts", m_none))
    d.update(kw)
    return d


def m_at(y: float, accepts: list[str], name: str = "top"):
    return lambda w, d, h: [mp(name, 0, min(y, h), 0, accepts, (w - 0.5, d - 0.5))]


def m_seat_at(y: float):
    return lambda w, d, h: [mp("seat", 0, min(y, h), 0, SEAT_ACCEPTS)]


W2: dict[str, dict] = {
    # ---- seating
    "egg_chair": fam2("seating", (3.0, 3.0), 4.5, "Egg Chair", [("shell", "main"), ("cushion", "soft"), ("base", "dark")],
                      ["seat", "focal_candidate"], {"soft": 0.4, "modern": 0.4}, clear=[1.5, 0, 0, 0], mounts=m_seat_at(1.8)),
    "swing_chair": fam2("seating", (3.5, 3.5), 7.0, "Swing Chair", [("stand", "dark"), ("basket", "main"), ("cushion", "soft")],
                        ["seat", "focal_candidate"], {"cozy": 0.4, "soft": 0.4}, mats={"basket": ["wood", "fabric", "plastic"]},
                        clear=[1.5, 0, 0, 0], mounts=m_seat_at(2.2)),
    "hammock": fam2("seating", (7.0, 2.5), 4.0, "Hammock", [("stand", "dark"), ("net", "main"), ("pillow", "soft")],
                    ["seat"], {"summer": 0.5, "soft": 0.4}, mats={"net": ["fabric"]}, clear=[1.0, 1.0, 0, 0], mounts=m_seat_at(2.0)),
    "pouf": fam2("seating", (1.5, 1.5), 1.25, "Pouf", [("body", "main"), ("band", "accent")], ["seat"], {"soft": 0.7},
                 mats={"body": ["fabric", "leather"], "band": ["fabric", "leather"]}),
    "ottoman_round": fam2("seating", (2.5, 2.5), 1.5, "Drum Ottoman", [("top", "soft"), ("base", "main"), ("legs", "dark")],
                          ["seat"], {"soft": 0.6}, mounts=m_at(1.5, ["throw", "pillow", "decor_small", "book"])),
    "villain_chair": fam2("seating", (3.5, 3.5), 5.0, "Swivel Throne", [("shell", "main"), ("cushion", "soft"), ("base", "dark"), ("trim", "accent")],
                          ["seat", "focal_candidate"], {"villain": 0.6, "luxury": 0.3}, clear=[1.5, 0, 0, 0], mounts=m_seat_at(1.8)),
    # ---- beds
    "bunk_bed": fam2("beds", (4.0, 7.5), 7.0, "Bunk Bed", [("frame", "main"), ("mattress", "light"), ("blanket", "soft"), ("pillow", "light")],
                     ["bed", "focal_candidate"], {"sleep": 1.0, "kids": 0.4}, mats={"frame": ["wood", "metal"], "mattress": ["fabric"], "blanket": ["fabric"], "pillow": ["fabric"]},
                     clear=[1.0, 0, 0, 1.0], mounts=m_bed),
    "canopy_bed": fam2("beds", (6.0, 7.5), 8.0, "Canopy Bed", [("frame", "main"), ("mattress", "light"), ("blanket", "soft"), ("pillow", "light"), ("drape", "accent")],
                       ["bed", "focal_candidate"], {"sleep": 1.0, "soft": 0.4},
                       mats={"frame": ["wood", "metal"], "mattress": ["fabric"], "blanket": ["fabric"], "pillow": ["fabric"], "drape": ["fabric"]},
                       clear=[1.0, 0, 1.0, 1.0], mounts=m_bed),
    "crib_nook": fam2("beds", (3.5, 5.0), 3.5, "Snooze Nook", [("frame", "main"), ("bars", "light"), ("mattress", "soft"), ("mobile", "accent")],
                      ["bed"], {"sleep": 1.0, "cute": 0.5}, mats={"mattress": ["fabric"]},
                      mounts=lambda w, d, h: [mp("pillow", 0, 1.4, d / 2 - 1.0, ["pillow", "plush"]), mp("blanket", 0, 1.4, -d / 6, ["throw", "plush"])]),
    # ---- tables
    "gaming_desk": fam2("tables", (5.5, 2.5), 4.5, "Gaming Desk", [("top", "main"), ("frame", "dark"), ("screen", "glow"), ("accent", "accent")],
                        ["table_surface", "desk", "screen_large"], {"gaming": 1.0, "tech": 0.6, "study": 0.3}, clear=[1.5, 0, 0, 0],
                        mounts=lambda w, d, h: m_top(w, d, 2.75)),
    "hologram_table": fam2("tables", (3.0, 3.0), 4.0, "Hologram Table", [("base", "dark"), ("top", "main"), ("holo", "glow")],
                           ["table_surface", "focal_candidate"], {"scifi": 0.8, "tech": 0.6, "glow": 0.4}, clear=[1.0, 1.0, 1.0, 1.0]),
    # ---- storage
    "toy_chest": fam2("storage", (3.0, 2.0), 2.25, "Toy Chest", [("body", "main"), ("lid", "soft"), ("trim", "accent")],
                      ["storage", "toy"], {"toys": 1.0, "kids": 0.5}, mounts=m_lid),
    "potion_shelf": fam2("storage", (3.0, 1.5), 5.0, "Potion Shelf", [("frame", "main"), ("bottles", "glow"), ("corks", "accent")],
                         ["storage", "shelf"], {"arcane": 0.8, "science": 0.5, "glow": 0.3}, mats={"bottles": ["glass", "neon"]}, mounts=m_shelves),
    "treasure_chest": fam2("storage", (3.0, 2.0), 2.25, "Treasure Chest", [("body", "main"), ("bands", "dark"), ("lock", "accent"), ("treasure", "glow")],
                           ["storage"], {"treasure": 1.0, "gold": 0.5, "pirate": 0.4}, mats={"treasure": ["metal", "glass", "neon"]}, mounts=m_lid),
    "trophy_case": fam2("storage", (3.0, 1.5), 6.0, "Trophy Case", [("cabinet", "main"), ("glass", "soft"), ("shelves", "light"), ("trophies", "accent")],
                        ["storage", "shelf", "focal_candidate"], {"sports": 0.8, "gold": 0.4}, mats={"glass": ["glass"], "shelves": ["wood", "glass", "metal"]},
                        clear=[1.5, 0, 0, 0], mounts=m_shelves),
    # ---- kitchen & bath
    "kitchen_island": fam2("kitchen_bath", (6.0, 3.0), 3.25, "Kitchen Island", [("base", "main"), ("top", "light"), ("handles", "accent")],
                           ["table_surface", "appliance"], {"kitchen": 1.0}, mats={"top": ["marble", "stone", "wood", "tile"]},
                           clear=[1.5, 1.5, 0, 0], mounts=m_counter),
    "coffee_machine": fam2("kitchen_bath", (1.5, 1.0), 1.75, "Coffee Machine", [("body", "main"), ("trim", "dark"), ("cup", "light"), ("accent", "accent")],
                           ["appliance", "kitchen_item"], {"coffee": 1.0, "kitchen": 0.7}),
    "clawfoot_tub": fam2("kitchen_bath", (5.5, 3.0), 3.0, "Clawfoot Tub", [("tub", "light"), ("shell", "main"), ("feet", "accent"), ("water", "soft")],
                         ["bath", "focal_candidate"], {"bath": 1.0, "vintage": 0.5}, mats={"tub": ["marble", "metal", "stone"], "water": ["glass"]},
                         clear=[1.0, 0, 0, 0]),
    "shower_glass": fam2("kitchen_bath", (3.0, 3.0), 8.0, "Glass Shower", [("tray", "light"), ("glass", "soft"), ("frame", "accent")],
                         ["bath"], {"bath": 1.0, "glass": 0.5}, mats={"tray": ["tile", "stone", "marble"], "glass": ["glass"]}, clear=[1.5, 0, 0, 0]),
    "vanity": fam2("kitchen_bath", (3.5, 2.0), 7.0, "Bathroom Vanity", [("cabinet", "main"), ("top", "light"), ("mirror", "soft"), ("trim", "accent")],
                   ["sink", "mirror", "table_surface"], {"bath": 0.8, "mirror": 0.6}, mats={"top": ["marble", "stone", "tile"], "mirror": ["glass"]},
                   clear=[1.5, 0, 0, 0], mounts=m_at(3.0, ["decor_small", "plant_small", "candle", "lamp_small"])),
    "bakery_display": fam2("kitchen_bath", (5.0, 2.5), 4.0, "Bakery Display", [("case", "main"), ("glass", "soft"), ("treats", "accent"), ("trim", "light")],
                           ["table_surface", "focal_candidate"], {"bakery": 1.0, "pastry": 0.8}, mats={"glass": ["glass"]},
                           clear=[1.5, 0, 0, 0], mounts=m_counter),
    # ---- props
    "arcade_cabinet": fam2("props", (2.5, 2.5), 6.5, "Arcade Machine", [("cabinet", "main"), ("trim", "dark"), ("screen", "glow"), ("buttons", "accent")],
                           ["focal_candidate", "screen_large"], {"gaming": 1.0, "retro": 0.4}, clear=[1.5, 0, 0, 0]),
    "pinball": fam2("props", (2.5, 5.0), 4.5, "Pinball Machine", [("cabinet", "main"), ("legs", "dark"), ("playfield", "accent"), ("backglass", "glow")],
                    ["focal_candidate"], {"gaming": 1.0, "retro": 0.5, "glow": 0.3}, clear=[1.5, 0, 0, 0]),
    "piano": fam2("props", (5.0, 2.5), 4.5, "Piano", [("body", "main"), ("keys", "light"), ("sharps", "dark"), ("trim", "accent")],
                  ["music_item", "focal_candidate"], {"music": 1.0, "classic": 0.3}, mats={"body": ["wood", "plastic"], "keys": ["plastic"], "sharps": ["plastic"]},
                  clear=[1.5, 0, 0, 0], mounts=m_at(4.5, ["candle", "decor_small", "plant_small", "lamp_small", "clock_small"])),
    "guitar_stand": fam2("props", (1.5, 1.5), 4.0, "Guitar on Stand", [("stand", "dark"), ("body", "main"), ("neck", "accent")],
                         ["music_item"], {"music": 1.0}),
    "drum_kit": fam2("props", (4.5, 3.5), 3.5, "Drum Kit", [("shells", "main"), ("heads", "light"), ("cymbals", "accent"), ("stands", "dark")],
                     ["music_item", "focal_candidate"], {"music": 1.0}, mats={"cymbals": ["metal"]}, clear=[1.0, 0, 0, 0]),
    "jukebox": fam2("props", (2.5, 2.0), 5.0, "Jukebox", [("cabinet", "main"), ("glow", "glow"), ("grille", "dark"), ("trim", "accent")],
                    ["music_item", "focal_candidate"], {"music": 1.0, "retro": 0.6, "glow": 0.3}, clear=[1.0, 0, 0, 0]),
    "tv_retro": fam2("props", (2.5, 2.0), 3.0, "Retro TV", [("cabinet", "main"), ("screen", "glow"), ("knobs", "accent"), ("legs", "dark")],
                     ["screen_large"], {"retro": 0.7, "vintage": 0.5, "tech": 0.4}, mounts=m_top_one),
    "rocking_horse": fam2("props", (3.0, 1.5), 3.0, "Rocking Horse", [("body", "main"), ("mane", "dark"), ("rockers", "accent"), ("saddle", "soft")],
                          ["toy"], {"toys": 1.0, "kids": 0.5, "vintage": 0.3}),
    "dollhouse": fam2("props", (3.0, 1.5), 3.5, "Dollhouse", [("walls", "light"), ("roof", "main"), ("trim", "accent"), ("windows", "soft")],
                      ["toy"], {"toys": 1.0, "kids": 0.5, "cute": 0.5}),
    "sculpture_abstract": fam2("props", (1.5, 1.5), 4.0, "Abstract Sculpture", [("plinth", "light"), ("form", "main"), ("accent", "accent")],
                               ["focal_candidate"], {"art": 1.0, "modern": 0.5}, mats={"plinth": ["stone", "marble", "wood"], "form": ["metal", "stone", "marble", "glass"]}),
    "pumpkin_stack": fam2("props", (2.0, 2.0), 3.0, "Pumpkin Stack", [("pumpkin", "main"), ("stem", "dark"), ("leaves", "accent")],
                          [], {"halloween": 0.8, "autumn": 0.8}, mats={"pumpkin": ["plastic"], "stem": ["wood", "plastic"], "leaves": ["plastic", "fabric"]}),
    "snowman_plush": fam2("props", (1.5, 1.5), 2.5, "Snowman Plush", [("snow", "light"), ("scarf", "main"), ("hat", "dark"), ("buttons", "accent")],
                          ["plush", "toy"], {"winter": 1.0, "plush": 0.8, "cute": 0.6}, mats={"snow": ["fabric"], "scarf": ["fabric"], "hat": ["fabric"], "buttons": ["plastic"]}),
    "crystal_ball": fam2("props", (1.0, 1.0), 1.5, "Crystal Ball", [("stand", "dark"), ("orb", "glow"), ("trim", "accent")],
                         ["decor_small"], {"crystal": 0.8, "arcane": 0.7, "glow": 0.3}, mats={"orb": ["glass", "neon"]}),
    "robot_buddy": fam2("props", (1.5, 1.5), 3.0, "Robot Buddy", [("body", "main"), ("face", "dark"), ("eyes", "glow"), ("accent", "accent")],
                        ["toy"], {"robots": 1.0, "tech": 0.4, "cute": 0.4}),
    "server_rack": fam2("props", (2.0, 2.5), 7.0, "Server Rack", [("cabinet", "dark"), ("panels", "main"), ("leds", "glow")],
                        [], {"tech": 1.0, "scifi": 0.3}, mats={"cabinet": ["metal"], "panels": ["metal", "plastic"]}, clear=[1.5, 0, 0, 0]),
    "control_console": fam2("props", (5.0, 2.5), 4.0, "Command Console", [("body", "main"), ("panel", "dark"), ("screens", "glow"), ("buttons", "accent")],
                            ["focal_candidate", "screen_large"], {"tech": 0.8, "scifi": 0.6}, clear=[1.5, 0, 0, 0]),
    "ice_cream_cart": fam2("props", (4.0, 2.5), 6.0, "Ice Cream Cart", [("cart", "main"), ("umbrella", "soft"), ("wheels", "dark"), ("scoops", "accent")],
                           ["focal_candidate"], {"summer": 0.8, "candy": 0.6, "pastry": 0.3}, mats={"umbrella": ["fabric"], "scoops": ["plastic"]}),
    "fountain": fam2("props", (4.0, 4.0), 3.5, "Fountain", [("basin", "main"), ("water", "soft"), ("spout", "accent")],
                     ["focal_candidate"], {"garden": 0.8, "stone": 0.5, "nature": 0.3},
                     mats={"basin": ["stone", "marble", "tile", "metal"], "water": ["glass"], "spout": ["stone", "metal", "marble"]}),
    "bird_cage": fam2("props", (1.5, 1.5), 3.5, "Bird Cage", [("cage", "accent"), ("base", "dark"), ("bird", "main")],
                      [], {"vintage": 0.5, "garden": 0.4, "nature": 0.3}, mats={"bird": ["plastic", "fabric"]}),
    "coat_rack": fam2("props", (1.5, 1.5), 6.0, "Coat Rack", [("pole", "main"), ("hooks", "accent"), ("base", "dark")],
                      ["storage"], {"classic": 0.3}),
    "umbrella_stand": fam2("props", (1.0, 1.0), 2.5, "Umbrella Stand", [("stand", "main"), ("umbrellas", "accent"), ("handles", "dark")],
                           ["storage"], {"vintage": 0.3}, mats={"umbrellas": ["fabric"]}),
    "magazine_rack": fam2("props", (1.5, 1.0), 1.5, "Magazine Rack", [("frame", "main"), ("magazines", "accent")],
                          ["book"], {"books": 0.6, "retro": 0.3}, mats={"magazines": ["plastic", "fabric"]}),
    # ---- plants
    "terrarium": fam2("plants", (1.5, 1.5), 2.0, "Terrarium", [("glass", "soft"), ("plants", "main"), ("base", "dark")],
                      ["plant", "plant_small", "decor_small"], {"plants": 0.8, "nature": 0.5, "glass": 0.4},
                      mats={"glass": ["glass"], "plants": ["plastic"]}, fixed_pal={"plants": "#5E9B4A"}),
    "bonsai": fam2("plants", (1.5, 1.0), 1.5, "Bonsai", [("pot", "accent"), ("trunk", "dark"), ("leaves", "main")],
                   ["plant", "plant_small"], {"plants": 0.8, "zen": 0.7, "japanese": 0.5},
                   mats={"pot": ["stone", "tile", "plastic"], "trunk": ["wood"], "leaves": ["plastic"]}, fixed_pal={"leaves": "#4E8F44"}),
    "cactus": fam2("plants", (1.0, 1.0), 2.5, "Cactus", [("pot", "accent"), ("cactus", "main"), ("flower", "soft")],
                   ["plant", "plant_small"], {"plants": 0.8, "summer": 0.4, "nature": 0.3},
                   mats={"pot": ["stone", "tile", "plastic"], "cactus": ["plastic"], "flower": ["plastic", "fabric"]}, fixed_pal={"cactus": "#5E9B4A"}),
    "tree_indoor": fam2("plants", (3.5, 3.5), 8.0, "Indoor Tree", [("pot", "accent"), ("trunk", "dark"), ("leaves", "main")],
                        ["plant", "focal_candidate"], {"plants": 1.0, "nature": 0.6, "forest": 0.4},
                        mats={"pot": ["stone", "wood", "metal", "tile"], "trunk": ["wood"], "leaves": ["plastic"]}, fixed_pal={"leaves": "#4E8F44"}),
    # A light outside the lighting category: validate_data.py requires the
    # "light_source" functional tag. Its glow stays warm (FLAME_FAMILIES).
    "holiday_tree": fam2("plants", (4.0, 4.0), 9.0, "Holiday Tree", [("pot", "accent"), ("tree", "main"), ("ornaments", "glow"), ("star", "light")],
                         ["plant", "focal_candidate", "light_source"], {"holiday": 1.0, "festive": 0.8, "winter": 0.5},
                         light=L("point", 1.0, 12),
                         mats={"pot": ["stone", "wood", "metal", "fabric"], "tree": ["plastic"], "ornaments": ["glass", "metal", "plastic"], "star": ["metal", "neon"]},
                         fixed_pal={"tree": "#2F7D4A"}),
    # ---- wall decor
    "ship_wheel": fam2("wall_decor", (3.0, 0.5), 3.0, "Ship's Wheel", [("wheel", "main"), ("hub", "accent")],
                       ["wall_art"], {"pirate": 1.0, "ocean": 0.6, "wood": 0.3}, mats={"wheel": ["wood", "metal"]}, surf=["wall"]),
    "monitor_wall": fam2("wall_decor", (6.0, 1.0), 4.0, "Monitor Wall", [("frame", "dark"), ("screens", "glow")],
                         ["wall_art", "screen_large"], {"tech": 1.0, "scifi": 0.3}, surf=["wall"]),
    "wall_shelf_floating": fam2("wall_decor", (3.0, 1.0), 0.5, "Floating Ledge", [("board", "main"), ("edge", "accent")],
                                ["shelf"], {"minimal": 0.3}, mats={"board": ["wood", "glass", "metal", "stone"]}, surf=["wall"], mounts=m_wall_shelf),
    "pegboard": fam2("wall_decor", (4.0, 0.5), 3.0, "Pegboard", [("board", "light"), ("pegs", "dark"), ("tools", "accent")],
                     ["wall_art"], {"art": 0.3}, mats={"board": ["wood", "metal", "plastic"]}, surf=["wall"]),
    # ---- structure
    "room_divider": fam2("structure", (5.0, 1.0), 6.0, "Room Divider", [("frame", "main"), ("panel", "light"), ("trim", "accent")],
                         ["structure"], {}, mats={"panel": ["fabric", "glass", "plaster", "wood"]}),
    # ---- lighting
    "disco_ball": fam2("lighting", (2.0, 2.0), 3.0, "Mirror Ball", [("ball", "light"), ("cord", "dark"), ("cap", "accent")],
                       ["light", "lamp_ceiling", "focal_candidate"], {"disco": 1.0, "festive": 0.6, "glow": 0.5},
                       mats={"ball": ["glass", "metal"]}, surf=["ceiling"], light=L("point", 1.5, 18)),
    "neon_arch": fam2("lighting", (6.0, 1.0), 8.0, "Neon Arch", [("frame", "dark"), ("tube", "glow")],
                      ["light", "focal_candidate"], {"neon": 1.0, "glow": 0.7}, mats={"tube": ["neon"]}, light=L("surface", 1.5, 14)),
    "pendant_cluster": fam2("lighting", (3.0, 3.0), 3.0, "Pendant Cluster", [("canopy", "dark"), ("cord", "dark"), ("shade", "main"), ("bulb", "glow")],
                            ["light", "lamp_ceiling"], {}, mats={"canopy": ["metal"], "cord": ["metal", "fabric"], "shade": ["glass", "metal", "fabric"], "bulb": ["glass"]},
                            surf=["ceiling"], light=L("point", 1.6, 18, True)),
}
for _k, _v in W2.items():
    _v["fb"] = _k
    assert _k not in FAMILIES, _k
FAMILIES.update(W2)

def it(fam: str, flavor: str, name: str, extra: dict | None = None, free: bool = False, **kw) -> tuple[str, str, dict]:
    ov = dict(name=name, **kw)
    if extra:
        ov["extra"] = extra
    if free:
        ov["free"] = True
    return (fam, flavor, ov)


ITEMS += [
    # ---- seating
    it("egg_chair", "modern", "Sleek Egg Chair"),
    it("egg_chair", "scifi", "Orbital Egg Pod", {"space": 0.5, "chrome": 0.4}),
    it("egg_chair", "seventies", "Groovy Bubble Chair"),
    it("egg_chair", "fairy", "Petal Egg Chair", {"floral": 0.5}),
    it("swing_chair", "beach", "Rattan Swing Chair", {"tropical": 0.6}),
    it("swing_chair", "cozy", "Snuggle Swing Chair"),
    it("swing_chair", "spring", "Blossom Swing Seat", {"garden": 0.6}),
    it("hammock", "beach", "Beach Hammock", {"tropical": 0.5}),
    it("hammock", "nature", "Forest Hammock"),
    it("hammock", "pirate", "Deck Hammock", {"ocean": 0.4}),
    it("pouf", "seventies", "Groovy Pouf"),
    it("pouf", "candy", "Gumdrop Pouf", {"kids": 0.4}),
    it("pouf", "desert", "Woven Desert Pouf"),
    it("ottoman_round", "luxury", "Regal Drum Ottoman"),
    it("ottoman_round", "jazz", "Velvet Jazz Ottoman"),
    it("villain_chair", "villain", "Swivel Doom Chair"),
    it("villain_chair", "space", "Starship Captain's Chair", {"tech": 0.4}),
    it("villain_chair", "gothic", "Vampire Lord's Chair", {"velvet": 0.5}),
    it("bean_bag", "kids", "Playful Bean Bag"),
    it("bean_bag", "space", "Cosmic Bean Bag", {"kids": 0.3}),
    it("chair", "cafe", "Coffeehouse Chair"),
    it("chair", "robot", "Robo Workshop Chair"),
    it("stool", "cafe", "Espresso Bar Stool"),
    it("stool", "disco", "Roller Rink Stool"),
    it("bench", "medieval", "Great Hall Bench", {"wood": 0.5}),
    it("armchair", "jazz", "Velvet Club Chair"),
    it("armchair", "fairy", "Toadstool Armchair", {"nature": 0.4}),
    it("sofa", "jazz", "Velvet Lounge Sofa", {"soft": 0.6}),
    it("sofa", "yacht", "Deck Lounge Sofa"),
    it("sofa", "cozy", "Cozy Sectional", {"soft": 0.8}),
    # ---- beds
    it("bunk_bed", "kids", "Playful Bunk Bed", {"toys": 0.3}),
    it("bunk_bed", "pirate", "Pirate Ship Bunks", {"kids": 0.6}),
    it("bunk_bed", "space", "Rocket Bunk Bed", {"kids": 0.6}),
    it("bunk_bed", "rustic", "Log Cabin Bunks", {"wood": 0.8}),
    it("canopy_bed", "luxury", "Regal Canopy Bed", {"velvet": 0.5}),
    it("canopy_bed", "fairy", "Fairy Canopy Bed"),
    it("canopy_bed", "gothic", "Gothic Canopy Bed", {"velvet": 0.5}),
    it("canopy_bed", "beach", "Breezy Canopy Bed", {"tropical": 0.4}),
    it("canopy_bed", "japanese", "Zen Canopy Bed"),
    it("crib_nook", "kids", "Cloud Snooze Nook", {"soft": 0.4}),
    it("crib_nook", "cozy", "Cozy Reading Nook Bed", {"books": 0.3}),
    it("crib_nook", "winter", "Snowflake Snooze Nook"),
    it("bed", "seventies", "Groovy Waterbed"),
    it("bed", "robot", "Robo Charging Bed"),
    it("bed", "valentine", "Sweetheart Bed", {"soft": 0.6}),
    it("bed", "modern", "Sleek Platform Bed", fp=(6.0, 7.5), h=2.5),
    # ---- tables
    it("gaming_desk", "neon", "Neon Battlestation"),
    it("gaming_desk", "eighties", "Radical Gaming Desk"),
    it("gaming_desk", "office", "Streamer Desk"),
    it("gaming_desk", "robot", "Robo Tinker Desk"),
    it("hologram_table", "scifi", "Orbital Holo Table"),
    it("hologram_table", "villain", "Doom Plan Table"),
    it("hologram_table", "space", "Star Chart Table"),
    it("hologram_table", "arcane", "Scrying Table", {"crystal": 0.4}),
    it("table", "cafe", "Café Long Table"),
    it("table", "medieval", "Feast Table", {"wood": 0.6}),
    it("table", "yacht", "Deck Dining Table"),
    it("table", "fairy", "Mushroom Picnic Table", fp=(4.0, 3.0), h=2.0),
    it("table_round", "jazz", "Cocktail Table", fp=(2.0, 2.0)),
    it("table_round", "robot", "Gearwork Side Table", fp=(2.0, 2.0)),
    it("table_round", "candy", "Lollipop Table"),
    it("table_round", "desert", "Terracotta Side Table", fp=(2.0, 2.0), h=2.25),
    it("desk", "space", "Mission Control Desk"),
    it("desk", "rustic", "Rustic Writing Desk", {"wood": 0.8}),
    it("desk", "cafe", "Laptop Café Counter Desk"),
    # ---- storage
    it("toy_chest", "kids", "Playful Toy Chest"),
    it("toy_chest", "pirate", "Pirate Toy Chest", {"kids": 0.4}),
    it("toy_chest", "winter", "Holiday Toy Chest"),
    it("toy_chest", "spooky", "Creepy Toy Chest", {"kids": 0.3}),
    it("potion_shelf", "arcane", "Apothecary Shelf"),
    it("potion_shelf", "spooky", "Witch's Potion Rack"),
    it("potion_shelf", "villain", "Mad Lab Shelf"),
    it("treasure_chest", "pirate", "Pirate Loot Chest"),
    it("treasure_chest", "fantasy", "Dragon Hoard Chest"),
    it("treasure_chest", "ocean", "Sunken Treasure Chest", {"underwater": 0.6}),
    it("trophy_case", "sports", "Champion Trophy Case"),
    it("trophy_case", "classic", "Heirloom Display Case"),
    it("trophy_case", "villain", "Trophy Case of Doom"),
    it("bookshelf", "fairy", "Hollow Log Bookshelf"),
    it("bookshelf", "medieval", "Castle Library Shelf", {"stone": 0.3}),
    it("bookshelf", "cafe", "Café Book Nook"),
    it("bookshelf", "space", "Starship Archive"),
    it("dresser", "kids", "Rainbow Dresser"),
    it("dresser", "luxury", "Regal Bureau", {"gold": 0.4}),
    it("wardrobe", "kids", "Playful Wardrobe"),
    it("nightstand", "kids", "Playful Bedside Box"),
    # ---- lighting
    it("disco_ball", "disco", "Mirror Disco Ball"),
    it("disco_ball", "eighties", "Radical Mirror Ball"),
    it("disco_ball", "winter", "Snowglobe Mirror Ball", {"disco": 0.6}),
    it("neon_arch", "neon", "Neon Portal Arch"),
    it("neon_arch", "eighties", "Synthwave Arch"),
    it("neon_arch", "disco", "Roller Rink Arch", {"neon": 0.6}),
    it("pendant_cluster", "modern", "Sleek Pendant Trio"),
    it("pendant_cluster", "industrial", "Factory Bulb Cluster"),
    it("pendant_cluster", "cafe", "Café Pendant Trio"),
    it("pendant_cluster", "beach", "Rattan Pendant Trio"),
    it("pendant_cluster", "jazz", "Jazz Club Pendants"),
    it("chandelier", "fairy", "Firefly Chandelier"),
    it("chandelier", "medieval", "Great Hall Chandelier", {"candlelight": 0.8}),
    it("fireplace", "modern", "Sleek Linear Fireplace"),
    it("fireplace", "gothic", "Gothic Hearth", {"candlelight": 0.4}),
    it("fireplace", "winter", "Stocking Hearth"),
    it("lava_lamp", "space", "Cosmic Lava Lamp"),
    it("lava_lamp", "disco", "Disco Lava Lamp"),
    it("floor_lamp", "jazz", "Jazz Club Floor Lamp"),
    it("floor_lamp", "kids", "Playful Floor Lamp"),
    it("table_lamp", "cafe", "Café Table Lamp"),
    it("table_lamp", "beach", "Seashell Lamp", {"ocean": 0.4}),
    it("string_lights", "fairy", "Firefly String Lights"),
    it("string_lights", "halloween", "Pumpkin String Lights"),
    it("string_lights", "valentine", "Heart String Lights"),
    it("sconce", "medieval", "Castle Torch Sconce", {"fire": 0.5, "candlelight": 0.6}),
    it("lantern", "fairy", "Glowworm Lantern"),
    it("neon_sign", "cafe", "Open Late Café Sign", {"neon": 0.6}),
    it("neon_sign", "robot", "Beep Boop Sign"),
    it("paper_lantern", "valentine", "Heart Paper Lantern"),
    # ---- rugs
    it("rug_rect", "cafe", "Café Runner"),
    it("rug_rect", "medieval", "Great Hall Runner", fp=(3.0, 8.0)),
    it("rug_rect", "disco", "Light-Up Dance Mat", {"glow": 0.5}),
    it("rug_rect", "space", "Starfield Rug"),
    it("rug_rect", "kids", "Road Map Play Rug", {"toys": 0.6}),
    it("rug_rect", "desert", "Kilim Rug"),
    it("rug_rect", "luxury", "Regal Persian Rug"),
    it("rug_rect", "winter", "Snowflake Rug"),
    it("rug_round", "fairy", "Moss Ring Rug"),
    it("rug_round", "jazz", "Velvet Round Rug"),
    it("rug_round", "halloween", "Pumpkin Patch Rug"),
    it("rug_round", "beach", "Sandy Jute Rug"),
    it("rug_round", "japanese", "Woven Zen Mat"),
    it("rug_round", "robot", "Gear Rug"),
    it("rug_round", "valentine", "Heart Rug"),
    it("rug_round", "candy", "Swirl Candy Rug"),
    # ---- wall decor
    it("ship_wheel", "pirate", "Captain's Wheel"),
    it("ship_wheel", "ocean", "Nautical Wheel", {"beach": 0.4}),
    it("ship_wheel", "yacht", "Yacht Helm Wheel"),
    it("monitor_wall", "villain", "Surveillance Wall"),
    it("monitor_wall", "scifi", "Orbital Status Wall"),
    it("monitor_wall", "eighties", "Radical TV Wall", {"retro": 0.5}),
    it("monitor_wall", "office", "Dashboard Wall"),
    it("wall_shelf_floating", "minimal", "Simple Floating Ledge"),
    it("wall_shelf_floating", "cafe", "Café Mug Ledge"),
    it("wall_shelf_floating", "fairy", "Mushroom Ledge"),
    it("pegboard", "art", "Craft Pegboard"),
    it("pegboard", "industrial", "Tool Pegboard", {"pipes": 0.3}),
    it("pegboard", "robot", "Robo Parts Pegboard"),
    it("poster", "disco", "Roller Disco Poster"),
    it("poster", "robot", "Friendly Robot Poster"),
    it("poster", "cafe", "Café Menu Board"),
    it("frame", "jazz", "Jazz Portrait"),
    it("frame", "desert", "Desert Sunset Painting"),
    it("mirror", "disco", "Mirror Tile Panel"),
    it("clock_wall", "cafe", "Café Clock"),
    it("tapestry", "fairy", "Fairy Tapestry"),
    it("tapestry", "desert", "Woven Desert Hanging"),
    # ---- plants
    it("terrarium", "nature", "Mossy Terrarium"),
    it("terrarium", "fairy", "Fairy Garden Terrarium"),
    it("terrarium", "scifi", "Bio Dome Terrarium", {"space": 0.3}),
    it("terrarium", "spooky", "Creepy Terrarium"),
    it("bonsai", "japanese", "Zen Bonsai"),
    it("bonsai", "minimal", "Simple Bonsai"),
    it("bonsai", "fantasy", "Enchanted Bonsai"),
    it("cactus", "desert", "Desert Saguaro"),
    it("cactus", "beach", "Seaside Cactus"),
    it("cactus", "kids", "Smiley Cactus"),
    it("cactus", "seventies", "Groovy Cactus"),
    it("tree_indoor", "nature", "Mossy Indoor Oak"),
    it("tree_indoor", "fairy", "Fairy Blossom Tree", {"spring": 0.4}),
    it("tree_indoor", "beach", "Indoor Palm Tree", {"tropical": 0.8}),
    it("tree_indoor", "autumn", "Maple Tree"),
    it("tree_indoor", "spooky", "Gnarled Dead Tree"),
    it("holiday_tree", "winter", "Grand Holiday Tree"),
    it("holiday_tree", "candy", "Candy Cane Tree", {"holiday": 0.8}),
    it("holiday_tree", "modern", "Sleek Holiday Tree"),
    it("hanging_plant", "beach", "Hanging Fern", {"tropical": 0.5}),
    it("hanging_plant", "fairy", "Hanging Moss Ball"),
    it("plant_pot", "cafe", "Café Herb Pot"),
    it("plant_tall", "desert", "Potted Yucca"),
    it("flower_vase", "valentine", "Rose Bouquet", {"floral": 1.0}),
    it("flower_vase", "jazz", "Lily Vase"),
    it("coral", "fairy", "Glowing Sea Coral", {"underwater": 0.8}),
    # ---- textiles
    it("pillow", "fairy", "Petal Pillow"),
    it("pillow", "space", "Planet Pillow", {"kids": 0.3}),
    it("pillow", "valentine", "Heart Pillow"),
    it("pillow", "jazz", "Velvet Jazz Pillow"),
    it("pillow", "disco", "Sequin Pillow"),
    it("throw", "desert", "Woven Desert Throw"),
    it("throw", "spooky", "Cobweb Throw"),
    it("throw", "kids", "Rainbow Throw"),
    it("curtain", "fairy", "Fairy Lace Curtains"),
    it("curtain", "space", "Starry Night Curtains"),
    it("curtain", "beach", "Breezy Beach Curtains"),
    it("curtain", "jazz", "Velvet Stage Curtains"),
    it("floor_cushion", "seventies", "Groovy Floor Cushion"),
    it("floor_cushion", "kids", "Playful Floor Cushion"),
    it("floor_cushion", "cafe", "Café Floor Cushion"),
    # ---- kitchen & bath
    it("kitchen_island", "modern", "Sleek Waterfall Island"),
    it("kitchen_island", "rustic", "Butcher Block Island"),
    it("kitchen_island", "space", "Moon Base Galley", {"tech": 0.3}),
    it("kitchen_island", "bakery", "Pastry Prep Island"),
    it("coffee_machine", "cafe", "Espresso Machine"),
    it("coffee_machine", "modern", "Sleek Coffee Maker"),
    it("coffee_machine", "office", "Office Coffee Pot"),
    it("coffee_machine", "robot", "Robo Barista"),
    it("clawfoot_tub", "classic", "Heirloom Clawfoot Tub"),
    it("clawfoot_tub", "luxury", "Regal Clawfoot Tub"),
    it("clawfoot_tub", "gothic", "Gothic Clawfoot Tub"),
    it("shower_glass", "modern", "Sleek Rain Shower"),
    it("shower_glass", "ocean", "Wave Shower"),
    it("shower_glass", "scifi", "Sonic Shower Pod"),
    it("vanity", "classic", "Classic Washstand"),
    it("vanity", "modern", "Sleek Vanity"),
    it("vanity", "luxury", "Regal Marble Vanity"),
    it("bakery_display", "bakery", "Pastry Display Case"),
    it("bakery_display", "valentine", "Sweetheart Bake Case"),
    it("bakery_display", "cafe", "Café Pastry Case", {"bakery": 0.8}),
    it("fridge", "cafe", "Café Milk Fridge"),
    it("fridge", "space", "Moon Base Cold Locker"),
    it("stove", "medieval", "Hearth Oven", {"fire": 0.5}),
    it("stove", "modern", "Sleek Induction Range"),
    it("counter", "cafe", "Café Counter"),
    it("sink", "rustic", "Farmhouse Sink"),
    it("bathtub", "japanese", "Cedar Soaking Tub", {"wood": 0.6, "zen": 0.6}),
    # ---- props
    it("arcade_cabinet", "eighties", "Radical Arcade Machine"),
    it("arcade_cabinet", "neon", "Neon Arcade Machine"),
    it("arcade_cabinet", "space", "Space Blasters Cabinet"),
    it("pinball", "eighties", "Radical Pinball"),
    it("pinball", "space", "Cosmic Pinball"),
    it("pinball", "spooky", "Haunted Pinball"),
    it("piano", "classic", "Classic Upright Piano"),
    it("piano", "jazz", "Jazz Baby Grand"),
    it("piano", "gothic", "Gothic Organ", {"dark_wood": 0.5}),
    it("piano", "kids", "Toy Piano", {"toys": 0.6}, fp=(3.0, 1.5), h=2.5),
    it("guitar_stand", "music", "Acoustic Guitar Stand"),
    it("guitar_stand", "seventies", "Groovy Guitar Stand"),
    it("guitar_stand", "jazz", "Jazz Bass Stand"),
    it("drum_kit", "music", "Rockin' Drum Kit"),
    it("drum_kit", "eighties", "Radical Drum Kit"),
    it("jukebox", "seventies", "Groovy Jukebox"),
    it("jukebox", "classic", "Classic Diner Jukebox", {"vintage": 0.5}),
    it("jukebox", "disco", "Disco Jukebox"),
    it("record_player", "jazz", "Jazz Turntable"),
    it("tv_retro", "seventies", "Groovy Console TV"),
    it("tv_retro", "classic", "Classic Tube TV"),
    it("tv_retro", "eighties", "Radical Game TV", {"gaming": 0.5}),
    it("rocking_horse", "kids", "Playful Rocking Horse"),
    it("rocking_horse", "winter", "Holiday Rocking Horse"),
    it("rocking_horse", "fantasy", "Unicorn Rocker", {"kids": 0.4}),
    it("dollhouse", "kids", "Playful Dollhouse"),
    it("dollhouse", "spooky", "Haunted Dollhouse"),
    it("dollhouse", "classic", "Victorian Dollhouse"),
    it("sculpture_abstract", "modern", "Sleek Swirl Sculpture"),
    it("sculpture_abstract", "luxury", "Gilded Sculpture"),
    it("sculpture_abstract", "scifi", "Floating Orb Sculpture"),
    it("pumpkin_stack", "halloween", "Jack-o' Stack"),
    it("pumpkin_stack", "autumn", "Harvest Pumpkin Stack"),
    it("snowman_plush", "winter", "Frosty Snowman Plush"),
    it("snowman_plush", "kids", "Playful Snowman Plush"),
    it("crystal_ball", "arcane", "Seer's Crystal Ball"),
    it("crystal_ball", "spooky", "Fortune Teller's Orb", {"halloween": 0.3}),
    it("crystal_ball", "fairy", "Fairy Wishing Orb"),
    it("robot_buddy", "robot", "Robo Pal"),
    it("robot_buddy", "kids", "Toy Robot Buddy"),
    it("robot_buddy", "space", "Astro Droid"),
    it("robot_buddy", "villain", "Henchbot"),
    it("server_rack", "villain", "Doom Mainframe"),
    it("server_rack", "scifi", "Orbital Server Rack"),
    it("server_rack", "robot", "Robo Brain Rack"),
    it("control_console", "space", "Starship Bridge Console"),
    it("control_console", "villain", "Doomsday Command Desk"),
    it("control_console", "robot", "Robo Control Desk"),
    it("ice_cream_cart", "beach", "Seaside Ice Cream Cart"),
    it("ice_cream_cart", "candy", "Gumdrop Ice Cream Cart"),
    it("ice_cream_cart", "bakery", "Gelato Cart"),
    it("fountain", "classic", "Classic Garden Fountain"),
    it("fountain", "spring", "Blossom Fountain"),
    it("fountain", "fairy", "Fairy Wishing Well"),
    it("fountain", "luxury", "Regal Marble Fountain"),
    it("bird_cage", "classic", "Brass Bird Cage"),
    it("bird_cage", "spring", "Songbird Cage"),
    it("bird_cage", "pirate", "Parrot Perch Cage", {"tropical": 0.4}),
    it("coat_rack", "classic", "Classic Coat Tree"),
    it("coat_rack", "rustic", "Antler Coat Rack", {"forest": 0.4}),
    it("umbrella_stand", "classic", "Brass Umbrella Stand"),
    it("umbrella_stand", "cafe", "Café Umbrella Stand"),
    it("magazine_rack", "seventies", "Groovy Magazine Rack"),
    it("magazine_rack", "office", "Lobby Magazine Rack"),
    it("magazine_rack", "cafe", "Café Newspaper Rack"),
    it("aquarium", "fairy", "Glowfish Aquarium"),
    it("aquarium", "scifi", "Alien Specimen Tank", {"science": 0.6}),
    it("cauldron", "fairy", "Fairy Punch Cauldron"),
    it("cake_stand", "valentine", "Sweetheart Cake Stand"),
    it("cake_stand", "cafe", "Café Scone Stand", {"bakery": 0.6}),
    it("telescope", "fairy", "Stargazer's Telescope", {"space": 0.5}),
    it("telescope", "yacht", "Deck Telescope"),
    it("surfboard", "ocean", "Wave Rider Board"),
    it("record_player", "disco", "Disco Turntable"),
    it("bean_bag", "candy", "Gumdrop Bean Bag"),
    it("gift", "valentine", "Sweetheart Gift Box"),
    it("books", "fairy", "Storybook Stack"),
    it("books", "space", "Star Atlas Stack"),
    # ---- structure
    it("room_divider", "japanese", "Shoji Room Divider"),
    it("room_divider", "modern", "Sleek Slat Divider"),
    it("room_divider", "beach", "Rattan Divider", {"tropical": 0.4}),
    it("room_divider", "luxury", "Regal Lacquer Divider"),
    it("room_divider", "fairy", "Vine Trellis Divider", {"garden": 0.5}),
    it("room_divider", "cafe", "Café Booth Divider"),
    it("column", "fantasy", "Enchanted Vine Column"),
    it("column", "luxury", "Gilded Column", {"gold": 0.6}),
    it("arch", "spring", "Blossom Arbor", {"garden": 0.8}),
    it("arch", "gothic", "Gothic Archway", {"stone": 0.6}),
    it("platform", "disco", "Light-Up Dance Floor", fp=(6.0, 6.0)),
    it("platform", "medieval", "Great Hall Dais"),
    it("beam", "medieval", "Great Hall Beam", {"wood": 0.6}),
    it("railing", "yacht", "Deck Railing"),
    it("railing", "rustic", "Log Railing", {"wood": 0.6}),
    it("partition", "office", "Cubicle Wall"),
    # theme-fit free items requested by the wave-2 theme linter (thin required tags)
    it("pillow", "space", "Rocket Sleep Pillow", {"sleep": 0.9, "kids": 0.6}, free=True, id="pillow_rocket_sleep"),
    it("pillow", "winter", "Snowflake Sleep Pillow", {"sleep": 0.9, "soft": 0.9}, free=True, id="pillow_snowflake_sleep"),
    it("pillow", "pirate", "Pirate Hammock Pillow", {"sleep": 0.9, "kids": 0.6}, free=True, id="pillow_pirate_sleep"),
    it("table_lamp", "space", "Moon Night-Light", {"sleep": 0.8, "kids": 0.5}, free=True, id="table_lamp_moon_night"),
    it("cake_stand", "cafe", "Croissant Tray", {"pastry": 1.0, "bakery": 0.5}, free=True, id="cake_stand_croissant"),
    it("plush", "spooky", "Antique Porcelain Doll", {"vintage": 0.9, "toys": 1.0}, free=True, id="plush_porcelain_doll"),
    it("rocking_horse", "spooky", "Creaky Rocking Horse", {"vintage": 0.9}, free=True),
    it("dumbbell", "spooky", "Spectral Kettlebells", {"metal": 0.9, "sports": 1.0}, free=True),
    it("trophy", "spooky", "Haunted Iron Trophy", {"metal": 0.8, "sports": 0.8}, free=True),
    it("candle_cluster", "minimal", "Simple Pillar Candles", {"candlelight": 1.0, "cozy": 0.6}, free=True, id="candles_minimal"),
    it("table_lamp", "minimal", "Simple Paper Lamp", {"cozy": 0.6}, free=True),
    it("string_lights", "spring", "Garden Bistro Lights", {"glow": 0.9, "garden": 0.8, "luxury": 0.4}, free=True),
    it("lantern", "spring", "Garden Glow Lantern", {"glow": 0.8, "garden": 0.8}, free=True),
    it("terrarium", "japanese", "Moss Garden Tray", {"plants": 1.0}, free=True),
    it("plant_pot", "minimal", "Simple Zen Fern", {"plants": 1.0, "zen": 0.8}, free=True),
    it("plant_pot", "ocean", "Bathroom Eucalyptus", {"plants": 1.0, "bath": 0.7, "zen": 0.6}, free=True, id="plant_pot_eucalyptus"),
    it("hanging_plant", "minimal", "Spa Hanging Fern", {"plants": 1.0, "bath": 0.5, "zen": 0.6}, free=True),
    it("stool", "nature", "Mossy Log Stool", {"forest": 1.0, "kids": 0.5, "wood": 0.6}, free=True),
    it("toy_blocks", "nature", "Pinecone Critter Set", {"forest": 0.9, "toys": 1.0, "kids": 0.6}, free=True),
]

VARIANTS += [
    ("egg_chair_modern", "pearl", "Sleek Egg Chair (Pearl)", "winter", {"type": "product_pack", "packKey": "midnight_lounge"}),
    ("canopy_bed_fairy", "moonbeam", "Fairy Canopy Bed (Moonbeam)", "space", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("gaming_desk_neon", "sunset", "Neon Battlestation (Sunset)", "eighties", {"type": "product_pack", "packKey": "arcade_night"}),
    ("arcade_cabinet_eighties", "chrome", "Radical Arcade Machine (Chrome)", "scifi", {"type": "product_pack", "packKey": "arcade_night"}),
    ("disco_ball_disco", "gold", "Mirror Disco Ball (Gold)", "luxury", {"type": "gamepass", "passKey": "vip"}),
    ("piano_classic", "ivory", "Classic Upright Piano (Ivory)", "minimal", {"type": "product_pack", "packKey": "velvet_lounge"}),
    ("clawfoot_tub_classic", "blush", "Heirloom Clawfoot Tub (Blush)", "valentine", {"type": "product_pack", "packKey": "spa_day"}),
    ("tree_indoor_nature", "autumn", "Mossy Indoor Oak (Autumn)", "autumn", {"type": "product_pack", "packKey": "greenhouse"}),
    ("robot_buddy_robot", "gold", "Robo Pal (Gold)", "luxury", {"type": "gamepass", "passKey": "vip"}),
    ("swing_chair_cozy", "sage", "Snuggle Swing Chair (Sage)", "nature", {"type": "product_pack", "packKey": "reading_nook"}),
    ("holiday_tree_winter", "frost", "Grand Holiday Tree (Frost)", "scifi", {"type": "product_pack", "packKey": "greenhouse"}),
    ("jukebox_seventies", "cherry", "Groovy Jukebox (Cherry)", "classic", {"type": "product_pack", "packKey": "arcade_night"}),
]

# =========================================================================== wave 3
# Content agent, wave 3 (docs/WAVE3.md). Appends only, like wave 2. The family
# contract below is mirrored to tools/catalog/WAVE3_FAMILIES.md for Art (and
# --check keeps it in sync); once Art lands a key in Families.luau, that file wins.

N_ITEMS_W1, N_ITEMS_W2 = WAVE_MARKS["items_w1"], len(ITEMS)
N_VARIANTS_W1, N_VARIANTS_W2 = WAVE_MARKS["variants_w1"], len(VARIANTS)

W3_TABLE = """
track_light|lighting|6|1|1|ceiling|rail:dark heads:main bulbs:glow|1|ceiling rail with 3 spot heads
spotlight|lighting|1.5|1.5|3|floor|stand:dark can:main lens:glow|1|tripod stage spot
wall_washer|lighting|3|0.5|1|wall|housing:dark glow:glow|1|slim up-light bar
fairy_curtain|lighting|6|0.5|8|wall|wire:dark bulbs:glow|1|vertical strands of tiny bulbs
star_projector|lighting|1|1|1|floor mount|base:main dome:glow|1|domed night projector
moon_lamp|lighting|1.5|1.5|2|floor mount|stand:dark moon:glow|1|glowing moon sphere on a stand
mushroom_lamp|lighting|1|1|1.5|floor mount|stem:light cap:main spots:glow|1|toadstool lamp
neon_shape|lighting|2.5|0.5|2.5|wall|backing:dark tube:glow|1|neon heart/star/cloud outline
pendant_dome|lighting|2.5|2.5|2.5|ceiling|cord:dark shade:main bulb:glow|1|big dome pendant
lantern_hanging|lighting|1.5|1.5|2.5|ceiling|chain:dark frame:main glass:glow|1|hanging lantern on chain
desk_lamp_arm|lighting|1.5|1|2.5|floor mount|base:dark arm:main bulb:glow|1|anglepoise lamp
globe_lamp|lighting|1.5|1.5|2|floor mount|base:dark globe:glow|1|frosted ball lamp
candle_jar|lighting|1|1|0.5|floor mount|jar:light wax:main flame:glow|1|candle in a jar
torch_stand|lighting|1.5|1.5|6|floor|pole:dark bowl:accent flame:glow|1|standing brazier torch
led_panel|lighting|4|0.5|3|wall|frame:dark panel:glow|1|glowing wall panel
tripod_lamp|lighting|2|2|6|floor|legs:dark shade:main bulb:glow|1|tripod floor lamp
tiki_torch|lighting|1|1|6|floor|pole:main cup:accent flame:glow|1|outdoor tiki torch
rope_light|lighting|6|0.5|0.5|floor wall|rope:light glow:glow|1|glowing rope
lightbox_sign|lighting|3|0.5|2|wall|frame:dark face:glow letters:main|1|cinema lightbox
ceiling_fan|lighting|4|4|2|ceiling|motor:dark blades:main bulb:glow|1|fan with light kit
jellyfish_lamp|lighting|1.5|1.5|3|ceiling|bell:glow tentacles:soft|1|hanging jellyfish
fire_pit|lighting|4|4|1.5|floor|ring:dark stones:main fire:glow|1|outdoor fire pit
garden_light|lighting|1|1|1.5|floor|post:dark lamp:glow|1|path light post
blinds_roller|textiles|4|0.5|6|wall|roller:dark shade:main|0|roller blind
blinds_venetian|textiles|4|0.5|6|wall|rail:dark slats:main|0|slatted blind
curtain_cafe|textiles|4|0.5|4|wall|rod:dark fabric:main|0|half-height café curtain
valance|textiles|4|0.5|1.5|wall|rod:dark fabric:main trim:accent|0|pelmet/valance
curtain_beaded|textiles|3|0.5|7|wall|rod:dark beads:main accent:accent|0|bead curtain
drape_swag|textiles|5|0.5|7|wall|rod:dark fabric:main tassel:accent|0|swagged drapes
shutters|wall_decor|4|0.5|6|wall|frame:main louvres:light|0|pair of louvred shutters
sill_planter|plants|3|1|1.5|floor mount|box:accent leaves:main blooms:soft|0|windowsill planter box
wall_planter|plants|1.5|1|1.5|wall|pot:accent leaves:main|0|wall-hung pot
planter_box|plants|4|1.5|2.5|floor|box:accent leaves:main blooms:soft|0|long outdoor planter
curio_shelf|wall_decor|3|1|3|wall|frame:main back:light curios:accent|0|shadow-box shelf of curios
map_wall|wall_decor|4|0.5|3|wall|frame:dark map:light ink:main|0|framed map
mirror_round|wall_decor|2.5|0.5|2.5|wall|frame:accent glass:light|0|round mirror
mirror_arched|wall_decor|2.5|0.5|5|wall|frame:accent glass:light|0|arched mirror
mirror_sunburst|wall_decor|3|0.5|3|wall|rays:accent glass:light|0|sunburst mirror
plate_wall|wall_decor|3|0.5|2|wall|plates:light pattern:main|0|plate cluster
mask_wall|wall_decor|1.5|0.5|2|wall|face:main paint:accent|0|decorative mask
pennant_banner|wall_decor|6|0.5|1.5|wall|string:dark flags:main flags_alt:accent|0|bunting
clock_cuckoo|wall_decor|1.5|1|2.5|wall|house:main face:light roof:dark|0|cuckoo clock
wall_hooks|wall_decor|3|0.5|1|wall|board:main hooks:accent|0|hook rail
gallery_grid|wall_decor|4|0.5|3|wall|frames:accent prints:main mats:light|0|grid of small frames
wall_sword|wall_decor|3|0.5|3|wall|blade:light hilt:accent plaque:dark|0|prop sword plaque (blunt, decor)
shield_crest|wall_decor|2|0.5|2.5|wall|shield:main crest:accent|0|heraldic shield
corkboard|wall_decor|3|0.5|2|wall|frame:dark cork:soft notes:accent|0|pin board
chalkboard|wall_decor|4|0.5|3|wall|frame:main board:dark|0|chalkboard
record_display|wall_decor|3|0.5|3|wall|records:dark labels:accent|0|wall of records
macrame_hanger|wall_decor|2|0.5|4|wall|cord:light beads:accent|0|macramé hanging
porthole_mirror|wall_decor|2|0.5|2|wall|rim:accent glass:soft|0|porthole
skateboard_wall|wall_decor|3|0.5|1|wall|deck:main wheels:accent|0|skateboard rack
stocking_set|wall_decor|4|0.5|2|wall|hooks:dark stockings:main cuffs:light|0|holiday stockings
wreath|wall_decor|2|0.5|2|wall|ring:main bow:accent|0|door wreath
clock_digital|props|1.5|1|0.75|floor mount|case:main digits:glow|0|alarm clock
board_games|props|2|1.5|0.75|floor mount|box_a:main box_b:accent box_c:soft|0|stack of game boxes
chess_set|props|1.5|1.5|0.75|floor mount|board:light pieces:dark|0|chess board
harp|props|2|1.5|5|floor|frame:main strings:light|0|harp
keyboard_synth|props|4|1.5|3|floor|stand:dark body:main keys:light|0|keyboard on stand
microphone_stand|props|1|1|5|floor|stand:dark mic:accent|0|mic stand
toy_train_set|props|4|3|1|floor|track:dark train:main cars:accent|0|train on oval track
teddy_giant|props|2.5|2|4|floor|body:main belly:light bow:accent|0|giant teddy
play_tent|props|4|4|5|floor|frame:dark canvas:main flag:accent|0|teepee play tent
ball_pit|props|4|4|1.5|floor|tub:main balls:accent|0|ball pit
laptop|props|1.5|1|1|floor mount|base:dark screen:glow lid:main|0|open laptop
game_console|props|1.5|1|0.5|floor mount|console:main controller:accent light:glow|0|console + pad
speaker_tower|props|1.5|1.5|4|floor|cabinet:dark cones:main grille:accent|0|speaker
food_platter|props|1.5|1|0.75|floor mount|plate:light food:main garnish:accent|0|plate of snacks
fruit_bowl|props|1|1|0.75|floor mount|bowl:main fruit:accent|0|fruit bowl
tea_set|props|1.5|1|0.75|floor mount|tray:main pot:light cups:accent|0|teapot and cups
rubber_ducks|props|1|1|0.5|floor mount|ducks:main beaks:accent|0|bath ducks
sports_rack|props|3|1.5|4|floor|rack:dark balls:main bats:accent|0|ball/bat rack
treadmill|props|2.5|5|4|floor|deck:dark frame:main screen:glow|0|treadmill
sewing_machine|props|1.5|1|1|floor mount|body:main wheel:accent|0|sewing machine
craft_cart|props|2|1.5|3|floor|cart:main bins:accent wheels:dark|0|rolling craft cart
pottery_wheel|props|2|2|2.5|floor|base:dark wheel:light clay:main|0|pottery wheel
model_rocket|props|1|1|3|floor mount|body:light fins:main nose:accent|0|model rocket
snow_globe|props|1|1|1|floor mount|base:main globe:soft scene:accent|0|snow globe
scarecrow|props|2|1|6|floor|body:main hat:dark straw:accent|0|friendly scarecrow
egg_basket|props|1.5|1.5|1|floor mount|basket:main eggs:accent|0|basket of painted eggs
pet_bed|props|3|2.5|1|floor|base:main cushion:soft|0|pet bed
fish_bowl|props|1|1|1.5|floor mount|bowl:soft fish:accent gravel:light|0|fish bowl
cat_tower|props|2.5|2.5|6|floor|posts:light platforms:main toy:accent|0|cat tree
dog_house|props|3|3|3.5|floor|walls:main roof:accent door:dark|0|indoor dog house
hamster_habitat|props|2.5|1.5|2|floor|base:main cage:light tubes:accent|0|hamster cage with tubes
pet_bowl|props|1|1|0.5|floor|bowl:main food:accent|0|pet bowl
patio_umbrella|props|5|5|8|floor|pole:dark canopy:main fringe:accent|0|patio umbrella
garden_gnome|props|1|1|2|floor|body:main hat:accent beard:light|0|garden gnome
bird_bath|props|2|2|3|floor|bowl:main pedestal:light|0|bird bath
wind_chimes|props|1|1|2.5|ceiling|top:dark tubes:light|0|wind chimes
pot_rack|kitchen_bath|4|1.5|2|ceiling|rack:dark pots:main|0|hanging pot rack
spice_rack|kitchen_bath|2|0.5|2|wall|shelf:main jars:accent|0|wall spice rack
dish_rack|kitchen_bath|1.5|1|1|floor mount|rack:dark dishes:light|0|dish drainer
towel_rack|kitchen_bath|2|0.5|3|wall|rail:dark towels:main|0|towel rail
laundry_basket|kitchen_bath|1.5|1.5|2|floor|basket:main laundry:soft|0|laundry basket
bbq_grill|kitchen_bath|3|2|3.5|floor|body:dark lid:main handles:accent|0|outdoor grill
hot_tub|kitchen_bath|6|6|3|floor|shell:main water:soft trim:accent|0|hot tub
stairs|structure|3|6|5|floor|treads:main stringers:dark rail:accent|0|straight stair run
half_wall|structure|4|0.5|3.5|floor|wall:main cap:light|0|pony wall
balustrade|structure|4|1|3.5|floor|rail:main balusters:light|0|balustrade
pillar_round|structure|1.5|1.5|10|floor|base:dark shaft:main capital:accent|0|round pillar
arch_round|structure|6|1|9|floor|frame:main trim:accent|0|round-top arch
pergola|structure|8|8|9|floor|posts:main slats:dark vines:accent|0|outdoor pergola
step_platform|structure|4|4|1.5|floor|deck:main edge:dark|0|raised step
fence_picket|structure|4|0.5|3|floor|pickets:light rails:main|0|picket fence
trellis|structure|4|1|8|floor wall|frame:light vines:main|0|vine trellis
bookshelf_builtin|storage|6|1.5|9|floor|frame:main shelves:light books:accent|0|floor-to-ceiling shelves
cubby_shelf|storage|4|1.5|3|floor|frame:main bins:accent|0|cubby storage with bins
locker|storage|2|2|7|floor|body:main vents:dark|0|school locker
window_seat|seating|5|2|2|floor|base:main cushion:soft pillows:accent|0|bench seat under a window
lounge_chair|seating|2.5|6|2|floor|frame:main cushion:soft|0|sun lounger
deck_chair|seating|2.5|3|3|floor|frame:main slats:light|0|Adirondack chair
daybed|beds|6|3|2.5|floor|frame:main mattress:light bolsters:soft|0|daybed
loft_bed|beds|4|7.5|8|floor|frame:main mattress:light blanket:soft desk:accent|0|loft bed with desk
console_table|tables|4|1.5|2.75|floor|top:main legs:dark|0|slim hall table
nesting_tables|tables|2.5|2|2|floor|tops:main legs:dark|0|nest of side tables
bar_cart|tables|2.5|1.5|3|floor|frame:accent trays:main bottles:light|0|drinks/tea trolley
picnic_table|tables|5|5|2.5|floor|top:main benches:dark|0|picnic table with benches
rug_shape|rugs|5|4|0.1|floor|field:main border:accent|0|shaped rug (star/cloud/heart)
rug_oval|rugs|6|4|0.1|floor|field:main pattern:accent border:light|0|oval rug
"""

TAGS.update({
    "pets": ("object", "pet beds, fish bowls, cat towers"),
    "outdoor": ("nature", "patio, terrace and garden pieces"),
    "crafts": ("object", "sewing, pottery, craft supplies"),
    "boho": ("style", "bohemian: macramé, rattan, layered textiles"),
})

FLAVORS.update({
    "boho": dict(adj="Boho", pal=pal("#C27A4E", "#EBD9C1", "#7E9A6A", "#5C3B28", "#F8EFE2", "#FFC27A"),
                 tags={"boho": 1.0, "cozy": 0.4, "plants": 0.3}),
    "patio": dict(adj="Patio", pal=pal("#4F7F6A", "#E9DFC9", "#E07A4E", "#3B3A36", "#FBF7EE", "#FFD98A"),
                  tags={"outdoor": 1.0, "garden": 0.5, "summer": 0.4}),
    "pets": dict(adj="Pawsome", pal=pal("#D9925B", "#F4E1C6", "#5B8FC4", "#5A4030", "#FFF8EE", "#FFD38A"),
                 tags={"pets": 1.0, "cute": 0.6, "cozy": 0.3}),
    "crafts": dict(adj="Crafty", pal=pal("#E0B23E", "#F4E8D2", "#D9534F", "#4A4A5A", "#FFFDF6", "#FFE7A0"),
                   tags={"crafts": 1.0, "art": 0.6, "colorful": 0.4}),
    "cottage": dict(adj="Cottage", pal=pal("#C9A0A8", "#F2E6D8", "#7F9A6A", "#6A4E3A", "#FFFAF2", "#FFD9A8"),
                    tags={"floral": 0.6, "vintage": 0.6, "cozy": 0.6, "garden": 0.3}),
    "brass": dict(adj="Clockwork", pal=pal("#8A6A3A", "#D9C39A", "#B5652E", "#3A2E24", "#EFE3CC", "#FFC170"),
                  tags={"industrial": 0.6, "vintage": 0.7, "gold": 0.6, "clock": 0.3}),
    "rainbow": dict(adj="Rainbow", pal=pal("#F25C54", "#FFD166", "#06D6A0", "#3A3A7A", "#FFF8E8", "#FFB0E0"),
                    tags={"colorful": 1.0, "kids": 0.5, "cute": 0.4}),
    "ice": dict(adj="Ice", pal=pal("#BFE3F2", "#EAF6FB", "#7FB8E0", "#3E5C7A", "#FFFFFF", "#CFF4FF"),
                tags={"winter": 1.0, "crystal": 0.5, "glass": 0.4}),
    "jungle": dict(adj="Jungle", pal=pal("#3F7F4A", "#A9D18E", "#E8A33A", "#2E3A24", "#EAF3DC", "#FFE08A"),
                   tags={"tropical": 1.0, "plants": 0.6, "nature": 0.5}),
    "lunar": dict(adj="Moonlit", pal=pal("#3A3F6E", "#9AA3D9", "#F2E3A0", "#1C1F38", "#E6E9FF", "#FFF3C2"),
                  tags={"space": 0.7, "glow": 0.5, "sleep": 0.4, "cozy": 0.3}),
})

# functional tags, base themeTags, mount points and material tweaks per wave-3 key
W3_META: dict[str, dict] = {
    "track_light": dict(tt={"modern": 0.5}, kind="spot"),
    "spotlight": dict(tt={"modern": 0.3}, kind="spot", tags=["light", "lamp_floor"]),
    "wall_washer": dict(tt={"modern": 0.4, "glow": 0.4}, kind="surface"),
    "fairy_curtain": dict(tt={"glow": 0.8, "festive": 0.5}),
    "star_projector": dict(tt={"space": 0.8, "glow": 0.6, "sleep": 0.4}, mats={"dome": ["glass", "plastic"]}),
    "moon_lamp": dict(tt={"space": 0.7, "glow": 0.7, "sleep": 0.4}),
    "mushroom_lamp": dict(tt={"fantasy": 0.6, "cute": 0.5, "forest": 0.4}),
    "neon_shape": dict(tt={"neon": 1.0, "glow": 0.6}, kind="surface", tags=["light", "lamp_wall", "wall_art", "sign"], mats={"tube": ["neon"]}),
    "pendant_dome": dict(tt={"modern": 0.4}),
    "lantern_hanging": dict(tt={"candlelight": 0.6, "vintage": 0.3}),
    "desk_lamp_arm": dict(tt={"study": 0.7}),
    "globe_lamp": dict(tt={"glow": 0.5, "modern": 0.3}, mats={"globe": ["glass", "plastic"]}),
    "candle_jar": dict(tt={"candlelight": 1.0, "cozy": 0.5}, tags=["light", "candle", "lamp_small"], mats={"jar": ["glass"]}),
    "torch_stand": dict(tt={"fire": 0.8, "candlelight": 0.6, "medieval": 0.4}),
    "led_panel": dict(tt={"tech": 0.6, "glow": 0.6}, kind="surface"),
    "tripod_lamp": dict(tt={"modern": 0.3}),
    "tiki_torch": dict(tt={"tropical": 0.8, "fire": 0.6, "outdoor": 0.5}),
    "rope_light": dict(tt={"glow": 0.7}, kind="surface"),
    "lightbox_sign": dict(tt={"glow": 0.5, "retro": 0.3}, kind="surface", tags=["light", "lamp_wall", "wall_art", "sign"]),
    "ceiling_fan": dict(tt={"summer": 0.3}),
    "jellyfish_lamp": dict(tt={"underwater": 0.9, "ocean": 0.6, "glow": 0.6}),
    "fire_pit": dict(tt={"fire": 1.0, "outdoor": 0.8, "cozy": 0.4}, tags=["light", "fireplace", "focal_candidate"], shadows=True),
    "garden_light": dict(tt={"garden": 0.7, "outdoor": 0.7, "glow": 0.3}, tags=["light", "lamp_floor"]),
    "blinds_roller": dict(tt={"minimal": 0.4, "modern": 0.3}),
    "blinds_venetian": dict(tt={"modern": 0.3, "office": 0.3}, mats={"slats": ["wood", "metal", "plastic"]}),
    "curtain_cafe": dict(tt={"kitchen": 0.4, "vintage": 0.3, "soft": 0.3}),
    "valance": dict(tt={"classic": 0.4, "soft": 0.3}),
    "curtain_beaded": dict(tt={"boho": 0.6, "seventies": 0.4}, mats={"beads": ["wood", "glass", "plastic"]}),
    "drape_swag": dict(tt={"luxury": 0.4, "classic": 0.4, "soft": 0.4}),
    "shutters": dict(tags=["wall_art"], tt={"vintage": 0.3, "wood": 0.3}),
    "sill_planter": dict(tags=["plant", "plant_small"], tt={"plants": 1.0, "floral": 0.4}, fixed_pal={"leaves": "#5E9B4A"}),
    "wall_planter": dict(tags=["plant"], tt={"plants": 1.0, "nature": 0.3}, fixed_pal={"leaves": "#5E9B4A"}),
    "planter_box": dict(tags=["plant"], tt={"plants": 1.0, "garden": 0.6, "outdoor": 0.4}, fixed_pal={"leaves": "#4E8F44"}),
    "curio_shelf": dict(tags=["shelf", "wall_art"], tt={"vintage": 0.4}, mounts=m_wall_shelf),
    "map_wall": dict(tt={"study": 0.4, "globe": 0.3, "vintage": 0.3}),
    "mirror_round": dict(tags=["mirror", "wall_art"], tt={"mirror": 1.0, "modern": 0.3}, mats={"glass": ["glass"]}),
    "mirror_arched": dict(tags=["mirror", "wall_art"], tt={"mirror": 1.0, "classic": 0.3}, mats={"glass": ["glass"]}),
    "mirror_sunburst": dict(tags=["mirror", "wall_art"], tt={"mirror": 1.0, "gold": 0.4}, mats={"glass": ["glass"]}),
    "plate_wall": dict(tt={"kitchen": 0.5, "vintage": 0.4}),
    "mask_wall": dict(tt={"art": 0.6}),
    "pennant_banner": dict(tt={"festive": 0.7, "colorful": 0.4}),
    "clock_cuckoo": dict(tags=["clock", "wall_art"], tt={"clock": 1.0, "vintage": 0.5}),
    "wall_hooks": dict(tags=["shelf"], tt={"rustic": 0.3}, mounts=m_wall_shelf),
    "gallery_grid": dict(tt={"art": 1.0}),
    "wall_sword": dict(tt={"medieval": 0.9, "metal": 0.4}),
    "shield_crest": dict(tt={"medieval": 1.0, "fantasy": 0.3}),
    "corkboard": dict(tt={"study": 0.6, "office": 0.4}),
    "chalkboard": dict(tt={"study": 0.6, "kids": 0.3}),
    "record_display": dict(tt={"music": 1.0, "retro": 0.4}),
    "macrame_hanger": dict(tt={"boho": 0.8, "seventies": 0.4}),
    "porthole_mirror": dict(tags=["mirror", "wall_art"], tt={"ocean": 0.8, "mirror": 0.6}, mats={"glass": ["glass"]}),
    "skateboard_wall": dict(tt={"sports": 0.8, "summer": 0.3}),
    "stocking_set": dict(tt={"holiday": 1.0, "festive": 0.6, "winter": 0.4}),
    "wreath": dict(tt={"holiday": 0.8, "festive": 0.6, "plants": 0.3}),
    "clock_digital": dict(tags=["clock", "decor_small"], tt={"clock": 1.0, "tech": 0.3}),
    "board_games": dict(tags=["toy", "decor_small"], tt={"gaming": 0.8, "toys": 0.4}),
    "chess_set": dict(tags=["toy", "decor_small"], tt={"gaming": 0.7, "classic": 0.4, "study": 0.3}),
    "harp": dict(tags=["music_item", "focal_candidate"], tt={"music": 1.0, "fantasy": 0.3}),
    "keyboard_synth": dict(tags=["music_item", "focal_candidate"], tt={"music": 1.0, "tech": 0.3}),
    "microphone_stand": dict(tags=["music_item"], tt={"music": 0.9}),
    "toy_train_set": dict(tags=["toy"], tt={"toys": 1.0, "kids": 0.5}),
    "teddy_giant": dict(tags=["plush", "toy", "seat"], tt={"plush": 1.0, "toys": 0.6, "cute": 0.6, "soft": 0.5}),
    "play_tent": dict(tags=["toy", "focal_candidate"], tt={"kids": 0.8, "toys": 0.6}, mats={"canvas": ["fabric"]}),
    "ball_pit": dict(tags=["toy", "focal_candidate"], tt={"kids": 0.9, "toys": 0.7, "colorful": 0.5}),
    "laptop": dict(tags=["screen", "decor_small"], tt={"tech": 1.0, "study": 0.4}),
    "game_console": dict(tags=["screen", "decor_small"], tt={"gaming": 1.0, "tech": 0.5}),
    "speaker_tower": dict(tags=["music_item"], tt={"music": 0.8, "tech": 0.4}),
    "food_platter": dict(tags=["food", "decor_small"], tt={"kitchen": 0.6}),
    "fruit_bowl": dict(tags=["food", "decor_small"], tt={"kitchen": 0.6}),
    "tea_set": dict(tags=["kitchen_item", "decor_small"], tt={"kitchen": 0.6, "classic": 0.3}),
    "rubber_ducks": dict(tags=["toy", "decor_small"], tt={"bath": 0.8, "cute": 0.6, "toys": 0.4}),
    "sports_rack": dict(tags=["storage"], tt={"sports": 1.0}),
    "treadmill": dict(tags=["focal_candidate"], tt={"sports": 1.0, "tech": 0.3}),
    "sewing_machine": dict(tags=["decor_small"], tt={"crafts": 1.0, "vintage": 0.3}),
    "craft_cart": dict(tags=["storage"], tt={"crafts": 1.0, "art": 0.4}),
    "pottery_wheel": dict(tags=["focal_candidate"], tt={"crafts": 1.0, "art": 0.6}),
    "model_rocket": dict(tags=["toy", "decor_small"], tt={"space": 0.8, "toys": 0.5, "science": 0.3}),
    "snow_globe": dict(tags=["decor_small"], tt={"winter": 0.9, "holiday": 0.5, "glass": 0.3}, mats={"globe": ["glass"]}),
    "scarecrow": dict(tags=["focal_candidate"], tt={"autumn": 1.0, "rustic": 0.5, "halloween": 0.3}),
    "egg_basket": dict(tags=["decor_small"], tt={"spring": 1.0, "pastel": 0.6}),
    "pet_bed": dict(tags=["pet"], tt={"pets": 1.0, "soft": 0.5, "cozy": 0.3}),
    "fish_bowl": dict(tags=["pet", "decor_small"], tt={"pets": 0.8, "underwater": 0.6, "ocean": 0.4}, mats={"bowl": ["glass"]}),
    "cat_tower": dict(tags=["pet", "focal_candidate"], tt={"pets": 1.0, "cute": 0.4}),
    "dog_house": dict(tags=["pet", "focal_candidate"], tt={"pets": 1.0, "cute": 0.4}),
    "hamster_habitat": dict(tags=["pet"], tt={"pets": 1.0, "kids": 0.4, "cute": 0.4}),
    "pet_bowl": dict(tags=["pet"], tt={"pets": 0.8}),
    "patio_umbrella": dict(tags=["focal_candidate"], tt={"outdoor": 1.0, "summer": 0.6}, mats={"canopy": ["fabric"]}),
    "garden_gnome": dict(tags=["decor_small"], tt={"garden": 0.8, "outdoor": 0.6, "cute": 0.5}),
    "bird_bath": dict(tags=[], tt={"garden": 0.9, "outdoor": 0.6, "stone": 0.4}, mats={"bowl": ["stone", "marble", "metal"]}),
    "wind_chimes": dict(tags=[], tt={"outdoor": 0.6, "zen": 0.4, "music": 0.3}),
    "pot_rack": dict(tags=["appliance"], tt={"kitchen": 1.0, "metal": 0.4}),
    "spice_rack": dict(tags=["shelf"], tt={"kitchen": 1.0}),
    "dish_rack": dict(tags=["kitchen_item"], tt={"kitchen": 0.9}),
    "towel_rack": dict(tags=["bath"], tt={"bath": 1.0, "soft": 0.3}),
    "laundry_basket": dict(tags=["storage"], tt={"bath": 0.5, "soft": 0.3}),
    "bbq_grill": dict(tags=["appliance", "focal_candidate"], tt={"outdoor": 1.0, "kitchen": 0.6, "summer": 0.5}),
    "hot_tub": dict(tags=["bath", "focal_candidate"], tt={"bath": 1.0, "outdoor": 0.6, "luxury": 0.4}, mats={"water": ["glass"]}),
    "stairs": dict(tags=["structure", "focal_candidate"], tt={"wood": 0.4}),
    "half_wall": dict(tags=["structure", "table_surface"], tt={}, mounts=m_top),
    "balustrade": dict(tags=["structure"], tt={"classic": 0.5, "stone": 0.4}),
    "pillar_round": dict(tags=["structure"], tt={"classic": 0.5, "stone": 0.5}),
    "arch_round": dict(tags=["structure", "focal_candidate"], tt={"classic": 0.4}),
    "pergola": dict(tags=["structure", "focal_candidate"], tt={"outdoor": 1.0, "garden": 0.8, "wood": 0.4}, fixed_pal={"vines": "#5E9B4A"}),
    "step_platform": dict(tags=["structure"], tt={}),
    "fence_picket": dict(tags=["structure"], tt={"garden": 0.7, "outdoor": 0.6, "rustic": 0.3}),
    "trellis": dict(tags=["structure", "plant"], tt={"garden": 0.9, "plants": 0.6, "outdoor": 0.4}, fixed_pal={"vines": "#5E9B4A"}),
    "bookshelf_builtin": dict(tags=["storage", "shelf", "focal_candidate"], tt={"books": 1.0, "study": 0.5}, mounts=m_shelves),
    "cubby_shelf": dict(tags=["storage", "table_surface"], tt={"kids": 0.3}, mounts=m_top),
    "locker": dict(tags=["storage"], tt={"sports": 0.5, "metal": 0.5}),
    "window_seat": dict(tags=["seat", "focal_candidate"], tt={"cozy": 0.7, "soft": 0.6, "books": 0.3}, mounts=m_sofa),
    "lounge_chair": dict(tags=["seat"], tt={"summer": 0.6, "outdoor": 0.5}, mounts=m_seat),
    "deck_chair": dict(tags=["seat"], tt={"outdoor": 0.7, "wood": 0.5, "rustic": 0.3}, mounts=m_seat),
    "daybed": dict(tags=["bed", "seat", "focal_candidate"], tt={"sleep": 0.8, "soft": 0.5}, mounts=m_bed),
    "loft_bed": dict(tags=["bed", "desk", "focal_candidate"], tt={"sleep": 1.0, "study": 0.5, "kids": 0.3}, mounts=m_bed),
    "console_table": dict(tags=["table_surface"], tt={"classic": 0.3}, mounts=m_top),
    "nesting_tables": dict(tags=["table_surface"], tt={"modern": 0.4}, mounts=m_top_one),
    "bar_cart": dict(tags=["table_surface"], tt={"luxury": 0.3, "kitchen": 0.4}, mounts=m_top_one),
    "picnic_table": dict(tags=["table_surface", "seat", "focal_candidate"], tt={"outdoor": 0.9, "garden": 0.5, "wood": 0.4}, mounts=m_top),
    "rug_shape": dict(tags=["rug"], tt={"rug": 1.0, "cute": 0.4}),
    "rug_oval": dict(tags=["rug"], tt={"rug": 1.0, "soft": 0.3}),
}

DEFAULT_TAGS = {"seating": ["seat"], "beds": ["bed", "focal_candidate"], "tables": ["table_surface"], "storage": ["storage"],
                "rugs": ["rug"], "wall_decor": ["wall_art"], "plants": ["plant"], "textiles": ["curtain"],
                "kitchen_bath": ["appliance"], "structure": ["structure"], "props": []}
GLASSY = {"glass", "lens", "dome", "jar", "globe", "bowl", "water"}


def _w3_families() -> dict[str, dict]:
    out = {}
    for line in W3_TABLE.strip().splitlines():
        key, cat, w, d, h, surf, slots, light, _note = line.split("|")
        meta = W3_META.get(key, {})
        sl = [tuple(s.split(":")) for s in slots.split()]
        surfaces = [s for s in surf.split() if s != "mount"]
        tags = list(meta["tags"]) if "tags" in meta else list(DEFAULT_TAGS.get(cat, []))
        lt = None
        if light == "1":
            if "tags" not in meta:
                kind = ("lamp_ceiling" if "ceiling" in surfaces else "lamp_wall" if surfaces == ["wall"] or "wall" in surfaces
                        else "lamp_small" if float(h) <= 2.5 else "lamp_floor")
                tags = ["light", kind]
            lt = L(meta.get("kind", "point"), 1.2, 14, meta.get("shadows", False))
        mats = {s: (["glass", "plastic"] if s in GLASSY else list(ROLE_MATS[r])) for s, r in sl}
        mats.update(meta.get("mats", {}))
        fam = fam2(cat, (float(w), float(d)), float(h), _note_noun(key), sl, tags, dict(meta.get("tt", {})),
                   mats=mats, mounts=meta.get("mounts", m_none))
        fam["surf"] = surfaces
        if lt:
            fam["light"] = lt
        if meta.get("fixed_pal"):
            fam["fixed_pal"] = meta["fixed_pal"]
        fam["fb"] = key
        out[key] = fam
    return out


def _note_noun(key: str) -> str:
    return NOUNS.get(key, key.replace("_", " ").title())


NOUNS = {
    "track_light": "Track Light", "wall_washer": "Wall Washer", "fairy_curtain": "Fairy Light Curtain", "star_projector": "Star Projector",
    "moon_lamp": "Moon Lamp", "mushroom_lamp": "Mushroom Lamp", "neon_shape": "Neon Shape", "pendant_dome": "Dome Pendant",
    "lantern_hanging": "Hanging Lantern", "desk_lamp_arm": "Desk Lamp", "globe_lamp": "Globe Lamp", "candle_jar": "Jar Candle",
    "torch_stand": "Torch Stand", "led_panel": "LED Panel", "tripod_lamp": "Tripod Lamp", "tiki_torch": "Tiki Torch",
    "rope_light": "Rope Light", "lightbox_sign": "Lightbox Sign", "ceiling_fan": "Ceiling Fan", "jellyfish_lamp": "Jellyfish Lamp",
    "fire_pit": "Fire Pit", "garden_light": "Path Light", "blinds_roller": "Roller Blind", "blinds_venetian": "Venetian Blind",
    "curtain_cafe": "Café Curtain", "valance": "Valance", "curtain_beaded": "Bead Curtain", "drape_swag": "Swag Drapes",
    "shutters": "Shutters", "sill_planter": "Windowsill Planter", "wall_planter": "Wall Planter", "planter_box": "Planter Box",
    "curio_shelf": "Curio Shelf", "map_wall": "Wall Map", "mirror_round": "Round Mirror", "mirror_arched": "Arched Mirror",
    "mirror_sunburst": "Sunburst Mirror", "plate_wall": "Plate Wall", "mask_wall": "Wall Mask", "pennant_banner": "Pennant Bunting",
    "clock_cuckoo": "Cuckoo Clock", "wall_hooks": "Hook Rail", "gallery_grid": "Gallery Wall", "wall_sword": "Display Sword",
    "shield_crest": "Crest Shield", "corkboard": "Corkboard", "chalkboard": "Chalkboard", "record_display": "Record Wall",
    "macrame_hanger": "Macramé Hanging", "porthole_mirror": "Porthole Mirror", "skateboard_wall": "Skateboard Rack",
    "stocking_set": "Stocking Set", "wreath": "Wreath", "clock_digital": "Alarm Clock", "board_games": "Board Game Stack",
    "chess_set": "Chess Set", "harp": "Harp", "keyboard_synth": "Keyboard", "microphone_stand": "Microphone",
    "toy_train_set": "Toy Train Set", "teddy_giant": "Giant Teddy", "play_tent": "Play Tent", "ball_pit": "Ball Pit",
    "laptop": "Laptop", "game_console": "Game Console", "speaker_tower": "Speaker", "food_platter": "Snack Platter",
    "fruit_bowl": "Fruit Bowl", "tea_set": "Tea Set", "rubber_ducks": "Rubber Ducks", "sports_rack": "Sports Rack",
    "treadmill": "Treadmill", "sewing_machine": "Sewing Machine", "craft_cart": "Craft Cart", "pottery_wheel": "Pottery Wheel",
    "model_rocket": "Model Rocket", "snow_globe": "Snow Globe", "scarecrow": "Scarecrow", "egg_basket": "Egg Basket",
    "pet_bed": "Pet Bed", "fish_bowl": "Fish Bowl", "cat_tower": "Cat Tower", "dog_house": "Dog House",
    "hamster_habitat": "Hamster Habitat", "pet_bowl": "Pet Bowl", "patio_umbrella": "Patio Umbrella", "garden_gnome": "Garden Gnome",
    "bird_bath": "Bird Bath", "wind_chimes": "Wind Chimes", "pot_rack": "Pot Rack", "spice_rack": "Spice Rack",
    "dish_rack": "Dish Rack", "towel_rack": "Towel Rail", "laundry_basket": "Laundry Basket", "bbq_grill": "Grill",
    "hot_tub": "Hot Tub", "stairs": "Staircase", "half_wall": "Half Wall", "balustrade": "Balustrade", "pillar_round": "Round Pillar",
    "arch_round": "Round Arch", "pergola": "Pergola", "step_platform": "Step Platform", "fence_picket": "Picket Fence",
    "trellis": "Trellis", "bookshelf_builtin": "Built-in Bookcase", "cubby_shelf": "Cubby Shelf", "locker": "Locker",
    "window_seat": "Window Seat", "lounge_chair": "Sun Lounger", "deck_chair": "Deck Chair", "daybed": "Daybed",
    "loft_bed": "Loft Bed", "console_table": "Console Table", "nesting_tables": "Nesting Tables", "bar_cart": "Tea Cart",
    "picnic_table": "Picnic Table", "rug_shape": "Shaped Rug", "rug_oval": "Oval Rug", "spotlight": "Spotlight",
}

W3_FAMILIES = _w3_families()
for _k in W3_FAMILIES:
    assert _k not in FAMILIES, _k
FAMILIES.update(W3_FAMILIES)
FLAME_FAMILIES |= {"candle_jar", "torch_stand", "tiki_torch", "fire_pit"}

# Wave-3 items: family -> "flavor[:Name][+tag=w,tag=w][!]" entries (! = always free).
W3_ITEMS: dict[str, str] = {
    "track_light": "modern, industrial, art:Gallery Track Light, cafe",
    "spotlight": "modern:Studio Spotlight, music:Stage Spotlight, villain:Searchlight",
    "wall_washer": "modern, luxury, scifi",
    "fairy_curtain": "cozy:Fairy Light Curtain!, winter:Icicle Light Curtain, fairy:Firefly Curtain, valentine",
    "star_projector": "space:Galaxy Projector!, kids:Starry Night Projector, lunar:Moonbeam Projector",
    "moon_lamp": "lunar:Full Moon Lamp!, kids:Sleepy Moon Lamp, space:Crater Moon Lamp, fantasy",
    "mushroom_lamp": "fairy:Toadstool Lamp!, nature:Forest Mushroom Lamp, kids, spooky:Glowcap Lamp",
    "neon_shape": "neon:Neon Heart, eighties:Neon Palm, kids:Neon Cloud, disco:Neon Star, cafe:Neon Coffee Cup, space:Neon Planet",
    "pendant_dome": "modern, industrial, boho:Rattan Dome Pendant, cottage, jungle",
    "lantern_hanging": "japanese:Hanging Paper Lantern, rustic, medieval:Iron Hanging Lantern, pirate, patio",
    "desk_lamp_arm": "office!, modern, crafts, robot",
    "globe_lamp": "modern, lunar:Moon Globe Lamp, candy, minimal",
    "candle_jar": "cozy!, autumn:Spiced Jar Candle, winter:Pine Jar Candle, boho, valentine, spooky",
    "torch_stand": "medieval:Castle Brazier!, gothic, fantasy",
    "led_panel": "scifi, neon, robot, eighties",
    "tripod_lamp": "modern, boho, art:Studio Tripod Lamp",
    "tiki_torch": "beach:Tiki Torch!, jungle, patio",
    "rope_light": "neon, patio, disco",
    "lightbox_sign": "cafe:Menu Lightbox, music:Showtime Lightbox, kids",
    "ceiling_fan": "beach:Palm Leaf Fan, modern, rustic, boho",
    "jellyfish_lamp": "ocean:Jellyfish Lamp!, fairy, neon",
    "fire_pit": "patio:Patio Fire Pit!, rustic:Camp Fire Pit, beach",
    "garden_light": "patio!, spring, fairy",
    "blinds_roller": "minimal!, modern, office, beach",
    "blinds_venetian": "office, modern, eighties, classic",
    "curtain_cafe": "classic:Gingham Café Curtain!, cottage, cafe, spring",
    "valance": "classic, cottage, luxury, kids",
    "curtain_beaded": "boho!, seventies, disco, jungle",
    "drape_swag": "luxury, gothic, classic, valentine",
    "shutters": "cottage, beach, classic, rustic",
    "sill_planter": "cottage!, spring, japanese, desert, boho",
    "wall_planter": "boho!, modern, jungle, minimal",
    "planter_box": "patio!, spring, desert, jungle, garden_party",
    "curio_shelf": "arcane:Curiosity Cabinet!, classic, spooky, pirate, brass",
    "map_wall": "pirate:Treasure Map!, classic:World Map, space:Star Map, fantasy:Realm Map",
    "mirror_round": "modern!, boho, minimal, yacht",
    "mirror_arched": "classic, luxury, gothic, cottage",
    "mirror_sunburst": "luxury, seventies, boho, desert",
    "plate_wall": "cottage!, classic, desert, cafe",
    "mask_wall": "jungle, spooky:Masquerade Mask, art, fantasy",
    "pennant_banner": "kids:Party Bunting!, sports:Team Pennants, beach, rainbow, valentine",
    "clock_cuckoo": "rustic:Cuckoo Clock!, classic, fairy, brass",
    "wall_hooks": "rustic!, modern, cottage, kids",
    "gallery_grid": "art!, modern, classic, kids, boho",
    "wall_sword": "medieval:Knight's Display Sword!, fantasy, pirate:Cutlass Plaque",
    "shield_crest": "medieval!, fantasy, gothic, sports:Team Crest",
    "corkboard": "office!, kids, crafts, study_hall",
    "chalkboard": "kids!, cafe:Café Specials Board, classic, crafts",
    "record_display": "music!, seventies, jazz, eighties",
    "macrame_hanger": "boho!, seventies, beach",
    "porthole_mirror": "ocean!, pirate, yacht, scifi",
    "skateboard_wall": "sports, eighties, beach, rainbow",
    "stocking_set": "winter:Holiday Stockings!, candy, rustic",
    "wreath": "winter:Holiday Wreath!, autumn:Harvest Wreath, spring:Blossom Wreath, halloween:Spooky Wreath",
    "clock_digital": "modern, eighties, kids, robot",
    "board_games": "kids!, classic, cozy, eighties",
    "chess_set": "classic!, gothic, fantasy, modern",
    "harp": "fantasy!, classic, fairy",
    "keyboard_synth": "eighties!, music, neon",
    "microphone_stand": "music!, jazz, disco",
    "toy_train_set": "kids!, winter:Holiday Train Set, classic",
    "teddy_giant": "kids!, valentine, winter, candy",
    "play_tent": "kids!, space:Rocket Play Tent, fairy:Fairy Play Tent, pirate",
    "ball_pit": "kids!, rainbow, candy",
    "laptop": "office!, modern, scifi, villain",
    "game_console": "eighties!, neon, kids, space",
    "speaker_tower": "music!, disco, eighties, neon",
    "food_platter": "kitchen_party!, bakery:Pastry Platter, classic:Tea Sandwiches, beach:Fruit Platter",
    "fruit_bowl": "kitchen_party!, modern, beach, rustic",
    "tea_set": "classic!, japanese:Matcha Set, cottage, fairy, luxury",
    "rubber_ducks": "kids!, ocean, rainbow",
    "sports_rack": "sports!, kids, beach",
    "treadmill": "sports!, modern, robot",
    "sewing_machine": "crafts!, cottage, classic",
    "craft_cart": "crafts!, kids, rainbow",
    "pottery_wheel": "crafts!, boho, desert",
    "model_rocket": "space!, kids, robot",
    "snow_globe": "winter!, candy, fairy, ice",
    "scarecrow": "autumn!, halloween, rustic",
    "egg_basket": "spring!, rainbow, candy",
    "pet_bed": "pets!, cozy, luxury, boho, kids, modern",
    "fish_bowl": "pets!, ocean, kids, fairy",
    "cat_tower": "pets!, modern, boho, candy",
    "dog_house": "pets!, rustic, kids, modern",
    "hamster_habitat": "pets!, kids, rainbow",
    "pet_bowl": "pets!, modern, kids",
    "patio_umbrella": "patio!, beach, jungle, cafe",
    "garden_gnome": "patio!, fairy, spring, winter",
    "bird_bath": "patio!, classic, cottage",
    "wind_chimes": "patio!, japanese, boho, beach",
    "pot_rack": "rustic!, modern, cottage",
    "spice_rack": "rustic!, modern, cottage, kitchen_party",
    "dish_rack": "modern!, cottage, cafe",
    "towel_rack": "modern!, classic, luxury, beach",
    "laundry_basket": "cozy!, boho, kids",
    "bbq_grill": "patio!, rustic, modern",
    "hot_tub": "patio, luxury, modern, ice",
    "stairs": "modern!, rustic, classic, industrial, castle_stone",
    "half_wall": "modern!, rustic, classic, castle_stone",
    "balustrade": "classic!, luxury, gothic, patio",
    "pillar_round": "classic!, luxury, fantasy, castle_stone",
    "arch_round": "classic!, cottage, jungle, castle_stone",
    "pergola": "patio!, spring, cottage, beach",
    "step_platform": "modern!, japanese, rustic",
    "fence_picket": "patio!, cottage, spring",
    "trellis": "patio!, spring, cottage, fairy",
    "bookshelf_builtin": "cozy!, classic, arcane, modern, gothic",
    "cubby_shelf": "kids!, modern, crafts, rainbow",
    "locker": "sports!, office, eighties, rainbow",
    "window_seat": "cozy!, cottage, classic, boho, modern",
    "lounge_chair": "patio!, beach, luxury, yacht",
    "deck_chair": "patio!, beach, rustic, rainbow",
    "daybed": "boho!, luxury, cottage, modern",
    "loft_bed": "kids!, modern, space, crafts",
    "console_table": "classic!, modern, boho, luxury",
    "nesting_tables": "modern!, seventies, boho, luxury",
    "bar_cart": "luxury!, cafe:Tea Trolley, seventies, yacht",
    "picnic_table": "patio!, rustic, spring, kids",
    "rug_shape": "kids:Star Rug!, valentine:Heart Rug, lunar:Cloud Rug, rainbow:Rainbow Rug, pets:Paw Print Rug, space:Planet Rug",
    "rug_oval": "classic!, cottage, boho, luxury, modern, jungle",
    # more flavours on wave-1/2 families
    "sofa": "boho:Boho Daybed Sofa, cottage:Cottage Loveseat, pets:Pet-Friendly Sofa, rainbow:Rainbow Modular Sofa, patio:Patio Sofa",
    "armchair": "boho:Rattan Peacock Chair, cottage:Cottage Wingback, lunar:Moonlit Reading Chair",
    "chair": "patio:Bistro Chair, boho:Woven Chair, crafts:Craft Stool Chair",
    "bed": "boho:Boho Low Bed, cottage:Cottage Iron Bed, lunar:Moonlit Cloud Bed, pets:Pet Pile Bed",
    "table": "boho:Boho Coffee Table, cottage:Cottage Kitchen Table, crafts:Craft Table, patio:Patio Dining Table",
    "bookshelf": "boho:Ladder Shelf, cottage, brass:Clockwork Bookshelf",
    "plant_pot": "boho:Trailing Pothos!, jungle:Monstera Pot, cottage:Herb Trio",
    "plant_tall": "jungle:Bird of Paradise!, boho:Pampas Vase, patio:Potted Bay Tree",
    "hanging_plant": "boho:Macramé Plant Hanger, jungle:Hanging Vines, cottage",
    "flower_vase": "cottage:Wildflower Jar!, boho:Dried Flower Vase, patio",
    "pillow": "boho:Tassel Pillow, cottage:Ruffle Pillow, pets:Paw Pillow, rainbow:Rainbow Pillow, lunar:Moon Pillow",
    "throw": "boho:Fringe Throw, cottage:Patchwork Quilt, lunar:Starry Throw",
    "curtain": "cottage:Cottage Floral Curtains, boho:Boho Gauze Curtains, lunar:Midnight Curtains, rainbow:Rainbow Curtains",
    "floor_cushion": "boho:Boho Floor Cushion!, jungle, lunar",
    "rug_rect": "boho:Boho Kilim Runner, cottage:Rag Rug, patio:Outdoor Rug!, pets:Pet Mat",
    "rug_round": "boho:Jute Braided Rug, lunar:Moon Phase Rug, rainbow:Rainbow Round Rug",
    "string_lights": "patio:Patio Bulb Lights!, boho:Pom-Pom Lights, lunar:Star String Lights",
    "table_lamp": "boho:Rattan Table Lamp, cottage:Cottage Table Lamp, brass:Edison Lamp",
    "floor_lamp": "boho:Boho Floor Lamp, brass:Clockwork Floor Lamp",
    "sconce": "brass:Gearwork Sconce, cottage:Cottage Sconce",
    "wall_shelf": "boho:Boho Plant Shelf, cottage:Teacup Shelf, pets:Cat Climbing Shelf",
    "frame": "boho:Boho Print, cottage:Botanical Print, pets:Pet Portrait, lunar:Moon Phases Print",
    "clock_wall": "brass:Clockwork Wall Clock, boho, pets:Cat Tail Clock",
    "counter": "cottage:Cottage Counter, patio:Outdoor Kitchen Counter",
    "desk": "crafts:Craft Desk, cottage:Cottage Writing Desk, brass:Inventor's Desk",
    "dresser": "boho:Boho Dresser, cottage:Painted Dresser",
    "bench": "patio:Garden Bench!, boho:Boho Bench",
    "telescope": "brass:Brass Orrery Telescope, lunar:Moonwatch Telescope",
    "globe": "brass:Clockwork Globe, lunar:Moon Globe",
    "crystal": "ice:Ice Crystal Cluster, lunar:Moonstone Cluster",
    "column": "ice:Ice Column, jungle:Vine Column",
    "arch": "ice:Ice Archway, jungle:Jungle Ruin Arch",
}

# kitchen_party, garden_party, study_hall and castle_stone are item-only flavours
FLAVORS.update({
    "kitchen_party": dict(adj="Party", pal=pal("#E8875A", "#FFF1DE", "#5FAF6A", "#5A3B28", "#FFFFFF", "#FFD58A"),
                          tags={"kitchen": 0.8, "festive": 0.4, "colorful": 0.3}),
    "garden_party": dict(adj="Garden", pal=pal("#6FA05A", "#F4E9D4", "#E8789A", "#3E4A2E", "#FFFBF2", "#FFE5A0"),
                         tags={"garden": 1.0, "floral": 0.5, "outdoor": 0.4}),
    "study_hall": dict(adj="Study", pal=pal("#7A5A3A", "#E8DCC4", "#3E6FB0", "#3A2E24", "#FAF5EA", "#FFE2A8"),
                       tags={"study": 1.0, "books": 0.4, "classic": 0.3}),
    "castle_stone": dict(adj="Castle", pal=pal("#9A9488", "#C9C0AC", "#7A2E35", "#4A4238", "#E3DCCB", "#FFAA55"),
                         tags={"medieval": 0.9, "stone": 0.8, "fantasy": 0.3}),
})


def _w3_rows() -> list[tuple[str, str, dict]]:
    rows = []
    for fam, spec in W3_ITEMS.items():
        for entry in [e.strip() for e in spec.split(",")]:
            free = entry.endswith("!")
            entry = entry.rstrip("!")
            flavor, _, name = entry.partition(":")
            fl = FLAVORS[flavor]
            ov: dict = {"name": name or f"{fl['adj']} {FAMILIES[fam]['noun']}"}
            if free:
                ov["free"] = True
            rows.append((fam, flavor, ov))
    return rows


ITEMS += _w3_rows()
# theme-fit free items requested by the wave-3 theme linter (thin required tags)
ITEMS += [
    it("stool", "classic", "Chrome Diner Stool", {"chrome": 0.9, "retro": 0.8, "kitchen": 0.5}, free=True, id="stool_chrome_diner"),
    it("coffee_machine", "classic", "Chrome Milkshake Mixer", {"chrome": 0.9, "retro": 0.7}, free=True, id="coffee_machine_milkshake"),
    it("coffee_machine", "space", "Astro Espresso Pod", {"coffee": 1.0, "space": 0.6}, free=True),
    it("coffee_machine", "pets", "Cat Café Latte Machine", {"coffee": 1.0}, free=True),
]

VARIANTS += [
    ("pet_bed_pets", "royal", "Pawsome Pet Bed (Royal)", "luxury", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("cat_tower_pets", "pastel", "Pawsome Cat Tower (Pastel)", "candy", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("moon_lamp_lunar", "golden", "Full Moon Lamp (Golden)", "luxury", {"type": "gamepass", "passKey": "vip"}),
    ("neon_shape_neon", "sunset", "Neon Heart (Sunset)", "eighties", {"type": "product_pack", "packKey": "arcade_night"}),
    ("daybed_boho", "sage", "Boho Daybed (Sage)", "nature", {"type": "product_pack", "packKey": "reading_nook"}),
    ("window_seat_cozy", "velvet", "Cozy Window Seat (Velvet)", "jazz", {"type": "product_pack", "packKey": "velvet_lounge"}),
    ("hot_tub_patio", "lagoon", "Patio Hot Tub (Lagoon)", "ocean", {"type": "product_pack", "packKey": "spa_day"}),
    ("pergola_patio", "blossom", "Patio Pergola (Blossom)", "spring", {"type": "product_pack", "packKey": "greenhouse"}),
    ("play_tent_kids", "dino", "Playful Play Tent (Dino)", "nature", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("star_projector_space", "aurora", "Galaxy Projector (Aurora)", "ice", {"type": "gamepass", "passKey": "vip"}),
    ("lounge_chair_patio", "sunset", "Patio Sun Lounger (Sunset)", "eighties", {"type": "product_pack", "packKey": "spa_day"}),
    ("fairy_curtain_cozy", "rose", "Fairy Light Curtain (Rose)", "valentine", {"type": "product_pack", "packKey": "dreamy_bedroom"}),
    ("bookshelf_builtin_cozy", "walnut", "Cozy Built-in Bookcase (Walnut)", "gothic", {"type": "product_pack", "packKey": "reading_nook"}),
    ("chess_set_classic", "marble", "Classic Chess Set (Marble)", "minimal", {"type": "gamepass", "passKey": "vip"}),
]

# --------------------------------------------------------------------------- wave-3 browse metadata
# subcategory -> families (every family must appear exactly once)
SUBCATEGORIES: dict[str, tuple[str, list[str]]] = {
    "sofas": ("Sofas and loveseats", ["sofa"]),
    "armchairs": ("Armchairs, thrones and statement chairs", ["armchair", "egg_chair", "villain_chair", "throne"]),
    "chairs": ("Dining, desk and deck chairs", ["chair", "deck_chair"]),
    "stools_poufs": ("Stools, poufs and ottomans", ["stool", "pouf", "ottoman", "ottoman_round"]),
    "benches": ("Benches and window seats", ["bench", "window_seat"]),
    "lounge_seats": ("Bean bags, hammocks, swings and loungers", ["bean_bag", "hammock", "swing_chair", "lounge_chair"]),
    "beds": ("Beds and daybeds", ["bed", "canopy_bed", "daybed"]),
    "kids_beds": ("Bunks, nooks and loft beds", ["bunk_bed", "crib_nook", "loft_bed"]),
    "desks": ("Desks", ["desk", "gaming_desk"]),
    "dining_tables": ("Dining and picnic tables", ["table", "picnic_table"]),
    "side_tables": ("Side, console and coffee tables", ["table_round", "nesting_tables", "console_table", "bar_cart", "hologram_table"]),
    "bookshelves": ("Bookshelves and cubbies", ["bookshelf", "bookshelf_builtin", "cubby_shelf"]),
    "dressers": ("Dressers, wardrobes and lockers", ["dresser", "nightstand", "wardrobe", "locker"]),
    "chests": ("Chests and crates", ["chest", "crate", "toy_chest", "treasure_chest"]),
    "display_cases": ("Display cases", ["potion_shelf", "trophy_case"]),
    "floor_lamps": ("Floor lamps, torches and spotlights", ["floor_lamp", "tripod_lamp", "torch_stand", "spotlight", "tiki_torch", "garden_light"]),
    "table_lamps": ("Table and novelty lamps", ["table_lamp", "lava_lamp", "desk_lamp_arm", "globe_lamp", "moon_lamp", "mushroom_lamp", "star_projector"]),
    "ceiling_lights": ("Pendants, chandeliers and fans", ["ceiling_lamp", "chandelier", "paper_lantern", "pendant_cluster", "pendant_dome",
                                                         "lantern_hanging", "track_light", "ceiling_fan", "jellyfish_lamp", "disco_ball"]),
    "wall_lights": ("Sconces, strips and panels", ["sconce", "light_strip", "wall_washer", "led_panel", "rope_light"]),
    "neon_signs": ("Neon and lightbox signs", ["neon_sign", "neon_arch", "neon_shape", "lightbox_sign"]),
    "string_lights": ("String and curtain lights", ["string_lights", "fairy_curtain"]),
    "candles": ("Candles and lanterns", ["candle", "candle_cluster", "candelabra", "lantern", "candle_jar"]),
    "fireplaces": ("Fireplaces and fire pits", ["fireplace", "fire_pit"]),
    "rugs": ("Rectangular and oval rugs", ["rug_rect", "rug_oval"]),
    "round_rugs": ("Round and shaped rugs", ["rug_round", "rug_shape"]),
    "mirrors": ("Mirrors", ["mirror", "mirror_round", "mirror_arched", "mirror_sunburst", "porthole_mirror"]),
    "wall_art": ("Paintings, posters, maps and plaques", ["frame", "poster", "gallery_grid", "map_wall", "mask_wall", "plate_wall",
                                                         "record_display", "skateboard_wall", "ship_wheel", "monitor_wall", "shield_crest", "wall_sword"]),
    "clocks": ("Clocks", ["clock_wall", "clock_cuckoo", "clock_tall", "clock_digital"]),
    "banners": ("Tapestries, bunting and wreaths", ["tapestry", "pennant_banner", "macrame_hanger", "wreath", "stocking_set"]),
    "wall_shelves": ("Wall shelves, hooks and pegboards", ["wall_shelf", "wall_shelf_floating", "curio_shelf", "wall_hooks", "pegboard"]),
    "boards": ("Cork and chalk boards", ["corkboard", "chalkboard"]),
    "shutters": ("Shutters", ["shutters"]),
    "curtains_blinds": ("Curtains, blinds and valances", ["curtain", "blinds_roller", "blinds_venetian", "curtain_cafe", "valance",
                                                         "curtain_beaded", "drape_swag"]),
    "potted_plants": ("Small potted plants and vases", ["plant_pot", "cactus", "bonsai", "terrarium", "flower_vase"]),
    "tall_plants": ("Tall plants and trees", ["plant_tall", "tree_indoor", "tree_cone", "holiday_tree"]),
    "hanging_plants": ("Hanging and wall plants", ["hanging_plant", "wall_planter"]),
    "planters": ("Windowsill and outdoor planters", ["sill_planter", "planter_box"]),
    "aquatic_plants": ("Coral and sea plants", ["coral"]),
    "pillows_cushions": ("Pillows and floor cushions", ["pillow", "floor_cushion"]),
    "throws": ("Throws and quilts", ["throw"]),
    "kitchen": ("Counters and appliances", ["counter", "kitchen_island", "fridge", "stove", "bbq_grill"]),
    "kitchenware": ("Coffee, racks and bakery cases", ["coffee_machine", "pot_rack", "spice_rack", "dish_rack", "bakery_display"]),
    "bath": ("Tubs, showers, sinks and towels", ["sink", "bathtub", "clawfoot_tub", "shower_glass", "vanity", "towel_rack", "laundry_basket", "hot_tub"]),
    "books_games": ("Books and board games", ["books", "board_games", "chess_set", "magazine_rack"]),
    "music": ("Instruments and audio", ["guitar", "guitar_stand", "piano", "drum_kit", "jukebox", "record_player", "harp", "keyboard_synth",
                                       "microphone_stand", "speaker_tower"]),
    "tech_gaming": ("Screens, consoles and arcades", ["computer", "console", "control_console", "server_rack", "arcade", "arcade_cabinet",
                                                     "pinball", "tv_retro", "laptop", "game_console", "robot_buddy"]),
    "toys": ("Toys and plushies", ["toy_blocks", "plush", "rocking_horse", "dollhouse", "toy_train_set", "teddy_giant", "play_tent",
                                  "ball_pit", "snowman_plush", "rubber_ducks"]),
    "food": ("Food and tea", ["cake_stand", "food_platter", "fruit_bowl", "tea_set", "ice_cream_cart"]),
    "sports": ("Sports and fitness", ["ball", "dumbbell", "trophy", "sports_rack", "treadmill", "surfboard"]),
    "hobby": ("Hobbies, crafts and science", ["easel", "sewing_machine", "craft_cart", "pottery_wheel", "model_rocket", "telescope", "globe"]),
    "curios": ("Curios and oddities", ["crystal", "crystal_ball", "bones", "cauldron", "sculpture_abstract", "bird_cage", "aquarium",
                                      "coat_rack", "umbrella_stand"]),
    "seasonal_decor": ("Seasonal decorations", ["pumpkin", "pumpkin_stack", "gift", "snowman", "snow_globe", "scarecrow", "egg_basket", "tombstone"]),
    "pets": ("Pet beds, bowls and homes", ["pet_bed", "fish_bowl", "cat_tower", "dog_house", "hamster_habitat", "pet_bowl"]),
    "outdoor": ("Patio and garden pieces", ["patio_umbrella", "garden_gnome", "bird_bath", "wind_chimes", "fountain"]),
    "columns": ("Columns and pillars", ["column", "pillar_round", "pipe_column"]),
    "arches": ("Arches", ["arch", "arch_round"]),
    "dividers": ("Dividers, half walls, fences and trellises", ["partition", "room_divider", "half_wall", "fence_picket", "trellis"]),
    "platforms_stairs": ("Platforms and stairs", ["platform", "step_platform", "stairs"]),
    "railings": ("Railings and balustrades", ["railing", "balustrade"]),
    "beams": ("Beams and pergolas", ["beam", "pergola"]),
}
SUBCAT_OF = {f: s for s, (_d, fams) in SUBCATEGORIES.items() for f in fams}

# browse styles (inventory filter chips) per flavour
STYLES: dict[str, str] = {
    "cozy": "warm, snug and soft", "rustic": "farmhouse and cabin", "modern": "clean and sleek", "minimal": "calm and simple",
    "classic": "traditional and timeless", "vintage": "antique and retro-old", "retro": "50s to 80s revival", "luxury": "rich and glam",
    "fantasy": "magic and fairy tale", "scifi": "space and future tech", "spooky": "eerie and gothic", "playful": "kids, toys and bright colour",
    "nature": "plants, wood and garden", "coastal": "beach and ocean", "japanese": "zen and Japanese", "industrial": "metal and pipes",
    "seasonal": "holidays and seasons", "whimsical": "sweet, cute and quirky", "boho": "bohemian and layered", "outdoor": "patio and terrace",
}
FLAVOR_STYLES: dict[str, list[str]] = {
    "cozy": ["cozy"], "rustic": ["rustic", "cozy"], "fantasy": ["fantasy"], "arcane": ["fantasy"], "scifi": ["scifi", "modern"],
    "neon": ["scifi", "retro"], "modern": ["modern"], "minimal": ["minimal", "modern"], "luxury": ["luxury"], "spooky": ["spooky"],
    "gothic": ["spooky", "luxury"], "nature": ["nature", "rustic"], "kids": ["playful"], "seventies": ["retro"], "eighties": ["retro", "playful"],
    "classic": ["classic"], "beach": ["coastal"], "ocean": ["coastal"], "japanese": ["japanese", "minimal"], "industrial": ["industrial"],
    "winter": ["seasonal", "cozy"], "autumn": ["seasonal", "cozy"], "spring": ["seasonal", "nature"], "bakery": ["whimsical"],
    "villain": ["scifi", "spooky"], "office": ["modern"], "space": ["scifi"], "pirate": ["fantasy", "coastal"], "medieval": ["fantasy", "classic"],
    "halloween": ["seasonal", "spooky"], "sports": ["playful"], "music": ["retro"], "art": ["playful", "modern"], "fairy": ["fantasy", "whimsical"],
    "disco": ["retro"], "robot": ["scifi", "playful"], "cafe": ["cozy", "vintage"], "desert": ["boho", "rustic"], "valentine": ["whimsical", "seasonal"],
    "jazz": ["luxury", "retro"], "yacht": ["luxury", "coastal"], "candy": ["whimsical", "playful"], "boho": ["boho"], "patio": ["outdoor"],
    "pets": ["whimsical", "cozy"], "crafts": ["playful"], "cottage": ["vintage", "cozy"], "brass": ["industrial", "vintage"],
    "rainbow": ["playful"], "ice": ["seasonal", "fantasy"], "jungle": ["nature"], "lunar": ["whimsical", "cozy"],
    "kitchen_party": ["cozy"], "garden_party": ["nature", "outdoor"], "study_hall": ["classic"], "castle_stone": ["fantasy", "classic"],
}
STYLE_FROM_TAG = {"vintage": "vintage", "retro": "retro", "outdoor": "outdoor", "boho": "boho", "japanese": "japanese", "luxury": "luxury"}

SUBCAT_SYNONYMS: dict[str, list[str]] = {
    "sofas": ["couch", "settee", "loveseat"], "armchairs": ["chair", "recliner", "seat"], "chairs": ["seat", "dining chair"],
    "stools_poufs": ["footstool", "seat", "hassock"], "benches": ["seat", "bench"], "lounge_seats": ["chill", "lounger", "seat"],
    "beds": ["bed", "sleep", "mattress"], "kids_beds": ["bunk", "bed", "sleep"], "desks": ["workstation", "table", "study"],
    "dining_tables": ["table", "dining", "kitchen table"], "side_tables": ["end table", "coffee table", "nightstand"],
    "bookshelves": ["bookcase", "shelves", "library"], "dressers": ["drawers", "cabinet", "closet"], "chests": ["trunk", "box", "storage"],
    "display_cases": ["cabinet", "showcase", "shelf"], "floor_lamps": ["lamp", "light", "standing lamp"],
    "table_lamps": ["lamp", "light", "night light"], "ceiling_lights": ["pendant", "light", "ceiling lamp"],
    "wall_lights": ["sconce", "light", "wall lamp"], "neon_signs": ["neon", "sign", "glow"], "string_lights": ["fairy lights", "bulbs", "lights"],
    "candles": ["candle", "flame", "lantern"], "fireplaces": ["hearth", "fire", "fireplace"], "rugs": ["carpet", "mat", "runner"],
    "round_rugs": ["carpet", "mat", "rug"], "mirrors": ["looking glass", "mirror"], "wall_art": ["painting", "picture", "art"],
    "clocks": ["clock", "time", "watch"], "banners": ["hanging", "flag", "banner"], "wall_shelves": ["shelf", "ledge", "rack"],
    "boards": ["noticeboard", "memo", "board"], "shutters": ["window", "louvre", "shutter"],
    "curtains_blinds": ["drapes", "window", "blind"], "potted_plants": ["plant", "houseplant", "pot"], "tall_plants": ["tree", "plant", "palm"],
    "hanging_plants": ["plant", "vine", "hanging"], "planters": ["window box", "plant", "flower box"], "aquatic_plants": ["coral", "reef", "sea"],
    "pillows_cushions": ["cushion", "pillow", "throw pillow"], "throws": ["blanket", "quilt", "throw"], "kitchen": ["kitchen", "appliance", "cook"],
    "kitchenware": ["kitchen", "coffee", "rack"], "bath": ["bathroom", "wash", "spa"], "books_games": ["books", "games", "reading"],
    "music": ["instrument", "music", "band"], "tech_gaming": ["computer", "screen", "games"], "toys": ["toy", "play", "kids"],
    "food": ["snack", "treat", "food"], "sports": ["gym", "sport", "fitness"], "hobby": ["hobby", "craft", "science"],
    "curios": ["decor", "ornament", "oddity"], "seasonal_decor": ["holiday", "decoration", "festive"], "pets": ["pet", "cat", "dog"],
    "outdoor": ["garden", "patio", "yard"], "columns": ["pillar", "column", "post"], "arches": ["arch", "doorway", "archway"],
    "dividers": ["screen", "wall", "partition"], "platforms_stairs": ["stairs", "steps", "stage"], "railings": ["rail", "banister", "railing"],
    "beams": ["beam", "rafter", "pergola"],
}
FLAVOR_SYNONYMS: dict[str, list[str]] = {
    "spooky": ["haunted", "creepy"], "gothic": ["vampire", "dark"], "fantasy": ["magic", "enchanted"], "arcane": ["wizard", "magic"],
    "scifi": ["future", "space"], "space": ["galaxy", "stars"], "kids": ["children", "playroom"], "beach": ["seaside", "surf"],
    "ocean": ["sea", "nautical"], "winter": ["christmas", "snow"], "halloween": ["pumpkin", "trick or treat"], "seventies": ["70s", "groovy"],
    "eighties": ["80s", "synthwave"], "japanese": ["zen", "tatami"], "luxury": ["fancy", "glam"], "villain": ["evil", "lair"],
    "pirate": ["ship", "treasure"], "medieval": ["castle", "knight"], "neon": ["cyberpunk", "glow"], "bakery": ["cake", "sweet"],
    "candy": ["sweet", "sugar"], "fairy": ["fairytale", "pixie"], "disco": ["dance", "roller"], "robot": ["robot", "droid"],
    "cafe": ["coffee", "café"], "boho": ["bohemian", "rattan"], "patio": ["outdoor", "terrace"], "pets": ["pet", "paw"],
    "lunar": ["moon", "night"], "jungle": ["tropical", "rainforest"], "ice": ["frozen", "frost"], "cottage": ["cottagecore", "farmhouse"],
    "brass": ["steampunk", "clockwork"], "rainbow": ["rainbow", "bright"], "valentine": ["heart", "love"], "jazz": ["lounge", "velvet"],
}

# Named sets. Each flavour's items are interleaved across categories and dealt
# into its collections in order, 8 per set at most (min 4). Items beyond that
# have no collection.
COLLECTIONS: dict[str, list[str]] = {
    "cozy": ["Hearthside Hug", "Rainy Sunday"], "rustic": ["Log Cabin Lodge", "Barn Loft"], "fantasy": ["Enchanted Keep"],
    "arcane": ["Moonlight Library"], "scifi": ["Orbital Habitat", "Starfleet Quarters"], "neon": ["Neon Nights", "Cyber Den"],
    "modern": ["Urban Loft", "Gallery White", "Clean Lines"], "minimal": ["Quiet Room"], "luxury": ["Gilded Salon", "Velvet Penthouse"],
    "spooky": ["Haunted Hollow", "Creaky Manor"], "gothic": ["Midnight Cathedral"], "nature": ["Mossy Woodland"],
    "kids": ["Playroom Pals", "Sleepover Club"], "seventies": ["Groovy Pad", "Shag Lounge"], "eighties": ["Arcade Weekend", "Synthwave"],
    "classic": ["Heirloom Parlour", "Grand Library"], "beach": ["Surf Shack", "Sandy Toes"], "ocean": ["Coral Reef"],
    "japanese": ["Tea House"], "industrial": ["Factory Loft"], "winter": ["Holiday Hearth", "Snow Day"], "autumn": ["Harvest Moon"],
    "spring": ["Blossom Garden"], "bakery": ["Sugar Bakery"], "villain": ["Evil Lair HQ"], "office": ["Nine to Five"],
    "space": ["Cosmic Voyage"], "pirate": ["Pirate Cove"], "medieval": ["Knight's Hall"], "fairy": ["Fairy Ring", "Toadstool Village"],
    "disco": ["Roller Disco"], "robot": ["Robot Workshop"], "cafe": ["Corner Café", "Espresso Bar"], "desert": ["Desert Sun"],
    "valentine": ["Sweetheart"], "jazz": ["Velvet Jazz Club"], "yacht": ["Yacht Club"], "candy": ["Gumdrop Land"],
    "boho": ["Boho Bungalow", "Rattan Retreat"], "patio": ["Rooftop Terrace", "Backyard Bash"], "pets": ["Pet Paradise"],
    "crafts": ["Craft Corner"], "cottage": ["Cottagecore"], "brass": ["Clockwork Workshop"], "rainbow": ["Rainbow Bright"],
    "lunar": ["Moonbeam Dreams"], "jungle": ["Jungle Canopy"], "castle_stone": ["Castle Keep"],
}
CATEGORY_ORDER = ["seating", "tables", "lighting", "rugs", "beds", "storage", "wall_decor", "plants", "textiles", "kitchen_bath", "props", "structure"]


def annotate(items: list[dict], meta: dict[str, tuple[str, int]]) -> None:
    """Adds subcategory, styles, searchTerms, collection and addedIn to every item."""
    by_id = {it["id"]: it for it in items}
    for it in items:
        flavor, wave = meta[it["id"]]
        base = by_id[it["variantOf"]] if "variantOf" in it else it
        bflavor = meta[base["id"]][0]
        sub = SUBCAT_OF[it["family"]]
        styles = list(FLAVOR_STYLES[bflavor])
        for tag, style in STYLE_FROM_TAG.items():
            if base["themeTags"].get(tag, 0) >= 0.5 and style not in styles:
                styles.append(style)
        terms: list[str] = []
        for t in SUBCAT_SYNONYMS[sub] + FLAVOR_SYNONYMS.get(bflavor, []):
            if t not in terms and t not in it["name"].lower():
                terms.append(t)
        it["subcategory"] = sub
        it["styles"] = styles[:3]
        it["searchTerms"] = terms[:6]
        it["addedIn"] = wave
    # collections: non-variant items of a flavour, interleaved by category
    by_flavor: dict[str, list[dict]] = {}
    for it in items:
        if "variantOf" not in it:
            by_flavor.setdefault(meta[it["id"]][0], []).append(it)
    for flavor, names in COLLECTIONS.items():
        pool = sorted(by_flavor.get(flavor, []), key=lambda i: (CATEGORY_ORDER.index(i["category"]), i["id"]))
        buckets: dict[str, list[dict]] = {}
        for i in pool:
            buckets.setdefault(i["category"], []).append(i)
        order: list[dict] = []
        while any(buckets.values()):
            for cat in CATEGORY_ORDER:
                if buckets.get(cat):
                    order.append(buckets[cat].pop(0))
        size = min(8, len(order) // len(names))
        if size < 4:
            raise SystemExit(f"collection(s) {names}: flavour {flavor} has only {len(order)} items")
        for n, name in enumerate(names):
            for i in order[n * size:(n + 1) * size]:
                i["collection"] = name


MOUNTABLE_TAGS = {"lamp_small", "book", "decor_small", "plant_small", "candle", "food", "screen", "pillow", "throw", "plush", "kitchen_item"}
FIELD_ORDER = ["id", "name", "family", "category", "footprint", "height", "surfaces", "rotations", "clearance",
               "colorSlots", "defaultColors", "materialOptions", "mountPoints", "tags", "themeTags", "light",
               "rarity", "unlock", "cost", "variantOf", "subcategory", "styles", "searchTerms", "collection",
               "addedIn", "asset"]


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


def wave_of(index: int, w1: int, w2: int) -> int:
    return 1 if index < w1 else 2 if index < w2 else 3


def generate() -> list[dict]:
    items: list[dict] = [ordered(copy.deepcopy(x)) for x in LEGACY]
    meta: dict[str, tuple[str, int]] = {x["id"]: ("cozy", 1) for x in LEGACY}  # id -> (flavour, wave)
    seen_family: dict[str, int] = {}
    for n, (fam_key, flavor, ov) in enumerate(ITEMS):
        idx = seen_family.get(fam_key, 0)
        seen_family[fam_key] = idx + 1
        it = build_item(fam_key, flavor, ov, idx)
        meta[it["id"]] = (flavor, wave_of(n, N_ITEMS_W1, N_ITEMS_W2))
        items.append(it)
    ensure_free_coverage(items)
    by_id = {it["id"]: it for it in items}
    for n, (base_id, suffix, name, flavor, unlock) in enumerate(VARIANTS):
        base = by_id[base_id]
        if base["unlock"]["type"] not in ("free", "coins", "level"):
            raise SystemExit(f"variant base {base_id} not earnable")
        v = build_variant(base, suffix, name, flavor, unlock)
        meta[v["id"]] = (meta[base_id][0], wave_of(n, N_VARIANTS_W1, N_VARIANTS_W2))
        items.append(v)
    annotate(items, meta)
    return [ordered(it) for it in items]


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


FAMILIES_LUAU = ROOT / "src" / "shared" / "Catalog" / "Procedural" / "Families.luau"


def check_slot_contract(items: list[dict]) -> list[str]:
    """Art's slot contract: items using a fallback key carry exactly its colour slots and category."""
    if not FAMILIES_LUAU.exists():
        return []
    import re
    contract: dict[str, tuple[str, list[str]]] = {}
    lit: set[str] = set()
    for m in re.finditer(r'^F\.(\w+) = \{ cat = "(\w+)",.*?slots = (.*)$', FAMILIES_LUAU.read_text(), re.M):
        contract[m.group(1)] = (m.group(2), re.findall(r'\{ "(\w+)", "\w+" \}', m.group(3)))
        if "light = true" in m.group(3):
            lit.add(m.group(1))
    problems = []
    for it in items:
        key = it["asset"]["fallback"]
        if key not in contract:
            problems.append(f"{it['id']}: fallback {key} not in Families.luau")
            continue
        cat, slots = contract[key]
        if it["colorSlots"] != slots:
            problems.append(f"{it['id']}: colorSlots {it['colorSlots']} != contract {slots} for {key}")
        if it["category"] != cat:
            problems.append(f"{it['id']}: category {it['category']} != contract {cat} for {key}")
        if key in lit and cat != "lighting" and ("light" not in it or "light_source" not in it["tags"]):
            problems.append(f"{it['id']}: {key} is a light outside lighting: needs light and the light_source tag")
    return problems


def check_mountable(items: list[dict]) -> list[str]:
    """Every item that lists the "mount" surface must fit at least one mount point in the catalog."""
    points = [(mp_["accepts"], mp_.get("maxFootprint")) for it in items for mp_ in it["mountPoints"]]
    problems = []
    for it in items:
        if "mount" not in it["surfaces"]:
            continue
        w, d = it["footprint"]

        def fits(accepts: list[str], mf: list[float] | None) -> bool:
            if not any(t in accepts for t in it["tags"]):
                return False
            return mf is None or (w <= mf[0] and d <= mf[1]) or (d <= mf[0] and w <= mf[1])

        if not any(fits(a, mf) for a, mf in points):
            problems.append(f"{it['id']}: surface 'mount' but no mount point accepts its tags {it['tags']} at {w}x{d}")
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
    lines += ["", "## Subcategories (`ItemDef.subcategory`)", "",
              "Every item has exactly one subcategory, derived from its family.", "",
              "| Subcategory | Meaning | Families | Items |", "|---|---|---|---|"]
    for sub, (desc, fams) in SUBCATEGORIES.items():
        n = sum(1 for it in items if it["subcategory"] == sub)
        lines.append(f"| `{sub}` | {desc} | {', '.join(fams)} | {n} |")
    lines += ["", "## Styles (`ItemDef.styles`)", "",
              "One to three browse styles per item, from its flavour plus strong theme tags (for example vintage or boho at 0.5+).", "",
              "| Style | Meaning | Items |", "|---|---|---|"]
    for st, desc in STYLES.items():
        n = sum(1 for it in items if st in it["styles"])
        lines.append(f"| `{st}` | {desc} | {n} |")
    lines += ["", "## Search terms (`ItemDef.searchTerms`)", "",
              "Up to 6 synonyms per item: the subcategory's synonyms, then the flavour's (\"couch\" for sofas, \"haunted\" for",
              "spooky), minus words already in the item name.", ""]
    colls: dict[str, list[dict]] = {}
    for it in items:
        if it.get("collection"):
            colls.setdefault(it["collection"], []).append(it)
    lines += ["## Collections (`ItemDef.collection`)", "",
              f"{len(colls)} named sets of 4-8 items, each mixing categories in one flavour. Premium variants and items past a",
              "flavour's sets have no collection.", "", "| Collection | Items |", "|---|---|"]
    for name in sorted(colls):
        lines.append(f"| {name} | {', '.join(sorted(i['id'] for i in colls[name]))} |")
    waves: dict[int, int] = {}
    for it in items:
        waves[it["addedIn"]] = waves.get(it["addedIn"], 0) + 1
    lines += ["", "## Content drops (`ItemDef.addedIn`)", "",
              ", ".join(f"drop {w}: {n} items" for w, n in sorted(waves.items())) + "."]
    return "\n".join(lines) + "\n"


def main() -> int:
    check_only = "--check" in sys.argv
    items = generate()
    problems = check(items)
    problems += check_slot_contract(items)
    problems += check_mountable(items)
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
