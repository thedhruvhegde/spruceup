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
import sys
from pathlib import Path

import bpy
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
            ("sofa_cozy", "fr", 0, 0.5, 1, 0),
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
        title="Wizard study", W=24, D=20, wall="#3B3F73", wall2="#2E3260", floor="#4A3428", trim="#22284A",
        planks=True, window="#7F8FE0", mood="night", sun="#9FB4FF",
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
            ("chair_bakery", "f", -8.5, 2.5, 1, 0),
            ("chair_bakery", "f", -6.0, 5.0, 2, 0),
            ("pouf_candy", "f", -3.5, -1.5, 0, 0),
            ("wall_shelf_floating_cafe", "wb", 8.5, 6.0, 0, 6.0),
            ("pendant_cluster_cafe", "c", 2.5, 2.5, 0, 0),
            ("wall_shelf_floating_cafe", "wr", 3.5, 7.0, 1, 7.0),
        ],
    ),
    "attic": dict(
        title="Spooky-cute attic", W=24, D=20, wall="#6B5878", wall2="#5A4867", floor="#4A3A33", trim="#2A1F2E",
        planks=True, window="#2A3A6A", mood="night", sun="#B0A0FF", beams=True,
        items=[
            ("rug_round_halloween", "f", -1.0, 1.0, 0, 0),
            ("bed_spooky", "fr", 0, 4.5, 1, 0),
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
            ("curtain_beach", "wr", -5.0, 2.0, 1, 2.0),
            ("wall_shelf_beach", "wb", 7.0, 6.0, 0, 6.0),
            ("string_lights_beach", "wb", -3.5, 10.4, 0, 10.4),
        ],
    ),
}


# ---------------------------------------------------------------- shell

