"""Deterministic bmesh primitives. Every primitive is a closed, outward-facing shell."""
from __future__ import annotations

import math

import bmesh
import bpy
from mathutils import Matrix, Vector

from . import bevel as bevel_family


class Shape:
    """Accumulates parts per colour slot as bmesh shells."""

    def __init__(self):
        self.slots: dict[str, bmesh.types.BMesh] = {}

    def bm(self, slot: str) -> bmesh.types.BMesh:
        if slot not in self.slots:
            self.slots[slot] = bmesh.new()
        return self.slots[slot]

    # ---- primitives (studs, Blender axes: x right, -y front, z up)
    def box(self, slot, x0, y0, z0, x1, y1, z1, bevel: float | None = None, hero=False, round_=None, segs=None):
        """Bevelled box. bevel None = style-bible size by smallest dimension; round_ = explicit radius."""
        sx, sy, sz = abs(x1 - x0), abs(y1 - y0), abs(z1 - z0)
        tmp = bmesh.new()
        bmesh.ops.create_cube(tmp, size=1.0)
        bmesh.ops.scale(tmp, vec=Vector((sx, sy, sz)), verts=tmp.verts)
        bmesh.ops.translate(tmp, vec=Vector(((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)), verts=tmp.verts)
        off = round_ if round_ is not None else (bevel if bevel is not None else bevel_family.size_for(min(sx, sy, sz)))
        off = min(off, 0.49 * min(sx, sy, sz))
        if off > 0.005:
            segs = segs or bevel_family.segments(hero)
            bmesh.ops.bevel(tmp, geom=list(tmp.edges) + list(tmp.verts), offset=off, segments=segs,
                            profile=0.5, affect="EDGES", clamp_overlap=True)
        self._merge(slot, tmp)

    def cyl(self, slot, cx, cy, z0, z1, d, segs=16, bevel: float | None = None, axis="z"):
        """Cylinder along `axis` with bevelled cap edges. For axis x/y, (cx, cy) are the other two coords."""
        length = abs(z1 - z0)
        tmp = bmesh.new()
        bmesh.ops.create_cone(tmp, cap_ends=True, segments=segs, radius1=d / 2, radius2=d / 2, depth=length)
        off = bevel if bevel is not None else bevel_family.size_for(min(d, length))
        off = min(off, 0.45 * min(d / 2, length / 2))
        if off > 0.005:
            caps = [e for e in tmp.edges if all(abs(abs(v.co.z) - length / 2) < 1e-5 for v in e.verts)]
            caps = [e for e in caps if abs(e.verts[0].co.z - e.verts[1].co.z) < 1e-6]
            bmesh.ops.bevel(tmp, geom=caps, offset=off, segments=2, profile=0.5, affect="EDGES", clamp_overlap=True)
        mid = (z0 + z1) / 2
        if axis == "z":
            m = Matrix.Translation((cx, cy, mid))
        elif axis == "x":
            m = Matrix.Translation((mid, cx, cy)) @ Matrix.Rotation(math.pi / 2, 4, "Y")
        else:
            m = Matrix.Translation((cx, mid, cy)) @ Matrix.Rotation(math.pi / 2, 4, "X")
        bmesh.ops.transform(tmp, matrix=m, verts=tmp.verts)
        self._merge(slot, tmp)

    def sphere(self, slot, cx, cy, cz, d, segs=12, squash=1.0):
        tmp = bmesh.new()
        bmesh.ops.create_uvsphere(tmp, u_segments=segs, v_segments=max(6, segs // 2), radius=d / 2)
        bmesh.ops.scale(tmp, vec=Vector((1, 1, squash)), verts=tmp.verts)
        bmesh.ops.translate(tmp, vec=Vector((cx, cy, cz)), verts=tmp.verts)
        self._merge(slot, tmp)

    def cone(self, slot, cx, cy, z0, z1, d0, d1, segs=16, bevel=0.05):
        tmp = bmesh.new()
        h = abs(z1 - z0)
        bmesh.ops.create_cone(tmp, cap_ends=True, segments=segs, radius1=d0 / 2, radius2=d1 / 2, depth=h)
        if bevel > 0:
            caps = [e for e in tmp.edges if abs(e.verts[0].co.z - e.verts[1].co.z) < 1e-6]
            bmesh.ops.bevel(tmp, geom=caps, offset=min(bevel, 0.3 * h), segments=2, profile=0.5,
                            affect="EDGES", clamp_overlap=True)
        bmesh.ops.translate(tmp, vec=Vector((cx, cy, (z0 + z1) / 2)), verts=tmp.verts)
        self._merge(slot, tmp)

    def _merge(self, slot, tmp):
        bmesh.ops.recalc_face_normals(tmp, faces=tmp.faces)
        me_tmp = bpy.data.meshes.new("_tmp")
        tmp.to_mesh(me_tmp)
        tmp.free()
        self.bm(slot).from_mesh(me_tmp)
        bpy.data.meshes.remove(me_tmp)
