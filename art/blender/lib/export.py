"""Export an asset root to glTF (.glb) or FBX with the Roblox conversion.

Blender (studs, Z up, front -Y) -> file (metres by default, Y up, front -Z):
the root is temporarily rotated 180 degrees about Z (so Blender -Y front lands
on glTF -Z, Roblox's forward) and scaled by 0.28 m/stud (D-013). Pass
unit="studs" to keep 1 unit = 1 stud for an importer set to studs.
"""
from __future__ import annotations

import math
import os

import bpy

STUD_M = 0.28


def _select(root):
    bpy.ops.object.select_all(action="DESELECT")
    root.select_set(True)
    for c in root.children_recursive:
        c.select_set(True)
    bpy.context.view_layer.objects.active = root


def export(root, path: str, fmt: str = "glb", unit: str = "m") -> str:
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    old_rot, old_scale = root.rotation_euler.copy(), root.scale.copy()
    root.rotation_euler = (0, 0, math.pi)
    s = STUD_M if unit == "m" else 1.0
    root.scale = (s, s, s)
    bpy.context.view_layer.update()
    _select(root)
    try:
        if fmt == "glb":
            bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True,
                                      export_apply=True, export_extras=True, export_materials="EXPORT")
        else:
            bpy.ops.export_scene.fbx(filepath=path, use_selection=True, apply_unit_scale=True,
                                     axis_forward="-Z", axis_up="Y", object_types={"EMPTY", "MESH"},
                                     use_custom_props=True, mesh_smooth_type="FACE")
    finally:
        root.rotation_euler, root.scale = old_rot, old_scale
        bpy.context.view_layer.update()
    return path
