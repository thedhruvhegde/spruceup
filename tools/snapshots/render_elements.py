"""Element sheet: the variety of decor the game can make, from build_rooms.luau's elements.json.

    <bpy-python> -W ignore tools/snapshots/render_elements.py tools/snapshots/out docs/snapshots/elements.png

  * wall patterns and treatments: Decor/WallSpec.wall specs (validated by
    Finishes.validateWall2) rasterised like the game's SurfaceGui frames;
  * floor styles: Decor/Render.floor detail maths / WallSpec.floor patterns /
    WallSpec.border inlays on a real square_small (S) floor polygon;
  * wall canvases: 32 x 32 canvases painted with stamps through Decor/Ops.canvasBatch,
    one per palette set;
  * lights: Decor/LightFx.factor sampled over 4 s for five lights in a row, the
    warm-cool temperature scale (Lighting.temperatureToHex) and the mood presets;
    plus a Blender render of one lamp item in five colours;
  * pipe kit: a structure built segment by segment through Decor/Ops.pipe,
    rendered in Blender from Decor/Render.pipes primitives.
"""
from __future__ import annotations

import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "art"))
import render_shapes as rs  # noqa: E402
import render_rooms as rr  # noqa: E402
import textures as tx  # noqa: E402
from PIL import Image, ImageDraw, ImageFont  # noqa: E402

BG = (251, 246, 239)
INK = (59, 47, 39)
SOFT = (118, 103, 90)


def font(size, bold=False):
    for f in ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",):
        try:
            return ImageFont.truetype(f, size)
        except OSError:
            pass
    return ImageFont.load_default()


