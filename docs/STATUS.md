# Build status (2026-11-28)

## Done and verified in this container
- About 33.7k lines of Luau in 142 modules: 12 server services, 14 client controllers, 86 pure shared modules.
- All automated gates pass (CI runs the same ones):

| Gate | Result |
|---|---|
| Unit, integration and exploit tests (`lune run tests/run`) | 731 passed, 0 failed, 56 spec files |
| Strict type check (`tools/typecheck.sh`) | 86 pure modules, 0 errors |
| Data validator | 286 items, 40 themes, 6 templates |
| Scoring simulator | 352 checks pass: bombers, colluders and flat voters lose influence; stuffing loses on all 40 themes |
| Theme linter | a free-items-only room reaches the top quartile on all 40 themes |
| Exploit suite | 42 client→server remotes, 7,363 attack cases |
| Rojo place build | OK |
| StyLua | clean |
| Room codec | a worst-case room is 11.7 KB (limit 20 KB) |

## Written but NOT yet run (needs Roblox Studio)
Every service, controller and renderer that touches Roblox APIs:
- UI layout and touch/gamepad input
- cameras and the tour
- DataStore, MemoryStore and MarketplaceService
- TextChatService chat policy and TextService filtering
- procedural furniture visuals
- string requires inside Roblox (D-009)

Expect a first-run bug-fix pass in Studio. Start with `docs/human-todo.md` → "First Studio session".

## Known gaps
- Pipe kit: logic and server are done, but there is no build UI.
- Photo mode saves the room, not a screenshot.
- Emotes use a grid, not a wheel.
- Room codes can't be copied to the clipboard.
- Tower dome renders as a flat ceiling.
- Wall items aren't checked against tall floor items in 3D.
- Duplicate doesn't copy mounted children.
- Players who leave before Results get no rewards and no scoring-history entry.
- All furniture is procedural (Parts). The Blender art pipeline (A0–A4) hasn't started.
- Audio ids are placeholders (silent).
