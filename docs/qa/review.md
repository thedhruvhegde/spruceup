# Security review: server network layer and services

Reviewer: QA & Security agent. Snapshot of the working tree on 2026-11-28 at about 18:40 UTC. Other agents were still editing, so line numbers are as of that time.
Scope:
- `src/server/Net.luau` with `Shared/NetGate`, `Guard`, `RateLimiter` and `Signal`
- the services that existed by the end of the review: Data, Economy, Store, Gallery, Round, Room, Decor, Scoring, Leaderboard and Bots

Not reviewed: client controllers (UI's area), Renderer, Catalog (not present).

Severity scale: **Critical** means money or account harm, or a policy breach. **High** means an exploit or data loss. **Medium** means a fairness, moderation or DoS gap. **Low** means defence in depth. **Info** is a note.
Status: **open**, **fixed (during run)**, or **mitigated (QA side)**.

## Summary

| # | Sev | Where | Issue | Status |
|---|---|---|---|---|
| 1 | High | Ext/UI.luau + Ext/Economy.luau | Two Ext files both defined `SaveSettings`. `Definitions` asserts on that, so Net would fail to load and the server would not boot. | fixed (during run); `remotes.spec` guards it |
| 2 | High | Store.luau:138-153 | `Data:update` result ignored in ProcessReceipt. The grant can be discarded while `PurchaseGranted` is still returned. | open |
| 3 | Medium | Gallery.luau:68-75, 446, 474, 553 | Gallery checks only `isHidden("room", code)`. Hidden canvases and names are still served in `GalleryVisit` (`rec.e`, `rec.n`). | open |
| 4 | Medium | Gallery.luau:68-75 vs Moderation | Key mismatch: Gallery passes a bare share code, Moderation keyed `g:<code>`. Gallery hides never applied. | mitigated (QA side): `isHidden` now normalises bare codes and lazy-loads persisted hides |
| 5 | Medium | Room.luau:244 | Room models are replicated to every client and named `Room_<userId>` on a fixed per-player plot. Authorship is trivially linkable during the blind tour (D-003). | open |
| 6 | Medium | Economy.luau:180-195, called from Room.luau:770/790/798 and Decor.luau:114-116 | Every successful build or decor op runs `Economy:questEvent` → `Data:update`, which deep-copies and size-checks the whole profile (up to 1 MB). At CanvasOp's 10/s that is CPU amplification per player. | open |
| 7 | Medium | Store.luau:225-241 | `PromptGamePassPurchaseFinished(wasPurchased)` marks a pass owned without re-checking `UserOwnsGamePassAsync`. | open (needs verification) |
| 8 | Medium | Signal.luau:25-27 | `fire` calls handlers without `pcall`. One throwing subscriber stops every later subscriber (Data.ProfileLoaded, Room.Changed, Round.PhaseChanged). Controller wraps its own fire (Controller.luau:507); others don't. | open |
| 9 | Medium | Round.luau:116 + Controller.luau:436 | Tour snapshots are cached by `{owner}:{viewerTrustTier}` and built only at Tour start. There is no per-viewer variant for personal hides, and no Results-time snapshot, so drawings are never revealed to others after the round (brief §16). | open (functional + moderation) |
| 10 | Medium | Net.luau:41-88 | Server→client RemoteEvents have no `OnServerEvent` connection. Exploit `FireServer` calls on them are queued by the engine and never counted as anomalies. | open |
| 11 | Low | NetGate.luau:40-50 | The phase check runs before the rate limit, and `wrong_phase` is never counted (Net.luau:36). Wrong-phase floods are free and invisible to telemetry. | open |
| 12 | Low | Guard.luau:109-118 | `Guard.array` walks every key before the `maxLen` check, so rejection cost is O(payload). Move `n > maxLen` inside the loop. | open |
| 13 | Low | Definitions.luau:288, Ext/Economy `roomName` | `SetRoomName` / `GallerySave` names are `Guard.string(40)` with no pattern. Control characters, newlines, zero-width characters and `<font>` markup are accepted. Filtering doesn't strip markup. Safe only while every label renders with `RichText=false`. | open |
| 14 | Low | Data.luau:239-261 | `Data:update` is copy-on-write. If `fn` ever yields, a concurrent update is silently lost (last writer wins). Check `e.version` before committing, or assert no yield. | open |
| 15 | Low | Data.luau:166-176 | `releaseEntry` drops the entry even when the final save failed (not `session_lost`). Changes since the last autosave are lost and the lock stays until stale. | open |
| 16 | Low | Room.luau:542-596 | `sanitizeLoaded` (loadForFreeplay) re-validates geometry and caps but calls `Validate.checkRoom` without `owns`. A saved room can reintroduce items the player no longer owns, and canvases and lights are not range-checked. | open |
| 17 | Low | Room.luau:306, 735-748 | Every mutation deep-clones and diffs the whole room. Every *rejected* predicted op sends a full 20 KB `RoomSync` back. Bounded by the rate limits (≤ 4/s), but cheap to trigger. | open |
| 18 | Low | Economy.luau:394-402 | `buy:<id>` duplicate branch: if the key exists and the item isn't owned, it is granted for free. Only reachable if `owned` is ever reset, but it is a latent free-grant path. | open |
| 19 | Low | Scoring.luau:220-230 | `submitVoteAs` accepts any `{ UserId }` table as a voter (used by Bots). Restrict to `isBot` tables, or to Studio (Bots.luau:47-48 already gates bots to Studio). | open |
| 20 | Low | Scoring.luau:334 | `computeResults` calls `filteredRoomName` (which yields) once per owner, sequentially, inside the round tick. | mitigated (QA side): Moderation pre-warms the cache at Lockout |
| 21 | Low | Decor/Canvas.luau:199-205 | `paint` caps `#pixels` but iterates `pairs`, so hash keys bypass `maxPixels`. `unpack` has no input length cap (400 KB → 200k runs). Net's `Guard.array` blocks both on the wire. | open (advisory in `logic.spec`) |
| 22 | Low | Room/Codec.luau:367 (before fix) | `tonumber` accepted `inf` and `nan` float literals. | fixed (during run), Codec.luau:372; `logic.spec` regression test |
| 23 | Low | Placement/Validate.luau (before fix) | A NaN cell passed `Validate.place`. | fixed (during run): `finiteInt`, Validate.luau:407; `logic.spec` regression test |
| 24 | Info | Net.luau:54,72 | Phase provider now receives the player, so Freeplay players are gated as "Freeplay". | fixed (during run) |
| 25 | Info | Gallery.luau:228, 379 | Broadcast-filtered names are persisted in the share DataStore, because authors are offline when others visit. See notes.md. | human decision |

## Net.luau and the shared gate (line by line)

- **Net.luau:22-24.** `Definitions` is required at module load. Any Ext file error, such as issue #1, takes the whole server down. Keep `tests/exploit/remotes.spec.luau` in CI, because its first test fails loudly on this.
- **Net.luau:30-33 (`phaseProvider`).** The default is "Intermission" until Round sets it. Build remotes are therefore closed until Round's Init, which is safe.
- **Net.luau:35-39 (`rejected`).** Anomalies are spawned to Telemetry with `detail`. Detail echoes payload values, and Telemetry never logs it (QA's TelemetrySchema makes it structurally impossible). `wrong_phase` is skipped (issue #11).
- **Net.luau:41-88 (remote creation).**
  - Only the first payload argument is used, and extra arguments are ignored. Good.
  - Handlers are `pcall`'d, so a handler error returns `server_error` without leaking the stack. Good.
  - Function handlers return the service result verbatim. Services must not return server-only fields. Spot-checked: Scoring, Room, Gallery and Economy return only own-player data. `GalleryVisit` returns `isOwn` and `likedByMe`, but no `ownerUserId`. Good.
  - Server→client events: issue #10.
- **Net.luau:90-92.** `forgetPlayer` on leave clears rate buckets and anomaly counts. A player who rejoins gets a fresh burst, so reconnect-to-reset is possible, but each burst is at most `capacity` and reconnecting is slow.
- **Net.luau:94-98 (`handle`).** Duplicate handler registration asserts. Economy's `pcall(Net.handle, "TutorialProgress")` (Economy.luau:546) relies on that.
- **NetGate.luau:30-60.** The pipeline order is unknown → direction → phase → rate → schema. Rate before schema is correct: forged payloads drain tokens, and the suite asserts it.
- **RateLimiter.luau:30-32.** `elapsed = max(0, now - updatedAt)`, so a clock that runs backwards can't mint tokens (asserted). `os.clock()` is monotonic.
- **Guard.**
  - `struct` rejects unknown keys and any metatable.
  - `int` and `number` reject NaN and ±inf.
  - `map` exits early at `maxEntries`.
  - The suite's 7,300+ generated cases found no acceptance bug across 42 client→server remotes.
- **Rate policy (all 42 remotes).** Capacity is ≤ 30 and refill ≤ 20/s, checked by `remotes.spec`. The highest sustained rate is CanvasOp at 10/s. There is no global per-player budget across remotes: one player can drive every remote at its own cap at once (≈ 100 req/s total). Consider a per-player global bucket in NetGate.

## Service notes

- **Data.** The session-lock design is sound: copy-on-write, saves serialised per player, release on leave and BindToClose with a 25 s budget, and a budget wait. Issues #14 and #15. `getProfile` returns the live table, and callers must not mutate it. Economy, Gallery and Scoring only read it.
- **Economy.** All coin movement goes through `Ledger.apply` with idempotency keys (verified by `logic.spec`: replay, overdraw, NaN, huge and fractional amounts). Round rewards are keyed per round, so they are idempotent. Practice and Freeplay give no rewards (Rewards.luau:86). Issues #6 and #18.
- **Store.** ProcessReceipt correctly returns NotProcessedYet when the player or profile is missing, and saves before PurchaseGranted. The receipt ledger is idempotent (verified by `logic.spec` purchase replay). Issues #2 and #7.
  - **Fix for #2:** `local okU, why = data():update(...)`. If `status == "granted"` and not `okU`, return NotProcessedYet.
- **Gallery.**
  - One like per user, enforced with UpdateAsync. Self-likes are refused.
  - Brute-forcing share codes is impractical: 31^7 codes at 0.2/s per player.
  - The name is filtered at share time, with the fallback "A cozy room" and never raw text.
  - Issues #3, #4 and #25.
- **Round.**
  - Tokens are per voter. A forged token or another voter's token resolves to nil (verified by `logic.spec` using the real Controller).
  - Votes are Tour-only.
  - Every build mutator is rejected in Lockout, Tour and Results (verified by `logic.spec` driving the real Controller through a round).
  - Issue #9.
- **Room.**
  - Every mutation runs through the server History with `Validate` and `owns`, using Economy's `ownsItem`. Bots and unloaded profiles get free items only.
  - Rooms are locked at Lockout, and Undo and Redo refuse when locked.
  - Players can only reach their own room record.
  - Canvases are never rendered in the replicated world.
  - Snapshots strip `ownerUserId` and filter the name.
  - Issues #5, #16 and #17.
- **Decor.** Every op goes through `Room:apply` (ownership, lock, undo), and canvas content never leaves the owner. Issue #6.
- **Scoring.**
  - Dwell is server-computed with a too-early guard. Votes after `voteClosesAt` are refused.
  - One vote per (voter, owner), and an overwrite never accumulates.
  - Self-votes are refused before PeerScore, which drops them again (verified by `logic.spec`: self-vote, dwell under 3 s, NaN dwell, ×50 replay, unknown room, bad stars, 10× weight inflation).
  - Issues #19 and #20.
- **Leaderboard.** It shows `DisplayName`, which Roblox already filters. User ids are exposed, which is fine for a public board.
- **Bots.** Gated to `RunService:IsStudio()` plus a workspace attribute (Bots.luau:47-48). Good.

## Not reviewed or not testable here

- Client controllers, the Renderer, and the Catalog Builder.
- In-engine behaviour of TextChatService, AnalyticsService and MarketplaceService. Studio or live tests are human tasks: see `device-matrix.md` and `playtest-protocol.md`.
- Exploit-client behaviours that bypass Luau serialisation: Roblox strips metatables and functions on the wire. Guard still rejects them, which is defence in depth.