def box(name, x0, y0, z0, x1, y1, z1, hexv, kind="plaster", emit=0.0, alpha=1.0):
    p = {"slot": name, "shape": "block", "size": [x1 - x0, y1 - y0, z1 - z0],
         "pos": [(x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2]}
    ob = rs.make_part(p, Matrix.Identity(4), 0)
    ob.data.materials.append(rs.material(rs.hex_rgb(hexv), kind, emit, alpha))
    bpy.context.scene.collection.objects.link(ob)
    return ob


def shell(room: dict):
    W, D = room["W"], room["D"]
    t = 0.6
    # floor with planks or checker tiles
    box("floor", -W / 2, -0.4, -D / 2, W / 2, 0, D / 2, room["floor"], "wood")
    if room.get("planks"):
        n = int(W / 1.5)
        for i in range(n):
            if i % 2:
                x0 = -W / 2 + i * W / n
                box("plank", x0, -0.39, -D / 2, x0 + W / n, 0.004, D / 2, rs_shade(room["floor"], 0.93), "wood")
    if room.get("checker"):
        s = 2.0
        for i in range(int(W / s)):
            for j in range(int(D / s)):
                if (i + j) % 2 == 0:
                    box("tile", -W / 2 + i * s, -0.39, -D / 2 + j * s, -W / 2 + (i + 1) * s, 0.004,
                        -D / 2 + (j + 1) * s, room["checker"], "tile")
    # back wall (with a wainscot band) and right wall (with a window)
    box("wall_back", -W / 2, 0, D / 2, W / 2 + t, WALL_H, D / 2 + t, room["wall"])
    box("wain_back", -W / 2, 0, D / 2 - 0.05, W / 2, 3.2, D / 2, room["wall2"])
    box("base_back", -W / 2, 0, D / 2 - 0.2, W / 2, 0.6, D / 2, room["trim"], "wood")
    box("rail_back", -W / 2, 3.2, D / 2 - 0.15, W / 2, 3.45, D / 2, room["trim"], "wood")
    wz0, wz1, wy0, wy1 = -7.5, -2.5, 4.0, 9.5
    xw = W / 2
    box("wall_r1", xw, 0, -D / 2, xw + t, WALL_H, wz0, room["wall"])
    box("wall_r2", xw, 0, wz1, xw + t, WALL_H, D / 2, room["wall"])
    box("wall_r3", xw, 0, wz0, xw + t, wy0, wz1, room["wall"])
    box("wall_r4", xw, wy1, wz0, xw + t, WALL_H, wz1, room["wall"])
    box("wain_r", xw - 0.05, 0, -D / 2, xw, 3.2, D / 2 - 0.05, room["wall2"])
    box("base_r", xw - 0.2, 0, -D / 2, xw, 0.6, D / 2 - 0.2, room["trim"], "wood")
    box("rail_r", xw - 0.15, 3.2, -D / 2, xw, 3.45, D / 2 - 0.15, room["trim"], "wood")
    # window: frame, mullions and a glowing sky pane
    box("sky", xw + t * 0.5, wy0, wz0, xw + t * 0.6, wy1, wz1, room["window"], "neon", emit=1.2)
    for (a, b, c, d) in ((wy0 - 0.3, wy0, wz0 - 0.3, wz1 + 0.3), (wy1, wy1 + 0.3, wz0 - 0.3, wz1 + 0.3),
                         (wy0, wy1, wz0 - 0.3, wz0), (wy0, wy1, wz1, wz1 + 0.3),
                         ((wy0 + wy1) / 2 - 0.1, (wy0 + wy1) / 2 + 0.1, wz0, wz1),
                         (wy0, wy1, (wz0 + wz1) / 2 - 0.1, (wz0 + wz1) / 2 + 0.1)):
        box("wframe", xw - 0.15, a, c, xw + t * 0.5, b, d, room["trim"], "wood")
    box("sill", xw - 0.6, wy0 - 0.35, wz0 - 0.5, xw, wy0 - 0.1, wz1 + 0.5, room["trim"], "wood")
    if room.get("stars"):
        for i in range(14):
            zz = wz0 + 0.3 + (i * 1.37) % (wz1 - wz0 - 0.6)
            yy = wy0 + 0.3 + (i * 2.11) % (wy1 - wy0 - 0.6)
            box("star", xw + t * 0.45, yy, zz, xw + t * 0.5, yy + 0.12, zz + 0.12, "#FFFFFF", "neon", emit=3)
    if room.get("beams"):
        pass
    return (xw, (wy0 + wy1) / 2, (wz0 + wz1) / 2)


def rs_shade(hexv: str, f: float) -> str:
    h = hexv.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) for i in (0, 2, 4))
    return "#%02X%02X%02X" % tuple(max(0, min(255, int(c * f))) for c in (r, g, b))


# ---------------------------------------------------------------- items

def place(room: dict, specs: dict, entry):
    iid, mode, a, b, rot, y = entry
    e = specs[iid]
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
        energy = 180 if room["mood"] == "night" else 40
        rs.add_item_light(e, xform, energy=energy)


def lights(room: dict, window):
    sc = bpy.context.scene
    world = bpy.data.worlds.new("w")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    night = room["mood"] == "night"
    bg.inputs["Color"].default_value = (*rs.hex_rgb("#4A4F80" if night else "#F4EBDD"), 1)
    bg.inputs["Strength"].default_value = 0.7 if night else 0.6
    # sun through the window
    xw, wy, wz = window
    ld = bpy.data.lights.new("sun_window", "AREA")
    ld.energy = 900 if night else 3200
    ld.size = 6
    ld.color = rs.hex_rgb(room["sun"])
    ob = bpy.data.objects.new("sun_window", ld)
    ob.location = rs.to_bl(xw + 6, wy + 3, wz)
    target = rs.to_bl(0, 0, wz + 4)
    ob.rotation_euler = (target - ob.location).to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(ob)
    # soft fill from the camera side and a top bounce
    for name, loc, energy, size, col in (
        ("fill", rs.to_bl(-14, 14, -16), 2600 if night else 2200, 14, "#FFE9D6" if not night else "#8C90D8"),
        ("top", rs.to_bl(0, 20, 0), 500 if night else 1200, 16, "#FFF6EA"),
    ):
        l2 = bpy.data.lights.new(name, "AREA")
        l2.energy = energy
        l2.size = size
        l2.color = rs.hex_rgb(col)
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
