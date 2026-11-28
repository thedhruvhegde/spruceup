# Wave 3: variety, windows and glass, patterns, inventory, placement comfort

Rules from docs/CONVENTIONS.md and the gates in docs/WAVE2.md still apply: do not commit, stay in your own folders, report interface requests. The full suite takes about 90 s; use `lune run tests/run <filter>` while iterating, and run everything once at the end. New types already in `src/shared/Types.luau`:
- `ItemDef.subcategory`, `.styles`, `.searchTerms`, `.collection` and `.addedIn`
- `WindowStyle`, `GlassType` and `WindowFinish`; `WallSlot.finish`
- `RoomState.windows: {[slotIndex]: WindowFinish}`
- `MaterialChoice.glass`
- `SlotPattern` and `PlacedItem.patterns`

## Ownership: unchanged from wave 2, plus:
- **Decor** also owns `src/shared/Decor/Windows.luau`, `data/windows.json` and the `SetWindowFinish` / `SetSlotPattern` remotes in `Ext/Decor.luau`.
- **Art** also owns `data/patterns.json`, `tools/art/textures/`, `art/textures/` and pattern rendering in `Catalog/Builder` and `Shapes`.
- **UI** also owns `src/shared/UI/Inventory/` and `src/client/controllers/Inventory.luau`.
- **Rooms** owns Codec compression.

## Contracts

### Windows and glass (Decor and Rooms)
- `SetWindowFinish { slot: int 1..16, finish: WindowFinish }`. It goes through `Room:apply` (undoable) and writes `room.windows[slot]`.
- `Decor/Windows.luau` (pure): for each `WindowStyle`, a parametric part spec of frame, mullions and glass panes fitted to an opening `{width, height, sill, wallThickness}`. Glass looks are in `data/windows.json` (transparency, reflectance, colour, material: Glass, SmoothPlastic or ForceField for "rainbow", and so on).
- Treatments (curtains, blinds, shutters, valance) belong to the same spec.
- `bay` projects outward; `skylight` uses ceiling slots where the ceiling exists. A skylight needs a ceiling slot definition, so ask Rooms.
- `Render.windows(room, geometry, parent)` (Decor) fills every opening. Rooms' Renderer must call it instead of drawing its own window glass.
- Glass items: any item slot with material "glass" accepts `MaterialChoice.glass`, and Materials.apply honours it (Art).

### Slot patterns (Art, Decor and Rooms)
- `data/patterns.json` lists 24 or more prints: stripes, pinstripe, plaid, gingham, polka, floral, damask, chevron, herringbone, houndstooth, star, heart, check, wave, leaf, geometric, terrazzo, leopard (cute), camo (pastel), argyle, scales, cloud, rainbow and grid.
- Each print has a texture spec. Generate tileable PNGs with Python, run a seamless-tile test, and save them to `art/textures/patterns/`; a human uploads them later. `assetId` is 0 until then.
- **Fallback rendering when the assetId is 0:** the procedural face decoration in Builder must stay cheap. Use a Texture with the built-in id if one exists; otherwise an attribute only, with a one-colour tint shift. Document what players see.
- `SetSlotPattern { uid, slot, pattern: id|"none", color, scale }` (Decor; validated against ItemDef.colorSlots and patterns.json).
- The Codec persists `patterns` (Rooms).

### Codec headroom (Rooms)
Add a compression layer to `Room/Codec`: pure Luau LZ77/LZW plus a safe alphabet, versioned, with backward-compatible decode. The target is that the current worst case of 150 items, 2+2 murals, every window finished and patterns on 100 items compresses to well under 20 KB. Fuzz-safe: decompression must be bounded and must never allocate more than the limit.

### Content (Content agent)
- **About 1,000 items** in total; generate them, never write them by hand. New families go through Art's `Families.luau` contract. Coordinate by message through the lead: list the new keys first, so Art can build them in parallel.
- New areas:
  - **lighting:** pendants, track lights, spotlights, wall washers, lanterns, LED strips, fairy curtains, star projector, lava lamps, neon shapes, candle clusters, sconces, a glowing moon, mushroom lamps
  - **window dressing:** curtains, blinds, plants for windowsills
  - **wall decor:** shelves of curios, clocks, maps, tapestries, mirrors (round, arched, sunburst), plates, wall planters, masks, pennants
  - **props:** books, games, instruments, toys, tech, food, kitchenware, bath, sports, hobby, seasonal, pets (pet beds, fish bowls, cat towers)
  - **structure pieces:** columns, arches, room dividers, stairs, platforms, half walls, railings
  - **outdoor:** for the rooftop and gazebo templates
- Add `subcategory`, `styles`, `searchTerms`, `collection` (named sets of 4–8 items) and `addedIn = 3` to every item, including the old ones; generated data may change, but ids must stay stable.
- About 60 named collections.

### Inventory (UI agent)
A big, organised, fast inventory:
- **Pure search index** in `src/shared/UI/Inventory/` with tokenising, synonyms (searchTerms), typo-tolerant fuzzy matching (bounded edit distance), and ranking (exact > prefix > fuzzy > tag). It must hold up on 1,000 items in Lune benchmarks: an index build under 50 ms and a query under 2 ms.
- **Filters:** category, subcategory, style, colour family (from defaultColors), owned/locked/price, surface (floor/wall/ceiling/on-top), lights only, size buckets, collection, "fits current theme" (ThemeMatch tag overlap).
- **Sorts:** relevance, theme fit, newest, name, size, recently used.
- **Views:** grid or list.
- **Item info card:** a 3D ViewportFrame preview you can spin, slots, tags shown as friendly chips, unlock information, and "more from this collection".
- **Lists:** favourites with folders, recents, a quick hotbar (1–9 on keyboard, swipe row on mobile).
- **Placement from the inventory:** drag from the inventory straight into the room on touch and mouse, through the Build API.
- **Recolour:** a "match colours" button that applies the room palette.
- Must work on mobile (a bottom sheet with snap points) and on gamepad.
- At least 40 tests.

### Placement comfort (Interaction agent)
- **Smart snapping:**
  - wall-hug with auto-face-out
  - align-to-neighbour guides (edges and centres, with visual guide lines)
  - centre on a surface or rug
  - snap onto mount points when dragging over a parent (highlight the target)
  - choice of grid size (0.5, 1 or 2 studs)
  - distance readouts
- **Moving and editing:**
  - move handles (arrows plus a rotate ring) on the selected item
  - multi-drag
  - "replace with…" (swap the item and keep its transform, colours where the slots match, and mounted children if they still fit)
  - "copy style" eyedropper (colours, materials and patterns from one item to others)
- These need two server remotes: **`ReplaceItem {uid, itemId}`** and **`CopyStyle {fromUid, toUids}`**. The Rooms agent adds both to `Ext/Build.luau` and Room Commands this wave; Interaction codes against those names.
