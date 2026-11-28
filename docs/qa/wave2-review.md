# Wave 2 static review: Roblox-facing code

Reviewer: Hardening (QA), wave 2. Review of the tree on 2026-11-28 (other agents were still landing features). Bugs with repro tests are in `docs/qa/wave2-bugs.md`. This file covers the review itself.

## Scope and method

Files reviewed:
- `src/server/Net.luau`, `src/server/init.server.luau`, and every file in `src/server/services/`: Bots, Data, Decor, Economy, Gallery, Hub, Leaderboard, Moderation, Room, Round, Scoring, Store and Telemetry
- the renderers: `Room/Renderer`, `Decor/Render`, `Catalog/Builder`, `Catalog/Materials`
- every client controller and UI module

Three layers were used:

1. **Runtime, server.** `tests/stubs/Roblox.luau` runs the real bootstrap and every service under Lune. Every Instance property write is checked against Lune's Roblox reflection database: unknown member, read-only, not scriptable, wrong type, deprecated. Every Enum is a real `@lune/roblox` Enum. The harness also records:
   - DataStore and MemoryStore transforms that yield (they must not)
   - non-yieldable callbacks that yield (`ShouldDeliverCallback`)
   - invalid DataStore values (non-UTF-8 strings, mixed or sparse tables, keys longer than 50 characters) and MemoryStore expirations over 45 days
   - payloads that Roblox would mangle on the wire
   - `FireClient` with a non-Player argument
   - Analytics calls without a Player
   - `Instance.new` of classes that cannot be created
   - deprecated globals

   Across 10 chaos rounds, 7 variants × 10 rounds, Practice mode and Deferred signal mode, **no server API misuse was recorded**. The only wire finding is W2-04. These checks guard against regressions: `Rounds.spec` fails on any misuse or S→C wire mangling.
2. **Static, all Roblox-facing files** (`tests/stubs/StaticApi.luau`, run by `tests/system/Harness.spec.luau`). It checks:
   - every `Enum.X.Y` literal
   - every `Instance.new("Class")` (the class exists and can be created)
   - every property written on a fresh instance (`v.Prop = ...` within 25 lines)
   - non-scriptable writes to Lighting, Workspace and SoundService
   - deprecated globals and methods, `InvokeClient`, and `RenderStepped` on the server

   Result: **0 findings** in `src/` (client controllers and UI included). The first draft flagged 4 false positives from reused local names, which were fixed in the checker.
3. **Manual reading** for the hazards the tools can't see: yields in the wrong place, missing pcalls on network APIs, leaked connections, client-trusting logic and performance.

The Instance tree that the harness builds from `default.project.json` is checked against `rojo build` (read back with `@lune/roblox`), and they are identical.

## Findings

| # | Sev | Where | Finding |
|---|---|---|---|
| R1 | Medium | `Gallery.luau:299`, `Guard.luau:57` | Room names are not checked for UTF-8. One bad byte permanently breaks the profile's saves (**W2-01**). `Guard.string` should reject invalid UTF-8 for every remote, not only for names. |
| R2 | Medium | `Room.luau:969`, `1190-1210` | A builder who rejoins into a kept room was never sent `RoomAssigned` (**W2-03**, fixed during the run; `Probes.spec` guards it). |
| R3 | Low | `Gallery.luau:285/419/259` | Gallery blobs carry `ownerUserId` and the `placedAt` timing (**W2-02**). |
| R4 | Low | `Room.luau:410-429` | `RoomAssigned` sends a table with numeric map keys. Roblox turns those keys into strings, and `DecorTools` and `UIShell` read the raw table (**W2-04**, fixed during the run; the Rounds.spec wire check guards it). Rule of thumb: S→C payloads should be arrays or string-keyed maps, or travel as `encoded`. |
| R5 | Low | `Scoring.luau:206`, `Round.luau:352` | `IsFriendsWith` is called pairwise each round and on every join, sequentially and without a cache (**W2-06**). Both calls are pcall'd and run in background threads, so the round loop never blocks. |
| R6 | Low | `Gallery.luau:82`, `Scoring.luau:168/468` | Unbounded per-server caches: `prefetched`, `trustCache` (**W2-07**). Moderation's equivalent is capped at 5000 (`Moderation.luau:171`). |
| R7 | Low | `Room.luau:98` | `snapshotCacheClear` scans the whole snapshot cache on every mutation. It is bounded by viewers × rooms × 2, but runs on the build hot path. Key the cache by owner. |
| R8 | Info | `Room.luau:343` | `slab.CanQuery = false` has no effect while `CanCollide` is true (Roblox ignores CanQuery unless CanCollide is false). It is harmless, but raycasts will still hit the invisible plot slab. If that matters, use a collision group. |
| R9 | Info | `Moderation.luau:419` | `TextSource` is looked up by `tostring(UserId)`. Verify in Studio whether the engine names TextSources by `UserId` or by `Name`. It is best effort and pcall'd, and `ShouldDeliverCallback` is the real block (the harness verified that chat is not delivered during Build). |
| R10 | Info | client: `HUD.luau:469`, `World.luau:436`, `DecorTools.luau:897` | These Heartbeat connections last the whole session (singleton controllers, so this is not a leak). Make sure each returns early when idle, for low-end mobile. Other per-element connections (`Palette.luau:666`, `ui/*`) die with their Instances. The short-lived loops (`Tour.luau:600`, `Effects.luau:292/649`, `World.luau:268`) disconnect properly. |
| R11 | Info | `Hub.luau:539` | `returnToPlaza` reads `root.Position` on every character. During the harness run, a character without a positioned root was the first service error found (a harness gap, now fixed: BasePart Position and Orientation derive from CFrame). The code is fine, but it would throw on a root that is not a BasePart. It already checks `IsA("BasePart")`. |

