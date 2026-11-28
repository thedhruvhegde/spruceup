# Art review: procedural furniture (wave 2)

Reviewer: Art agent (AD, Modeler and TA roles). Date: 2026-11-28. All renders are Cycles CPU in this container (D-012), and every PNG listed here was opened and looked at.

## How these sheets are made

The sheets show the **in-game** procedural furniture. `tools/art/render_shapes.py` rebuilds each `Catalog/Shapes` part spec as the same Roblox primitive (block, wedge, cylinder or ball) with the same size, offset, axis, facing, colour, material class, transparency and glow. Blocks are left unbevelled because Roblox parts have no bevel. The only liberty it takes is to grow each part by 0.002–0.018 studs, so that coplanar faces don't z-fight. Cycles renders z-fighting as black, which hid real shapes in the first pass.

```bash
~/.cargo/bin/lune run tools/art/shapes_export.luau art/out/shapes.json      # specs -> JSON
PY=<bpy venv>/bin/python                                                     # see docs/art/environment.md
$PY -W ignore tools/art/render_shapes.py art/out/shapes.json docs/art/review/after --set refs --label after
$PY -W ignore tools/art/render_shapes.py art/out/shapes.json docs/art/review/items --set items --label items --size 160 --cols 10
$PY -W ignore tools/art/render_showcase.py art/out/shapes.json docs/art/showcase      # 6 rooms, 1024 px
~/.cargo/bin/lune run tools/art/lint_shapes.luau                                       # every bounds/slot problem, not just the first
```

- `families_*.png`: one tile per builder key at its reference size, in the reference "cozy" palette. Slot hints make leaves green, water blue and screens cyan.
- `items_*.png`: every catalog item in its own default colours.

| Sheet set | Contents |
|---|---|
| `before/` | the 88 wave-1 families as they were at the start of wave 2 |
| `after/` | all 144 families: the 88 wave-1 families, improved, plus 56 new wave-2 builders (the other 14 wave-2 keys already existed) |
| `items/` | all 633 catalog items after the changes |
| `A0/` | real-mesh pipeline: turntables, contact sheet and `checks.json` (see below) |
| `../showcase/` | 6 furnished rooms at 1024 px |

## Findings on the "before" sheets

- **Everything read as hard-edged boxes.** Cushions, tops, arms and headboards were sharp slabs, which contradicts the style bible's "every hard edge gets a bevel". Rounded caps, like the sofa arm cylinders, were buried inside boxes and never showed.
- **Coplanar faces.** Many parts shared faces, such as the armchair arms and plinth, or the chair back posts. Same-coloured parts mostly hide this in Roblox, but different-coloured ones flicker.
- **Weak silhouettes.** Arch (stepped blocks), hanging plant (a pot on stilts), floor cushion (a flat slab), pillow (a box with corner balls), bean bag (a dome on a disc) and the plain fridge, counter and bathtub.
- **Lamps.** Drum shades were plain tubes, the ceiling lamp was a flat disc and the chandelier was spindly.
- Furniture that worked: the chest, cake stand, snowman, plush, globe, clock, telescope and pumpkin.

## What changed

**New Kit primitives** (`Procedural/Kit.luau`):
- `rbox`: a rounded box. Two crossing blocks plus 4 edge cylinders round the edges along one axis. `topOnly` rounds just the top pair, which gives rolled arms, crowns and arched panels.
- `bun`: a ball-ended foot.
- `arcZ`: a tube bent along an arc, made from overlapping discs. It gives real hoops: the arch, ship wheel rim, neon arch and trophy handles.

**Furniture rewritten with them:**
- Sofa and armchair: plinth with rounded corners, round-topped back, rolled arms, plump cushions on all edges, bun feet.
- Chair: round legs, rounded seat and a rounded-top backrest with a pad.
- Bed: rounded frame, soft mattress, blanket with a rolled fold, plump pillows, big rounded headboard.
- Desk and table: rounded tops, round or bun legs.
- Dresser and nightstand: rounded drawer fronts with ball knobs.
- Also improved: wardrobe, chest, ottoman, bench, stool, throne, bookshelf (crown, plinth, lying stacks of books), counter, fridge (retro, round-topped), bathtub (pill-shaped), trophy (arc handles), arch (true hoop), rug_rect (rounded corners), pillow, floor cushion, plant_pot, plant_tall and hanging plant (trailing vines).
- Lamps: tapered stacked shades, dome ceiling lamp, chunkier chandelier, sconce.

