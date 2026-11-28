"""Themed showcase renders: six furnished rooms built from catalog items.

Every item is the in-game procedural spec (art/out/shapes.json from
tools/art/shapes_export.luau) rebuilt part-for-part by render_shapes.py. The
room shell (floor, two walls, baseboards, a window) is simple preview
geometry, not a Rooms template.

    lune run tools/art/shapes_export.luau art/out/shapes.json
    <bpy-python> -W ignore tools/art/render_showcase.py art/out/shapes.json docs/art/showcase \
        [--rooms cabin,wizard] [--size 1024] [--samples 96]

Layout coordinates are Roblox studs in room space: x right, z back, y up; the
back wall is at z = +D/2 and the right wall at x = +W/2. `rot` is the
placement quarter turn (0: front faces -z; 1: front faces -x, back on the
right wall).
"""
from __future__ import annotations

import argparse
import json
import math
import os
import subprocess
import sys
from pathlib import Path

import bpy  # noqa: I001  (bpy must load before bmesh)
import bmesh
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import render_shapes as rs  # noqa: E402

WALL_H = 12.0

# ---------------------------------------------------------------- rooms
# entries: (item_id, mode, a, b, rot, y)
#   mode "f": floor at x=a, z=b          "fb": floor against back wall, x=a  (b unused)
#   "fr": floor against right wall, z=b  "wb": back wall at x=a, bottom y=b
#   "wr": right wall at z=a, bottom y=b  "c": ceiling at x=a, z=b
#   "on": on a surface at x=a, z=b, bottom y given
ROOMS: dict[str, dict] = {
    "cabin": dict(
        windows=[dict(wall="right", c=-2.5, sill=4.0, w=5, h=5.5, finish=dict(style="shuttered", glass="clear", frameColor="#F2EEE6", treatment="curtains", treatmentColor="#B5523B"))],
        title="Cozy cabin", W=24, D=20, wall="#EAD9BC", wall2="#A0703F", floor="#6B4A33", trim="#4A3222",
        planks=True, window="#BFE3F5", mood="day", sun="#FFE2B0",
        items=[
            ("rug_rect_cozy", "f", -1.0, 1.0, 0, 0),
            ("fireplace_rustic", "fb", -2.5, 0, 0, 0),
            ("candle_cluster", "on", -4.0, 9.0, 0, 5.0),
            ("plant_pot_cozy", "on", -1.0, 9.0, 0, 5.0),
            ("bookshelf_cozy", "fb", 3.5, 0, 0, 0),
            ("books_cozy", "on", 3.5, 9.0, 0, 6.5),
            ("floor_lamp_cozy", "fb", -7.0, 0, 0, 0),
            ("sofa_cozy", "fr", 0, 0.5, 1, 0, dict(patterns={"cushion": ("plaid", "#B5523B")})),
            ("pillow_cozy", "on", 9.6, 2.6, 1, 1.6),
            ("throw_cozy", "on", 9.6, -1.8, 1, 1.6),
            ("armchair_cozy", "f", -7.0, 4.0, 0, 0),
            ("table_round_cozy", "f", 2.5, 1.0, 0, 0),
            ("books_cozy", "on", 2.5, 1.0, 0, 2.25),
            ("plant_tall_nature", "f", 10.5, 8.5, 0, 0),
            ("string_lights_cozy", "wb", -2.5, 9.6, 0, 9.6),
            ("frame_classic", "wr", 0.5, 6.0, 1, 6.0),
            ("wall_shelf_rustic", "wb", 8.0, 5.0, 0, 5.0),
            ("crate_beach", "f", -10.5, 7.5, 0, 0),
        ],
    ),
    "wizard": dict(
        windows=[dict(wall="right", c=-2.5, sill=3.5, w=4.5, h=7, finish=dict(style="gothic", glass="stained", frameColor="#2A2A2E", tint="#7F5FD0", treatment="none"))],
        title="Wizard study", W=24, D=20, wall="#4A4F8C", wall2="#353A70", floor="#4A3428", trim="#22284A",
        planks=True, window="#7F8FE0", mood="dusk", sun="#B8C4FF",
        items=[
            ("rug_round_fairy", "f", 0.0, 1.0, 0, 0),
            ("bookshelf_arcane", "fb", -6.0, 0, 0, 0),
            ("bookshelf_arcane", "fb", -2.8, 0, 0, 0),
            ("tapestry_fairy", "wb", 2.5, 4.0, 0, 4.0),
            ("desk_arcane", "fb", 7.0, 0, 0, 0),
            ("table_lamp_arcane", "on", 8.6, 8.6, 0, 2.75),
            ("crystal_ball_arcane", "on", 6.0, 8.4, 0, 2.75),
            ("books_arcane", "on", 7.2, 8.9, 0, 2.75),
            ("chair_rustic", "f", 7.0, 6.2, 2, 0),
            ("potion_shelf_arcane", "fr", 0, 2.5, 1, 0),
            ("cauldron_arcane", "f", 0.5, 1.0, 0, 0),
            ("telescope_fairy", "f", 8.5, -3.0, 0, 0),
            ("globe_classic", "f", -9.0, 4.5, 0, 0),
            ("candelabra_gothic", "f", -10.3, 8.5, 0, 0),
            ("crystal_arcane", "f", 3.5, 4.0, 0, 0),
            ("floor_cushion_arcane", "f", -3.0, -1.5, 0, 0),
            ("chandelier_fairy", "c", 0.5, 1.0, 0, 0),
            ("books_arcane", "f", -6.5, 4.5, 1, 0),
        ],
    ),
    "space": dict(
        windows=[dict(wall="right", c=-2.5, sill=4.0, w=5, h=5, finish=dict(style="round", glass="smoked", frameColor="#C3CFD9", treatment="none"))],
        title="Space cabin", W=24, D=20, wall="#D9E2EA", wall2="#C3CFD9", floor="#3B4654", trim="#2A323D",
        planks=False, window="#0B1230", mood="night", sun="#8FB8FF", stars=True,
        items=[
            ("rug_round_space", "f", -1.0, 0.5, 0, 0),
            ("control_console_space", "fb", -2.0, 0, 0, 0),
            ("monitor_wall_scifi", "wb", -2.0, 5.2, 0, 5.2),
            ("server_rack_scifi", "fb", -7.0, 0, 0, 0),
            ("server_rack_scifi", "fb", -9.5, 0, 0, 0),
            ("bed_scifi", "fr", 0, 4.5, 1, 0),
            ("light_strip_scifi", "wr", 4.5, 8.0, 1, 8.0),
            ("hologram_table_space", "f", -1.0, 0.5, 0, 0),
            ("egg_chair_scifi", "f", -6.5, 2.0, 1, 0),
            ("robot_buddy_space", "f", 3.5, 3.5, 3, 0),
            ("chair_scifi", "f", -2.0, 6.0, 2, 0),
            ("terrarium_scifi", "f", 4.5, 8.8, 0, 0),
            ("poster_space", "wr", 2.0, 5.0, 1, 5.0),
            ("ceiling_lamp_scifi", "c", -1.0, 0.5, 0, 0),
            ("light_strip_scifi", "wb", 6.0, 10.5, 0, 10.5),
        ],
    ),
    "bakery": dict(
        windows=[dict(wall="right", c=-2.5, sill=3.8, w=5, h=5, finish=dict(style="classic", glass="clear", frameColor="#FFFFFF", treatment="valance", treatmentColor="#F2A7B5"))],
        title="Candy bakery", W=24, D=20, wall="#F6C9D0", wall2="#F2B7C2", floor="#FFF0DA", trim="#A86A4A",
        planks=False, checker="#F2A7B5", window="#CDEBFF", mood="day", sun="#FFF0D8",
        items=[
            ("rug_round_candy", "f", -2.5, -2.0, 0, 0),
            ("bakery_display_bakery", "fb", -4.0, 0, 0, 0),
            ("neon_sign_bakery", "wb", -4.0, 6.5, 0, 6.5),
            ("counter_bakery", "fb", 2.0, 0, 0, 0),
            ("coffee_machine_cafe", "on", 2.5, 9.2, 0, 3.25),
            ("stove_bakery", "fb", 5.5, 0, 0, 0),
            ("fridge_cafe", "fr", 0, 8.0, 1, 0),
            ("kitchen_island_bakery", "f", 2.5, 2.5, 0, 0),
            ("cake_stand_bakery", "on", 1.0, 2.5, 0, 3.25),
            ("cake_stand_croissant", "on", 3.8, 2.5, 0, 3.25),
            ("ice_cream_cart_candy", "fr", 0, -2.5, 1, 0),
            ("table_round_candy", "f", -6.0, 2.5, 0, 0),
            ("chair_bakery", "f", -8.5, 2.5, 1, 0, dict(patterns={"seat": ("gingham", "#FFFFFF")})),
            ("chair_bakery", "f", -6.0, 5.0, 2, 0),
            ("pouf_candy", "f", -3.5, -1.5, 0, 0),
            ("wall_shelf_floating_cafe", "wb", 8.5, 6.0, 0, 6.0),
            ("pendant_cluster_cafe", "c", 2.5, 2.5, 0, 0),
            ("wall_shelf_floating_cafe", "wr", 3.5, 7.0, 1, 7.0),
        ],
    ),
    "attic": dict(
        windows=[dict(wall="right", c=-2.5, sill=4.0, w=4, h=5, finish=dict(style="arched", glass="rippled", frameColor="#2A1F2E", treatment="none"))],
        title="Spooky-cute attic", W=24, D=20, wall="#7E6A8C", wall2="#644F72", floor="#4A3A33", trim="#2A1F2E",
        planks=True, window="#3A4A80", mood="dusk", sun="#C8B8FF", beams=True,
        items=[
            ("rug_round_halloween", "f", -1.0, 1.0, 0, 0),
            ("bed_spooky", "fr", 0, 4.5, 1, 0, dict(patterns={"blanket": ("star", "#C8B8FF")})),
            ("clock_tall_gothic", "fb", -9.0, 0, 0, 0),
            ("potion_shelf_spooky", "fb", -5.5, 0, 0, 0),
            ("dollhouse_spooky", "fb", -1.5, 0, 0, 0),
            ("frame_spooky", "wb", 3.0, 5.5, 0, 5.5),
            ("toy_chest_spooky", "f", 3.0, 8.5, 0, 0),
            ("lantern_jack", "on", 3.6, 8.5, 0, 2.25),
            ("rocking_horse_spooky", "f", -2.0, 1.0, 1, 0),
            ("pumpkin_stack_halloween", "f", -9.5, 4.5, 0, 0),
            ("cauldron_spooky", "f", 2.5, 2.0, 0, 0),
            ("plush_spooky", "on", 9.6, 0.2, 1, 2.0),
            ("armchair_spooky", "f", -7.0, -1.5, 1, 0),
            ("crystal_ball_spooky", "f", -4.0, 4.0, 0, 0),
            ("tombstone_spooky", "f", 5.5, -4.0, 0, 0),
            ("string_lights_halloween", "wb", -3.0, 10.0, 0, 10.0),
            ("beam_rustic", "c", -1.0, -2.0, 0, 0),
            ("beam_rustic", "c", -1.0, 5.0, 0, 0),
        ],
    ),
    "beach": dict(
        windows=[dict(wall="right", c=-2.5, sill=3.5, w=5, h=5.5, finish=dict(style="slim_modern", glass="clear", frameColor="#8A6B4A", treatment="blinds", treatmentColor="#FFF8EA"))],
        title="Beach hut", W=24, D=20, wall="#F1DDB0", wall2="#E6CE9A", floor="#C9A97A", trim="#8A6B4A",
        planks=True, window="#8FD8F0", mood="day", sun="#FFF2D0",
        items=[
            ("rug_round_beach", "f", -1.0, 0.0, 0, 0),
            ("hammock_beach", "fb", -3.5, 0, 0, 0),
            ("surfboard_beach", "fb", 2.0, 0, 0, 0),
            ("surfboard_beach", "fb", 3.8, 0, 0, 0),
            ("ship_wheel_ocean", "wb", -3.5, 7.0, 0, 7.0),
            ("aquarium_ocean", "fr", 0, 7.5, 1, 0),
            ("swing_chair_beach", "f", 8.0, 1.0, 1, 0),
            ("tree_indoor_beach", "f", -9.5, 7.5, 0, 0),
            ("plant_tall_beach", "f", 10.5, 8.5, 0, 0),
            ("pendant_cluster_beach", "c", -1.0, 0.0, 0, 0),
            ("table_round_desert", "f", -1.0, 0.0, 0, 0),
            ("lantern_beach", "on", -1.0, 0.0, 0, 2.25),
            ("cactus_beach", "f", 6.5, 8.6, 0, 0),
            ("bench_beach", "fr", 0, -4.5, 1, 0),
            ("pillow_beach", "on", 10.9, -4.5, 1, 2.0),
            ("ball_beach", "f", -4.5, -3.5, 0, 0),
            ("curtain_beach", "wr", 4.5, 1.0, 1, 1.0),
            ("wall_shelf_beach", "wb", 7.0, 6.0, 0, 6.0),
            ("string_lights_beach", "wb", -3.5, 10.4, 0, 10.4),
        ],
    ),
    "greenhouse": dict(
        title="Greenhouse sunroom", W=24, D=20, wall="#EEF3E6", wall2="#9DB88A", floor="#D9C9A8", trim="#5E7D4A",
        planks=False, checker="#C9B48C", window="#CDEBFF", mood="day", sun="#FFF3D6",
        windows=[
            dict(wall="right", c=-3.5, sill=0.6, w=4.5, h=8.5, finish=dict(style="french", glass="clear", frameColor="#FFFFFF", treatment="none")),
            dict(wall="right", c=3.5, sill=3.0, w=4.5, h=6.5, finish=dict(style="grid", glass="clear", frameColor="#FFFFFF", treatment="none")),
            dict(wall="back", c=-3.5, sill=3.0, w=5, h=7.0, finish=dict(style="arched", glass="frosted", frameColor="#FFFFFF", treatment="none")),
            dict(wall="back", c=4.5, sill=3.5, w=4, h=4.5, finish=dict(style="stained", glass="stained", frameColor="#3A3A3A", tint="#5FB37A", treatment="none")),
        ],
        items=[
            ("rug_oval_jungle", "f", 0.0, 1.0, 0, 0, dict(patterns={"field": ("leaf", "#4E8F44")})),
            ("window_seat_cottage", "fb", -3.5, 0, 0, 0, dict(patterns={"cushion": ("floral", "#F2A7B5")})),
            ("planter_box_garden_party", "fr", 0, 6.8, 1, 0),
            ("sill_planter_cottage", "on", 11.2, 3.5, 1, 3.0),
            ("tree_indoor_nature", "f", -9.5, 7.5, 0, 0),
            ("trellis_cottage", "fb", 9.0, 0, 0, 0),
            ("lounge_chair_patio", "f", 3.5, 1.5, 0, 0, dict(patterns={"cushion": ("stripes", "#FFFFFF")})),
            ("table_round_spring", "f", -2.0, 2.5, 0, 0),
            ("tea_set_cottage", "on", -2.0, 2.5, 0, 2.75),
            ("terrarium_nature", "f", -6.5, 8.6, 0, 0),
            ("hanging_plant_jungle", "c", -6.0, 0.0, 0, 0),
            ("hanging_plant_cottage", "c", 6.5, 5.0, 0, 0),
            ("pendant_dome_cottage", "c", 0.0, 2.0, 0, 0),
            ("bird_cage_spring", "f", 7.0, 6.0, 0, 0),
            ("fountain_spring", "f", -6.0, -2.5, 0, 0),
            ("plant_tall_jungle", "f", 10.5, 8.5, 0, 0),
            ("aquarium_ocean", "fb", 4.5, 0, 0, 0, dict(glass={"water": "rippled"})),
        ],
    ),
    "playroom": dict(
        title="Pattern-party playroom", W=24, D=20, wall="#BFD8F2", wall2="#F2C14E", floor="#E8D2B0", trim="#3E6FB0",
        planks=True, window="#20305A", mood="dusk", sun="#AFC4FF", stars=True,
        windows=[
            dict(wall="right", c=-2.5, sill=4.0, w=4.5, h=4.5, finish=dict(style="round", glass="clear", frameColor="#F25C54", treatment="none")),
            dict(wall="back", c=-6.5, sill=4.0, w=4, h=5, finish=dict(style="stained", glass="rainbow", frameColor="#FFFFFF", treatment="none")),
        ],
        items=[
            ("rug_shape_rainbow", "f", -1.0, 0.5, 0, 0),
            ("bunk_bed_kids", "fr", 0, 5.5, 1, 0, dict(patterns={"blanket": ("star", "#FFD166"), "pillow": ("polka", "#3FA7D6")})),
            ("play_tent_kids", "f", -6.5, 4.5, 0, 0, dict(patterns={"canvas": ("chevron", "#FFFFFF")})),
            ("ball_pit_kids", "f", 1.5, 3.5, 0, 0),
            ("teddy_giant_kids", "f", -9.8, 8.2, 0, 0),
            ("toy_train_set_kids", "f", -1.0, -3.0, 0, 0),
            ("pouf_candy", "f", 3.0, -1.5, 0, 0, dict(patterns={"body": ("heart", "#FFFFFF")})),
            ("toy_chest_kids", "fb", 2.0, 0, 0, 0),
            ("neon_shape_kids", "wb", 2.0, 5.5, 0, 5.5),
            ("fairy_curtain_fairy", "wb", 7.5, 3.6, 0, 3.6),
            ("star_projector_kids", "on", 2.0, 9.2, 0, 2.25),
            ("moon_lamp_kids", "f", -3.5, 8.8, 0, 0),
            ("mushroom_lamp_kids", "f", 5.2, 1.0, 0, 0),
            ("globe_lamp_candy", "f", 10.6, 0.8, 0, 0),
            ("string_lights_fairy", "wr", -0.5, 10.2, 1, 10.2),
            ("gallery_grid_kids", "wr", 6.0, 5.0, 1, 5.0),
            ("rocking_horse_kids", "f", -5.0, -1.0, 0, 0),
        ],
    ),
}


