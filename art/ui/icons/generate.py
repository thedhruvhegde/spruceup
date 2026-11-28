#!/usr/bin/env python3
"""Spruce Up monoline UI icon set.

Draws every icon on a 24-unit grid (Feather-style: 2-unit stroke, round caps
and joins, no fills except small dots) with 8x supersampling, then writes
white-on-transparent PNGs at 64 and 128 px to art/ui/icons/png/ (tinted in
game through ImageLabel.ImageColor3) and art/ui/icons/manifest.json.

The manifest lists every icon with assetId 0; a human uploads the PNGs and
fills the ids in data/ui.json "icons" (the runtime registry). Until then the
game shows each icon's text fallback ("glyph"), which is never an emoji.

Usage: python3 art/ui/icons/generate.py [--check]
  --check  fails if the PNGs/manifest are missing or out of date, or if the
           icon ids differ from data/ui.json "icons".
"""
import hashlib
import json
import math
import os
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(HERE, "png")
SIZES = (64, 128)
SS = 8  # supersampling factor
STROKE = 2.0  # in grid units (24-unit grid)
PAD = 1.0  # grid units of breathing room inside the 24 box


def P(*xy):
    return list(zip(xy[0::2], xy[1::2]))


# Primitives: ("l", pts) polyline, ("z", pts) closed polygon outline,
# ("c", cx, cy, r) circle, ("a", cx, cy, r, a0, a1) arc (degrees, 0 = east,
# clockwise), ("r", x0, y0, x1, y1, rad) rounded rect, ("d", x, y, r) filled dot.
ICONS = {
    # ---- actions / UI
    "check": [("l", P(5, 12.5, 10, 17.5, 19, 7))],
    "cross": [("l", P(6, 6, 18, 18)), ("l", P(18, 6, 6, 18))],
    "close": [("l", P(7, 7, 17, 17)), ("l", P(17, 7, 7, 17))],
    "plus": [("l", P(12, 5, 12, 19)), ("l", P(5, 12, 19, 12))],
    "minus": [("l", P(5, 12, 19, 12))],
    "more": [("d", 6, 12, 1.6), ("d", 12, 12, 1.6), ("d", 18, 12, 1.6)],
    "list": [("l", P(8, 6, 20, 6)), ("l", P(8, 12, 20, 12)), ("l", P(8, 18, 20, 18)),
             ("d", 4, 6, 1.2), ("d", 4, 12, 1.2), ("d", 4, 18, 1.2)],
    "grid": [("r", 4, 4, 10.5, 10.5, 1.5), ("r", 13.5, 4, 20, 10.5, 1.5),
             ("r", 4, 13.5, 10.5, 20, 1.5), ("r", 13.5, 13.5, 20, 20, 1.5)],
    "sort": [("l", P(8, 4, 8, 20)), ("l", P(4, 8, 8, 4, 12, 8)),
             ("l", P(16, 4, 16, 20)), ("l", P(12, 16, 16, 20, 20, 16))],
    "filter": [("l", P(4, 7, 20, 7)), ("l", P(7, 12, 17, 12)), ("l", P(10, 17, 14, 17))],
    "search": [("c", 10.5, 10.5, 6), ("l", P(15, 15, 20, 20))],
    "settings": [("c", 12, 12, 3)] + [("l", [(12 + 6.5 * math.cos(math.radians(a)), 12 + 6.5 * math.sin(math.radians(a))),
                                              (12 + 9 * math.cos(math.radians(a)), 12 + 9 * math.sin(math.radians(a)))])
                                      for a in range(0, 360, 45)] + [("c", 12, 12, 6.5)],
    "undo": [("l", P(9, 5, 4, 10, 9, 15)), ("l", P(4, 10, 15, 10)), ("a", 15, 14.5, 4.5, -90, 90),
             ("l", P(15, 19, 10, 19))],
    "redo": [("l", P(15, 5, 20, 10, 15, 15)), ("l", P(20, 10, 9, 10)), ("a", 9, 14.5, 4.5, 90, 270),
             ("l", P(9, 19, 14, 19))],
    "rotate": [("a", 12, 12, 7.5, -60, 230), ("l", P(18.5, 3.5, 15.8, 5.6, 18.6, 8.6))],
    "rotate_ccw": [("a", 12, 12, 7.5, -50, 240), ("l", P(5.5, 3.5, 8.2, 5.6, 5.4, 8.6))],
    "move": [("l", P(12, 3, 12, 21)), ("l", P(3, 12, 21, 12)), ("l", P(9, 6, 12, 3, 15, 6)),
             ("l", P(9, 18, 12, 21, 15, 18)), ("l", P(6, 9, 3, 12, 6, 15)), ("l", P(18, 9, 21, 12, 18, 15))],
    "copy": [("r", 9, 9, 20, 20, 2), ("l", P(5, 15, 4, 15, 4, 4, 15, 4, 15, 5))],
    "paste": [("r", 5, 5, 19, 21, 2), ("r", 9, 3, 15, 7, 1)],
    "trash": [("l", P(4, 6, 20, 6)), ("l", P(9, 6, 9, 3.5, 15, 3.5, 15, 6)),
              ("l", P(6, 6, 7, 20.5, 17, 20.5, 18, 6)), ("l", P(10, 10, 10, 17)), ("l", P(14, 10, 14, 17))],
    "duplicate": [("r", 8, 8, 20, 20, 2), ("l", P(14, 11, 14, 17)), ("l", P(11, 14, 17, 14)),
                  ("l", P(4, 16, 4, 4, 16, 4))],
    "palette": [("a", 12, 12, 8.5, 20, 340), ("l", P(20, 15, 16, 15)), ("d", 8, 9, 1.3), ("d", 12, 7, 1.3),
                ("d", 16, 9, 1.3), ("d", 8, 14, 1.3)],
    "wand": [("l", P(4, 20, 15, 9)), ("l", P(17, 3, 17, 7)), ("l", P(15, 5, 19, 5)), ("l", P(20, 10, 20, 12)),
             ("l", P(19, 11, 21, 11)), ("l", P(9, 4, 9, 6)), ("l", P(8, 5, 10, 5))],
    "brush": [("l", P(20, 4, 11, 13)), ("l", P(11, 13, 9, 13)), ("a", 8, 16.5, 3.5, -40, 140),
              ("l", P(5.3, 18.8, 4, 20, 7, 20))],
    "swap": [("l", P(4, 8, 20, 8)), ("l", P(16, 4, 20, 8, 16, 12)), ("l", P(20, 16, 4, 16)),
             ("l", P(8, 12, 4, 16, 8, 20))],
    "target": [("c", 12, 12, 8.5), ("c", 12, 12, 4.5), ("d", 12, 12, 1.3)],
    "lock": [("r", 5, 11, 19, 20.5, 2), ("a", 12, 8, 4.5, 180, 360), ("l", P(7.5, 11, 7.5, 8)),
             ("l", P(16.5, 11, 16.5, 8)), ("l", P(12, 14.5, 12, 17))],
    "heart": [("l", P(12, 20, 4.5, 12.5)), ("a", 8.25, 8.75, 4.25, 135, 315), ("a", 15.75, 8.75, 4.25, 225, 405),
              ("l", P(19.5, 12.5, 12, 20))],
    "star": [("z", [(12 + (8.5 if i % 2 == 0 else 3.8) * math.cos(math.radians(-90 + 36 * i)),
                     12.6 + (8.5 if i % 2 == 0 else 3.8) * math.sin(math.radians(-90 + 36 * i))) for i in range(10)])],
    "camera": [("r", 3, 7, 21, 19, 2), ("l", P(8, 7, 9.5, 4.5, 14.5, 4.5, 16, 7)), ("c", 12, 13, 3.5)],
    "eye": [("a", 12, 18, 11, 215, 325), ("a", 12, 6, 11, 35, 145), ("c", 12, 12, 3)],
    "eye_off": [("a", 12, 18, 11, 215, 325), ("a", 12, 6, 11, 35, 145), ("l", P(4, 4, 20, 20))],
    "flag": [("l", P(5, 21, 5, 4)), ("l", P(5, 4, 18, 4, 15, 8.5, 18, 13, 5, 13))],
    "info": [("c", 12, 12, 9), ("l", P(12, 11, 12, 16.5)), ("d", 12, 7.8, 1.3)],
    "warn": [("z", P(12, 3.5, 21, 19.5, 3, 19.5)), ("l", P(12, 9.5, 12, 13.5)), ("d", 12, 16.5, 1.2)],
    "back": [("l", P(15, 5, 8, 12, 15, 19))],
    "next": [("l", P(9, 5, 16, 12, 9, 19))],
    "up": [("l", P(5, 15, 12, 8, 19, 15))],
    "down": [("l", P(5, 9, 12, 16, 19, 9))],
    "home": [("l", P(3.5, 11, 12, 4, 20.5, 11)), ("l", P(6, 9, 6, 20, 18, 20, 18, 9)), ("l", P(10, 20, 10, 14, 14, 14, 14, 20))],
    "trophy": [("l", P(7, 4, 17, 4, 17, 10)), ("a", 12, 10, 5, 0, 180), ("l", P(7, 10, 7, 4)),
               ("a", 5, 8, 2.5, 90, 270), ("a", 19, 8, 2.5, -90, 90), ("l", P(12, 15, 12, 19)), ("l", P(8, 20, 16, 20))],
    "crown": [("l", P(4, 18, 3.5, 7, 8.5, 11, 12, 5, 15.5, 11, 20.5, 7, 20, 18, 4, 18))],
    "timer": [("c", 12, 13.5, 7.5), ("l", P(12, 13.5, 12, 9.5)), ("l", P(10, 3, 14, 3)), ("l", P(18.5, 6.5, 20, 5))],
    "hotbar": [("r", 3, 8, 21, 16, 2), ("l", P(9, 8, 9, 16)), ("l", P(15, 8, 15, 16))],
    "folder": [("l", P(3, 7, 3, 19, 21, 19, 21, 9, 11.5, 9, 9.5, 6, 3, 6, 3, 7))],
    "sparkle": [("l", P(12, 3, 13.7, 10.3, 21, 12, 13.7, 13.7, 12, 21, 10.3, 13.7, 3, 12, 10.3, 10.3, 12, 3))],
    "coin": [("c", 12, 12, 8.5), ("c", 12, 12, 5)],
    "bulb": [("a", 12, 9.5, 6, 140, 400), ("l", P(7.4, 13.3, 9, 16, 15, 16, 16.6, 13.3)), ("l", P(9.5, 19, 14.5, 19)),
             ("l", P(10.5, 21.5, 13.5, 21.5))],
    "dropper": [("l", P(19, 5, 15.5, 8.5)), ("a", 18, 6, 2.5, 0, 360), ("l", P(15, 7, 7, 15, 5, 19, 9, 17, 17, 9))],
    "spray": [("r", 6, 10, 14, 21, 2), ("l", P(8, 10, 8, 6, 12, 6, 12, 10)), ("d", 17, 6, 1), ("d", 20, 4, 1),
              ("d", 20, 8, 1), ("d", 18, 10, 1)],
    "line": [("l", P(5, 19, 19, 5)), ("d", 5, 19, 1.8), ("d", 19, 5, 1.8)],
    "rect": [("r", 4, 6, 20, 18, 1)],
    "ellipse": [("c", 12, 12, 8)],
    "fill": [("z", P(4, 11, 11, 4, 18, 11, 11, 18)), ("l", P(19, 14, 20.5, 17)), ("a", 19.5, 17.5, 1.5, 0, 180)],
    "stamp": [("l", P(9, 4, 15, 4, 14, 11, 10, 11, 9, 4)), ("r", 4, 11, 20, 16, 1.5), ("l", P(5, 20, 19, 20))],
    "eraser": [("l", P(9, 20, 4.5, 15.5, 14, 6, 20, 12, 12, 20, 20, 20)), ("l", P(8.5, 11.5, 14.5, 17.5))],
    "symmetry": [("l", P(12, 3, 12, 21)), ("z", P(9, 7, 9, 17, 4, 17)), ("z", P(15, 7, 15, 17, 20, 17))],
    "pipe": [("l", P(4, 9, 13, 9)), ("l", P(4, 15, 13, 15)), ("a", 13, 18, 9, -90, 0), ("a", 13, 18, 3, -90, 0),
             ("l", P(22, 18, 22, 21)), ("l", P(16, 18, 16, 21))],
    "window": [("r", 4, 3, 20, 21, 1.5), ("l", P(12, 3, 12, 21)), ("l", P(4, 12, 20, 12))],
    "wall": [("r", 3, 5, 21, 19, 1), ("l", P(3, 12, 21, 12)), ("l", P(9, 5, 9, 12)), ("l", P(15, 12, 15, 19))],
    "floor": [("z", P(12, 5, 21, 10, 12, 15, 3, 10)), ("l", P(3, 14, 12, 19, 21, 14))],
    "walk": [("c", 13, 4.5, 1.8), ("l", P(13, 8, 11, 14, 14, 17, 14, 21)), ("l", P(11, 14, 8, 21)),
             ("l", P(8, 11, 12.5, 8.5, 16, 12))],
    "map": [("l", P(3, 6, 9, 4, 15, 6, 21, 4, 21, 18, 15, 20, 9, 18, 3, 20, 3, 6)), ("l", P(9, 4, 9, 18)),
            ("l", P(15, 6, 15, 20))],
    "film": [("r", 3, 6, 21, 20, 2), ("l", P(3, 10, 21, 10)), ("l", P(3, 6, 6, 3, 21, 3, 21, 6)),
             ("l", P(9, 3, 7, 6)), ("l", P(15, 3, 13, 6))],
    "orbit": [("c", 12, 12, 3), ("a", 12, 12, 8.5, 200, 520)],
    "corner": [("l", P(5, 19, 5, 5, 19, 5)), ("l", P(5, 5, 14, 14)), ("l", P(9, 14, 14, 14, 14, 9))],
    "sun": [("c", 12, 12, 4)] + [("l", [(12 + 6.5 * math.cos(math.radians(a)), 12 + 6.5 * math.sin(math.radians(a))),
                                         (12 + 8.8 * math.cos(math.radians(a)), 12 + 8.8 * math.sin(math.radians(a)))])
                                 for a in range(0, 360, 45)],
    "moon": [("a", 12, 12, 8.5, 40, 320), ("a", 21, 12, 6.0, 114.6, 245.4)],
    "music": [("l", P(9, 17, 9, 5, 20, 3, 20, 15)), ("c", 6.5, 17.5, 2.5), ("c", 17.5, 15.5, 2.5)],
    "smile": [("c", 12, 12, 9), ("a", 12, 12, 5, 20, 160), ("d", 9, 9.5, 1.1), ("d", 15, 9.5, 1.1)],
    "people": [("c", 8.5, 8, 3), ("a", 8.5, 20, 6, 180, 360), ("c", 16.5, 9, 2.5), ("l", P(15, 14.4, 21, 17, 21, 20))],
    "card": [("r", 6, 3, 18, 21, 2), ("z", P(12, 8.5, 15, 12, 12, 15.5, 9, 12))],
    "bolt": [("l", P(13, 3, 5, 13.5, 11.5, 13.5, 10.5, 21, 19, 10.5, 12.5, 10.5, 13, 3))],
    "cycle": [("a", 12, 12, 7.5, 200, 340), ("l", P(17.5, 5, 19, 9.5, 14.5, 10)),
              ("a", 12, 12, 7.5, 20, 160), ("l", P(6.5, 19, 5, 14.5, 9.5, 14))],
    "medal": [("c", 12, 15, 5.5), ("l", P(8, 10.5, 5, 3, 9.5, 3, 12, 9.5)), ("l", P(16, 10.5, 19, 3, 14.5, 3, 12, 9.5))],
    "clock": [("c", 12, 12, 9), ("l", P(12, 7, 12, 12, 15.5, 14))],
    "save": [("l", P(5, 3, 16, 3, 21, 8, 21, 21, 3, 21, 3, 3, 5, 3)), ("r", 7, 3, 15, 8, 0.5), ("r", 7, 13, 17, 21, 1)],
    "share": [("c", 18, 5.5, 2.5), ("c", 6, 12, 2.5), ("c", 18, 18.5, 2.5), ("l", P(8.2, 10.8, 15.8, 6.7)),
              ("l", P(8.2, 13.2, 15.8, 17.3))],
    "pin": [("l", P(9, 3, 15, 3)), ("l", P(10, 3, 10, 9, 7, 13, 17, 13, 14, 9, 14, 3)), ("l", P(12, 13, 12, 21))],
    "shuffle": [("l", P(3, 7, 7, 7, 15, 17, 21, 17)), ("l", P(3, 17, 7, 17, 9.5, 14)), ("l", P(13.5, 10, 15, 7, 21, 7)),
                ("l", P(18, 4, 21, 7, 18, 10)), ("l", P(18, 14, 21, 17, 18, 20))],
    # ---- catalogue categories
    "seating": [("l", P(6, 3, 6, 21)), ("l", P(6, 12, 18, 12, 18, 21)), ("l", P(6, 12, 6, 9, 16, 9, 16, 12))],
    "bed": [("l", P(3, 6, 3, 19)), ("l", P(3, 14, 21, 14, 21, 19)), ("r", 5, 10, 10, 14, 1.5), ("l", P(10, 12, 21, 12, 21, 14))],
    "table": [("l", P(3, 8, 21, 8)), ("l", P(6, 8, 6, 20)), ("l", P(18, 8, 18, 20)), ("l", P(6, 13, 18, 13))],
    "storage": [("r", 5, 3, 19, 21, 1.5), ("l", P(5, 12, 19, 12)), ("l", P(10.5, 7.5, 13.5, 7.5)), ("l", P(10.5, 16.5, 13.5, 16.5))],
    "rug": [("r", 4, 6, 20, 18, 1.5), ("r", 7.5, 9.5, 16.5, 14.5, 0.5), ("l", P(2, 8, 2, 16)), ("l", P(22, 8, 22, 16))],
    "frame": [("r", 4, 4, 20, 20, 1.5), ("l", P(7, 17, 11, 12, 14, 15, 15.5, 13.5, 17, 17)), ("c", 15.5, 8.5, 1.5)],
    "plant": [("l", P(8, 15, 9, 21, 15, 21, 16, 15, 8, 15)), ("l", P(12, 15, 12, 9)),
              ("a", 9, 9, 3, 180, 360), ("l", P(6, 9, 12, 9)), ("a", 15, 8, 3, 180, 360), ("l", P(12, 8, 18, 8))],
    "yarn": [("c", 12, 12, 8.5), ("a", 4, 12, 10, -45, 45), ("a", 20, 12, 10, 135, 225), ("l", P(5, 7, 19, 7))],
    "bath": [("l", P(3, 12, 21, 12)), ("l", P(4, 12, 5, 17, 19, 17, 20, 12)), ("l", P(7, 17, 6, 20)), ("l", P(17, 17, 18, 20)),
             ("l", P(6, 12, 6, 5, 9.5, 5))],
    "toy": [("r", 4, 9, 20, 20, 2), ("l", P(4, 13, 20, 13)), ("a", 12, 9, 4, 180, 360)],
    "brick": [("r", 3, 5, 21, 19, 1), ("l", P(3, 9.7, 21, 9.7)), ("l", P(3, 14.3, 21, 14.3)),
              ("l", P(12, 5, 12, 9.7)), ("l", P(7.5, 9.7, 7.5, 14.3)), ("l", P(16.5, 9.7, 16.5, 14.3)), ("l", P(12, 14.3, 12, 19))],
}

