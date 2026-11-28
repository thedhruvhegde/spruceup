"""Automatic asset checks (TA-1). Each returns (ok, detail); run_all returns a report dict."""
from __future__ import annotations

import bmesh
from mathutils import Vector

# triangle budgets per class (brief §3A.3, D-014): hero furniture down to tiny props
BUDGET = {"hero": 1500, "standard": 1000, "small": 500, "tiny": 120}
TOL = 0.02  # studs


def meshes(root):
    return [c for c in root.children if c.type == "MESH"]


def _bm(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    return bm


def tris(root) -> int:
    return sum(sum(len(p.vertices) - 2 for p in ob.data.polygons) for ob in meshes(root))


def check_budget(root, cls):
    n = tris(root)
    return n <= BUDGET[cls], f"{n} tris / {BUDGET[cls]} ({cls})"


def check_manifold(root):
    bad = 0
    for ob in meshes(root):
        bm = _bm(ob)
        bad += sum(1 for e in bm.edges if not e.is_manifold)
        bad += sum(1 for v in bm.verts if not v.is_manifold)
        bm.free()
    return bad == 0, f"{bad} non-manifold edges/verts"


def check_normals(root):
    """Every connected shell must enclose positive volume (normals point outward)."""
    inverted = 0
    shells = 0
    for ob in meshes(root):
        bm = _bm(ob)
        bm.faces.ensure_lookup_table()
        seen = set()
        for f in bm.faces:
            if f.index in seen:
                continue
            stack, shell = [f], []
            seen.add(f.index)
            while stack:
                cur = stack.pop()
                shell.append(cur)
                for e in cur.edges:
                    for nf in e.link_faces:
                        if nf.index not in seen:
                            seen.add(nf.index)
                            stack.append(nf)
            vol = 0.0
            for sf in shell:
                vs = [l.vert.co for l in sf.loops]
                for i in range(1, len(vs) - 1):
                    vol += vs[0].dot(vs[i].cross(vs[i + 1])) / 6.0
            shells += 1
            inverted += vol <= 0
        bm.free()
    return inverted == 0, f"{inverted}/{shells} shells inverted"


def check_uvs(root):
    missing, outside, total = 0, 0, 0
    for ob in meshes(root):
        me = ob.data
        if not me.uv_layers:
            missing += 1
            continue
        for d in me.uv_layers[0].data:
            total += 1
            u, v = d.uv
            if u < -1e-4 or u > 1 + 1e-4 or v < -1e-4 or v > 1 + 1e-4:
                outside += 1
    return missing == 0 and outside == 0, f"{missing} objects without UVs, {outside}/{total} UVs outside 0..1"


def bounds(root):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for ob in meshes(root):
        for v in ob.data.vertices:
            co = ob.matrix_world @ v.co
            lo = Vector(map(min, lo, co))
            hi = Vector(map(max, hi, co))
    return lo, hi


def check_pivot(root, footprint, height):
    lo, hi = bounds(root)
    w, d = footprint
    ok_floor = abs(lo.z) <= TOL
    inside = (lo.x >= -w / 2 - TOL and hi.x <= w / 2 + TOL and lo.y >= -d / 2 - TOL and hi.y <= d / 2 + TOL
              and hi.z <= height + TOL)
    centred = abs((lo.x + hi.x) / 2) <= 0.1 * w and abs((lo.y + hi.y) / 2) <= 0.15 * d
    detail = (f"bbox x {lo.x:.2f}..{hi.x:.2f} y {lo.y:.2f}..{hi.y:.2f} z {lo.z:.2f}..{hi.z:.2f}"
              f" for {w}x{d}x{height}")
    return ok_floor and inside and centred, detail


def check_slots(root, color_slots):
    names = sorted(ob.name.split(".")[0] for ob in meshes(root))
    want = sorted(color_slots)
    return names == want, f"objects {names} vs colorSlots {want}"


def run_all(root, item: dict, cls: str) -> dict:
    out = {}
    for name, (ok, detail) in (
        ("budget", check_budget(root, cls)),
        ("manifold", check_manifold(root)),
        ("normals", check_normals(root)),
        ("uvs", check_uvs(root)),
        ("pivot", check_pivot(root, item["footprint"], item["height"])),
        ("slots", check_slots(root, item["colorSlots"])),
    ):
        out[name] = {"ok": bool(ok), "detail": detail}
    out["tris"] = tris(root)
    out["pass"] = all(v["ok"] for k, v in out.items() if isinstance(v, dict))
    return out
