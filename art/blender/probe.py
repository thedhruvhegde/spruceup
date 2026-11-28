"""Environment probe: build a beveled box, render a PNG headlessly, report capabilities.
Run: python art/blender/probe.py <out.png>   (with the bpy module)  or  blender -b -P art/blender/probe.py -- <out.png>
"""
import sys, time
import bpy

out = sys.argv[-1] if sys.argv[-1].endswith(".png") else "art/out/probe.png"
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

bpy.ops.mesh.primitive_cube_add(size=2, location=(0, 0, 1))
cube = bpy.context.active_object
bev = cube.modifiers.new("bevel", "BEVEL"); bev.width = 0.2; bev.segments = 3
mat = bpy.data.materials.new("warm"); mat.use_nodes = True
mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.85, 0.45, 0.25, 1)
cube.data.materials.append(mat)
bpy.ops.mesh.primitive_plane_add(size=20)

bpy.ops.object.light_add(type="SUN", location=(4, -4, 8)); bpy.context.active_object.data.energy = 3
bpy.ops.object.camera_add(location=(5, -5, 4), rotation=(1.1, 0, 0.785))
scene.camera = bpy.context.active_object
world = bpy.data.worlds.new("w"); scene.world = world; world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.9, 0.85, 0.8, 1)

scene.render.resolution_x = scene.render.resolution_y = 256
scene.render.filepath = out
results = {}
for engine in (sys.argv[-2],) if sys.argv[-2] in ("CYCLES", "BLENDER_EEVEE") else ("CYCLES",):
    try:
        scene.render.engine = engine
    except TypeError:
        continue
    if engine == "CYCLES":
        scene.cycles.samples = 16; scene.cycles.device = "CPU"
    t = time.time()
    try:
        bpy.ops.render.render(write_still=True)
        results[engine] = f"ok {time.time()-t:.1f}s"
        break
    except Exception as e:  # noqa: BLE001
        results[engine] = f"fail: {e}"
print("BLENDER", bpy.app.version_string, results, "->", out)
