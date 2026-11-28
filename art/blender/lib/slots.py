"""One mesh object per colour slot (D-006: one MeshPart per slot), neutral slot materials, box UVs."""
from __future__ import annotations

import bmesh
import bpy
from mathutils import Vector

NEUTRAL = (0.69, 0.69, 0.69, 1.0)  # ~#D8D8D8 in sRGB: tints read true in-engine


def box_uvs(bm: bmesh.types.BMesh):
    """Dominant-axis box projection, normalised into 0..1 (a detail-map friendly layout)."""
    uv = bm.loops.layers.uv.verify()
    if not bm.verts:
        return
    lo = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    hi = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    span = max(hi - lo) or 1.0
    for f in bm.faces:
        n = f.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        a, b = [(1, 2), (0, 2), (0, 1)][ax]
        for loop in f.loops:
            co = loop.vert.co - lo
            loop[uv].uv = (min(1.0, max(0.0, co[a] / span)), min(1.0, max(0.0, co[b] / span)))


def slot_material(slot: str, preview_rgb=None):
    name = f"SLOT_{slot}"
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*preview_rgb, 1) if preview_rgb else NEUTRAL
    bsdf.inputs["Roughness"].default_value = 0.6
    return m


def realise(shape, name: str, collection=None, colors: dict | None = None):
    """Turn a geo.Shape into a root empty + one child mesh object per slot. Returns the root."""
    col = collection or bpy.context.scene.collection
    root = bpy.data.objects.new(name, None)
    root.empty_display_type = "PLAIN_AXES"
    col.objects.link(root)
    for slot, bm in shape.slots.items():
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        box_uvs(bm)
        me = bpy.data.meshes.new(slot)
        bm.to_mesh(me)
        bm.free()
        for p in me.polygons:
            p.use_smooth = True
        ob = bpy.data.objects.new(slot, me)
        ob["slot"] = slot
        me.materials.append(slot_material(slot, (colors or {}).get(slot)))
        ob.parent = root
        col.objects.link(ob)
    shape.slots.clear()
    return root
