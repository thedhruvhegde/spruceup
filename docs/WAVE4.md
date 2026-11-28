# Wave 4: detail, texture and polish ("not basic, not vibe-coded")

The rules in docs/CONVENTIONS.md and the gates in docs/WAVE2.md still apply. Do not commit. Stay in your own folders. The full suite takes about 90 s, so use a filter while iterating.

## Shared decisions

### 1. Level of detail (LOD)
`Shapes.build(def, placed, opts)` takes `opts.detail = "low" | "med" | "high"`. Every part spec gets a `lod` field (1 = always, 2 = med and up, 3 = high only).

Part budgets per item:

| Item class | low | med | high |
|---|---|---|---|
| Hero (sofa, bed, wardrobe and similar) | 40 | 90 | 160 |
| Standard | 30 | 70 | 120 |
| Small decor | 12 | 30 | 60 |

Which level is used where:
- **Builder** picks the level from the client quality tier: `src/shared/Visuals` already computes one. Tours, photo mode and the item preview always use high.
- **Server:** renders nothing, so this doesn't apply there.

### 2. Real textured materials
Use Roblox's built-in textured `Enum.Material` values instead of SmoothPlastic wherever a surface has a real-world material: Wood, WoodPlanks, Fabric, Leather, Marble, Granite, Slate, Brick, Cobblestone, Concrete, Plaster, Carpet, CeramicTiles, ClayRoofTiles, RoofShingles, Pebble, Sand, Metal, DiamondPlate, Foil, Glass, Rubber, Cardboard and others. Verify every name against the `@lune/roblox` reflection database, through the Hardening agent's `tests/stubs/StaticApi.luau`, and never guess.

`data/materials.json` maps every MaterialKey and wood type to a built-in material plus a colour and a MaterialVariant name, for the day uploaded PBR maps exist. Shape slots declare a material role so that legs are Wood and cushions are Fabric even before a player chooses.

### 3. PBR texture library (Art)
Generate tileable PBR sets in Python: colour, normal and roughness maps for oak, walnut, pine, ebony, birch, painted wood, linen, velvet, knit, leather, marble, terrazzo, brick, plaster, tile and carpet. Each set must pass the seamless-tile test. Write them to `art/textures/pbr/` and add a MaterialVariant entry to `data/materials.json` with assetIds 0 until uploaded.

### 4. Blender previews must look like the game
`tools/art` and `tools/snapshots` render with procedural shader approximations of each Roblox material: wood grain, fabric weave, marble veins, brick, tile grout, carpet pile. Screenshots then show the real detail level. This is the same mapping table, shared from data/materials.json.

### 5. UI layout simulator (new UI-Sim agent)
- The simulator runs the REAL UI controllers under the Roblox stub and computes absolute rectangles. It must handle UDim2, AnchorPoint, Position and Size, AutomaticSize, UIListLayout, UIGridLayout, UIPadding, UIAspectRatioConstraint, UISizeConstraint, UITextSizeConstraint, TextScaled, ScrollingFrame, Visible and ZIndex, and estimate text bounds from font metrics.
- Its lint reports any overlap between visible text and other text, text overflowing its box, and controls under 44 px, at 360×640, 390×844, 844×390, 1280×720, 1920×1080 and a 1024×768 tablet. It covers every screen state.
- Its renderer turns the computed tree into HTML with the real colours, corners, strokes, gradients and text, then takes Playwright screenshots. The result is screenshots of the real UI code, not hand mockups.