# ---------------------------------------------------------------- shell

ROOT = Path(__file__).resolve().parents[2]
LUNE = os.path.expanduser("~/.cargo/bin/lune")
WALL_T = 0.6
_GLASS = json.loads((ROOT / "data/materials.json").read_text()).get("glass", {})
_PATTERNS = {p["id"]: p for p in json.loads((ROOT / "data/patterns.json").read_text())["patterns"]}

# Roblox world -> Blender world (same mapping as render_shapes.to_bl)
C_RB = Matrix(((-1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))


def box(name, x0, y0, z0, x1, y1, z1, hexv, kind="plaster", emit=0.0, alpha=1.0):
    p = {"slot": name, "shape": "block", "size": [x1 - x0, y1 - y0, z1 - z0],
         "pos": [(x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2]}
    ob = rs.make_part(p, Matrix.Identity(4), 0)
    if kind == "neon" or emit:
        ob.data.materials.append(rs.material(rs.hex_rgb(hexv), kind, emit, alpha))
    else:
        # room shell in Roblox materials: planked floors, plaster walls, tiled floors
        enum = {"wood": "WoodPlanks", "plaster": "Plaster", "tile": "CeramicTiles", "metal": "Metal",
                "fabric": "Fabric", "glass": "Glass", "plastic": "SmoothPlastic"}.get(kind, "SmoothPlastic")
        ob.data.materials.append(rs.rm.material(enum, rs.hex_rgb(hexv), alpha))
    bpy.context.scene.collection.objects.link(ob)
    return ob


def wall_along(room, which, spans_lo, spans_hi, color, wins):
    """A wall split around its window openings. which: 'back' (along x) or 'right' (along z)."""
    W, D = room["W"], room["D"]
    lo, hi = spans_lo, spans_hi
    cuts = sorted((w["c"] - w["w"] / 2, w["c"] + w["w"] / 2, w["sill"], w["sill"] + w["h"]) for w in wins)

    def seg(a0, a1, y0, y1):
        if a1 - a0 < 1e-3 or y1 - y0 < 1e-3:
            return
        if which == "back":
            box("wall", a0, y0, D / 2, a1, y1, D / 2 + WALL_T, color)
        else:
            box("wall", W / 2, y0, a0, W / 2 + WALL_T, y1, a1, color)

    cur = lo
    for (c0, c1, y0, y1) in cuts:
        seg(cur, c0, 0, WALL_H)
        seg(c0, c1, 0, y0)
        seg(c0, c1, y1, WALL_H)
        cur = c1
    seg(cur, hi, 0, WALL_H)
    return cuts


def trims(room, which, cuts):
    """Wainscot, baseboard and chair rail, skipping floor-length openings."""
    W, D = room["W"], room["D"]
    lo, hi = (-W / 2, W / 2) if which == "back" else (-D / 2, D / 2 - 0.05)
    spans, cur = [], lo
    for (c0, c1, y0, _y1) in cuts:
        if y0 < 3.5:
            spans.append((cur, c0))
            cur = c1
    spans.append((cur, hi))
    for (a0, a1) in spans:
        if a1 - a0 < 0.05:
            continue
        if which == "back":
            box("wain", a0, 0, D / 2 - 0.05, a1, 3.2, D / 2, room["wall2"])
            box("base", a0, 0, D / 2 - 0.2, a1, 0.6, D / 2, room["trim"], "wood")
            box("rail", a0, 3.2, D / 2 - 0.15, a1, 3.45, D / 2, room["trim"], "wood")
        else:
            box("wain", W / 2 - 0.05, 0, a0, W / 2, 3.2, a1, room["wall2"])
            box("base", W / 2 - 0.2, 0, a0, W / 2, 0.6, a1, room["trim"], "wood")
            box("rail", W / 2 - 0.15, 3.2, a0, W / 2, 3.45, a1, room["trim"], "wood")


def window_specs(room):
    """Runs Decor/Windows.spec under Lune for every window of the room."""
    req = []
    for i, w in enumerate(room.get("windows", [])):
        req.append({"key": str(i), "finish": w["finish"],
                    "opening": {"width": w["w"], "height": w["h"], "sill": w["sill"], "wallThickness": WALL_T}})
    if not req:
        return {}
    tmp = ROOT / "art/out/windows_req.json"
    out = ROOT / "art/out/windows_spec.json"
    tmp.parent.mkdir(parents=True, exist_ok=True)
    tmp.write_text(json.dumps(req))
    subprocess.run([LUNE, "run", "tools/art/windows_export.luau", str(tmp), str(out)], cwd=ROOT, check=True,
                   capture_output=True)
    return json.loads(out.read_text())


def _window_part(p, base: Matrix, wall_color: str):
    """One Decor/Windows part: base frame (x = viewer's left, y up, z outward)."""
    loc = Matrix.Translation((-p["cx"], p["cy"], p["cz"]))
    rot = Matrix.Identity(4)
    if p.get("rotY"):
        rot = rot @ Matrix.Rotation(-math.radians(p["rotY"]), 4, "Y")
    if p.get("rotZ"):
        rot = rot @ Matrix.Rotation(math.radians(p["rotZ"]), 4, "Z")
    sx, sy, sz = p["sx"], p["sy"], p["sz"]
    bm = bmesh.new()
    if p["shape"] == "disc":
        rot = rot @ Matrix.Rotation(math.radians(90), 4, "Y")
        sx, sz = sz, sx
    if p["shape"] == "wedge":
        # Roblox WedgePart convention (local axes): bottom face at -Y, vertical back
        # face at +Z, and the slope rises from the front-bottom edge (-Y, -Z) to the
        # back-top edge (+Y, +Z), facing -Z/+Y. The solid right angle is the (-Y, +Z)
        # edge; the triangle lies in the YZ plane and is extruded along X.
        # Decor/Render builds the part with Size = (sz, sy, sx) and orients it per the
        # spec's solid `corner` with WEDGE_AXES (columns X_w, Y_w in base space,
        # Z_w = X_w x Y_w). We rebuild exactly that.
        axes = {
            "br": ((0, 0, 1), (0, 1, 0)),
            "tr": ((0, 0, -1), (0, -1, 0)),
            "bl": ((0, 0, -1), (0, 1, 0)),
            "tl": ((0, 0, 1), (0, -1, 0)),
        }.get(p.get("corner"), ((0, 0, 1), (0, 1, 0)))
        xw, yw = Vector(axes[0]), Vector(axes[1])
        zw = xw.cross(yw)
        rot = rot @ Matrix(((xw.x, yw.x, zw.x, 0), (xw.y, yw.y, zw.y, 0), (xw.z, yw.z, zw.z, 0), (0, 0, 0, 1)))
        hx, hy, hz = sz / 2, sy / 2, sx / 2  # WedgePart Size = (depth, height, width)
        vs = []
        for x in (-hx, hx):
            vs += [bm.verts.new((x, -hy, -hz)), bm.verts.new((x, -hy, hz)), bm.verts.new((x, hy, hz))]
        a0, a1, a2, b0, b1, b2 = vs
        for face in ((a0, a2, a1), (b0, b1, b2), (a0, a1, b1, b0), (a1, a2, b2, b1), (a2, a0, b0, b2)):
            bm.faces.new(face)
    elif p["shape"] in ("disc", "rod"):
        bmesh.ops.create_cone(bm, cap_ends=True, segments=28, radius1=sy / 2, radius2=sy / 2, depth=sx,
                              matrix=Matrix.Rotation(math.radians(90), 4, "Y"))
    else:
        bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=Vector((sx, sy, sz)), verts=bm.verts)
    bmesh.ops.transform(bm, matrix=C_RB @ base @ loc @ rot, verts=bm.verts)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(p["role"])
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(p["role"], me)
    color = wall_color if p.get("wallColored") else (p.get("color") or "#FFFFFF")
    if p["role"] == "glass":
        enum = p.get("enum", "Glass")
        alpha = 1 - float(p.get("transparency", 0.5))
        kind = "plastic" if enum == "SmoothPlastic" else "glass"
        if enum == "ForceField":  # rainbow glass: an iridescent shimmer in game
            ob.data.materials.append(rs.material(rs.hex_rgb("#F2B8F0"), "glass", 0.6, 0.35))
        else:
            ob.data.materials.append(rs.material(rs.hex_rgb(color), kind, 0.0, max(0.12, alpha)))
    elif p["role"] == "treatment":
        ob.data.materials.append(rs.rm.material("Fabric", rs.hex_rgb(color)))
    else:
        ob.data.materials.append(rs.rm.material("Wood" if p["role"] != "lead" else "Metal", rs.hex_rgb(color)))
    bpy.context.scene.collection.objects.link(ob)
    return ob


def windows(room, specs):
    W, D = room["W"], room["D"]
    for i, w in enumerate(room.get("windows", [])):
        spec = specs.get(str(i))
        if not spec:
            continue
        if w["wall"] == "right":
            # base x (viewer's left from inside) -> -z, y -> y, z (outward) -> +x
            base = Matrix(((0, 0, 1, W / 2 + WALL_T / 2), (0, 1, 0, w["sill"]), (-1, 0, 0, w["c"]), (0, 0, 0, 1)))
        else:
            base = Matrix(((1, 0, 0, w["c"]), (0, 1, 0, w["sill"]), (0, 0, 1, D / 2 + WALL_T / 2), (0, 0, 0, 1)))
        for p in spec["parts"]:
            _window_part(p, base, room["wall"])


def sky(room):
    """Glowing sky cards behind the window walls (what you see through the glass)."""
    W, D = room["W"], room["D"]
    col = room["window"]
    box("sky_r", W / 2 + 4, -2, -D, W / 2 + 4.2, WALL_H + 8, D, col, "neon", emit=1.0)
    box("sky_b", -W, -2, D / 2 + 4, W, WALL_H + 8, D / 2 + 4.2, col, "neon", emit=1.0)
    if room.get("stars"):
        for i in range(30):
            zz = -D / 2 + (i * 1.37) % D
            yy = 1 + (i * 2.11) % (WALL_H + 2)
            box("star", W / 2 + 3.9, yy, zz, W / 2 + 4.0, yy + 0.14, zz + 0.14, "#FFFFFF", "neon", emit=3)
            xx = -W / 2 + (i * 1.73) % W
            box("star", xx, yy, D / 2 + 3.9, xx + 0.14, yy + 0.14, D / 2 + 4.0, "#FFFFFF", "neon", emit=3)


def shell(room: dict):
    W, D = room["W"], room["D"]
    box("floor", -W / 2, -0.4, -D / 2, W / 2, 0, D / 2, room["floor"], "wood")
    if room.get("planks"):
        n = int(W / 1.5)
        for i in range(n):
            if i % 2:
                x0 = -W / 2 + i * W / n
                box("plank", x0, -0.39, -D / 2, x0 + W / n, 0.004, D / 2, rs_shade(room["floor"], 0.93), "wood")
    if room.get("checker"):
        sz = 2.0
        for i in range(int(W / sz)):
            for j in range(int(D / sz)):
                if (i + j) % 2 == 0:
                    box("tile", -W / 2 + i * sz, -0.39, -D / 2 + j * sz, -W / 2 + (i + 1) * sz, 0.004,
                        -D / 2 + (j + 1) * sz, room["checker"], "tile")
    wins = room.get("windows", [])
    back = [w for w in wins if w["wall"] == "back"]
    right = [w for w in wins if w["wall"] == "right"]
    cb = wall_along(room, "back", -W / 2, W / 2 + WALL_T, room["wall"], back)
    cr = wall_along(room, "right", -D / 2, D / 2, room["wall"], right)
    trims(room, "back", cb)
    trims(room, "right", cr)
    windows(room, window_specs(room))
    sky(room)
    if room.get("beams"):
        pass
    first = right[0] if right else {"c": -5, "sill": 4, "h": 5}
    return (W / 2, first["sill"] + first["h"] / 2, first["c"])


def rs_shade(hexv: str, f: float) -> str:
    h = hexv.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    return "#%02X%02X%02X" % tuple(max(0, min(255, int(c * f))) for c in (r, g, b))


# ---------------------------------------------------------------- items

def dress(e: dict, opts: dict) -> dict:
    """Apply showcase-only choices: slot prints and glass looks (what PlacedItem would carry)."""
    if not opts:
        return e
    e = dict(e)
    if opts.get("patterns"):
        e["patterns"] = {}
        for slot, (pid, col) in opts["patterns"].items():
            pat = _PATTERNS[pid]
            e["patterns"][slot] = {"png": str(ROOT / pat["file"]), "spt": pat["studsPerTile"],
                                   "color": col if pat["tintable"] else None}
    if opts.get("glass"):
        cols = dict(e.get("colors") or {})
        parts = []
        for p in e["parts"]:
            g = opts["glass"].get(p["slot"])
            if g and g in _GLASS:
                look = _GLASS[g]
                p = dict(p)
                p["material"] = "glass"
                p["transparency"] = look["transparency"]
                if look.get("color") and not look.get("useTint"):
                    cols[p["slot"]] = look["color"]
            parts.append(p)
        e["parts"], e["colors"] = parts, cols
    return e


def place(room: dict, specs: dict, entry):
    iid, mode, a, b, rot, y = entry[:6]
    opts = entry[6] if len(entry) > 6 else None
    if iid not in specs:
        print("showcase: missing item", iid)
        return
    e = dress(specs[iid], opts)
    w, d = e["footprint"]
    h = e["height"]
    W, D = room["W"], room["D"]
    gap = 0.15
    if mode == "fb":
        x, z, yy = a, D / 2 - (d if rot % 2 == 0 else w) / 2 - gap, 0.0
    elif mode == "fr":
        x, z, yy = W / 2 - (w if rot % 2 == 0 else d) / 2 - gap, b, 0.0
    elif mode == "wb":
        x, z, yy = a, D / 2 - d / 2 - 0.02, b
    elif mode == "wr":
        x, z, yy = W / 2 - d / 2 - 0.02, a, b
    elif mode == "c":
        x, z, yy = a, b, WALL_H - h
    elif mode == "on":
        x, z, yy = a, b, y
    else:
        x, z, yy = a, b, 0.0
    xform = Matrix.Translation(rs.to_bl(x, yy, z)) @ Matrix.Rotation(rot * math.pi / 2, 4, "Z")
    rs.build_item(e, xform)
    if e.get("light"):
        energy = {"night": 120, "dusk": 160}.get(room["mood"], 40)
        rs.add_item_light(e, xform, energy=energy)


def lights(room: dict, window):
    sc = bpy.context.scene
    world = bpy.data.worlds.new("w")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    mood = room["mood"]
    col, strength = {"night": ("#4A4F80", 0.7), "dusk": ("#8A86B8", 1.1)}.get(mood, ("#F4EBDD", 0.6))
    bg.inputs["Color"].default_value = (*rs.hex_rgb(col), 1)
    bg.inputs["Strength"].default_value = strength
    # sun through the window
    xw, wy, wz = window
    ld = bpy.data.lights.new("sun_window", "AREA")
    ld.energy = {"night": 900, "dusk": 1600}.get(mood, 3200)
    ld.size = 6
    ld.color = rs.hex_rgb(room["sun"])
    ob = bpy.data.objects.new("sun_window", ld)
    ob.location = rs.to_bl(xw + 6, wy + 3, wz)
    target = rs.to_bl(0, 0, wz + 4)
    ob.rotation_euler = (target - ob.location).to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(ob)
    fills = {"night": (2600, "#8C90D8", 500), "dusk": (3600, "#C8C4F0", 1100)}.get(mood, (2200, "#FFE9D6", 1200))
    for name, loc, energy, size, c in (
        ("fill", rs.to_bl(-14, 14, -16), fills[0], 14, fills[1]),
        ("top", rs.to_bl(0, 20, 0), fills[2], 16, "#FFF6EA"),
    ):
        l2 = bpy.data.lights.new(name, "AREA")
        l2.energy = energy
        l2.size = size
        l2.color = rs.hex_rgb(c)
        o2 = bpy.data.objects.new(name, l2)
        o2.location = loc
        o2.rotation_euler = (-loc).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(o2)


def camera(room: dict):
    sc = bpy.context.scene
    cd = bpy.data.cameras.new("cam")
    cd.lens = 26
    cd.clip_end = 300
    cam = bpy.data.objects.new("cam", cd)
    W, D = room["W"], room["D"]
    cam.location = rs.to_bl(-W * 0.38, 11.5, -D * 0.56)
    target = rs.to_bl(2.2, 2.6, 3.2)
    cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(cam)
    sc.camera = cam


def render_room(key: str, room: dict, specs: dict, out: Path, size: int, samples: int):
    rs.reset_scene()
    rs.setup_render(size, samples, square=False, height=int(size * 0.75))
    sc = bpy.context.scene
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Medium High Contrast"
    sc.view_settings.exposure = 0.35
    sc.cycles.max_bounces = 6
    window = shell(room)
    for entry in room["items"]:
        place(room, specs, entry)
    lights(room, window)
    camera(room)
    path = out / f"{key}.png"
    rs.render_to(str(path))
    print("showcase", key, "->", path)


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("shapes")
    ap.add_argument("outdir")
    ap.add_argument("--rooms", default=",".join(ROOMS))
    ap.add_argument("--size", type=int, default=1024)
    ap.add_argument("--samples", type=int, default=64)
    a = ap.parse_args(argv)
    data = json.loads(Path(a.shapes).read_text())
    specs = {e["id"]: e for e in data["items"]}
    out = Path(a.outdir)
    out.mkdir(parents=True, exist_ok=True)
    for key in a.rooms.split(","):
        render_room(key, ROOMS[key], specs, out, a.size, a.samples)


if __name__ == "__main__":
    main(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:])
