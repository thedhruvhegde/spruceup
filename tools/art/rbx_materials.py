"""Procedural Blender shaders that approximate Roblox's built-in Enum.Material looks.

Shared by tools/art/render_shapes.py, tools/art/render_showcase.py and the
Snapshots agent (tools/snapshots). Import it after bpy:

    import bpy
    import rbx_materials as rm                    # sys.path: tools/art
    mat = rm.material("Wood", (0.8, 0.5, 0.3))    # linear RGB
    mat = rm.material("Carpet", rgb, alpha=1.0)
    enum = rm.enum_for("fabric", role="carpet")   # data/materials.json mapping -> "Carpet"

Textures are evaluated in OBJECT space at 1 Blender unit = 1 stud, so grain,
weave, brick courses and tile grout come out at Roblox-like scales. The look
per material (all procedural, no image files):

    Wood         ring bands along X (wave texture + noise warp), fine streaks, bump
    WoodPlanks   Wood plus plank seams every ~1 stud and staggered butt joints
    Fabric       two crossed fine waves (weave), sheen, high roughness
    Leather      Voronoi pebble grain bump, mid roughness
    Marble       distorted thin veins over a pale base, glossy
    Granite      dense speckle (two noise scales), semi-gloss
    Slate        layered dark noise, rough, slight cleft bump
    Concrete     soft blotches + pores
    Plaster      very soft low-frequency mottling
    Brick        running-bond courses with mortar lines
    Cobblestone  Voronoi cells with dark joints
    CeramicTiles square tiles with grout lines, glossy
    ClayRoofTiles/RoofShingles  overlapping courses
    Carpet       dense high-frequency pile bump, matte
    Grass        green speckle + strong bump (leaves)
    Pebble/Sand  Voronoi / fine-noise granules
    Metal/Foil/DiamondPlate  metallic, brushed noise / crinkle / tread bump
    Rubber, Cardboard, SmoothPlastic, Plastic
    Glass        alpha + low roughness;  Neon: emission;  ForceField: iridescent alpha
"""
from __future__ import annotations

import json
from pathlib import Path

import bpy

ROOT = Path(__file__).resolve().parents[2]
_CFG = None
_cache: dict = {}


def config() -> dict:
    global _CFG
    if _CFG is None:
        _CFG = json.loads((ROOT / "data" / "materials.json").read_text())
    return _CFG


def enum_for(key: str | None, role: str | None = None, options: list | None = None) -> str:
    """Python mirror of Catalog/MaterialMap.roleChoice + resolve -> Enum.Material name."""
    cfg = config()
    first = options[0] if options else None
    r = cfg.get("roles", {}).get(role) if role else None
    base = r["base"] if r else role
    if base and base in cfg["materials"]:
        allowed = first is None or first == base or (first == "plastic" and base in (options or []))
        if allowed and key in (None, base):
            return r["enum"] if r else cfg["materials"][base]["enum"]
    k = key or first or cfg.get("defaultMaterial", "plastic")
    if k == "wood":
        wood = cfg["woods"].get(cfg.get("defaultWood", "oak"))
        return wood["baseMaterial"] if wood else "Wood"
    m = cfg["materials"].get(k)
    return m["enum"] if m else "SmoothPlastic"


# ---------------------------------------------------------------- node helpers

