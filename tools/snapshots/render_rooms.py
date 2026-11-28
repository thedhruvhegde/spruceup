"""Room renderer: rebuilds a room exported by build_rooms.luau in Blender and renders it
from the game's own ViewCamera poses (Input/CameraRig.preset).

    ~/.cargo/bin/lune run tools/snapshots/build_rooms.luau tools/snapshots/out
    <bpy-python> -W ignore tools/snapshots/render_rooms.py tools/snapshots/out docs/snapshots/rooms \
        [--rooms cozy_cabin,...] [--modes corner,top,walk,showcase] [--samples 40] [--width 1280]

What is built, and from which game code:
  * shell walls (1 stud thick, outward), strips cut at doors / windows / height
    profile exactly like Room/Renderer.buildWall; corner posts; window glass.
  * Decor wall panels 0.2 studs INTO the room (Decor/Render.walls), textured with
    the Decor/WallSpec spec rasterised by textures.py; wainscot / baseboard /
    crown trims; canvases (Decor/Render.canvas); floor (Decor/Render.floor:
    base colour, plank / tile / herringbone detail or the WallSpec floor pattern,
    inlay border strips); pipe-kit structures (Decor/Render.pipes).
  * items: every Catalog/Shapes part (tools/art/render_shapes.py builds them
    part-for-part) at Room/Renderer.placementLocalCFrame, item lights at the
    Shapes light anchor with the placed light colour / brightness / range.
  * cutaway: ViewCamera.updateCutaway — the ceiling is hidden outside "walk",
    and in corner / showcase every wall part whose centre faces the camera is
    drawn at 0.85 transparency (CUTAWAY_ALPHA); trims are not cut, like in game.
  * look: decor lighting preset ambient (Decor/Render.ambient) + time of day,
    Visuals/Presets "build" phase exposure, tint, contrast, saturation, bloom.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys
import time
from pathlib import Path

import bpy
import bmesh
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "art"))
import render_shapes as rs  # noqa: E402  (Art's part builder, reused unchanged)
import textures as tx  # noqa: E402

C = Matrix(((-1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
CUTAWAY_ALPHA = 0.85
TEX_DIR = Path(os.environ.get("SNAP_TEX_DIR", "/tmp/spruce_snap_tex"))


def bl(v) -> Vector:
    return Vector((-v[0], v[2], v[1]))


def rb_matrix(m: dict) -> Matrix:
    X, Y, Z, p = m["X"], m["Y"], m["Z"], m["p"]
    M = Matrix(((X[0], Y[0], Z[0], p[0]), (X[1], Y[1], Z[1], p[1]), (X[2], Y[2], Z[2], p[2]), (0, 0, 0, 1)))
    return C @ M @ C


# ---------------------------------------------------------------- materials

_tex_mats: dict = {}


def image_material(name: str, img_path: str, rough: float = 0.85, alpha: float = 1.0, nearest: bool = False,
                   glass: bool = False):
    key = (name, round(alpha, 2), glass)
    if key in _tex_mats:
        return _tex_mats[key]
    m = bpy.data.materials.new(f"{name}_{alpha}")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    img = bpy.data.images.load(img_path, check_existing=True)
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = img
    if nearest:
        tn.interpolation = "Closest"
    nt.links.new(tn.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = rough
    if glass:
        bsdf.inputs["Base Color"].default_value = (*rs.hex_rgb("#C8E4F0"), 1)
        nt.links.remove(nt.links[0])
        alpha = min(alpha, 0.4)
        bsdf.inputs["Roughness"].default_value = 0.05
    if nearest and not glass:
        # canvases: empty pixels are see-through
        nt.links.new(tn.outputs["Alpha"], bsdf.inputs["Alpha"])
    if alpha < 1 and not glass:
        # cutaway ghost: only front faces show (Roblox draws one layer per transparent part)
        geo = nt.nodes.new("ShaderNodeNewGeometry")
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        out = nt.nodes["Material Output"]
        nt.links.new(geo.outputs["Backfacing"], mix.inputs[0])
        nt.links.new(bsdf.outputs[0], mix.inputs[1])
        nt.links.new(tr.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs["Surface"])
    if alpha < 1:
        if nearest and not glass:
            mixn = nt.nodes.new("ShaderNodeMath")
            mixn.operation = "MULTIPLY"
            nt.links.new(tn.outputs["Alpha"], mixn.inputs[0])
            mixn.inputs[1].default_value = alpha
            nt.links.new(mixn.outputs[0], bsdf.inputs["Alpha"])
        else:
            bsdf.inputs["Alpha"].default_value = alpha
    try:
        m.surface_render_method = "BLENDED" if alpha < 1 else "DITHERED"
    except AttributeError:
        pass
    _tex_mats[key] = m
    return m


def flat(hexv: str, kind: str = "plaster", alpha: float = 1.0, emit: float = 0.0):
    return rs.material(rs.hex_rgb(hexv), kind, emit, alpha)


def glass_mat(alpha=0.4):
    # Room/Renderer.glassify: Glass, transparency 0.6, colour (200, 228, 240)
    return rs.material(rs.hex_rgb("#C8E4F0"), "glass", 0.0, alpha)


# ---------------------------------------------------------------- meshes

def mesh_object(name: str, verts: list, faces: list, uvs: list | None = None, collection=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    if uvs is not None:
        uvl = me.uv_layers.new(name="UVMap")
        i = 0
        for poly in me.polygons:
            for li in poly.loop_indices:
                uvl.data[li].uv = uvs[me.loops[li].vertex_index]
            i += 1
    me.validate()
    me.update()
    ob = bpy.data.objects.new(name, me)
    (collection or bpy.context.scene.collection).objects.link(ob)
    return ob


def prism(name, quad_in, quad_out, uv_fn=None, collection=None):
    """quad_in/out: 4 Roblox points each (same order). Returns object."""
    verts = [bl(p) for p in quad_in] + [bl(p) for p in quad_out]
    faces = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    uvs = None
    if uv_fn:
        uvs = [uv_fn(p) for p in quad_in] + [uv_fn(p) for p in quad_out]
    ob = mesh_object(name, verts, faces, uvs, collection)
    # outward normals regardless of winding
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    return ob


def box(name, centre, X, Y, size, material, collection=None):
    X = Vector(X).normalized()
    Y = Vector(Y).normalized()
    Z = X.cross(Y)
    c = Vector(centre)
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    q = []
    for sz in (-1, 1):
        q.append([c + X * sx * hx + Y * sy * hy + Z * sz * hz for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
    ob = prism(name, q[0], q[1], collection=collection)
    ob.data.materials.append(material)
    return ob


def cylinder(name, a, b, d, material, collection=None):
    a, b = bl(a), bl(b)
    axis = b - a
    L = axis.length
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=20, radius1=d / 2, radius2=d / 2, depth=L)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = len(p.vertices) <= 4
    ob = bpy.data.objects.new(name, me)
    rot = axis.normalized().to_track_quat("Z", "Y").to_matrix().to_4x4()
    ob.matrix_world = Matrix.Translation((a + b) / 2) @ rot
    ob.data.materials.append(material)
    (collection or bpy.context.scene.collection).objects.link(ob)
    return ob


# ---------------------------------------------------------------- room build

class Built:
    def __init__(self):
        self.cuttable: list = []  # (object, centre roblox (x, z), normal mats, ghost mats)
        self.ceiling: list = []


def interp(profile, s):
    for (s0, h0), (s1, h1) in zip(profile, profile[1:]):
        if s0 - 1e-6 <= s <= s1 + 1e-6:
            t = 0 if s1 - s0 < 1e-9 else (s - s0) / (s1 - s0)
            return h0 + (h1 - h0) * t
    return profile[-1][1]


def build_walls(room: dict, built: Built, ppu: int):
    TEX_DIR.mkdir(parents=True, exist_ok=True)
    halfwall = room["geometry"].get("halfWall")
    for w in room["walls"]:
        L, a, n = w["length"], w["a"], w["normal"]
        d = ((w["b"][0] - a[0]) / L, (w["b"][1] - a[1]) / L)
        prof = w["profile"]
        Hmax = max(h for _, h in prof)
        Hd = w["decorHeight"]
        glass = w["glass"]
        img = tx.wall_texture(w, ppu)
        path = TEX_DIR / f"{room['id']}_wall{w['index']}.png"
        img.save(path)
        if glass:
            mat_n, mat_g = glass_mat(0.4), glass_mat(0.1)
        else:
            mat_n = image_material(f"{room['id']}_w{w['index']}", str(path))
            mat_g = image_material(f"{room['id']}_w{w['index']}", str(path), alpha=1 - CUTAWAY_ALPHA)

        def P(s, y, o):
            return (a[0] + d[0] * s + n[0] * o, y, a[1] + d[1] * s + n[1] * o)

        def uv(p):
            # p is a Roblox point; recover s from projection on the wall
            s = (p[0] - a[0]) * d[0] + (p[2] - a[1]) * d[1]
            t = (L - s) if w["flipped"] else s
            return (t / L, 1 - p[1] / Hmax)

        cuts = {0.0, L}
        for s, _ in prof:
            cuts.add(round(s, 4))
        for o in w["openings"]:
            cuts.add(round(o["offset"], 4))
            cuts.add(round(o["offset"] + o["width"], 4))
        cuts = sorted(c for c in cuts if -1e-6 <= c <= L + 1e-6)

        def pieces(top_fn, clip_top=None):
            out = []
            for s0, s1 in zip(cuts, cuts[1:]):
                if s1 - s0 < 1e-3:
                    continue
                mid = (s0 + s1) / 2
                h0, h1 = top_fn(s0), top_fn(s1)
                if clip_top is not None:
                    h0, h1 = min(h0, clip_top), min(h1, clip_top)
                op = None
                for o in w["openings"]:
                    if o["offset"] < mid < o["offset"] + o["width"]:
                        op = o
                if op:
                    if op["sill"] > 1e-3:
                        out.append((s0, s1, 0, 0, min(op["sill"], h0), min(op["sill"], h1), op))
                    top = op["sill"] + op["height"]
                    if min(h0, h1) > top + 1e-3:
                        out.append((s0, s1, top, top, h0, h1, None))
                else:
                    out.append((s0, s1, 0, 0, h0, h1, None))
            return out

        prof_fn = lambda s: interp(prof, s)  # noqa: E731
        # shell: from the polygon edge outward 1 stud (Room/Renderer.buildWall)
        # With Decor walls the shell starts at the lowest wall height (Renderer: fromHeight)
        for i, (s0, s1, b0, b1, t0, t1, _) in enumerate(pieces(prof_fn)):
            b0, b1 = max(b0, Hd), max(b1, Hd)
            if t0 - b0 < 1e-3 and t1 - b1 < 1e-3:
                continue
            qi = [P(s0, b0, 0), P(s1, b1, 0), P(s1, t1, 0), P(s0, t0, 0)]
            qo = [P(s0, b0, -1), P(s1, b1, -1), P(s1, t1, -1), P(s0, t0, -1)]
            ob = prism(f"Wall{w['index']}_{i}", qi, qo, uv)
            ob.data.materials.append(mat_n)
            mid = (s0 + s1) / 2
            built.cuttable.append((ob, P(mid, 0, -0.5), mat_n, mat_g))
        # decor panels: 0 .. 0.2 studs into the room, up to the lowest wall height
        if not glass or True:
            pm_n, pm_g = (glass_mat(0.4), glass_mat(0.1)) if glass else (mat_n, mat_g)
            for i, (s0, s1, b0, b1, t0, t1, _) in enumerate(pieces(prof_fn, clip_top=Hd)):
                if t0 - b0 < 1e-3 and t1 - b1 < 1e-3:
                    continue
                qi = [P(s0, b0, 0.2), P(s1, b1, 0.2), P(s1, t1, 0.2), P(s0, t0, 0.2)]
                qo = [P(s0, b0, 0.0), P(s1, b1, 0.0), P(s1, t1, 0.0), P(s0, t0, 0.0)]
                ob = prism(f"DecorWall{w['index']}_{i}", qi, qo, uv)
                ob.data.materials.append(pm_n)
                built.cuttable.append((ob, P((s0 + s1) / 2, 0, 0.1), pm_n, pm_g))
        # window glass (Room/Renderer: 0.1 thick at the middle of the shell)
        for o in w["openings"]:
            if o["kind"] == "window" and not glass:
                s0, s1 = o["offset"], o["offset"] + o["width"]
                y0, y1 = o["sill"], o["sill"] + o["height"]
                qi = [P(s0, y0, -0.45), P(s1, y0, -0.45), P(s1, y1, -0.45), P(s0, y1, -0.45)]
                qo = [P(s0, y0, -0.55), P(s1, y0, -0.55), P(s1, y1, -0.55), P(s0, y1, -0.55)]
                ob = prism(f"WindowGlass{w['index']}", qi, qo)
                ob.data.materials.append(glass_mat(0.25))
                ob.visible_shadow = False
        # corner post at the start vertex
        h = prof[0][1]
        if halfwall and not room["geometry"].get("openAir"):
            h = room["geometry"]["ceilingHeight"]
        col = "#465A46" if glass else w["paint"]
        cpos = (a[0] - n[0] * 0.5, h / 2, a[1] - n[1] * 0.5)
        ob = box(f"Corner{w['index']}", cpos, (d[0], 0, d[1]), (0, 1, 0), (1, h, 1), flat(col))
        built.cuttable.append((ob, cpos, ob.data.materials[0], flat(col, alpha=1 - CUTAWAY_ALPHA)))
        if halfwall:
            # cap rail on half walls
            for i, (s0, s1, b0, b1, t0, t1, op) in enumerate(pieces(prof_fn)):
                if op is None and t0 > 0.5:
                    mid = (s0 + s1) / 2
                    c = P(mid, t0 + 0.15, -0.5)
                    box(f"WallCap{i}", c, (d[0], 0, d[1]), (0, 1, 0), (s1 - s0, 0.3, 1.3), flat("#785C42", "wood"))
    # trims: never cut (they have no DecorWallIndex)
    for t in room["trims"]:
        box(t["name"], t["c"], t["along"], (0, 1, 0), (t["size"][0], t["size"][1], t["size"][2]),
            flat(t["color"], "wood" if t["name"] == "Wainscot" else "plaster"))


def build_floor(room: dict, ppu: int):
    f = room["floor"]
    img = tx.floor_texture(f, ppu)
    path = TEX_DIR / f"{room['id']}_floor.png"
    img.save(path)
    rough = {"tiles": 0.35, "stone": 0.8, "carpet": 0.95, "concrete": 0.9}.get(f["style"], 0.6)
    mat = image_material(f"{room['id']}_floor", str(path), rough=rough)
    bb = f["bbox"]
    W, D = bb["x1"] - bb["x0"], bb["z1"] - bb["z0"]
    poly = f["polygon"]
    top, bot = 0.02, -0.18
    verts = [bl((x, top, z)) for x, z in poly] + [bl((x, bot, z)) for x, z in poly]
    n = len(poly)
    faces = [tuple(range(n)), tuple(range(2 * n - 1, n - 1, -1))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
    uvs = [((x - bb["x0"]) / W, 1 - (z - bb["z0"]) / D) for x, z in poly] * 2
    ob = mesh_object("FloorBase", verts, faces, uvs)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.materials.append(mat)
    for s in f.get("borders") or []:
        ang = s["angle"]
        X = (math.cos(ang), 0, -math.sin(ang))
        box("FloorBorder", (s["cx"], 0.02 + 0.04 + 0.015, s["cz"]), X, (0, 1, 0),
            (s["length"], 0.03, s["width"]), flat(s["color"], f.get("material") or "wood"))


def build_ceiling(room: dict, built: Built):
    g = room["geometry"]
    if g.get("openAir"):
        return
    hf = g["heightfield"]
    rows = hf["rows"]
    nz, nx = len(rows), len(rows[0])
    verts, faces = [], []
    for j in range(nz):
        for i in range(nx):
            verts.append(bl((hf["x0"] + i * hf["step"], rows[j][i] + 0.01, hf["z0"] + j * hf["step"])))
    for j in range(nz - 1):
        for i in range(nx - 1):
            k = j * nx + i
            faces.append((k, k + 1, k + nx + 1, k + nx))
    ob = mesh_object("Ceiling", verts, faces)
    ob.data.materials.append(glass_mat(0.35) if g.get("glassCeiling") else flat("#F5F0E8"))
    sol = ob.modifiers.new("thick", "SOLIDIFY")
    sol.thickness = 0.5
    # Roblox Ambient is not occluded: keep the ceiling out of shadow / bounce rays
    ob.visible_shadow = False
    ob.visible_diffuse = False
    ob.visible_glossy = False
    built.ceiling.append(ob)


def build_canvases(room: dict, built: Built):
    for i, cv in enumerate(room["canvases"]):
        img = tx.canvas_image(cv)
        path = TEX_DIR / f"{room['id']}_canvas{i}.png"
        img.save(path)
        m_n = image_material(f"{room['id']}_cv{i}", str(path), rough=0.7, nearest=True)
        m_g = image_material(f"{room['id']}_cv{i}", str(path), rough=0.7, alpha=1 - CUTAWAY_ALPHA, nearest=True)
        c = Vector(cv["c"])
        X = Vector(cv["along"])  # left -> right as seen from inside
        Y = Vector((0, 1, 0))
        N = Vector(cv["normal"])
        h = cv["side"] / 2
        pts = [c - X * h - Y * h + N * 0.02, c + X * h - Y * h + N * 0.02, c + X * h + Y * h + N * 0.02, c - X * h + Y * h + N * 0.02]
        ob = mesh_object(f"Canvas{cv['wallIndex']}", [bl(p) for p in pts], [(0, 1, 2, 3)], [(0, 0), (1, 0), (1, 1), (0, 1)])
        ob.data.materials.append(m_n)
        built.cuttable.append((ob, tuple(c), m_n, m_g))


def build_pipes(room: dict):
    for p in room["pipes"]:
        mat = flat(p["color"], "metal")
        if p["kind"] == "cyl":
            # the valve wheel is red (#B23A2E) in Decor/Render.pipes; everything else takes the finish
            cylinder("Pipe", p["a"], p["b"], p["d"], mat)
        elif p["kind"] == "ball":
            bm = bmesh.new()
            bmesh.ops.create_uvsphere(bm, u_segments=20, v_segments=10, radius=p["d"] / 2)
            me = bpy.data.meshes.new("Joint")
            bm.to_mesh(me)
            bm.free()
            for poly in me.polygons:
                poly.use_smooth = True
            ob = bpy.data.objects.new("Joint", me)
            ob.location = bl(p["c"])
            ob.data.materials.append(mat)
            bpy.context.scene.collection.objects.link(ob)
        else:
            # Board: same colour and finish as the pipes (Render.pipes applyChoice)
            box("Board", p["c"], p["long"], p["up"], p["size"], mat)


def light_energy(s: dict) -> float:
    b = float(s.get("brightness", 1))
    r = float(s.get("range", 12))
    return 30.0 * b * (r / 12.0) ** 1.6


def build_items(room: dict):
    lights = []
    for it in room["items"]:
        xf = rb_matrix(it["m"])
        rs.build_item(it, xf)
        if it.get("light") and it.get("lightAnchor"):
            s = it.get("lightSettings") or {}
            ld = bpy.data.lights.new("itemlight", "POINT")
            ld.energy = light_energy(s)
            ld.color = rs.hex_rgb(it.get("lightColor") or "#FFD9A0")
            ld.shadow_soft_size = 0.6
            ld.use_shadow = True
            ob = bpy.data.objects.new("itemlight", ld)
            a = it["lightAnchor"]
            # nudge out of the shade / bulb so the light is not fully enclosed
            off = (0, -0.35, 0) if it["surface"] != "wall" else (0, 0, -0.4)
            ob.matrix_world = xf @ Matrix.Translation(bl((a[0] + off[0], a[1] + off[1], a[2] + off[2])))
            bpy.context.scene.collection.objects.link(ob)
            lights.append(ob)
    return lights


# ---------------------------------------------------------------- look

def setup_world(room: dict):
    sc = bpy.context.scene
    amb = room["ambientPreset"]["ambient"]
    look = room["look"]["preset"]
    t = float(room["ambient"].get("timeOfDay", 14))
    day = max(0.0, math.sin(math.pi * (t - 6) / 12))
    world = bpy.data.worlds.new("sky")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    sky = rs.hex_rgb(amb["outdoorAmbient"])
    bg.inputs["Color"].default_value = (*sky, 1)
    bg.inputs["Strength"].default_value = 0.35 + 0.5 * float(amb.get("brightness", 1)) / 2.6 + 0.4 * day
    b = room["geometry"]["bounds"]
    cx, cz = (b["minX"] + b["maxX"]) / 2, (b["minZ"] + b["maxZ"]) / 2
    ext = max(b["maxX"] - b["minX"], b["maxZ"] - b["minZ"])
    # Roblox Ambient lights every surface evenly; ceilings are cut away in game, so a big soft
    # area light above the room stands in for Ambient + ColorShift_Top.
    top = look.get("colorShiftTop") or "#FFFFFF"
    a_rgb = [0.5 + 0.5 * x for x in rs.hex_rgb(top)]
    ld = bpy.data.lights.new("ambient_fill", "AREA")
    ld.shape = "RECTANGLE"
    ld.size = ext * 1.2
    ld.size_y = ext * 1.2
    ld.energy = ext * ext * (5.0 + 4.0 * float(amb.get("brightness", 1)))
    ld.color = tuple(a_rgb)
    ob = bpy.data.objects.new("ambient_fill", ld)
    ob.location = bl((cx, room["geometry"]["ceilingHeight"] + 16, cz))
    bpy.context.scene.collection.objects.link(ob)
    if day > 0.05:
        sd = bpy.data.lights.new("sun", "SUN")
        sd.energy = 2.6 * day
        warm = rs.hex_rgb("#FFE2B0" if day < 0.6 else "#FFF6EA")
        sd.color = warm
        sd.angle = math.radians(4)
        so = bpy.data.objects.new("sun", sd)
        elev = math.radians(20 + 55 * day)
        az = math.radians(35 + (t - 12) * 12)
        dirv = Vector((math.cos(elev) * math.sin(az), -math.cos(elev) * math.cos(az), math.sin(elev)))
        so.rotation_euler = (-dirv).to_track_quat("-Z", "Y").to_euler()
        bpy.context.scene.collection.objects.link(so)
    # plot ground outside the room
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=400)
    g = rs._mesh_obj("ground", bm, False)
    g.location = bl((cx, -1.0, cz))
    g.data.materials.append(flat("#D8CCB8", "stone"))
    sc.collection.objects.link(g)
    # a little extra exposure for the dark presets so the furniture reads in a still image
    dark = {"candlelit": 1.0, "moody": 0.55, "cozy": 0.35, "neon": 0.5}.get(room["ambient"].get("preset"), 0.15)
    sc.view_settings.exposure = float(look.get("exposure", 0)) + dark


def post_process(path: str, room: dict):
    import numpy as np
    from PIL import Image, ImageFilter
    look = room["look"]["preset"]
    cc = look.get("colorCorrection") or {}
    im = Image.open(path).convert("RGB")
    a = np.asarray(im).astype(np.float32) / 255.0
    tint = np.array(tx.hex_rgb8(cc.get("tint", "#FFFFFF")), dtype=np.float32) / 255.0
    a = a * tint
    a = a + float(cc.get("brightness", 0))
    con = float(cc.get("contrast", 0))
    a = (a - 0.5) * (1 + con) + 0.5
    sat = float(cc.get("saturation", 0))
    grey = a.mean(axis=2, keepdims=True)
    a = grey + (a - grey) * (1 + sat)
    a = np.clip(a, 0, 1)
    bloom = look.get("bloom") or {}
    inten = float(bloom.get("intensity", 0))
    if inten > 0:
        lum = a.max(axis=2, keepdims=True)
        thr = 0.82
        bright = np.clip((lum - thr) / (1 - thr), 0, 1) * a
        bimg = Image.fromarray((bright * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(float(bloom.get("size", 24)) * 0.5))
        a = np.clip(a + np.asarray(bimg).astype(np.float32) / 255.0 * inten * 0.6, 0, 1)
    Image.fromarray((a * 255).astype(np.uint8)).save(path, optimize=True)


# ---------------------------------------------------------------- cameras

def set_camera(pose: dict, aspect: float):
    sc = bpy.context.scene
    cam = sc.camera
    if cam is None:
        cd = bpy.data.cameras.new("cam")
        cam = bpy.data.objects.new("cam", cd)
        sc.collection.objects.link(cam)
        sc.camera = cam
    pos = pose["position"]
    lk = pose["look"]
    look = Vector((lk["x"], lk["y"], lk["z"])).normalized()
    up = Vector((0, 1, 0))
    if abs(look.dot(up)) > 0.999:
        up = Vector((-math.sin(pose["yaw"]), 0, -math.cos(pose["yaw"])))
    right = look.cross(up).normalized()
    cup = right.cross(look).normalized()
    R = Matrix(((right.x, cup.x, -look.x), (right.y, cup.y, -look.y), (right.z, cup.z, -look.z)))
    M = R.to_4x4()
    M.translation = Vector((pos["x"], pos["y"], pos["z"]))
    cam.matrix_world = _cam_world(M)
    cam.data.type = "PERSP"
    cam.data.sensor_fit = "VERTICAL"
    cam.data.angle_y = math.radians(max(10, min(100, pose["fov"])))
    cam.data.clip_start = 0.1
    cam.data.clip_end = 1000
    return cam


def _cam_world(M: Matrix) -> Matrix:
    # columns of M (Roblox): right, up, back. Blender camera: local X right, Y up, -Z forward.
    R = M.to_3x3()
    right, up, back = R.col[0], R.col[1], R.col[2]
    rb_ = Matrix((bl(right), bl(up), bl(back))).transposed()
    out = rb_.to_4x4()
    out.translation = bl(M.translation)
    return out


def apply_cutaway(built: Built, mode: str, pose: dict, room: dict):
    b = room["geometry"]["bounds"]
    cx, cz = (b["minX"] + b["maxX"]) / 2, (b["minZ"] + b["maxZ"]) / 2
    ext = max(b["maxX"] - b["minX"], b["maxZ"] - b["minZ"], 1)
    pos = pose["position"]
    tc = Vector((pos["x"] - cx, pos["z"] - cz))
    inside = mode in ("walk", "wall")
    for ob, c, m_n, m_g in built.cuttable:
        cut = False
        if not inside and mode != "top" and tc.length > 0.01:
            rel = Vector((c[0] - cx, c[2] - cz))
            cut = rel.length > ext * 0.2 and rel.dot(tc.normalized()) > rel.length * 0.35
        ob.data.materials[0] = m_g if cut else m_n
        ob.visible_shadow = not cut
    for ob in built.ceiling:
        ob.hide_render = not inside


# ---------------------------------------------------------------- main

def render_room(room: dict, outdir: Path, modes: list[str], samples: int, width: int, height: int, ppu: int):
    rs.reset_scene()
    _tex_mats.clear()
    sc = rs.setup_render(width, samples, square=False, height=height)
    sc.cycles.max_bounces = 5
    sc.cycles.light_sampling_threshold = 0.01
    sc.view_settings.view_transform = "AgX"
    try:
        sc.view_settings.look = "AgX - Base Contrast"
    except TypeError:
        pass
    built = Built()
    build_walls(room, built, ppu)
    build_floor(room, ppu)
    build_ceiling(room, built)
    build_canvases(room, built)
    build_pipes(room)
    build_items(room)
    setup_world(room)
    out = []
    poses = room["camera"]["poses"]
    for mode in modes:
        key = {"corner": "hero", "cornerwide": "corner%d" % poses.get("heroCorner", 0)}.get(mode, mode)
        pose = poses[key]
        set_camera(pose, width / height)
        apply_cutaway(built, "corner" if key.startswith("corner") else key, pose, room)
        path = outdir / f"{room['id']}_{mode}.png"
        t0 = time.time()
        rs.render_to(str(path))
        post_process(str(path), room)
        print(f"  {path.name}  {time.time() - t0:.1f}s", flush=True)
        out.append(path)
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("indir")
    ap.add_argument("outdir")
    ap.add_argument("--rooms", default="")
    ap.add_argument("--modes", default="corner,top")
    ap.add_argument("--all-modes", default="", help="rooms that get corner,top,walk,showcase")
    ap.add_argument("--samples", type=int, default=40)
    ap.add_argument("--width", type=int, default=1280)
    ap.add_argument("--height", type=int, default=720)
    ap.add_argument("--ppu", type=int, default=24)
    a = ap.parse_args(argv)
    indir, outdir = Path(a.indir), Path(a.outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    index = json.loads((indir / "index.json").read_text())
    want = set(filter(None, a.rooms.split(",")))
    full = set(filter(None, a.all_modes.split(",")))
    for entry in index:
        if want and entry["id"] not in want:
            continue
        room = json.loads((indir / f"{entry['id']}.json").read_text())
        modes = ["corner", "top", "walk", "showcase"] if entry["id"] in full else a.modes.split(",")
        print(room["id"], modes, flush=True)
        render_room(room, outdir, modes, a.samples, a.width, a.height, a.ppu)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    main(args)