# Text fallbacks while assetId == 0: simple Unicode shapes only (never
# letters, never emoji). "badge" icons draw their shape in a neutral circle
# so small category/tool marks still read as icons.
FALLBACK = {
    "check": "✓", "cross": "✗", "close": "✕", "plus": "+", "minus": "−", "more": "⋯", "list": "☰",
    "grid": "▦", "sort": "↕", "filter": "≡", "search": "⌕", "settings": "✲", "undo": "↶", "redo": "↷",
    "rotate": "⟳", "rotate_ccw": "⟲", "move": "✥", "copy": "⧉", "paste": "▤", "trash": "✕", "duplicate": "⧉",
    "palette": "◐", "wand": "✦", "brush": "✐", "swap": "⇄", "target": "◎", "lock": "◘", "heart": "♥",
    "star": "★", "camera": "◉", "eye": "◉", "eye_off": "◌", "flag": "⚑", "info": "ⓘ", "warn": "△",
    "back": "‹", "next": "›", "up": "▲", "down": "▼", "home": "⌂", "trophy": "♔", "crown": "♛",
    "timer": "◷", "hotbar": "▭", "folder": "▱", "sparkle": "✦", "coin": "¢", "bulb": "✺", "dropper": "◍",
    "spray": "⁂", "line": "╱", "rect": "▭", "ellipse": "◯", "fill": "◕", "stamp": "★", "eraser": "⌫",
    "symmetry": "⇋", "pipe": "┗", "window": "▦", "wall": "▥", "floor": "▱", "walk": "⇢", "map": "◰",
    "film": "▶", "orbit": "◎", "corner": "◸", "sun": "☼", "moon": "☾", "music": "♪", "smile": "☻",
    "people": "⚇", "card": "◆", "bolt": "ϟ", "cycle": "⟳", "medal": "●", "clock": "◷", "save": "▣",
    "share": "⇪", "pin": "⊥", "shuffle": "⤨",
    "seating": "▙", "bed": "▬", "table": "┳", "storage": "▤", "rug": "◫", "frame": "▣", "plant": "♣",
    "yarn": "✿", "bath": "◒", "toy": "◆", "brick": "▩",
}
BADGE = {"seating", "bed", "table", "storage", "rug", "frame", "plant", "yarn", "bath", "toy", "brick",
         "brush", "lock", "bulb", "dropper", "spray", "fill", "eraser", "walk", "map", "trophy", "people", "info", "warn"}


