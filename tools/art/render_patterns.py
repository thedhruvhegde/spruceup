"""Pattern preview sheets: every print from data/patterns.json on a sofa's cushions and a bed's blanket.

    <bpy-python> -W ignore tools/art/render_patterns.py art/out/shapes.json docs/art/review/patterns

This is what a print looks like once its PNG is uploaded (assetId > 0): one
Texture per visible face, tinted with the print colour over the slot colour.
While assetId is 0 the game shows the tint-shift fallback instead
(src/shared/Catalog/Patterns.luau); the last tile of each sheet shows that.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import render_shapes as rs  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]

HOSTS = [
    ("sofa_cozy", ["cushion"], "sofa"),
    ("bed_cozy", ["blanket", "pillow"], "bed"),
]


def main(argv):
    shapes, outdir = Path(argv[0]), Path(argv[1])
    outdir.mkdir(parents=True, exist_ok=True)
    tiles_dir = ROOT / "art/out/tiles/patterns"
    tiles_dir.mkdir(parents=True, exist_ok=True)
    data = json.loads(shapes.read_text())
    items = {e["id"]: e for e in data["items"]}
    cfg = json.loads((ROOT / "data/patterns.json").read_text())
    for host, slots, label in HOSTS:
        base = items[host]
        entries = []
        for pat in cfg["patterns"]:
            e = dict(base)
            e["id"] = f"{host}__{pat['id']}"
            e["key"] = pat["id"]
            e["patterns"] = {s: {"png": str(ROOT / pat["file"]), "spt": pat["studsPerTile"],
                                 "color": pat["defaultColor"] if pat["tintable"] else None} for s in slots}
            entries.append((e, pat))
        rs.render_entries([e for e, _ in entries], tiles_dir, 220, 20)
        tiles = [(str(tiles_dir / f"{e['id']}.png"), pat["name"],
                  f"{pat['id']}  {pat['studsPerTile']} studs/tile") for e, pat in entries]
        rs.contact_sheet(tiles, str(outdir / f"patterns_{label}.png"),
                         f"Slot prints on the {label} ({host}): uploaded-texture look", cols=6, tile=220)


if __name__ == "__main__":
    main(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:])
