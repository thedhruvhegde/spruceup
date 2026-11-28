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

---

# Wave 3

## 120 new families (tools/catalog/WAVE3_FAMILIES.md)

All 120 keys are in `Procedural/Families.luau`. Their slots were copied verbatim and `generate.py --check` passes. The builders live in `Procedural/VarietyWall.luau` and `Procedural/VarietyProps.luau`:
- VarietyWall: lighting, window dressing, wall decor and planters
- VarietyProps: props, pets, outdoor, kitchen, structure, storage, seating, beds, tables and rugs

**Sheets:** `wave3/families_*.png` (reference size and palette).

**Fixed after looking at the sheets:**
- tripod lamp legs (stepped segments read as broken)
- keyboard stand (stepped X)
- bird bath (read as a stool: it now has a water dish and a beaded lip)
- fish bowl lid floating
- bar-cart handle floating
- wall sword (a caterpillar of discs: now a vertical toy sword on a round plaque)
- shield crest (a cross is replaced by a chevron and a badge)
- denser train-track loop

**Fixed by `lint_shapes`:** bounds bugs in pergola, craft cart, wall sword, dish rack, egg basket, toy train, clock, bird bath, scarecrow, fire pit, chimes, wall planter, star projector, teddy, tea set, ducks and food platter.

**Part budgets:** fairy curtain (144 parts), bead curtain (207) and bookshelf_builtin were over budget and are now capped. `tools/art/part_budget.luau` lists the families close to the 110-part cap.

**Still basic:** harp (stepped soundbox), play tent (a stack of discs), mirror sunburst (dotted rays), pot rack.

## Weak wave-2 items, rebuilt

| Item | Change |
|---|---|
| hammock | The net is now 23 overlapping depth-wise rolls along a parabola, so the sag is smooth with no stair steps. Spreader bars and ropes added. |
| rocking horse | Real curved rockers (`arcZ` hoops), a pill body, a raised neck, a round-snouted head, a tufted mane and a handle. |
| swing chair | A big egg pod: a bowl of stacked rings, a tall rounded back, a hood, a weave band and cushions. |
| books | Rounded spines, cream page blocks, gold spine labels. |
| computer | A rounded monitor with a bezel on a neck, a keyboard with key rows, a mouse. |
| console, arcade | Now reuse the wave-2 `control_console` and `arcade_cabinet` builders, remapped onto their wave-1 slot names. |

## Blown-out glow

`Shapes` marks emissive parts with a face over 1.2 studs² as `softGlow`; the only exception is an explicit `neon` material, such as a tube. When the light is on, the Builder lights soft-glow parts as bright SmoothPlastic: the slot colour mixed 30% toward white, with no Neon. Small bulbs, flames and tubes stay Neon.

This covers paper lanterns, LED panels, lightboxes, globe and moon lamps, and similar. The preview renderer also lowers Neon emission, from 1.5 to 1.2.

Builder sets the attribute `Lit` on emissive parts, so effects and tests can tell lit parts from unlit ones.

## Glass (MaterialChoice.glass)

`data/materials.json` → `glass` is the single source of glass looks; the lead confirmed this, and Decor's `Windows.glass` reads it through `MaterialMap`. There is one look per GlassType: clear, frosted, tinted, stained, rippled, mirror, smoked and rainbow. Each look has enum, transparency, reflectance, color and useTint/saturate.
- `MaterialMap.resolve` returns `.glass`, `.reflectance` and the look fields. `MaterialMap.glassLook` and `MaterialMap.glassColor` are the shared helpers.
- `Materials.apply` sets Material, Transparency (an explicit glass look wins, so mirror is opaque), Reflectance and the `Glass` attribute.
- The Builder colours glass slots with `glassColor`.
- The previews render glass slots translucent.

## Slot patterns

**Data:** `data/patterns.json` holds 24 prints. They are generated, together with the PNGs in `art/textures/patterns/`, by `tools/art/textures/patterns.py`:
- 256 px, white print on alpha (tinted by `Texture.Color3`); rainbow is full colour
- drawn on a torus at 4× and downsampled
- `assetId` is 0 for every print

**Seamless test:** `patterns.py --check` tiles each PNG 2×2. The seam may not be a stronger or longer edge than any edge inside the tile. A deliberately non-tileable control image must fail, and it does. All 24 prints pass.

**Builder** (`Catalog/Patterns.luau` is pure and tested; Builder applies it):
- `assetId > 0`: one `Texture` named `SlotPattern` on Top, Front, Back, Left and Right, with StudsPerTile = studsPerTile × scale and Color3 = the print colour.
- `assetId == 0`: the fallback players see today. The slot colour shifts toward the print colour by `coverage × 0.6`, clamped to 8–35%; rainbow shifts toward a pastel pink. The part also gets `Pattern`, `PatternColor` and `PatternScale` attributes. So a striped white-on-cream sofa looks slightly lighter, and a red plaid sofa slightly redder: a hint, never a broken texture.

**Previews:** `patterns/patterns_sofa.png` and `patterns/patterns_bed.png` show every print on the sofa cushions and the bed blanket and pillows, as they will look once uploaded (`tools/art/render_patterns.py`).

## Showcase (wave 3)