def _pt(p, s):
    return ((p[0]) * s, (p[1]) * s)


def _arc_pts(cx, cy, r, a0, a1, steps=None):
    span = a1 - a0
    n = steps or max(8, int(abs(span) / 6))
    return [(cx + r * math.cos(math.radians(a0 + span * i / n)), cy + r * math.sin(math.radians(a0 + span * i / n)))
            for i in range(n + 1)]


def _poly(draw, pts, s, w, closed=False):
    pts = list(pts)
    if closed:
        pts = pts + [pts[0]]
    px = [_pt(p, s) for p in pts]
    for a, b in zip(px, px[1:]):
        draw.line([a, b], fill=255, width=int(round(w)))
    r = w / 2
    for (x, y) in px:
        draw.ellipse([x - r, y - r, x + r, y + r], fill=255)


def render(spec, size):
    big = size * SS
    # map the 24 grid (with PAD) onto the canvas
    s = big / (24 + 2 * PAD)
    off = PAD
    img = Image.new("L", (big, big), 0)
    d = ImageDraw.Draw(img)
    w = STROKE * s

    def T(pts):
        return [(x + off, y + off) for (x, y) in pts]

    for prim in spec:
        kind = prim[0]
        if kind == "l":
            _poly(d, T(prim[1]), s, w)
        elif kind == "z":
            _poly(d, T(prim[1]), s, w, closed=True)
        elif kind == "c":
            _, cx, cy, r = prim
            _poly(d, T(_arc_pts(cx, cy, r, 0, 360, 96)), s, w)
        elif kind == "a":
            _, cx, cy, r, a0, a1 = prim
            _poly(d, T(_arc_pts(cx, cy, r, a0, a1)), s, w)
        elif kind == "r":
            _, x0, y0, x1, y1, rad = prim
            rad = min(rad, (x1 - x0) / 2, (y1 - y0) / 2)
            pts = []
            for (cx, cy, a0) in ((x1 - rad, y0 + rad, -90), (x1 - rad, y1 - rad, 0), (x0 + rad, y1 - rad, 90),
                                 (x0 + rad, y0 + rad, 180)):
                pts += _arc_pts(cx, cy, rad, a0, a0 + 90, 8) if rad > 0 else [(cx, cy)]
            _poly(d, T(pts), s, w, closed=True)
        elif kind == "d":
            _, cx, cy, r = prim
            (x, y) = _pt((cx + off, cy + off), s)
            rr = r * s
            d.ellipse([x - rr, y - rr, x + rr, y + rr], fill=255)
        else:
            raise ValueError(kind)
    alpha = img.resize((size, size), Image.LANCZOS)
    out = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    out.putalpha(alpha)
    return out


