# Engineering conventions and cross-agent interfaces

Read this fully before writing code. These interfaces are binding. If you need something that isn't here, implement it inside your own folder and list it under "Interface requests" in your final report. Never edit another agent's files.

## Tooling (installed locally)
- Tests: `~/.cargo/bin/lune run tests/run [substring-filter]`. Every `tests/**/*.spec.luau` is discovered automatically. A spec returns `function(T)` and uses `T.describe`, `T.it` and `T.expect(x).toBe / toBeTruthy / toBeFalsy`; see `tests/unit/shared/*.spec.luau`. You may also use plain `assert`.
- Format: `~/.cargo/bin/stylua <your files>`. Lint: `~/.cargo/bin/selene <your files>`.
- Place build: `~/.cargo/bin/rojo build default.project.json -o /tmp/x.rbxl` must keep succeeding.
- Data: `python3 tools/validate_data.py` must keep passing.
- Types: `./tools/typecheck.sh` (luau-analyze, strict) must pass for every pure module in `src/shared`. Roblox-facing files are not type-checked here, so review them carefully.
- **Do not `git commit`.** Several agents share one working tree; the lead commits.

## Module rules
1. `--!strict` at the top of every Luau file.
2. **Pure logic goes in `src/shared/<Domain>/`** and contains no Roblox APIs: no `game`, `Instance`, `workspace`, `task`, `Color3` or `CFrame`. That makes it testable under Lune. Pure modules require siblings with **string requires** (`require("./X")`, `require("../Guard")`). They never call `Config` themselves; config tables are passed in as arguments.
3. **Roblox-facing code** (services, controllers, renderers) stays thin and uses instance requires: `require(ReplicatedStorage.Shared.Domain.X)`. It calls into the pure modules.
4. Tunables live in `data/*.json`, never as literals. Read them through `Shared/Config` (`Config.get("scoring")`, `Config.items()`, `Config.themes()`, `Config.templates()`). Add new data files in your own namespace (for example `data/decor.json`).
5. `src/shared/Types.luau` is frozen (Architect only). Declare extra types in your own modules and list any change you want in your report.
6. Remotes: base definitions live in `src/shared/Remotes/Definitions.luau` (Architect). New remotes go in **your** extension file `src/shared/Remotes/Ext/<Domain>.luau`, each with a Guard schema, a rate limit and phases for every client-to-server remote. Remote names are globally unique.
7. Server services are `src/server/services/<Name>.luau` and return a table with optional `Priority: number` (lower starts first), `:Init()` (no yielding) and `:Start()`. Other services are fetched with `Services.get("Name")`, where `Services` is `require(script.Parent.Parent.Services)`. Register remote handlers in `:Init()` with `Net.handle(name, fn(player, payload))`. `Net` is `src/server/Net.luau`; it has already run the phase, rate-limit and schema checks before your handler is called.
8. Client controllers are `src/client/controllers/<Name>.luau`, with `:Init(registry)` (registry maps controller name to controller) and `:Start()`. Use `src/client/Net.luau` (`invoke`, `send`, `on`).
9. Signals: `Shared/Signal` (`Signal.new()`, `:connect(fn)`, `:fire(...)`).
10. Grid: 1 grid unit = 0.5 stud. Rotation is a quarter-turn index from 0 to 3, where 0 faces −Z (`CFrame.LookVector`). Colors are `#RRGGBB` strings.
11. Mobile first, server authoritative, and paying never wins (premium variants share theme tags and score weight).