`tools/art/render_showcase.py` renders 8 rooms into `docs/art/showcase/`:
- The original six. The wizard study and the attic now use a brighter "dusk" mood with stronger item lights.
- **greenhouse**: French and grid windows, an arched frosted window, a stained-glass window, rippled aquarium glass, floral, leaf and stripe prints, and lots of plants.
- **playroom**: a porthole and a rainbow stained-glass window, star, polka, chevron and heart prints, and 8+ lights.

Every window is the real `Decor/Windows.spec` output, run under Lune by `tools/art/windows_export.luau` and rebuilt part for part, with treatments and Art's glass looks. Each room uses a different window style.

---

# Wave 4: detail, textures and materials

## Level of detail

`Shapes.build(def, placed?, { detail = "low"|"med"|"high" })` builds the spec for one level. Every PartSpec carries `lod`, the lowest level that emits it (1, 2 or 3). Builder takes `opts.detail`; its default comes from `Builder.setDefaultDetail(qualityTier)` (Visuals/Quality: low / medium / high), and item previews, tours and photo mode pass "high". The spec cache is keyed per level.

### How the Kit adapts by level

| Level | What changes |
|---|---|
| **Low** | `rbox` collapses to one block (a full pill becomes its core cylinder), `bun` feet become plain cylinders, `arcZ` hoops use about a third of the discs. The result stays close to the wave-1 to wave-3 look. |
| **Medium** | Rounded edges come back (`rbox` edge cylinders are tagged lod 2). Hand-authored medium details appear: welted plinths, arm scrolls, upholstered headboard panels, raised drawer and door panels, crown mouldings, shelf lips, rug border bands and medallions, pot saucers, lamp pull-chains and switches, worktop nosing, mantel corbels and hearth slab. |
| **High** | Generic craftsmanship on every family (below), plus hand-authored high details: nailhead trim and foot collars on sofas, deep-buttoned headboards, stitched mattress bands, knob rosettes and keyholes, wardrobe hinges, gilt book-spine bands, chest rivets, hinges and keyhole, rug fringe and rosettes, pot lips and pebbles, lamp cords, finials and inline switches, firebox brick courses, chair spindles, and table and desk edge beads. |

Generic craftsmanship at high:
- turned legs: bead collars on slim upright wooden posts
- leaf clusters: satellite leaf balls on every leafy ball
- upholstery: piping along the rounded edges of fabric, velvet, knit and leather pieces, and tufting buttons on big fabric and leather faces

### Budgets

The WAVE4 budgets (hero 40/90/160, standard 30/70/120, small 12/30/60) are enforced by the `Families` test at every level and four sizes. `Shapes` has a safety-net trim that keeps each slot's biggest part and a glow part, then the largest remaining parts. `tools/art/lod_report.luau` lists which families rely on the trim, so their builders can be thinned by hand later.

## Material roles and textured materials

- `Families.materialRole(key, slot)` gives every shape slot a role. Examples: legs and frame → wood, cushion → fabric, blanket → knit, drape → velvet, rug field → carpet, deck → planks, leaves → grass, books → cardboard, wheels → rubber, chalkboard → slate.
- `data/materials.json`:
  - **roles**: role → a built-in textured Enum.Material plus a base MaterialKey.
  - **materials**: each entry gains a variant name and a defaultColor.
  - **pbr**: 16 sets with assetIds 0.
- Every enum name is checked against `@lune/roblox` in `tests/unit/catalog/MaterialsData.spec.luau`. `Paper` is not a part material, so it is not used.
- `MaterialMap.roleChoice` decides the default material. Content's first material option wins. The role refines it when the role's base is that same material (rug fabric → Carpet, deck wood → WoodPlanks), upgrades a plain-plastic default when the role's base is among the options, and decides alone when a slot has no options.
- `Materials.apply(part, choice, enumOverride)` applies the result. The smoke test checks that sofa legs are Wood, cushions are Fabric and rug fields are Carpet.

## PBR library

`tools/art/textures/pbr.py` generates 16 sets: oak, walnut, pine (planks), ebony, birch, painted wood, linen, velvet, knit, leather, marble, terrazzo, brick, plaster, tile and carpet. Each set has colour, normal and roughness maps at 256 px, saved to `art/textures/pbr/`. All signals are integer-frequency sinusoids, toroidal Voronoi or toroidal stamps, so every map passes the same seamless test as the prints (`pbr.py --check`). Colour maps are near-neutral (D-006). Normals are derived from height with wrap-around gradients.

`MaterialMap.variantPlan` creates MaterialVariants only for sets whose colour assetId is non-zero, so today nothing is created and parts use the built-in textured enums.

## Blender previews

`tools/art/rbx_materials.py` is the shared module for render_shapes, render_showcase and Snapshots. It provides procedural Cycles approximations of each Roblox material: wood grain bands, plank seams, fabric weave, carpet pile, leather Voronoi grain, marble veins, granite and slate speckle, brick courses, ceramic tile grout, brushed metal, foil and tread plate, grass, pebble and sand, rubber, cardboard, glass, neon and ForceField. It also includes `enum_for`, a Python mirror of `roleChoice`.

`shapes_export.luau` exports the Builder's exact per-slot enum (`enums`) and the detail level, so previews use the game's own mapping. The showcase room shells use WoodPlanks floors, Plaster walls and CeramicTiles.

## Sheets and showcase

- `wave4/low/families_*.png` and `wave4/high/families_*.png`: all 264 families at low and at high detail, textured.
- `docs/art/showcase/*.png`: all 8 rooms re-rendered at high detail with textured materials.