def build():
    os.makedirs(OUT, exist_ok=True)
    manifest = {"version": 1, "style": "monoline 2/24 stroke, round caps, white on transparent; tint with ImageColor3",
                "sizes": list(SIZES), "icons": {}}
    for name in sorted(ICONS):
        entry = {"assetId": 0, "glyph": FALLBACK[name], "badge": name in BADGE, "files": {}}
        for size in SIZES:
            img = render(ICONS[name], size)
            rel = f"png/{name}_{size}.png"
            img.save(os.path.join(HERE, rel), optimize=True)
            entry["files"][str(size)] = {"path": f"art/ui/icons/{rel}",
                                         "sha1": hashlib.sha1(img.tobytes()).hexdigest()}
        manifest["icons"][name] = entry
    with open(os.path.join(HERE, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=1, ensure_ascii=False)
        f.write("\n")
    return manifest


def check():
    problems = []
    try:
        with open(os.path.join(HERE, "manifest.json")) as f:
            manifest = json.load(f)
    except OSError:
        return ["manifest.json missing: run art/ui/icons/generate.py"]
    if sorted(manifest["icons"]) != sorted(ICONS):
        problems.append("manifest icon ids differ from the generator")
    for name, entry in manifest["icons"].items():
        if name not in ICONS:
            continue
        for size in SIZES:
            fe = entry["files"].get(str(size))
            path = os.path.join(ROOT, fe["path"]) if fe else None
            if not path or not os.path.exists(path):
                problems.append(f"{name}: {size}px PNG missing")
                continue
            if hashlib.sha1(render(ICONS[name], size).tobytes()).hexdigest() != fe["sha1"]:
                problems.append(f"{name}: {size}px PNG out of date")
    with open(os.path.join(ROOT, "data", "ui.json")) as f:
        ui = json.load(f)
    reg = ui.get("icons", {})
    if sorted(reg) != sorted(ICONS):
        missing = sorted(set(ICONS) - set(reg))
        extra = sorted(set(reg) - set(ICONS))
        problems.append(f"data/ui.json icons differ: missing {missing}, extra {extra}")
    return problems


if __name__ == "__main__":
    if "--check" in sys.argv:
        p = check()
        for line in p:
            print("icon check:", line)
        print(f"icons: {len(ICONS)} checked, {len(p)} problem(s)")
        sys.exit(1 if p else 0)
    m = build()
    print(f"wrote {len(m['icons'])} icons x {len(SIZES)} sizes to art/ui/icons/png/")
