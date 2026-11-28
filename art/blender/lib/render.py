"""Cycles CPU turntables (front, three-quarter, side, top) and contact sheets (D-012)."""
from __future__ import annotations

import math
import os

import bmesh
import bpy
from mathutils import Vector

VIEWS = {
    "front": (0.0, -1.0, 0.25),
    "three_quarter": (0.75, -1.0, 0.6),
    "side": (1.0, 0.0, 0.25),
    "top": (0.0001, -0.0001, 1.0),
}


def srgb(h):
    h = h.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


def studio(size=256, samples=24, bg="#EFE6DA"):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = True
    sc.render.resolution_x = sc.render.resolution_y = size
    sc.view_settings.view_transform = "Standard"
    w = bpy.data.worlds.new("studio")
    sc.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (*srgb(bg), 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.55
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=60)
    me = bpy.data.meshes.new("ground")
    bm.to_mesh(me)
    g = bpy.data.objects.new("ground", me)
    m = bpy.data.materials.new("ground")
    m.use_nodes = True
    m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (*srgb(bg), 1)
    me.materials.append(m)
    sc.collection.objects.link(g)
    for name, loc, energy in (("key", (-6, -8, 10), 1400), ("fill", (9, -5, 5), 450), ("rim", (2, 9, 8), 600)):
        ld = bpy.data.lights.new(name, "AREA")
        ld.energy, ld.size = energy, 8
        ob = bpy.data.objects.new(name, ld)
        ob.location = loc
        ob.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(ob)
    cd = bpy.data.cameras.new("cam")
    cd.type = "ORTHO"
    cam = bpy.data.objects.new("cam", cd)
    sc.collection.objects.link(cam)
    sc.camera = cam
    return cam


def turntable(root, footprint, height, out_dir, stem):
    """Renders the four views; returns {view: path}."""
    cam = bpy.context.scene.camera
    w, d = footprint
    centre = Vector((0, 0, height / 2))
    paths = {}
    for view, direction in VIEWS.items():
        dv = Vector(direction).normalized()
        cam.location = centre + dv * 40
        cam.rotation_euler = (-dv).to_track_quat("-Z", "Y").to_euler()
        cam.data.ortho_scale = max(w, d, height) * 1.35
        cam.data.clip_end = 100
        p = os.path.join(out_dir, f"{stem}_{view}.png")
        bpy.context.scene.render.filepath = p
        bpy.ops.render.render(write_still=True)
        paths[view] = p
    return paths


def contact_sheet(rows, out, title, tile=200):
    """rows: [(label, sublabel, [png, ...])]."""
    from PIL import Image, ImageDraw, ImageFont

    def font(sz):
        f = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
        return ImageFont.truetype(f, sz) if os.path.exists(f) else ImageFont.load_default()

    cols = max(len(r[2]) for r in rows)
    lab = 230
    head = 40
    sheet = Image.new("RGB", (lab + cols * tile, head + len(rows) * tile), (250, 246, 240))
    dr = ImageDraw.Draw(sheet)
    dr.text((10, 8), title, fill=(60, 44, 36), font=font(20))
    for r, (label, sub, pngs) in enumerate(rows):
        y = head + r * tile
        dr.text((10, y + 10), label, fill=(50, 36, 30), font=font(15))
        for k, line in enumerate(sub.split("\n")):
            dr.text((10, y + 34 + k * 15), line, fill=(110, 90, 80), font=font(11))
        for c, p in enumerate(pngs):
            sheet.paste(Image.open(p).convert("RGB").resize((tile, tile)), (lab + c * tile, y))
    sheet.save(out, optimize=True)
    return out