class _G:
    def __init__(self, mat):
        self.nt = mat.node_tree
        self.bsdf = self.nt.nodes["Principled BSDF"]
        tc = self.nt.nodes.new("ShaderNodeTexCoord")
        self.co = tc.outputs["Object"]

    def node(self, kind, **inputs):
        n = self.nt.nodes.new(kind)
        for k, v in inputs.items():
            if k in n.inputs:
                if hasattr(v, "is_linked") or hasattr(v, "links"):
                    self.nt.links.new(v, n.inputs[k])
                else:
                    n.inputs[k].default_value = v
            else:
                setattr(n, k if hasattr(n, k) else k.lower(), v)
        return n

    def link(self, a, b):
        self.nt.links.new(a, b)

    def vec(self, scale=(1, 1, 1)):
        m = self.node("ShaderNodeMapping")
        m.inputs["Scale"].default_value = scale
        self.link(self.co, m.inputs["Vector"])
        return m.outputs["Vector"]

    def noise(self, scale, detail=4.0, rough=0.5, vec=None):
        n = self.node("ShaderNodeTexNoise", Scale=scale, Detail=detail, Roughness=rough)
        self.link(vec or self.co, n.inputs["Vector"])
        return n

    def ramp_mul(self, fac_socket, rgb, lo, hi):
        """base colour * mix(lo, hi) by fac."""
        mix = self.node("ShaderNodeMix", data_type="RGBA", blend_type="MULTIPLY")
        mix.inputs["Factor"].default_value = 1.0
        mix.inputs["A"].default_value = (*rgb, 1)
        mr = self.node("ShaderNodeMapRange", **{"From Min": 0.0, "From Max": 1.0, "To Min": lo, "To Max": hi})
        self.link(fac_socket, mr.inputs["Value"])
        cv = self.node("ShaderNodeCombineColor")
        for ch in ("Red", "Green", "Blue"):
            self.link(mr.outputs["Result"], cv.inputs[ch])
        self.link(cv.outputs["Color"], mix.inputs["B"])
        return mix.outputs["Result"]

    def bump(self, height_socket, strength=0.3, distance=0.05):
        b = self.node("ShaderNodeBump", Strength=strength, Distance=distance)
        self.link(height_socket, b.inputs["Height"])
        self.link(b.outputs["Normal"], self.bsdf.inputs["Normal"])

    def color(self, socket):
        self.link(socket, self.bsdf.inputs["Base Color"])

    def set(self, **kw):
        names = {"rough": "Roughness", "metal": "Metallic", "sheen": "Sheen Weight", "coat": "Coat Weight"}
        for k, v in kw.items():
            self.bsdf.inputs[names[k]].default_value = v


# ---------------------------------------------------------------- materials

def _wood(g, rgb, planks=False):
    v = g.vec((1, 1, 1))
    warp = g.noise(0.6, 3, 0.5, v)
    wave = g.node("ShaderNodeTexWave", wave_type="BANDS", bands_direction="X", Scale=0.7, Distortion=3.0,
                  **{"Detail": 2.0, "Detail Scale": 0.8, "Detail Roughness": 0.4})
    g.link(v, wave.inputs["Vector"])
    streak = g.node("ShaderNodeTexNoise", Scale=22.0, Detail=2.0)
    sv = g.vec((6.0, 0.6, 0.6))
    g.link(sv, streak.inputs["Vector"])
    mix = g.node("ShaderNodeMix", data_type="FLOAT", Factor=0.25)
    g.link(wave.outputs["Fac"], mix.inputs["A"])
    g.link(streak.outputs["Fac"], mix.inputs["B"])
    fac = mix.outputs["Result"]
    if planks:
        br = g.node("ShaderNodeTexBrick", Offset=0.5, **{"Mortar Size": 0.012, "Brick Width": 4.0, "Row Height": 1.0,
                                                          "Scale": 1.0})
        g.link(v, br.inputs["Vector"])
        mul = g.node("ShaderNodeMath", operation="MULTIPLY")
        g.link(fac, mul.inputs[0])
        inv = g.node("ShaderNodeMath", operation="SUBTRACT", **{"Value": 1.0})
        inv.inputs[0].default_value = 1.0
        g.link(br.outputs["Fac"], inv.inputs[1])
        g.link(inv.outputs["Value"], mul.inputs[1])
        fac = mul.outputs["Value"]
    g.color(g.ramp_mul(fac, rgb, 0.88, 1.04))
    g.bump(fac, 0.06, 0.02)
    g.set(rough=0.62)
    _ = warp


def _fabric(g, rgb, freq=9.0, pile=False):
    v = g.vec((1, 1, 1))
    a = g.node("ShaderNodeTexWave", wave_type="BANDS", bands_direction="X", Scale=freq, Distortion=0.3)
    b = g.node("ShaderNodeTexWave", wave_type="BANDS", bands_direction="Y", Scale=freq, Distortion=0.3)
    c = g.node("ShaderNodeTexWave", wave_type="BANDS", bands_direction="Z", Scale=freq, Distortion=0.3)
    for n in (a, b, c):
        g.link(v, n.inputs["Vector"])
    m1 = g.node("ShaderNodeMath", operation="MULTIPLY")
    g.link(a.outputs["Fac"], m1.inputs[0])
    g.link(b.outputs["Fac"], m1.inputs[1])
    m2 = g.node("ShaderNodeMath", operation="ADD")
    g.link(m1.outputs["Value"], m2.inputs[0])
    g.link(c.outputs["Fac"], m2.inputs[1])
    slub = g.noise(4.0, 3)
    mix = g.node("ShaderNodeMix", data_type="FLOAT", Factor=0.25)
    g.link(m2.outputs["Value"], mix.inputs["A"])
    g.link(slub.outputs["Fac"], mix.inputs["B"])
    fac = mix.outputs["Result"]
    if pile:
        fine = g.noise(60.0, 2, 0.6)
        fac = fine.outputs["Fac"]
        g.color(g.ramp_mul(fac, rgb, 0.85, 1.05))
        g.bump(fac, 0.5, 0.03)
        g.set(rough=1.0, sheen=0.6)
        return
    g.color(g.ramp_mul(fac, rgb, 0.86, 1.04))
    g.bump(fac, 0.25, 0.015)
    g.set(rough=0.92, sheen=0.5)


