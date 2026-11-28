# Wave 2: depth, polish and hardening

Read `docs/CONVENTIONS.md` first; every rule there still applies. In particular: do not commit, do not edit other agents' files, run all the gates, and report any interface requests. This file **replaces the ownership table** for wave 2 and adds new interfaces. `src/shared/Types.luau` already contains the wave-2 type additions:
- `PlacedItem.angle`, `.fine` and `.scale`
- `LightSettings.anim` and `.animSpeed`
- `ThemeDef.availability.recurring` and `.twists`
- `RoundVariant`

Server perk check: `Services.get("Economy"):hasPerk(player, perk)`. The perks are `free_rotate`, `resize`, `mural_canvas`, `multi_select` and `light_anim`, configured in `data/economy.json`.

Gates (all must pass before you finish): `~/.cargo/bin/lune run tests/run`, `./tools/typecheck.sh`, `~/.cargo/bin/stylua --check src tests tools` (StyLua now supports Luau, so format your files), `python3 tools/validate_data.py`, `python3 tools/catalog/generate.py --check`, `~/.cargo/bin/lune run tools/scoring-simulator/sim`, `~/.cargo/bin/lune run tools/theme-linter/lint`, and `~/.cargo/bin/rojo build default.project.json -o /tmp/x.rbxl`. Other agents are editing at the same time, so a failure inside someone else's folder is theirs: mention it, don't fix it.

## Ownership (wave 2)
| Agent | Owns |
|---|---|
| **Rooms** | `src/shared/Room/`, `src/shared/Placement/`, `src/server/services/Room.luau`, `src/shared/Remotes/Ext/Build.luau`, `data/templates/`, `data/limits.json`, `tests/unit/room/`, `tests/unit/placement/` |
| **Interaction** | `src/client/controllers/{Build,Input,ViewCamera,Gestures}.luau`, `src/shared/Input/`, `data/input.json`, `tests/unit/input/` |
| **Painting & Decor** | `src/shared/Decor/`, `src/server/services/Decor.luau`, `src/client/controllers/DecorTools.luau`, `src/shared/Remotes/Ext/Decor.luau`, `data/decor.json`, `data/stamps/`, `tests/unit/decor/` |
| **Content** | `data/items/`, `data/themes/`, `data/twists.json`, `tools/catalog/generate.py`, `tools/catalog/TAGS.md`, `tests/unit/content/` |
| **Art** | `src/shared/Catalog/` (Shapes, Procedural, Builder, Materials; also the Catalog index if needed), `data/materials.json`, `art/`, `docs/art/`, `tools/art/`, `tests/unit/catalog/` |
| **World & Visuals** | `src/shared/Visuals/`, `src/client/controllers/{World,Effects}.luau`, `src/server/services/Hub.luau`, `data/visuals.json`, the `Lighting` node of `default.project.json` (only that node), `tests/unit/visuals/` |
| **Rounds** | `src/shared/Round/`, `src/server/services/{Round,Bots}.luau`, `src/shared/Remotes/Ext/Round.luau`, `data/round.json`, `tests/unit/round/`, `tests/integration/round/` |
| **UI** | `src/client/ui/`, `src/shared/UI/`, every controller in `src/client/controllers/` not listed above (HUD, Palette, Lobby, Tour, Results, Camera, Onboarding, PhotoMode, Settings, Audio, UIShell), `src/shared/Remotes/Ext/UI.luau`, `data/ui.json`, `tests/unit/ui/` |
| **Hardening (QA)** | `tests/exploit/`, `tests/system/`, `tests/fuzz/`, `tests/stubs/`, `docs/qa/`; read-only everywhere else. Report bugs to the lead |

Scoring, Economy, Data, Store, Gallery, Moderation and Telemetry have no owner this wave. Ask the lead for changes there.

## New interfaces

