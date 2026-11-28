"""Shapes preview renderer: rebuilds Catalog/Shapes part specs in Blender and renders them.

Shows what the IN-GAME procedural furniture looks like: every part is the same
Roblox primitive (block, wedge, cylinder, ball) with the same size, offset,
orientation, colour, material class, transparency and glow as the Builder makes.
Blocks are NOT bevelled, because Roblox parts are not.

    lune run tools/art/shapes_export.luau art/out/shapes.json
    <bpy-python> -W ignore tools/art/render_shapes.py art/out/shapes.json docs/art/review/after \
        [--set refs|items|all] [--keys sofa_box,bed] [--size 224] [--samples 24]

Writes one tile per entry to <out>/tiles/ (gitignored copies go to art/out when
--tiles-dir is given) and labelled contact sheets <out>/<sheet>.png (PIL).

Axes: Roblox item frame (x right, y up, front = -z) -> Blender (-x, z, y), so
the front faces Blender -Y (style bible) and handedness is preserved.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys
from pathlib import Path

import bpy
import bmesh
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rbx_materials as rm  # noqa: E402

# ---------------------------------------------------------------- colour + material

def srgb_to_linear(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def hex_rgb(h: str | None, default: str = "#D8D8D8") -> tuple[float, float, float]:
    h = (h or default).lstrip("#")
    if len(h) != 6:
        h = default.lstrip("#")
    return tuple(srgb_to_linear(int(h[i:i + 2], 16) / 255) for i in (0, 2, 4))  # type: ignore[return-value]


# material class -> (roughness, metallic, specular-ish)
MAT = {
    "wood": (0.62, 0.0), "fabric": (0.92, 0.0), "leather": (0.5, 0.0), "metal": (0.32, 0.85),
    "glass": (0.08, 0.0), "stone": (0.82, 0.0), "brick": (0.88, 0.0), "plaster": (0.9, 0.0),
    "tile": (0.28, 0.0), "marble": (0.22, 0.0), "plastic": (0.42, 0.0), "neon": (0.5, 0.0),
}
_mat_cache: dict = {}


def material(rgb, kind: str, emit: float = 0.0, alpha: float = 1.0):
    key = (tuple(round(c, 4) for c in rgb), kind, round(emit, 2), round(alpha, 2))
    if key in _mat_cache:
        return _mat_cache[key]
    m = bpy.data.materials.new(f"m{len(_mat_cache)}")
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    rough, metal = MAT.get(kind, MAT["plastic"])
    bsdf.inputs["Base Color"].default_value = (*rgb, 1)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    if kind == "fabric":
        bsdf.inputs["Sheen Weight"].default_value = 0.4
    if emit > 0:
        bsdf.inputs["Emission Color"].default_value = (*rgb, 1)
        bsdf.inputs["Emission Strength"].default_value = emit
    if alpha < 1:
        bsdf.inputs["Alpha"].default_value = alpha
        try:
            m.surface_render_method = "BLENDED"
        except AttributeError:
            pass
    _mat_cache[key] = m
    return m


# ---------------------------------------------------------------- geometry

def to_bl(x: float, y: float, z: float) -> Vector:
    return Vector((-x, z, y))


def _mesh_obj(name: str, bm: bmesh.types.BMesh, smooth: bool):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    if smooth:
        for poly in me.polygons:
            poly.use_smooth = len(poly.vertices) <= 4  # caps (ngons) stay flat
    ob = bpy.data.objects.new(name, me)
    return ob


def make_part(p: dict, xform: Matrix, index: int = 0):
    # Parts that share a face would z-fight (Cycles shades that black). Grow each
    # part by a tiny, index-dependent amount so the later part wins, like Roblox
    # does most of the time for same-coloured parts.
    j = 0.002 * (1 + index % 9)
    sx, sy, sz = (v + j for v in p["size"])
    cx, cy, cz = p["pos"]
    shape = p["shape"]
    bm = bmesh.new()
    smooth = False
    if shape == "block":
        bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=Vector((sx, sz, sy)), verts=bm.verts)
    elif shape == "ball":
        bmesh.ops.create_uvsphere(bm, u_segments=32, v_segments=16, radius=sx / 2)
        smooth = True
    elif shape == "cylinder":
        axis = p.get("axis", "y")
        if axis == "y":
            d, length = sx, sy
            rot = Matrix.Identity(4)
        elif axis == "x":
            d, length = sy, sx
            rot = Matrix.Rotation(math.pi / 2, 4, "Y")
        else:  # z (Roblox) -> Blender y
            d, length = sx, sz
            rot = Matrix.Rotation(math.pi / 2, 4, "X")
        bmesh.ops.create_cone(bm, cap_ends=True, segments=32, radius1=d / 2, radius2=d / 2, depth=length,
                              matrix=rot)
        smooth = True
    elif shape == "wedge":
        f = int(p.get("facing", 0)) % 4
        # profile in Roblox coords centred on the part: tall side at +z for facing 0,
        # rotated about +y by f quarter turns (+z -> +x).
        hx, hy, hz = sx / 2, sy / 2, sz / 2
        # local wedge (facing 0) before rotation, with the extent along the rotated axes
        if f % 2 == 1:
            ax, az = hz, hx  # local x extent, local z extent before rotation
        else:
            ax, az = hx, hz
        local = []
        for xs in (-ax, ax):
            local += [(xs, -hy, -az), (xs, -hy, az), (xs, hy, az)]
        th = f * math.pi / 2
        c, s = math.cos(th), math.sin(th)
        verts = []
        for (x, y, z) in local:
            rx = x * c + z * s
            rz = -x * s + z * c
            verts.append(bm.verts.new(to_bl(rx, y, rz)))
        a0, a1, a2, b0, b1, b2 = verts
        for face in ((a0, a2, a1), (b0, b1, b2), (a0, a1, b1, b0), (a1, a2, b2, b1), (a2, a0, b0, b2)):
            try:
                bm.faces.new(face)
            except ValueError:
                pass
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    else:
        bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=Vector((sx, sz, sy)), verts=bm.verts)
    ob = _mesh_obj(p.get("slot", "part"), bm, smooth)
    ob.matrix_world = xform @ Matrix.Translation(to_bl(cx, cy, cz))
    return ob


def part_material(item: dict, p: dict, light_on: bool):
    """Same decisions as Catalog/Builder.applySlots, drawn with rbx_materials shaders."""
    colors = item.get("colors") or {}
    mats = item.get("mats") or {}
    enums = item.get("enums") or {}
    hexv = p.get("fixedColor") or colors.get(p["slot"]) or "#D8D8D8"
    kind = p.get("material") or mats.get(p["slot"]) or "plastic"
    enum = p.get("enum") or (None if p.get("material") else enums.get(p["slot"])) or rm.enum_for(kind)
    if kind == "glass" or enum == "Glass":
        kind, enum = "glass", "Glass"
    emit = 0.0
    if p.get("emissive"):
        if light_on:
            if kind == "glass" and not p.get("fixedColor") and item.get("lightColor"):
                hexv = item["lightColor"]
            if p.get("softGlow"):
                # big glowing faces: Builder lights them as bright matte SmoothPlastic
                return rm.material("SmoothPlastic", hex_rgb(_mix_hex(hexv, "#FFFFFF", 0.3)), 1.0, 0.35)
            return rm.material("Neon", hex_rgb(hexv), 1.0, 1.2)
        if kind == "neon":
            enum = "SmoothPlastic"
    elif kind == "neon":
        return rm.material("Neon", hex_rgb(hexv), 1.0, 1.2)
    alpha = 1.0 - float(p.get("transparency") or 0)
    if enum == "Glass" and alpha == 1.0:
        alpha = 0.6  # data/materials.json clear glass: transparency 0.55
    return rm.material(enum, hex_rgb(hexv), alpha, emit)


def _mix_hex(a: str, b: str, t: float) -> str:
    a, b = a.lstrip("#"), b.lstrip("#")
    ca = [int(a[i:i + 2], 16) for i in (0, 2, 4)]
    cb = [int(b[i:i + 2], 16) for i in (0, 2, 4)]
    return "#%02X%02X%02X" % tuple(round(x + (y - x) * t) for x, y in zip(ca, cb))


_pat_cache: dict = {}


def pattern_material(base_hex: str, print_hex: str | None, png: str, studs_per_tile: float, kind: str = "fabric"):
    """Slot print preview: the PNG's alpha mixes the print colour over the slot colour,
    box-projected in object space at studsPerTile (what a Roblox Texture per face does)."""
    key = (base_hex, print_hex, png, studs_per_tile, kind)
    if key in _pat_cache:
        return _pat_cache[key]
    m = bpy.data.materials.new(f"pat{len(_pat_cache)}")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    rough, metal = MAT.get(kind, MAT["plastic"])
    bsdf.inputs["Roughness"].default_value = rough
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping")
    sc = 1.0 / max(0.1, studs_per_tile)
    mp.inputs["Scale"].default_value = (sc, sc, sc)
    img = nt.nodes.new("ShaderNodeTexImage")
    img.image = bpy.data.images.load(str(Path(png).resolve()), check_existing=True)
    img.projection = "BOX"
    img.projection_blend = 0.15
    nt.links.new(tc.outputs["Object"], mp.inputs["Vector"])
    nt.links.new(mp.outputs["Vector"], img.inputs["Vector"])
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.inputs["A"].default_value = (*hex_rgb(base_hex), 1)
    nt.links.new(img.outputs["Alpha"], mix.inputs["Factor"])
    if print_hex:
        mul = nt.nodes.new("ShaderNodeMix")
        mul.data_type = "RGBA"
        mul.blend_type = "MULTIPLY"
        mul.inputs["Factor"].default_value = 1.0
        nt.links.new(img.outputs["Color"], mul.inputs["A"])
        mul.inputs["B"].default_value = (*hex_rgb(print_hex), 1)
        nt.links.new(mul.outputs["Result"], mix.inputs["B"])
    else:
        nt.links.new(img.outputs["Color"], mix.inputs["B"])
    nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    _pat_cache[key] = m
    return m


def build_item(item: dict, xform: Matrix | None = None, collection=None, light_on: bool | None = None):
    """Instantiate an exported item spec. xform is a Blender-space matrix for the pivot."""
    xform = xform or Matrix.Identity(4)
    col = collection or bpy.context.scene.collection
    on = item.get("light", False) if light_on is None else light_on
    patterns = item.get("patterns") or {}
    objs = []
    for i, p in enumerate(item["parts"]):
        ob = make_part(p, xform, i)
        pat = patterns.get(p["slot"]) if not p.get("emissive") and not p.get("fixedColor") else None
        if pat:
            base = (item.get("colors") or {}).get(p["slot"], "#D8D8D8")
            kind = p.get("material") or (item.get("mats") or {}).get(p["slot"]) or "fabric"
            ob.data.materials.append(pattern_material(base, pat.get("color"), pat["png"], pat["spt"], kind))
        else:
            ob.data.materials.append(part_material(item, p, on))
        col.objects.link(ob)
        objs.append(ob)
    return objs


def add_item_light(item: dict, xform: Matrix, energy: float = 40.0, collection=None):
    a = item.get("lightAnchor")
    if not item.get("light") or not a:
        return None
    ld = bpy.data.lights.new("itemlight", "POINT")
    ld.energy = energy
    ld.color = hex_rgb(item.get("lightColor") or "#FFD9A0")
    ld.shadow_soft_size = 0.3
    ob = bpy.data.objects.new("itemlight", ld)
    ob.matrix_world = xform @ Matrix.Translation(to_bl(*a) + Vector((0, -0.25, 0)))
    (collection or bpy.context.scene.collection).objects.link(ob)
    return ob


# ---------------------------------------------------------------- studio

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mat_cache.clear()
    _pat_cache.clear()
    rm.reset()


def setup_render(size: int, samples: int, square: bool = True, height: int | None = None):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = True
    try:
        sc.cycles.denoiser = "OPENIMAGEDENOISE"
    except TypeError:
        pass
    sc.cycles.max_bounces = 4
    sc.cycles.transparent_max_bounces = 8
    sc.render.resolution_x = size
    sc.render.resolution_y = size if square else (height or size)
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.view_settings.exposure = 0.0
    return sc


def studio(bg: str = "#EFE6DA"):
    sc = bpy.context.scene
    world = bpy.data.worlds.new("studio")
    sc.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (*hex_rgb(bg), 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.55
    # ground: a soft cyclorama floor
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=60)
    ground = _mesh_obj("ground", bm, False)
    ground.data.materials.append(material(hex_rgb(bg), "plaster"))
    sc.collection.objects.link(ground)
    lights = []
    for name, loc, energy, size, col in (
        ("key", (-6, -8, 10), 1400, 8, "#FFF1E0"),
        ("fill", (9, -5, 5), 450, 10, "#E6EEFF"),
        ("rim", (2, 9, 8), 600, 6, "#FFE6CC"),
    ):
        ld = bpy.data.lights.new(name, "AREA")
        ld.energy = energy
        ld.size = size
        ld.color = hex_rgb(col)
        ob = bpy.data.objects.new(name, ld)
        ob.location = loc
        direction = -Vector(loc)
        ob.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(ob)
        lights.append(ob)
    return ground, lights


def frame_camera(bmin: Vector, bmax: Vector, direction=(0.62, -1.0, 0.62), margin: float = 1.18):
    sc = bpy.context.scene
    cam = sc.camera
    if cam is None:
        cd = bpy.data.cameras.new("cam")
        cam = bpy.data.objects.new("cam", cd)
        sc.collection.objects.link(cam)
        sc.camera = cam
    cam.data.type = "ORTHO"
    centre = (bmin + bmax) / 2
    d = Vector(direction).normalized()
    cam.location = centre + d * 60
    cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    cam.data.clip_end = 200
    # project the bbox corners onto the camera plane to get the ortho scale
    rot = cam.rotation_euler.to_matrix()
    right, up = rot @ Vector((1, 0, 0)), rot @ Vector((0, 1, 0))
    xs, ys = [], []
    for cx in (bmin.x, bmax.x):
        for cy in (bmin.y, bmax.y):
            for cz in (bmin.z, bmax.z):
                v = Vector((cx, cy, cz)) - centre
                xs.append(v.dot(right))
                ys.append(v.dot(up))
    span = max(max(xs) - min(xs), max(ys) - min(ys))
    cam.data.ortho_scale = max(0.5, span * margin)
    # recentre on the projected box
    off = right * (max(xs) + min(xs)) / 2 + up * (max(ys) + min(ys)) / 2
    cam.location += off
    return cam


def item_bounds(item: dict):
    w, d = item["footprint"]
    h = item["height"]
    return Vector((-w / 2, -d / 2, 0)), Vector((w / 2, d / 2, h))


def render_to(path: str):
    sc = bpy.context.scene
    sc.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


def clear_items(keep: set):
    for ob in list(bpy.data.objects):
        if ob.name not in keep and ob.type in ("MESH", "LIGHT") and ob.get("studio") is None:
            bpy.data.objects.remove(ob, do_unlink=True)
    for me in list(bpy.data.meshes):
        if me.users == 0:
            bpy.data.meshes.remove(me)


# ---------------------------------------------------------------- sheets

def font(size: int):
    from PIL import ImageFont
    for f in ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/truetype/freefont/FreeSans.ttf"):
        if os.path.exists(f):
            return ImageFont.truetype(f, size)
    return ImageFont.load_default()


def contact_sheet(tiles: list[tuple[str, str, str]], out: str, title: str, cols: int = 8, tile: int = 224):
    """tiles: (png path, label, sublabel)."""
    from PIL import Image, ImageDraw
    lab = 34
    rows = max(1, math.ceil(len(tiles) / cols))
    head = 44
    sheet = Image.new("RGB", (cols * tile, head + rows * (tile + lab)), (250, 246, 240))
    dr = ImageDraw.Draw(sheet)
    dr.text((12, 10), title, fill=(60, 44, 36), font=font(22))
    f1, f2 = font(13), font(11)
    for i, (png, label, sub) in enumerate(tiles):
        r, c = divmod(i, cols)
        x, y = c * tile, head + r * (tile + lab)
        try:
            im = Image.open(png).convert("RGB").resize((tile, tile))
            sheet.paste(im, (x, y))
        except OSError:
            dr.rectangle((x, y, x + tile, y + tile), outline=(200, 0, 0))
        dr.text((x + 6, y + tile + 2), label[:30], fill=(50, 36, 30), font=f1)
        dr.text((x + 6, y + tile + 18), sub[:36], fill=(120, 100, 90), font=f2)
    sheet.save(out, optimize=True)
    print("sheet", out, len(tiles))


# ---------------------------------------------------------------- main

def render_entries(entries: list[dict], tiles_dir: Path, size: int, samples: int):
    reset_scene()
    setup_render(size, samples)
    ground, lights = studio()
    keep = {ground.name, *(l.name for l in lights)}
    out = []
    for e in entries:
        clear_items(keep)
        objs = build_item(e)
        add_item_light(e, Matrix.Identity(4), energy=25)
        bmin, bmax = item_bounds(e)
        surf = e.get("surfaces") or ["floor"]
        # ceiling items hang: lift them so the ground shadow reads, wall items face front
        direction = (0.35, -1.0, 0.35) if surf[0] == "wall" else (0.62, -1.0, 0.62)
        frame_camera(bmin, bmax, direction)
        path = tiles_dir / f"{e['id']}.png"
        render_to(str(path))
        out.append(path)
    return out


def main(argv: list[str]):
    ap = argparse.ArgumentParser()
    ap.add_argument("shapes")
    ap.add_argument("outdir")
    ap.add_argument("--set", default="refs", choices=["refs", "items", "all"])
    ap.add_argument("--keys", default="")
    ap.add_argument("--size", type=int, default=224)
    ap.add_argument("--samples", type=int, default=20)
    ap.add_argument("--tiles-dir", default="art/out/tiles")
    ap.add_argument("--cols", type=int, default=8)
    ap.add_argument("--label", default="")
    a = ap.parse_args(argv)
    data = json.loads(Path(a.shapes).read_text())
    outdir = Path(a.outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    tiles_dir = Path(a.tiles_dir) / (a.label or outdir.name)
    tiles_dir.mkdir(parents=True, exist_ok=True)
    keys = set(filter(None, a.keys.split(",")))
    sets = []
    if a.set in ("refs", "all"):
        sets.append(("families", data["refs"]))
    if a.set in ("items", "all"):
        sets.append(("items", data["items"]))
    for name, entries in sets:
        if keys:
            entries = [e for e in entries if e["key"] in keys or e["id"] in keys]
        render_entries(entries, tiles_dir, a.size, a.samples)
        by_cat: dict[str, list] = {}
        for e in entries:
            by_cat.setdefault(e["category"], []).append(e)
        for cat, es in sorted(by_cat.items()):
            tiles = [(str(tiles_dir / f"{e['id']}.png"), e["key"] if name == "families" else e["id"],
                      f"{e['footprint'][0]}x{e['footprint'][1]}x{e['height']}  {len(e['parts'])} parts")
                     for e in es]
            contact_sheet(tiles, str(outdir / f"{name}_{cat}.png"),
                          f"Spruce Up {name}: {cat} ({a.label or outdir.name})", cols=a.cols, tile=a.size)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    main(args)