def render_scene_pipes(els: dict, path: str):
    rs.reset_scene()
    rr._tex_mats.clear()
    sc = rs.setup_render(560, 48, square=False, height=420)
    sc.view_settings.view_transform = "AgX"
    # floor + back wall (wall at z = 0 grid, like square_small wall 1)
    rr.box("floor", (3, -0.1, 3), (1, 0, 0), (0, 1, 0), (14, 0.2, 10), rr.flat("#C49A6C", "wood"))
    rr.box("wall", (3, 3, -0.1), (1, 0, 0), (0, 1, 0), (14, 8, 0.2), rr.flat("#EDE3D6", "plaster"))
    rr.build_pipes({"pipes": els["pipes"]})
    world = bpy.data.worlds.new("w")
    sc.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (*rs.hex_rgb("#F3EADF"), 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.8
    for name, loc, e in (("key", (6, 8, -9), 900), ("fill", (-6, 5, -6), 300)):
        ld = bpy.data.lights.new(name, "AREA")
        ld.energy = e
        ld.size = 6
        ob = bpy.data.objects.new(name, ld)
        ob.location = rr.bl(loc)
        ob.rotation_euler = (rr.bl((3, 1.5, 0)) - rr.bl(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(ob)
    pose = {"position": {"x": 5.2, "y": 3.2, "z": 7.0}, "look": {}, "yaw": 0, "fov": 34}
    target = Vector((3.0, 2.0, 0.4))
    d = (target - Vector((5.2, 3.2, 7.0))).normalized()
    pose["look"] = {"x": d.x, "y": d.y, "z": d.z}
    rr.set_camera(pose, 560 / 420)
    rs.render_to(path)


def render_scene_lamps(lamp: dict, colors: list[str], path: str):
    rs.reset_scene()
    rr._tex_mats.clear()
    sc = rs.setup_render(760, 40, square=False, height=300)
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.exposure = 0.6
    rr.box("floor", (0, -0.1, 0), (1, 0, 0), (0, 1, 0), (30, 0.2, 14), rr.flat("#6B4A33", "wood"))
    rr.box("wall", (0, 5, 2.2), (1, 0, 0), (0, 1, 0), (30, 10, 0.2), rr.flat("#3A3348", "plaster"))
    world = bpy.data.worlds.new("w")
    sc.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (*rs.hex_rgb("#2A2236"), 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.4
    n = len(colors)
    for i, col in enumerate(colors):
        x = (i - (n - 1) / 2) * 4.2
        it = dict(lamp)
        it["lightColor"] = col
        it["light"] = True
        m = {"X": [1, 0, 0], "Y": [0, 1, 0], "Z": [0, 0, 1], "p": [x, 0, 0]}
        xf = rr.rb_matrix(m)
        rs.build_item(it, xf)
        ld = bpy.data.lights.new("l", "POINT")
        ld.energy = 140
        ld.color = rs.hex_rgb(col)
        ld.shadow_soft_size = 0.5
        ob = bpy.data.objects.new("l", ld)
        a = it["lightAnchor"]
        ob.matrix_world = xf @ Matrix.Translation(rr.bl((a[0], a[1] - 0.4, a[2] - 0.3)))
        sc.collection.objects.link(ob)
    pose = {"position": {"x": 0, "y": 3.6, "z": -15.5}, "yaw": 0, "fov": 30}
    d = (Vector((0, 3.0, 0)) - Vector((0, 3.6, -15.5))).normalized()
    pose["look"] = {"x": d.x, "y": d.y, "z": d.z}
    rr.set_camera(pose, 760 / 300)
    rs.render_to(path)


def main(argv):
    indir, out = Path(argv[0]), Path(argv[1])
    els = json.loads((indir / "elements.json").read_text())
    tmp = Path("/tmp/spruce_snap_elements")
    tmp.mkdir(parents=True, exist_ok=True)
    rr.TEX_DIR = tmp
    # a real floor lamp item from the cozy cabin (Catalog/Shapes parts)
    lamp = None
    for rid in ("cozy_cabin", "rooftop_terrace"):
        room = json.loads((indir / f"{rid}.json").read_text())
        for it in room["items"]:
            if it["light"] and it["surface"] == "floor" and it["height"] >= 5:
                lamp = it
                break
        if lamp:
            break
    neon = next(p for p in els["presets"] if p["name"] == "neon")["colors"]
    lamp_colors = [els["presets"][0]["color"], neon[0], neon[1], neon[2], neon[3]]
    render_scene_lamps(lamp, lamp_colors, str(tmp / "lamps.png"))
    render_scene_pipes(els, str(tmp / "pipes.png"))

    # ------------------------------------------------------------ compose
    W = 1600
    tile_w, tile_h = 176, 132
    sheet = Image.new("RGB", (W, 2120), BG)
    dr = ImageDraw.Draw(sheet)
    dr.text((28, 20), "Spruce Up · decor elements", fill=INK, font=font(34, True))
    dr.text((28, 64), "Generated from the game's own Decor modules (WallSpec, Finishes, Ops, Canvas, LightFx, Pipes) via "
            "tools/snapshots/build_rooms.luau.", fill=SOFT, font=font(15))
    dr.text((28, 83), "2D swatches = the SurfaceGui frames the game draws (rasterised here); lamps and pipes = Blender renders "
            "of the game's part specs.", fill=SOFT, font=font(15))
    y = 114

    def heading(text, sub=""):
        nonlocal y
        dr.text((28, y), text, fill=INK, font=font(24, True))
        if sub:
            dr.text((28, y + 32), sub, fill=SOFT, font=font(14))
        y += 60

    # walls
    heading("Wall patterns and treatments", "Decor/WallSpec.wall on a 6 x 4.5 stud panel; paint #F3E3CF, pattern #C9785B, second colour #7FA38A unless noted")
    cols = 8
    for i, sw in enumerate(els["walls"]):
        r, c = divmod(i, cols)
        x0, y0 = 28 + c * (tile_w + 18), y + r * (tile_h + 34)
        img = Image.new("RGB", (tile_w, tile_h), tx.hex_rgb8(sw["paint"]))
        tx.draw_spec(img, sw["spec"])
        sheet.paste(img, (x0, y0))
        dr.rectangle([x0 - 1, y0 - 1, x0 + tile_w, y0 + tile_h], outline=(226, 213, 198))
        dr.text((x0, y0 + tile_h + 6), sw["name"].replace("_", " "), fill=INK, font=font(15))
    y += math.ceil(len(els["walls"]) / cols) * (tile_h + 34) + 16

    # floors
    heading("Floor styles, patterns and inlay border", "Decor/Render.floor detail cells (planks, herringbone, tiles, stone) or WallSpec.floor patterns; square_small (S) floor, 10 x 7.5 stud crop")
    ftw, fth = 156, 117
    for i, fl in enumerate(els["floors"]):
        x0 = 28 + i * (ftw + 17)
        full = tx.floor_texture(fl, 24)
        dfl = ImageDraw.Draw(full)
        bb = fl["bbox"]
        for s in fl.get("borders") or []:
            ang = s["angle"]
            ux, uz = math.cos(ang), -math.sin(ang)
            vx, vz = -uz, ux
            pts = []
            for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                px_ = s["cx"] + ux * a * s["length"] / 2 + vx * b * s["width"] / 2
                pz_ = s["cz"] + uz * a * s["length"] / 2 + vz * b * s["width"] / 2
                pts.append(((px_ - bb["x0"]) * 24, (pz_ - bb["z0"]) * 24))
            dfl.polygon(pts, fill=tx.hex_rgb8(s["color"]))
        crop = full.crop((0, 0, int(10 * 24), int(7.5 * 24))).resize((ftw, fth))
        sheet.paste(crop, (x0, y))
        dr.rectangle([x0 - 1, y - 1, x0 + ftw, y + fth], outline=(226, 213, 198))
        dr.text((x0, y + fth + 6), fl["name"], fill=INK, font=font(15))
    y += fth + 50

    # canvases
    heading("Wall canvas: stamps on a 32 x 32 grid, one per palette set", "Decor/Ops.canvasBatch: background fill + 4 stamps from data/stamps (one undo step); palettes from data/decor.json canvas.paletteSets")
    cs = 224
    for i, cv in enumerate(els["canvases"]):
        x0 = 28 + i * (cs + 30)
        img = tx.canvas_image(cv).resize((cs, cs), Image.NEAREST)
        bgc = Image.new("RGB", (cs, cs), (255, 255, 255))
        bgc.paste(img, (0, 0), img)
        sheet.paste(bgc, (x0, y))
        dr.rectangle([x0 - 1, y - 1, x0 + cs, y + cs], outline=(226, 213, 198))
        dr.text((x0, y + cs + 6), cv["name"].replace("_", " "), fill=INK, font=font(15))
    # pipes render beside the canvases
    pipes = Image.open(tmp / "pipes.png").convert("RGB").resize((420, 315))
    px0 = 28 + 4 * (cs + 30) + 10
    sheet.paste(pipes, (px0, y - 50))
    dr.text((px0, y + 270), "Pipe kit: end cap, straight, valve, tee, straight,", fill=INK, font=font(15))
    dr.text((px0, y + 290), "elbow + shelf board (Decor/Ops.pipe, copper finish)", fill=INK, font=font(15))
    y += cs + 70

    # lights
    heading("Lights: colours and animations", "Five copies of floor_lamp_cozy lit with the cozy preset colour and the four neon preset colours; strips = Decor/LightFx.factor over 4 s for 5 lights in a row (chase runs along the row)")
    lamps = Image.open(tmp / "lamps.png").convert("RGB")
    sheet.paste(lamps, (28, y))
    lx = 28 + lamps.width + 30
    # temperature scale
    dr.text((lx, y), "warm  ←  temperature (Lighting.temperatureToHex)  →  cool", fill=INK, font=font(14))
    tw = W - lx - 40
    for k, hexv in enumerate(els["temperature"]):
        x0 = lx + int(k * tw / len(els["temperature"]))
        x1 = lx + int((k + 1) * tw / len(els["temperature"]))
        dr.rectangle([x0, y + 22, x1, y + 48], fill=tx.hex_rgb8(hexv))
    yy = y + 64
    dr.text((lx, yy), "Mood presets (data/decor.json lighting.presets)", fill=INK, font=font(14))
    yy += 22
    for i, p in enumerate(els["presets"]):
        x0 = lx + i * (tw // 5)
        cols_ = p.get("colors") or [p["color"]]
        for j, c in enumerate(cols_):
            dr.rounded_rectangle([x0 + j * 18, yy, x0 + j * 18 + 16, yy + 30], radius=4, fill=tx.hex_rgb8(c))
        dr.rounded_rectangle([x0, yy + 34, x0 + 60, yy + 50], radius=4, fill=tx.hex_rgb8(p["ambient"]["ambient"]))
        dr.text((x0, yy + 54), p["name"], fill=INK, font=font(14))
    yy += 84
    # anim strips
    sw_w = (W - lx - 40)
    for li, L in enumerate(els["lights"]):
        dr.text((lx, yy), L["anim"], fill=INK, font=font(14))
        base = tx.hex_rgb8("#FFB46B")
        for r, row in enumerate(L["rows"]):
            for k, f in enumerate(row):
                x0 = lx + 70 + int(k * (sw_w - 70) / len(row))
                x1 = lx + 70 + int((k + 1) * (sw_w - 70) / len(row))
                col = tuple(int(20 + (b - 20) * f) for b in base)
                dr.rectangle([x0, yy + r * 5, x1, yy + r * 5 + 4], fill=col)
        yy += 32
    y = max(y + lamps.height, yy) + 20
    sheet = sheet.crop((0, 0, W, y + 10))
    sheet.save(out, optimize=True)
    print("elements ->", out, sheet.size)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    main(args)