### Rooms: new client→server remotes (in `Ext/Build.luau`)
Each has a Guard schema, a rate limit, and `phases = Build/Practice/Freeplay`.
- `SelectionOp { op: "move"|"rotate"|"duplicate"|"remove"|"recolor"|"copy", uids: {Uid} (1..50), delta: {x,y,z}?, rotation: 0..3?, slot: string?, color: HexColor? } -> { ok, reason?, uids: {Uid}? }`
  - Atomic: either all of the items move or none do. It is one undo step.
  - `copy` stores a server-side clipboard for each player.
  - Group ops need the perk `multi_select`.
- `Paste { cell: Cell, rotation: 0..3 } -> { ok, uids? }`: pastes the clipboard with relative layout and mounted children.
- `SetFineTransform { uid, angle: 0..359 (int)?, fine: {dx,dz} (-3..3)?, scale: 0.75..1.25? } -> OpResult`
  - angle and fine need `free_rotate`; scale needs `resize`.
  - Collision uses a conservative rasterisation of the rotated or scaled footprint.
- `DuplicateItem` now also copies mounted children.
- Templates: grow from 6 to **at least 16**, each with S/M/L sizes. New ones include: studio_apartment, greenhouse (glass walls), treehouse (round and irregular), spaceship_cabin (chamfered), castle_hall (vaulted), basement_den (low ceiling, high windows), beach_hut, rooftop_terrace (open air: no ceiling, half walls, sky), split_level (two floor heights with steps), hex_gazebo, library_tower (mezzanine ring), cozy_nook (tiny). Render dome, vaulted and slanted ceilings for real, plus stairs and multiple floor levels. Fix 3D overlap between wall and tall floor items.

### Interaction (client)
- `ViewCamera` controller, with the mode set to one of:
  - "orbit": free 360°, pitch clamp, zoom
  - "corner": 4 isometric presets
  - "top": blueprint, orthographic-ish, used for lasso selection
  - "walk": first-person eye-level stroll inside the room
  - "wall": faces a chosen wall for painting; `ViewCamera:faceWall(i)`
  - "showcase": slow auto-orbit preview of your room
- `ViewCamera` API: `ViewCamera:setMode(mode, opts?)`, `ViewCamera.ModeChanged`, `ViewCamera:focus(uid)`. It must defer to the UI's `Camera` controller (tour, photo) through `Camera:isOwned()`.
- Gestures (a pure recogniser in `src/shared/Input/Gestures.luau`):
  - one-finger drag: place or move
  - pinch: zoom
  - two-finger twist: rotate the selection (or the camera when nothing is selected)
  - two-finger pan
  - long-press: select or add to the selection
  - double-tap: focus
  - drag in top view: lasso
  - haptics through `HapticService` when available
- Keyboard: R/Q/E rotate, Ctrl+Z/Y, Ctrl+C/V, Del, G toggles snap, 1–6 switch camera modes, Shift+drag multi-selects.
- Gamepad: full parity.
- `Build` API for the UI: `getSelection()`, `SelectionChanged`, `selectMany(uids)`, `clearSelection()`, `copy()`, `paste()`, `setSnap(bool)`, `setFineMode(bool)`, `nudge(dx,dz)`, `setAngle(deg)`, `setScale(s)`, plus the existing API.

### Painting & Decor
- Canvas: brush sizes 1/2/3, line, rectangle, ellipse (outline or filled), spray, flood fill, eyedropper, symmetry (horizontal, vertical or quad), stroke undo and redo (client-side, then sent as ops), 60+ stamps, and 8 curated 16-colour palette sets (still 16 colours per canvas).
- `mural_canvas` perk: 64×64 canvases.
- New remotes in `Ext/Decor.luau`: `CanvasBatch` (several ops atomically, one undo step), `CanvasSetPalette`.
- Walls: accent wall, two-tone split, ombre gradient, stencil repeats, and the patterns herringbone, plaid, polka, chevron, scallop, terrazzo, brick-print and wood-panel. Floors: patterns plus inlay borders.
- Lights: `anim` (flicker, pulse, chase, twinkle) with `animSpeed` (needs `light_anim`), rendered on the client.
- Pipe-kit client tools in DecorTools: ghost segment, port snapping, rotate, finish.

