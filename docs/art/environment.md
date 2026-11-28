# Art environment probe (2026-11-28)

| Check | Result |
|---|---|
| `blender` binary on PATH | ❌ not installed; no apt package |
| `bpy` Python module | ✅ `pip install bpy` gives Blender **5.3.0** (Python 3.13 venv) |
| Headless scene build (mesh, bevel modifier, material) | ✅ |
| Eevee render | ❌ needs Vulkan or EGL (`libEGL.so.1` missing); there is no GPU |
| Cycles CPU render | ✅ 256×256 at 16 samples in **0.4 s** |
| Viewing the rendered PNG with an image tool | ✅ `art/out/probe.png` was opened and inspected: a beveled warm box on a plain ground, bevel highlights visible |
| Roblox Open Cloud API reachable | ⚠️ not tested: no API key supplied yet (human task) |
| create.roblox.com / devforum docs | ❌ fetch blocked (ENOTFOUND); search excerpts only |

**Conclusion:** the render-and-review loop in brief §3A.6 is **real** in this environment, with Cycles CPU in place of Eevee. Art work is not blocked.

To reproduce:

```bash
python3 -m venv .bpyenv && .bpyenv/bin/pip install bpy
```

```bash
.bpyenv/bin/python art/blender/probe.py CYCLES art/out/probe.png
```

The `bpy` venv lives outside the repo. CI does not run Blender.
