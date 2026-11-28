# Architecture (M0)

## Runtime layout (Rojo → Studio)

| Repo path | Roblox location | Notes |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | Types, Guard, RateLimiter, Remotes, and later Catalog, Themes, Math, RoomCodec, ThemeMatch |
| `data` | `ReplicatedStorage.Data` | Rojo turns every `.json` file into a ModuleScript. Scoring data is not secret. |
| `src/server` | `ServerScriptService.Server` | `Net.luau` plus services |
| `src/client` | `StarterPlayerScripts.Client` | controllers |
| `Packages` (Wally) | `ReplicatedStorage.Packages` | |

## Server services (one owner each, see docs/tasks.md)

```
Net ──(validated calls)──► Round ◄──► Room ◄──► Placement
                            │          │
                            ▼          ▼
                         Scoring    Moderation (text filter, reports, canvas hide)
                            │
                            ▼
                         Economy ◄──► Data (ProfileStore)
Telemetry ◄── every service
```

* **Net**: the only module that touches RemoteEvent/RemoteFunction objects. It builds them from `Shared/Remotes/Definitions.luau` and runs these checks in order before a handler is called: phase gate, token-bucket rate limit, Guard schema, then handler. Ownership checks live in the handler, which knows the room.
* **Round**: a phase state machine driven by server time. Durations come from `data/round.json`. It logs every transition to Telemetry.
* **Room**: one `RoomState` per builder. It builds the geometry from a `TemplateDef` plus `LayoutTweaks`, and owns the canvas and pipe structures.
* **Placement**: pure validation (footprint, bounds, surfaces, mounts, caps) plus the command history. Most of it lives in `Shared/Placement` so the client ghost preview runs the *same* code.
* **Scoring**: pure modules `ThemeMatch`, `Craft` and `PeerScore` in Shared, so they run under Lune and the simulator. The server service collects the votes and calls them.
* **Economy / Data**: profiles, wallet ledger, unlocks, receipts.

## Data flow for one placement

1. The client's ghost preview checks the move locally with `Shared/Placement`, which turns the ghost green or red.
2. The client calls `PlaceItem` (a RemoteFunction), and Net runs its gates.
3. `Placement.validate(room, req, catalog, ownership)` returns ok or a reason code.
4. Room applies the change, pushes the command, and returns `{ok, uid}`.
5. If the server rejects a placement the client had shown as valid, the client asks for `RequestResync`.

## Contracts

* `src/shared/Types.luau`: RoomState, PlacedItem, ItemDef, ThemeDef, TemplateDef, VoteRecord, RoundResult, plus every remote payload.
* `src/shared/Remotes/Definitions.luau`: 22 client→server remotes and 8 server→client remotes. Each client→server remote declares a schema, a rate limit, its allowed phases, and notes. `tests/unit/Definitions.spec.luau` asserts that every client→server remote has a schema and a rate limit.
* `data/*.json`: every tunable value.