### Content
- Items: grow from 286 to **at least 460**. Themes: grow from 40 to **at least 80**, with seasonal themes using `availability.recurring`. Add `data/twists.json` (40+ wholesome twist cards: `{id, text, check: {type: "tag"|"color_hue"|"category"|"count", ...}}`) that Rounds and Scoring can evaluate.
- New procedural family keys are listed below. Use them as `asset.fallback`; Art implements them.

### New procedural family keys (Content uses them, Art builds them)
fireplace, aquarium, arcade_cabinet, piano, guitar_stand, drum_kit, record_player, jukebox, tv_retro, gaming_desk, fridge, stove, kitchen_island, coffee_machine, clawfoot_tub, shower_glass, vanity, bunk_bed, canopy_bed, crib_nook, toy_chest, rocking_horse, dollhouse, telescope, sculpture_abstract, room_divider, bean_bag, hammock, egg_chair, swing_chair, terrarium, hanging_plant, bonsai, cactus, tree_indoor, holiday_tree, pumpkin_stack, snowman_plush, cauldron, crystal_ball, potion_shelf, robot_buddy, hologram_table, server_rack, control_console, treasure_chest, ship_wheel, surfboard, lava_lamp, disco_ball, neon_arch, trophy_case, pinball, bakery_display, cake_stand, ice_cream_cart, villain_chair, monitor_wall, fountain, bird_cage, chandelier, pendant_cluster, floor_cushion, pouf, ottoman_round, wall_shelf_floating, pegboard, coat_rack, umbrella_stand, magazine_rack

### World & Visuals
- Lighting: `Technology = Future`.
- Per-theme visual presets in `data/visuals.json`: Atmosphere, ColorCorrection, Bloom, SunRays, DepthOfField, clock time and fog. Applied per phase: hub, build, tour and podium.
- Procedural lobby hub (`Hub` service): plaza, podium stage, theme billboard, gallery wall, leaderboard boards, mode portals, decoration.
- Plot surroundings and a tour stage with spotlights.
- `Effects`: place and remove "pop" tweens, dust puffs, sparkles, confetti and fireworks on a win, reveal spotlight sweep. All respect reduced motion and a low-end quality tier (`UserGameSettings.SavedQualityLevel` is the hint).
- API: `World:applyPreset(themeIdOrPreset, phase)`, `Effects:play(name, at, opts)`.

### Rounds
- Variants (`RoundVariant`): speed, twist (deal a card from `data/twists.json` at about 40% of build time, scored as a ThemeMatch bonus by the lead), duo (pairs share a room; the Room service gets co-owners, so request the API from the lead), remix (everyone starts from the same pre-built room), secret (hidden constraint per builder), and tournament (3 rounds, cumulative standings, final podium).
- Variant rotation and voting are configured in data.
- Fix: late joiners during Tour get a schedule so they can vote as spectators; Practice results get entries (no rewards).
- Party queue: friends stay in the same server's round (a light approach).
- VIP-server host settings: build time, variant, theme pick (perks only, with no scoring effect).

### Hardening
- An engine-less system test: run the REAL server services (Round, Room, Decor, Scoring, Economy, Data, Store, Gallery, Moderation, Telemetry, Net) under Lune with a Roblox stub (Players, RemoteEvent/RemoteFunction loopback, DataStore/MemoryStore fakes, TextService, MarketplaceService, workspace and Instance tree, `task`). Drive 8 fake players through 10 full rounds per variant, including leaves, late joins, exploit payloads, purchases and gallery use.
- Property-based fuzzing of every pure module (codec, canvas, placement, scoring, ledger) with invariants.
- A static review of every Roblox-facing file for API misuse.
- Write every bug to `docs/qa/wave2-bugs.md` (file:line, severity, repro). Message the lead with HIGH bugs as soon as you find them.
