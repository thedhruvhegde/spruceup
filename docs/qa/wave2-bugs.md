# Wave 2 bugs (Hardening)

Found by the engine-less system harness (`tests/stubs/Roblox.luau`), the system tests (`tests/system/`), the fuzz suite (`tests/fuzz/`) and the static review (`docs/qa/wave2-review.md`). Line numbers are from the tree at the end of the run (other agents were still editing).

Severity: **Critical** = money or account harm, or a policy breach. **High** = exploit or data loss for others. **Medium** = fairness, moderation, self data loss, or a broken flow. **Low** = defence in depth or polish.

The failing tests stay in the suite on purpose. They are named `BUG W2-xx` and must not be weakened; fix the code instead.

| # | Sev | Where | Bug | Repro test | Status |
|---|---|---|---|---|---|
| W2-01 | Medium | `src/server/services/Gallery.luau:299` (and `Guard.string`, `src/shared/Guard.luau:57`) | `GallerySave.name` is stored on the profile without a UTF-8 check. An exploit client can send `"\xff"`, and from then on every save of that profile fails: DataStores reject invalid UTF-8 with error 104. `Size.check` does not catch it. After 5 retries `Session.save` returns `datastore_error`, and everything earned in that session is lost when the player leaves. This is the concrete case of wave-1 #13. Fix: reject invalid UTF-8 in `Guard.string` (`utf8.len(v) ~= nil`), and also in `Size.check` as a backstop. | `tests/system/Probes.spec.luau` › "BUG W2-01" | open |
| W2-02 | Low | `src/server/services/Gallery.luau:285`, `419` and `259` | Gallery snapshots save `Codec.encode(Room:getRoom(player))` without changes, so `GalleryVisit` hands every visitor `ownerUserId` (and every item's `placedAt`) inside `room.encoded`. `GalleryTop` makes the codes public, so anyone can map top rooms to user ids. The handler fields are clean, but the blob is not. This is a privacy gap and goes against the intent of the "no ownerUserId" note in the wave-1 review. Fix: clear `ownerUserId`, `submittedAt` and `placedAt` before encoding at save time, as `Room` already does for snapshots. | `tests/system/Probes.spec.luau` › "BUG W2-02" | open |
| W2-03 | Medium | `src/server/services/Room.luau:969` (`recFor`) and `1190-1210` (`Start`) | When a builder leaves mid-Build with the room kept and rejoins, nobody sends the new Player a `RoomAssigned` or `RoomSync`. The client has nothing to render until it happens to act. Since this run, the stale-Player ownership problem is fixed: `recFor` rebinds `members` and `participant` on the first op. Fix: on `PlayerAdded`, if `recOf(userId)` exists, rebind it and fire `RoomAssigned`. | `tests/system/Probes.spec.luau` › "BUG W2-03" | **fixed during run** by Rooms (the probe passes on the final tree; it stays as a regression test) |
| W2-04 | Low | `src/server/services/Room.luau:410-429` (`install`) | `RoomAssigned` used to send `State.clone(state)`. Roblox turns non-string keys of non-array tables into strings (the `items` uids, the `walls` index, `wallLengthDeltas`). `DecorTools:setRoom` and `UIShell` read that raw table (`room.items[uid]`, `DecorTools.luau:1210`), so lookups miss on a real client. The Build controller uses `encoded` and is fine. Rooms was reworking the payload during the run (`items = {}` + `itemList`). | `tests/system/Rounds.spec.luau` › "sends nothing that Roblox would mangle on the wire (S->C)" | **fixed during run** by Rooms (the wire check passes on the final tree) |
| W2-05 | Info | `src/shared/Round/Machine.luau:203` | `ctx.abort` during Intermission starts a new round number although no round was played. It is harmless (the Controller treats it as a full reset), but the round id sequence skips. | `tests/fuzz/Machine.spec.luau` (now documented as allowed) | not a bug unless ids must be dense |
| W2-06 | Low | `src/server/services/Scoring.luau:206`, `src/server/services/Round.luau:352` | `IsFriendsWith` (a web call) is run pairwise for every round (66 calls for 12 players), plus once per other player on every join, sequentially and without a cache. This is a risk of throttling and of late friend data. Fix: cache per pair for the session. | review | open |
| W2-07 | Low | `src/server/services/Gallery.luau:82` (`prefetched`), `src/server/services/Scoring.luau:168/468` (`trustCache`) | These per-server caches never shrink: one entry per distinct share code visited, and one entry per user ever seen. Growth is slow (rate-limited), but it has no bound on a long-lived server. Fix: cap the caches (LRU) or clear them on leave. | review (the system growth check is per round and does not catch slow per-user growth) | open |

Not ours, but seen failing in the full run: `tests/unit/decor/CanvasBatch.spec.luau` › "4 noisy 64x64 murals overflow 20 KB" (Painting & Decor's own report test: the Codec dense canvas format now fits, so the cap could be raised).

## Fixed during the run (QA side)
- `tests/exploit/logic.spec.luau`: the Codec now stores exact thousandths without a float literal, so the hostile-float fixture uses `0.1234567` instead of `0.125`. The NaN/inf guard still holds.
- `tests/exploit/fixtures.luau`: valid fixtures for every wave-2 remote: CanvasBatch, CanvasSetPalette, SetWallFinish2, SetFloorFinish2, SetLightFx, SelectionOp, Paste, SetFineTransform, VoteVariantChoice and HostSettings. All of them pass the exploit suite's sanity check, so all 9,780 generated attack cases are meaningful.

## Checked and holding (no bug)
Targeted wave-2 exploits against the real services (`tests/system/Wave2Exploits.spec.luau`) all hold:
- a CanvasBatch over the 4,096-pixel budget is rejected and leaves the room unchanged
- a 64×64 canvas needs `mural_canvas`
- SelectionOp rejects more than 50 uids and foreign or unknown uids, and is atomic
- Paste never exceeds the 150-item cap and is all-or-nothing
- SetFineTransform and SetLightFx need their perks
- HostSettings returns `not_host` for non-owners and on public servers

Other runs that hold:
- A leave during a DataStore outage loses nothing that was already saved, and the rejoin recovers.
- Receipts are granted exactly once across replays, ambiguous commits and an outage.
- No self-votes reach PeerScore.
- No authorship and no drawings reach a non-owner before Results, in all seven variants, Practice mode and Deferred signal mode.