### Checked and clean
- **Missing pcalls on network APIs.** Every DataStore, MemoryStore, TextService, MarketplaceService, IsFriendsWith and Analytics call in the services is wrapped in a pcall. `Data` retries with backoff and checks the budget first. Gallery checks the budget before every call. The harness injected failures throughout: random, ambiguous "committed then failed" writes, full outages, a MemoryStore outage and a filter outage. None of them surfaced a Lua error.
- **Yields in callbacks that can't yield.**
  - The UpdateAsync transforms in Data/Session, Gallery and Leaderboard never yield. The harness runs each one in a non-yieldable coroutine, and with 5% probability calls it twice, as Roblox does on a conflict. None of them misbehaved.
  - `ShouldDeliverCallback` (Moderation) is pure.
  - `ProcessReceipt` and `OnServerInvoke` yield, which is allowed.
- **Client-trusting logic.**
  - The exploit suite now covers 52 C→S remotes with 9,780 cases.
  - The wave-2 logic exploits run against the real services (`Wave2Exploits.spec`).
  - Every service derives scores, dwell, coins, ownership and perks on the server.
  - Canvas reveal (tap to reveal) is client-side only after Results. The blob is also never sent before Results: the system invariant held across every variant.
- **Leaked connections.** Server: the live connection count stays flat over 10 rounds (46 to 46), and leaving players' connections are dropped on Destroy.
- **Unbounded growth.** Over 10 rounds, these all stayed flat: instances (2,476), connections, scheduler threads, MemoryStore keys, and state reachable from the module exports. DataStore keys grow only with new users and share codes.
- **Performance.** CPU time of each server handler, measured in the harness:
  - `PlaceItem`: average 0.23 ms, maximum 3.7 ms
  - `CanvasOp`: average 0.19 ms
  - `TweakLayout`: maximum 9 ms
  - `GetRoundState`: maximum 5 ms
  - `RequestThemePreview`: maximum 4.7 ms

  None is a hazard at the configured rate limits.

### Wave-1 review items, re-checked
- Fixed: #2 (ReceiptFlow now refuses a grant that was not committed), #5 (no room models in the world), #8 (`Signal.fire` isolates listeners), #10 (Net now connects server→client events and counts client fires as anomalies), #14 (`Data.commit` detects conflicts) and #15 (one retry on release).
- Still open: #11 (wrong_phase is not counted), #12 (`Guard.array` checks the length late), #13 (names have no pattern; see R1) and #19 (`submitVoteAs` accepts any table).

## Harness: real vs stubbed (for future reviewers)

**Real:**
- the bootstrap, all services, Net, NetGate, Guard and the shared modules
- the Rojo tree and Roblox require semantics, including require-by-string, recursion errors and the single-return rule
- reflection-checked Instance properties, Lune's Roblox datatypes and Enums

**Faked deterministically:**
- the scheduler and the clock (`task.*`, `os.clock`, `GetServerTimeNow`)
- signals (Immediate or Deferred behaviour)
- the remote loopback with Roblox's serialisation rules
- Players and Characters
- DataStore and MemoryStore, with failure injection
- the TextService filter, the MarketplaceService receipt loop (retries and replays), TextChatService and AnalyticsService

**Not modelled:** physics, rendering, client controllers at runtime (covered statically), cross-server MessagingService, and engine-side throttling queues. Valid services that the harness does not stub return a generic instance, and a call on it records a harness gap.