**56 new wave-2 builders**, in `Procedural/Furnishings.luau` and `Procedural/Playthings.luau`, covering every key in docs/WAVE2.md. The slot contract is `Procedural/Families.luau`, which Content's `generate.py --check` parses (one entry per line). As a safety net, `Shapes.build` remaps undeclared slot names onto an item's declared slots in order.

**Bounds fixes found by `lint_shapes`:**
- canopy_bed tie-backs
- dresser and nightstand knobs
- rocking-horse head
- bonsai pads
- sculpture
- ice-cream umbrella
- snowman_plush arms
- pegboard jars
- pipe_column joints, a wave-1 bug at 1-stud width

**Part budget:** at most 110 parts per item is tested. The largest is crib_nook at 109; the median is about 30.

## Honest assessment of "after"

**Good:**
- Seating, beds, storage, tables and kitchen now read as soft, chunky, toy-like pieces at 128 px.
- Most wave-2 props are clearly recognisable: arcade, jukebox, piano, drum kit, TV, robot, holiday tree, cactus, pumpkin stack, egg chair, villain chair, room divider, bakery case, clawfoot tub, ship wheel, neon arch and bird cage.

**Still weak:**
- **Hammock.** The sagging net is visibly stair-stepped. Primitives can't bend a sheet, so this needs a mesh in A1.
- **Rocking horse.** The rockers are stepped and the head is crude.
- **Swing chair.** The pod is small for its 7-stud frame.
- **sculpture_abstract and umbrella_stand.** Readable but bland.
- **Small wave-1 items left untouched.** Books, computer, console, crystal and the wave-1 arcade are still boxy.
- **Glow parts.** Big Neon areas (paper lantern, disco facets, fire) blow out to near-white, as Roblox Neon does too. Fire reads pale in the showcase.
- **Night showcases** (wizard, attic, space) are moody but dark and fairly monochrome. Cauldrons don't glow because the item has no light.

## A0 real-mesh pipeline

The Blender code is in `art/blender/lib/`:
- `geo`: bevelled bmesh primitives using the style-bible bevel family
- `slots`: one mesh per colour slot, neutral `SLOT_*` materials, box UVs
- `mounts`: `MOUNT_`, `LIGHT_` and `EMISSIVE_` empties
- `checks`
- `export`
- `render`

Generators are in `art/blender/generators/` (sofa, bed, desk, lamp, bookshelf). Each takes params plus a seed, comes in 3 flavours, and writes a sidecar ItemDef JSON.

```bash
PY=<bpy venv>/bin/python
$PY -W ignore art/blender/run_a0.py                       # all 15 assets, glb, metres
$PY -W ignore art/blender/run_a0.py --fmt both            # also FBX
$PY -W ignore art/blender/run_a0.py --only sofa --seed 3  # one generator, another seed (note: rewrites the sheet with only these rows)
$PY -W ignore art/blender/run_a0.py --unit studs          # 1 unit = 1 stud, if the importer is set to studs
```

**Outputs:**
- `art/out/a0/<id>.glb` (or `.fbx`) and `<id>.item.json`, gitignored
- `art/out/a0/turntables/`
- `docs/art/review/A0/contact_sheet.png` (front, three-quarter, side and top views) and `checks.json`
- `art/manifest.json` entries with `status: "pending"`. Nothing is uploaded.

**Export conversion:** the root is rotated 180° about Z, so Blender −Y front becomes glTF/Roblox −Z, and is scaled by 0.28 m/stud (D-013). Generators never rotate by hand.

**Checks** (`lib/checks.py`, TA-1):
- triangle budget per class: hero 1500, standard 1000, small 500, tiny 120
- manifold edges and vertices
- outward normals: every shell encloses positive volume
- UVs present and inside 0..1
- pivot: bottom centre, inside the footprint × height
- slot names equal to `colorSlots`

**Results:** all 15 pass. Triangle counts:

| Asset | Class | Triangles |
|---|---|---|
| sofa ×3 | hero | 1232–1264 |
| bed ×3 | hero | 1144–1252 |
| bookshelf ×3 | hero | 1120–1384 |
| desk ×3 | standard | 788–912 |
| lamp ×3 | small | 492 |

**What the checks caught along the way:**
- The sofa and bookshelf went over budget until the book and frame bevels were reduced to 1-segment chamfers.
- The bookshelf moved to the hero class.
- The desk knobs poked out of the footprint (a pivot/bounds failure).

**Known gaps:**
- In the top view of the turntable, the image is flipped vertically: the back is at the bottom.
- No in-engine import test has been done yet (TA-2 needs Studio).
- UVs are a normalised box projection meant for tiling detail maps, not an atlas.