## Folder ownership
| Agent | Owns (write access) |
|---|---|
| Core Loop | `src/shared/Round/`, `src/server/services/Round.luau`, `src/server/services/Bots.luau`, `src/shared/Remotes/Ext/Round.luau`, `data/round.json`, `tests/unit/round/`, `tests/integration/round/` |
| Room & Placement | `src/shared/Room/`, `src/shared/Placement/`, `src/server/services/Room.luau`, `src/client/controllers/Build.luau`, `src/client/controllers/Input.luau`, `src/shared/Remotes/Ext/Build.luau`, `data/templates/`, `data/limits.json`, `tests/unit/room/`, `tests/unit/placement/` |
| Catalog & Materials | `src/shared/Catalog/`, `data/items/`, `data/materials.json`, `tools/catalog/`, `tests/unit/catalog/` |
| Decor Systems | `src/shared/Decor/`, `src/server/services/Decor.luau`, `src/client/controllers/Decor*.luau`, `src/shared/Remotes/Ext/Decor.luau`, `data/decor.json`, `data/stamps/`, `tests/unit/decor/` |
| Scoring | `src/shared/Scoring/`, `src/server/services/Scoring.luau`, `src/shared/Remotes/Ext/Scoring.luau`, `data/scoring.json`, `data/themes/`, `tools/scoring-simulator/`, `tools/theme-linter/`, `tests/unit/scoring/`, `tests/simulation/` |
| UI & Tour | `src/client/controllers/` (everything not listed for another agent), `src/client/ui/`, `src/shared/UI/`, `src/shared/Remotes/Ext/UI.luau`, `data/ui.json`, `tests/unit/ui/` |
| Economy & Data | `src/shared/Economy/`, `src/shared/Data/`, `src/server/services/{Data,Economy,Gallery,Store,Leaderboard}.luau`, `src/shared/Remotes/Ext/Economy.luau`, `data/economy.json`, `data/store.json`, `data/quests.json`, `tests/unit/economy/`, `tests/unit/data/` |
| QA & Security | `src/server/services/{Moderation,Telemetry}.luau`, `src/shared/Moderation/`, `src/shared/Remotes/Ext/Moderation.luau`, `data/moderation.json`, `tests/exploit/`, `docs/qa/` |

## Cross-agent interfaces (implement yours exactly; call others only through these)

### Catalog (`src/shared/Catalog/`, pure unless noted)
- `Catalog.new(items: {[id]: ItemDef}) -> catalog` with `catalog:get(id) -> ItemDef?`, `catalog:all() -> {ItemDef}`, `catalog:byCategory(cat)`, `catalog:search(query) -> {ItemDef}`.
- `Catalog.isFreeOrEarnable(def) -> boolean`.
- `Catalog/Builder.luau` (Roblox): `Builder.build(def: ItemDef, placed: PlacedItem?) -> Model`. It returns a Model whose PrimaryPart sits at the bottom-centre pivot. There is one child BasePart (or Model) per colour slot, named after the slot, plus attributes `ItemId` and `Uid`. It uses the uploaded mesh when `def.asset.status == "approved"`, otherwise the procedural fallback named by `def.asset.fallback`. `Builder.applySlots(model, def, placed)` re-applies colours and materials in place.
- `Catalog/Materials.luau` (Roblox): `Materials.apply(part, choice: MaterialChoice)`, `Materials.ensureVariants()` (creates MaterialVariants under MaterialService).

### Room & Placement
- Pure: `Placement/Validate.luau`: `Validate.place(room, req, catalog, template, limits) -> (ok, reason?)`. The same code powers the client ghost preview.
- Pure: `Room/State.luau`: `State.new(ownerUserId, templateId, size) -> RoomState`, plus helpers.
- Pure: `Room/History.luau`: command stack (≥30 steps).
- Pure: `Room/Codec.luau`: `Codec.encode(room) -> string`, `Codec.decode(s) -> RoomState`, staying under 20 KB.
- Pure: `Room/Geometry.luau`: template + size + tweaks → wall segments, floor polygon, slots (in studs).
- Roblox: `Room/Renderer.luau`: `Renderer.render(room: RoomState, parent: Instance, opts: {blurCanvases: boolean?}?) -> Model` builds the whole room, calling `Catalog.Builder` for items and `Decor.Render` for lights, finishes, canvases and pipes.
- Service `Room`:
  - `Room:createRooms(players: {Player}, templateId, size, mode)`, `Room:getRoom(player) -> RoomState?`, `Room:getRoomByUserId(userId) -> RoomState?`.
  - `Room:apply(player, cmd: {name: string, apply: (room) -> (boolean, string?, number?), revert: (room) -> ()}) -> OpResult`. Every mutation goes through this so undo/redo covers decor too. It rejects when the room is locked.
  - `Room:lockAll()`, `Room:clearAll()`, `Room:snapshot(userId, viewerTrust) -> RoomSnapshot` (uses `Moderation:filteredRoomName`), `Room:loadForFreeplay(player, room)`.
  - Signal `Room.Changed: (userId, room)`.