def _voronoi_bump(g, rgb, scale, strength, lo, hi, rough, joints=False):
    vo = g.node("ShaderNodeTexVoronoi", Scale=scale, feature="DISTANCE_TO_EDGE" if joints else "F1")
    g.link(g.co, vo.inputs["Vector"])
    fac = vo.outputs["Distance"]
    if joints:
        mr = g.node("ShaderNodeMapRange", **{"From Min": 0.0, "From Max": 0.06, "To Min": 0.0, "To Max": 1.0})
        g.link(fac, mr.inputs["Value"])
        fac = mr.outputs["Result"]
    g.color(g.ramp_mul(fac, rgb, lo, hi))
    g.bump(fac, strength, 0.03)
    g.set(rough=rough)


def _speckle(g, rgb, s1, s2, lo, hi, rough, bump=0.1):
    n1 = g.noise(s1, 6, 0.6)
    n2 = g.noise(s2, 2, 0.5)
    mix = g.node("ShaderNodeMix", data_type="FLOAT", Factor=0.5)
    g.link(n1.outputs["Fac"], mix.inputs["A"])
    g.link(n2.outputs["Fac"], mix.inputs["B"])
    g.color(g.ramp_mul(mix.outputs["Result"], rgb, lo, hi))
    g.bump(mix.outputs["Result"], bump, 0.02)
    g.set(rough=rough)


def _marble(g, rgb):
    wave = g.node("ShaderNodeTexWave", wave_type="BANDS", bands_direction="DIAGONAL", Scale=0.8, Distortion=9.0,
                  **{"Detail": 6.0, "Detail Scale": 2.0, "Detail Roughness": 0.6})
    g.link(g.co, wave.inputs["Vector"])
    pw = g.node("ShaderNodeMath", operation="POWER")
    g.link(wave.outputs["Fac"], pw.inputs[0])
    pw.inputs[1].default_value = 0.25
    g.color(g.ramp_mul(pw.outputs["Value"], rgb, 0.62, 1.06))
    g.set(rough=0.18, coat=0.4)


def _brick(g, rgb, w=2.0, h=0.66, mortar=0.06, lo=0.75, glossy=0.85):
    br = g.node("ShaderNodeTexBrick", Offset=0.5, **{"Mortar Size": mortar, "Brick Width": w, "Row Height": h,
                                                      "Scale": 1.0, "Color1": (1, 1, 1, 1),
                                                      "Color2": (0.82, 0.82, 0.82, 1), "Mortar": (0, 0, 0, 1)})
    g.link(g.co, br.inputs["Vector"])
    inv = g.node("ShaderNodeMath", operation="SUBTRACT")
    inv.inputs[0].default_value = 1.0
    g.link(br.outputs["Fac"], inv.inputs[1])
    g.color(g.ramp_mul(inv.outputs["Value"], rgb, lo, 1.05))
    g.bump(inv.outputs["Value"], 0.4, 0.04)
    g.set(rough=glossy)


