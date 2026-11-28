# Build status (2026-11-28, after wave 3)

## Done and verified in this container
- About 70228 lines of Luau in 205 modules: 13 server services, 23 client controllers, 134 strictly type-checked pure shared modules.
- Content: 1,210 items (71% free, 97% free or earnable; premium items are cosmetic variants only), 101 themes, 60 twist cards, 18 room templates, 264 procedural families, 24 fabric prints, 11 window styles, 8 glass types, 101 canvas stamps.
- All gates pass (CI runs the same ones):

| Gate | Result |
|---|---|
| Unit, integration, system, exploit and fuzz tests | 1,431 passed, 0 failed (106 spec files) |
| Strict type check | 134 pure modules, 0 errors |
| Data validator and catalog/theme generator sync | OK |
| Scoring simulator | 840 checks pass |
| Theme linter (a room built from free items only reaches the top quartile) | 101 themes, 0 warnings |
| Engine-less system test (all real services on 10 rounds × every variant) | all invariants hold |
| Rojo place build, StyLua | OK |

## Visual review (Blender renders of real game data; not engine captures)
- `docs/art/showcase/`: 8 furnished showcase rooms
- `docs/snapshots/rooms/`: 8 code-built and scored rooms from the in-game camera views
- `docs/snapshots/screens/`: HTML mockups of the UI. These predate the wave-3 UI layout fixes.
- `docs/art/review/`: family contact sheets, the A0 mesh sheet, pattern sheets

## Written but NOT yet run (needs Roblox Studio)
Everything that touches the engine: UI layout and input, cameras, gestures, renderers (windows, patterns, glass, effects, lobby), DataStore, MemoryStore, MarketplaceService, chat policy, text filtering. Expect a first-run fix pass. Start with docs/human-todo.md, "First Studio session".

## Human tasks
- Upload the 24 pattern PNGs (`art/textures/patterns/`) and the 15 A0 meshes. Until then, patterns show as a tint and furniture uses procedural parts.
- Create the Robux products and passes (`data/store.json`).
- Studio playtests.

## Known gaps
- Murals are capped at 2 per room because of the save budget.
- Audio uses placeholders.
- A few basic-looking models: harp, play tent, sunburst mirror, pot rack.
- Players who leave before Results get no rewards.