### Decor (`src/shared/Decor/`)
- Pure: `Decor/Canvas.luau` (RLE encode/decode, paint, fill, mirror, stamp), `Decor/Lighting.luau` (clamps, presets, temperature → hex colour, room mood brightness and warmth estimate used by Scoring), `Decor/Pipes.luau` (port graph, connectivity, anchoring), `Decor/Finishes.luau` (defaults, validation).
- Roblox: `Decor/Render.luau`: `Render.walls(room, geometry, parent)`, `Render.floor(...)`, `Render.canvas(canvas, wallPart, blurred)`, `Render.pipes(structure, parent)`, `Render.lightFor(model, placed, def)`, `Render.ambient(settings)`.
- Service `Decor` handles `SetLight`, `SetWallFinish`, `SetFloorFinish`, `SetAmbient`, `CanvasOp` and `PipeOp` through `Room:apply`.

### Scoring (`src/shared/Scoring/`, pure)
- `ThemeMatch.compute(room, theme, catalog, cfg, moodInfo) -> ThemeMatchBreakdown`
- `Craft.compute(room, catalog, template, cfg) -> CraftBreakdown` (includes `completeness`)
- `PeerScore.compute(votes: {VoteRecord}, rooms: {UserId}, trust: {[UserId]: number}, cfg) -> {[UserId]: {score, count}}, newTrust, flags`
- `FairJudge.compute(voterStats, cfg) -> multiplier`
- `Final.rank(entries, cfg) -> {RoundEntry}` (weights and tie-break)
- Service `Scoring`: handles `SubmitVote` and `RequestThemePreview`; `Scoring:beginRound(ctx)`, `Scoring:computeResults(ctx) -> RoundResult`.

### Round (`src/shared/Round/`)
- Pure: `Round/Machine.luau` (transition table and durations), `Round/Schedule.luau` (`Schedule.build(voters, rooms, startAt, perRoom, rng) -> {[voterId]: {TourSlot-like}}` with opaque per-voter tokens), `Round/ThemePicker.luau`.
- Service `Round`:
  - `Round:getPhase() -> RoundPhase` (also wired to `Net.setPhaseProvider`), `Round:getContext() -> {roundId, mode, theme, templateId, size, builders: {Player}, spectators: {Player}}`.
  - `Round:resolveToken(voter: Player, token) -> {ownerUserId, startsAt, endsAt, isOwn}?`.
  - Signals `Round.PhaseChanged`, `Round.RoundEnded(result)`.
  - Calls `Room:*`, `Scoring:beginRound / computeResults`, `Economy:grantRoundRewards(result, ctx)`.

### Economy & Data
- Service `Data`: session-locked profiles (an in-house UpdateAsync lock; ProfileStore can't be fetched here), versioned schema with migrations. `Data:getProfile(player) -> Profile?`, `Data:update(player, fn(profile))`, signal `Data.ProfileLoaded(player, profile)`.
- Service `Economy`: `Economy:ownsItem(player, itemId) -> boolean`, `Economy:grantRoundRewards(result, ctx)`, `Economy:addCoins(player, amount, reasonKey, idempotencyKey)`, `Economy:getWallet(player)`.
- Services `Gallery` (save, list, load, share code, likes) and `Store` (ProcessReceipt, passes, coin unlocks).

### QA, Moderation and Telemetry
- Service `Moderation`: `Moderation:filterForBroadcast(text, fromUserId) -> string` (yields; returns "" on failure), `Moderation:filteredRoomName(userId) -> string`, `Moderation:trustTier(player) -> number`, `Moderation:isHidden(kind, id) -> boolean`, handles `Report`.
- Service `Telemetry`: `Telemetry:log(event: string, fields: {[string]: any})`.

Until a service you call exists, guard with `pcall(Services.get, "X")` and degrade gracefully. Never crash a round.
