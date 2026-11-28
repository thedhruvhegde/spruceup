"""A0 generators. Each module exposes:

  FAMILY   the catalog family / procedural fallback key the mesh replaces
  CLASS    triangle-budget class (lib.checks.BUDGET)
  DEFAULTS default parameters (studs): w, d, h plus family knobs
  FLAVORS  {flavor: {"colors": {slot: hex}, "params": {...}}} (3 theme flavors, AD-2)
  SLOTS    colour slots in order (matches tools/catalog FAMILIES / Procedural Families)
  build(params, rng) -> (geo.Shape, mounts, lights)
     mounts: [(name, (x, y, z), accepts, maxFootprint)]   lights: [(name, (x, y, z))]

Everything is deterministic for a given (params, seed).
"""
from . import bed, bookshelf, desk, lamp, sofa  # noqa: F401

ALL = {"sofa": sofa, "bed": bed, "desk": desk, "lamp": lamp, "bookshelf": bookshelf}