def material(enum: str, rgb, alpha: float = 1.0, emit: float = 0.0, name: str | None = None):
    """A Blender material approximating Roblox `enum` tinted by linear-RGB `rgb`."""
    key = (enum, tuple(round(c, 4) for c in rgb), round(alpha, 3), round(emit, 3))
    if key in _cache and _cache[key].name in bpy.data.materials:
        return _cache[key]
    m = bpy.data.materials.new(name or f"rbx_{enum}_{len(_cache)}")
    m.use_nodes = True
    g = _G(m)
    g.bsdf.inputs["Base Color"].default_value = (*rgb, 1)
    e = enum
    if e == "Wood":
        _wood(g, rgb)
    elif e == "WoodPlanks":
        _wood(g, rgb, planks=True)
    elif e == "Fabric":
        _fabric(g, rgb)
    elif e == "Carpet":
        _fabric(g, rgb, pile=True)
    elif e == "Leather":
        _voronoi_bump(g, rgb, 14.0, 0.25, 0.85, 1.03, 0.5)
    elif e == "Marble":
        _marble(g, rgb)
    elif e == "Granite":
        _speckle(g, rgb, 30.0, 4.0, 0.7, 1.1, 0.4)
    elif e in ("Slate", "Basalt"):
        _speckle(g, rgb, 6.0, 1.5, 0.75, 1.05, 0.85, 0.25)
    elif e in ("Concrete", "Asphalt", "Limestone", "Sandstone"):
        _speckle(g, rgb, 12.0, 1.0, 0.85, 1.05, 0.9, 0.15)
    elif e == "Plaster":
        _speckle(g, rgb, 2.0, 0.5, 0.93, 1.03, 0.85, 0.05)
    elif e == "Brick":
        _brick(g, rgb)
    elif e == "Cobblestone":
        _voronoi_bump(g, rgb, 2.0, 0.6, 0.6, 1.05, 0.85, joints=True)
    elif e == "CeramicTiles":
        _brick(g, rgb, w=1.0, h=1.0, mortar=0.04, lo=0.7, glossy=0.2)
        g.bsdf.inputs["Coat Weight"].default_value = 0.5
        _fix_tile_offset(g)
    elif e in ("ClayRoofTiles", "RoofShingles"):
        _brick(g, rgb, w=0.9, h=0.5, mortar=0.03, lo=0.7, glossy=0.8)
    elif e in ("Grass", "LeafyGrass"):
        _speckle(g, rgb, 18.0, 3.0, 0.7, 1.15, 0.8, 0.35)
    elif e == "Pebble":
        _voronoi_bump(g, rgb, 8.0, 0.6, 0.7, 1.1, 0.7)
    elif e in ("Sand", "Snow", "Salt"):
        _speckle(g, rgb, 60.0, 8.0, 0.9, 1.05, 0.95, 0.15)
    elif e in ("Metal", "CorrodedMetal"):
        n = g.noise(1.0, 2)
        sv = g.vec((40.0, 1.0, 1.0))
        g.link(sv, n.inputs["Vector"])
        g.color(g.ramp_mul(n.outputs["Fac"], rgb, 0.85, 1.05))
        g.set(rough=0.35, metal=0.85)
    elif e == "Foil":
        n = g.noise(6.0, 4, 0.7)
        g.bump(n.outputs["Fac"], 0.6, 0.03)
        g.set(rough=0.2, metal=1.0)
    elif e == "DiamondPlate":
        _brick(g, rgb, w=0.3, h=0.3, mortar=0.2, lo=0.9, glossy=0.3)
        g.bsdf.inputs["Metallic"].default_value = 1.0
    elif e == "Rubber":
        g.set(rough=0.95)
    elif e == "Cardboard":
        _speckle(g, rgb, 25.0, 3.0, 0.9, 1.04, 0.9, 0.05)
    elif e == "Glass":
        g.set(rough=0.05, coat=0.6)
        alpha = min(alpha, 0.55)
    elif e == "Neon":
        g.bsdf.inputs["Emission Color"].default_value = (*rgb, 1)
        g.bsdf.inputs["Emission Strength"].default_value = emit or 1.2
    elif e == "ForceField":
        g.bsdf.inputs["Emission Color"].default_value = (*rgb, 1)
        g.bsdf.inputs["Emission Strength"].default_value = 0.5
        alpha = min(alpha, 0.35)
    else:  # SmoothPlastic, Plastic, anything else
        g.set(rough=0.42)
    if emit and e != "Neon":
        g.bsdf.inputs["Emission Color"].default_value = (*rgb, 1)
        g.bsdf.inputs["Emission Strength"].default_value = emit
    if alpha < 1:
        g.bsdf.inputs["Alpha"].default_value = alpha
        try:
            m.surface_render_method = "BLENDED"
        except AttributeError:
            pass
    _cache[key] = m
    return m


def _fix_tile_offset(g):
    for n in g.nt.nodes:
        if n.bl_idname == "ShaderNodeTexBrick":
            n.offset = 0.0


def reset():
    _cache.clear()
