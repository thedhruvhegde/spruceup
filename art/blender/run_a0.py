"""A0 batch: build every generator x flavor, check, export, render turntables, update the manifest.

    <bpy-python> -W ignore art/blender/run_a0.py [--out art/out/a0] [--review docs/art/review/A0]
        [--only sofa,lamp] [--seed 7] [--fmt glb|fbx|both] [--unit m|studs] [--size 200]

Outputs
  art/out/a0/<id>.glb (+ .fbx)       exported meshes (gitignored; nothing is uploaded)
  art/out/a0/<id>.item.json          sidecar ItemDef for the mesh (MO-3)
  art/out/a0/turntables/*.png        front / three-quarter / side / top
  docs/art/review/A0/contact_sheet.png, checks.json
  art/manifest.json                  one entry per asset, status "pending"
"""
from __future__ import annotations

import argparse
import json
import os
import random
import sys
from pathlib import Path

import bpy

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))

from generators import ALL  # noqa: E402
from lib import checks, export, mounts, render, slots  # noqa: E402


def hex_lin(h):
    return render.srgb(h)


def item_def(gen, key, flavor, p, mount_list, light_list):
    w, d, h = p["w"], p["d"], p["h"]
    fl = gen.FLAVORS[flavor]
    did = f"a0_{key}_{flavor}"
    return {
        "id": did,
        "family": key,
        "footprint": [w, d],
        "height": h,
        "colorSlots": list(gen.SLOTS),
        "defaultColors": dict(fl["colors"]),
        "mountPoints": [
            {"name": n, "offset": [round(-loc[0], 3), round(loc[2], 3), round(loc[1], 3)], "accepts": list(acc),
             "maxFootprint": list(mf) if mf else None}
            for (n, loc, acc, mf) in mount_list
        ],
        "light": ({"anchor": [round(-light_list[0][1][0], 3), round(light_list[0][1][2], 3),
                              round(light_list[0][1][1], 3)]} if light_list else None),
        "asset": {"status": "pending", "fallback": gen.FAMILY},
    }


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(ROOT / "art/out/a0"))
    ap.add_argument("--review", default=str(ROOT / "docs/art/review/A0"))
    ap.add_argument("--only", default="")
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--fmt", default="glb", choices=["glb", "fbx", "both"])
    ap.add_argument("--unit", default="m", choices=["m", "studs"])
    ap.add_argument("--size", type=int, default=200)
    a = ap.parse_args(argv)
    out, review = Path(a.out), Path(a.review)
    (out / "turntables").mkdir(parents=True, exist_ok=True)
    review.mkdir(parents=True, exist_ok=True)
    only = set(filter(None, a.only.split(",")))

    report, rows, manifest_items = {}, [], {}
    for key, gen in ALL.items():
        if only and key not in only:
            continue
        for fi, flavor in enumerate(gen.FLAVORS):
            bpy.ops.wm.read_factory_settings(use_empty=True)
            render.studio(a.size, 20)
            p = dict(gen.DEFAULTS)
            p.update(gen.FLAVORS[flavor]["params"])
            rng = random.Random(f"{key}:{flavor}:{a.seed}")
            shape, mount_list, light_list = gen.build(p, rng)
            colors = {s: hex_lin(c) for s, c in gen.FLAVORS[flavor]["colors"].items()}
            did = f"a0_{key}_{flavor}"
            root = slots.realise(shape, did, colors=colors)
            for (n, loc, acc, mf) in mount_list:
                mounts.mount(root, n, loc, acc, mf)
            for (n, loc) in light_list:
                mounts.light(root, n, loc)
                mounts.emissive(root, "bulb")
                bulb = bpy.data.materials.get("SLOT_bulb")
                if bulb:
                    b = bulb.node_tree.nodes["Principled BSDF"]
                    b.inputs["Emission Color"].default_value = (*colors.get("bulb", (1, 0.8, 0.5)), 1)
                    b.inputs["Emission Strength"].default_value = 2.0
            idef = item_def(gen, key, flavor, p, mount_list, light_list)
            res = checks.run_all(root, idef, gen.CLASS)
            report[did] = res
            files = []
            fmts = ["glb", "fbx"] if a.fmt == "both" else [a.fmt]
            for f in fmts:
                files.append(export.export(root, str(out / f"{did}.{f}"), f, a.unit))
            (out / f"{did}.item.json").write_text(json.dumps(idef, indent=2))
            views = render.turntable(root, (p["w"], p["d"]), p["h"], str(out / "turntables"), did)
            status = "PASS" if res["pass"] else "FAIL " + ",".join(k for k, v in res.items()
                                                                    if isinstance(v, dict) and not v["ok"])
            rows.append((did, f"{gen.CLASS}  {res['tris']} tris\n{p['w']}x{p['d']}x{p['h']} studs\n{status}",
                         [views[v] for v in render.VIEWS]))
            manifest_items[did] = {
                "family": key,
                "fallback": gen.FAMILY,
                "generator": f"art/blender/generators/{key}.py",
                "params": p,
                "seed": a.seed,
                "flavor": flavor,
                "files": [os.path.relpath(f, ROOT) for f in files],
                "unit": a.unit,
                "tris": res["tris"],
                "checks": "pass" if res["pass"] else "fail",
                "status": "pending",
                "assetId": None,
            }
            print(did, status, res["tris"])

    render.contact_sheet(rows, str(review / "contact_sheet.png"),
                         "A0 meshes: front / three-quarter / side / top (Cycles CPU)")
    (review / "checks.json").write_text(json.dumps(report, indent=2))
    mpath = ROOT / "art/manifest.json"
    manifest = json.loads(mpath.read_text()) if mpath.exists() else {"version": 1, "items": {}}
    manifest.setdefault("items", {}).update(manifest_items)
    mpath.write_text(json.dumps(manifest, indent=2) + "\n")
    fails = [k for k, v in report.items() if not v["pass"]]
    print(f"A0: {len(report)} assets, {len(report) - len(fails)} pass, {len(fails)} fail {fails}")


if __name__ == "__main__":
    main(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:])
