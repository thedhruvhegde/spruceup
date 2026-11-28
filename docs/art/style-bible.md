# Style bible: DRAFT v0

Owner: Art Director. This is a v0 draft written at M0. It must be signed off (AD-1) before any generator ships an item.

## Look
- Soft, chunky, rounded, stylized low-poly. Every hard edge gets a bevel from the shared family below.
- Warm-leaning palette with clean saturation; no muddy greys. Proportions are slightly toy-like: about 10–15% chunkier than real, with bigger handles, knobs and feet.
- Readability test: every item must read as a 128 px silhouette on a plain background.

## Theme flavors, expressed through shape, never through realism
| Flavor | Shape language |
|---|---|
| fantasy | arches, curls, crystals, round tops |
| sci-fi | capsules, panel lines, inset glow strips |
| cozy | pillows, rounded slabs, knit and plump forms |
| spooky | crooked silhouettes, tapered legs, slight lean |
| modern | clean slabs, thin legs, big radii |

## Bevel family (in studs)
Three sizes only: **small 0.05**, **medium 0.1**, **large 0.2**. Each uses 2 segments (3 for hero pieces). Pick the size by the part's smallest dimension: under 0.5 → small, 0.5–2 → medium, over 2 → large.

## Units and axes
- 1 stud = 0.28 m (D-013). The placement grid is 0.5 stud.
- Pivot at bottom center. The front faces **−Y in Blender**, which is exported as Roblox **−Z** (the "forward" of rotation 0). The exporter applies the axis conversion; generators never rotate by hand.

## Scale table (target studs, W × D × H, toy-adjusted)
| Item | Real (m) | Studs |
|---|---|---|
| Door opening | 0.9 × 2.1 | 4.0 × 8.0 (template slot) |
| Wall height | 2.7 | 12.0 |
| Sofa (3-seat) | 2.0 × 0.9 × 0.85 | 7.0 × 3.5 × 3.0 |
| Armchair | 0.85 × 0.85 × 0.9 | 3.0 × 3.0 × 3.0 |
| Single bed | 1.0 × 2.0 × 0.5 | 4.0 × 7.5 × 2.0 (frame) |
| Desk | 1.2 × 0.6 × 0.75 | 4.5 × 2.5 × 2.75 |
| Dining chair | 0.45 × 0.5 × 0.9 | 2.0 × 2.0 × 3.5 |
| Bookshelf | 0.8 × 0.3 × 1.8 | 3.0 × 1.5 × 6.5 |
| Floor lamp | 0.4 × 0.4 × 1.6 | 1.5 × 1.5 × 6.0 |
| Table lamp | 0.25 × 0.25 × 0.45 | 1.0 × 1.0 × 1.75 |

All footprints round up to the 0.5-stud grid.

## Material slots
Use the slot names from the catalog's `colorSlots`. Author slot textures in neutral light grey (around #D8D8D8) so tints read true. Grain, weave and leather go in detail maps (D-006).

## Forbidden
Real brands, logos, recognizable designer pieces, third-party models.
