"""Spruce Up Blender asset library (A0 mesh pipeline).

Modules
  geo      deterministic primitives built in bmesh (bevelled boxes, capsules, cylinders)
  bevel    the style-bible bevel family (small 0.05 / medium 0.1 / large 0.2 studs)
  slots    one mesh object per colour slot, neutral-grey slot materials, box UVs
  mounts   MOUNT_ / LIGHT_ / EMISSIVE_ empties
  checks   triangle budget, manifold, normals, UVs, pivot, footprint, slot names
  export   glTF (.glb) / FBX export with the Roblox axis + unit conversion
  render   Cycles turntables (front, three-quarter, side, top) and contact sheets

Units: generators model in STUDS (1 Blender unit = 1 stud), pivot at bottom
centre, front facing -Y. The exporter converts to metres (1 stud = 0.28 m, D-013)
and to Roblox's -Z forward; generators never rotate by hand.
"""
