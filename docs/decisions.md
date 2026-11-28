# Decision log

Format: **ID — title** (date, owner, status). Context → decision → consequences. Sources are listed where an API fact drove the choice. "Verified (excerpt)" means confirmed from a search excerpt of the official page, because create.roblox.com and devforum.roblox.com could not be fetched directly from the build container (see D-010).

---

**D-001 — Grid-native wire format** (2026-11-28, Architect, accepted)
All positions sent over the network are integer grid units (1 unit = 0.5 stud). Rotation is a quarter-turn index from 0 to 3. Colors are `#RRGGBB` strings.
→ Validation is exact (`Guard.int`), there are no float-equality bugs, serialization is compact, and fractional cells are rejected outright. Free-angle rotation (post-slice) will add a separate `angle` field rather than change these.

**D-002 — Server-held undo history** (2026-11-28, Architect, accepted)
`Undo` and `Redo` are payload-less remotes. The server keeps a command stack of at least 30 steps per room. The client mirrors it optimistically.
→ A client can't "undo" into a state the server never validated.

**D-003 — Blind, per-voter tour schedule; server-computed dwell** (2026-11-28, Architect + Scoring, accepted)
Each voter gets their own randomized order of `RoomToken`s with server start and end times. Dwell = (vote received time − slot start), computed on the server, and clients never send dwell. Tokens are per round and per voter, so a token can't be linked to an author or to another voter's token.
→ This satisfies brief §11.1 steps 1–2 without trusting the client. Trade-off: players watch rooms in different orders, so the "shared tour moment" is weaker. The Results highlight reel (shared, same order for everyone) makes up for it.

**D-004 — Persistence: in-house session lock (ProfileStore deferred)** (2026-11-28, Economy & Data, accepted; revised)
Revision: ProfileStore couldn't be downloaded in the build container, so `src/shared/Data/{Lock,Session}.luau` implement the session lock (UpdateAsync with a lock owner and a stale timeout) and are tested against a fake DataStore. Gallery soft budget is 1 MB, enforced with a "gallery full" error. Per-room keys are still TODO. Original text follows.

Use MadStudio's ProfileStore (session-locked, the successor to ProfileService), vendored and version-pinned. The fallback is a thin in-house session lock using `UpdateAsync` with a lock timestamp.
Limits: a DataStore value can hold at most 4 MiB per key, and store and key names at most 50 characters (create.roblox.com/docs/cloud-services/data-stores/error-codes-and-limits, verified (excerpt)). The room gallery stays on a per-player profile only while the total is under 1 MiB; beyond that it moves to per-room keys.
**Open:** confirm ProfileStore's current release and license before vendoring (task E-1).

**D-005 — Wall canvas renderer: SurfaceGui RLE frames for launch; EditableImage behind a flag** (2026-11-28, Decor Systems, accepted)
EditableImage is still labelled a *Client Beta* for published experiences and requires 13+ ID verification of the experience owner. The client memory budget depends on the device, and creation can return nil. Replication is unconfirmed, so treat it as client-local (devforum 3267293 and 3818624, verified (excerpt)).
→ The default renderer is a SurfaceGui with run-length-merged Frames. A 32×32 canvas is at most about 1,024 frames, typically 50–200 after merging, and at most 4 canvases per room. An `EditableImage` renderer sits behind `limits.canvasRenderer = "editable"`: each client builds the image locally from the same RLE data and falls back to Frames if creation returns nil.
**Human task:** owner ID verification if we turn the flag on.

**D-006 — Recolor pipeline: MeshPart.Color + SurfaceAppearance in Overlay mode** (2026-11-28, Technical Artist, proposed, needs in-engine test)
Docs (create.roblox.com/docs/art/modeling/surface-appearance, verified (excerpt)) say the following:
- In Overlay mode, `MeshPart.Color` shows through where the ColorMap is transparent.
- `SurfaceAppearance.Color` multiplies the ColorMap.
- `TintMask` (client beta at announcement) applies the tint only where the map is opaque.

Plan: one MeshPart per color slot. The neutral-grey detail map (grain, weave) is authored as partially transparent so `MeshPart.Color` drives the hue. Wood types are swapped as MaterialVariants (they must live under MaterialService and are matched by name plus BaseMaterial, with a silent fallback when there's no match: verified (excerpt)).
→ Task TA-2 builds a 3-tint test place before any batch is exported. If Overlay doesn't give true tints, switch to `SurfaceAppearance.Color` with an Opaque map.

**D-007 — Toolchain** (2026-11-28, Architect, accepted)
These tools were installed and run in the build container:
- StyLua 2.6.0
- Selene 0.31.0
- Lune 0.11.1, which runs pure-Luau unit tests and the scoring simulator outside Studio

Rojo 7.4.4 and Wally 0.3.2 are pinned in `aftman.toml` but were *not* runnable here, because the GitHub release downloads were blocked. The CI runner downloads them.
M0 uses a tiny `describe/it/expect` harness (`tests/TinyTest.luau`) with a Jest-Lua-compatible surface. We'll migrate to Jest-Lua once the Wally dependency is pinned.

**D-008 — Strict type-checking in CI is not yet wired** (2026-11-28, Architect, open)
`--!strict` is set in every module. CI type-checking needs `luau-lsp analyze` with a Rojo sourcemap and Roblox type definitions. That isn't installed yet, so the CI step was deliberately left out rather than stubbed to always pass. Tracked as A-4.

**D-009 — Require-by-string for shared modules** (2026-11-28, Architect, accepted with fallback)
Roblox supports require-by-string. Relative paths start with `./` or `../`, and aliases go through `.luaurc` (devforum 3405078; rfcs.luau.org, verified (excerpt)). The same source therefore runs under Lune (tests and simulator) and in Roblox.
**Risk:** one devforum report says it failed on the client, and that is unconfirmed. **Fallback:** a codemod to `require(script.Parent.X)` for client-loaded modules if A-5's Studio smoke test fails.

**D-010 — Research access** (2026-11-28, Architect, open)
create.roblox.com and devforum.roblox.com returned ENOTFOUND from the build container, so API facts were gathered from search excerpts. The human can allow both hosts in the environment's network settings; after that, re-verify every fact marked "(excerpt)".

**D-011 — Data-tooling language** (2026-11-28, Architect, accepted)
The catalog validator and theme linter are Python (`tools/validate_data.py`): JSON-only, CI-friendly, no Roblox types. The **scoring simulator is Luau run under Lune**, so it executes the *same* scoring modules the server ships. The simulator never tests a re-implementation.

**D-012 — Art pipeline runs headless in this container** (2026-11-28, Modeler, accepted)
Blender 5.3.0 runs headless through the `bpy` PyPI module. Cycles renders on CPU and produced a 256 px test frame in 0.4 s, and the reviewer viewed the PNG. Eevee needs a GPU or EGL, which isn't available, so all turntables and contact sheets use Cycles CPU at low sample counts plus denoise. See docs/art/environment.md.

**D-013 — Units** (2026-11-28, Art Director, accepted)
1 stud = 0.28 m (create.roblox.com/docs/physics/units, verified (excerpt)). The placement grid is 0.5 stud (14 cm).
Toy-like proportions (brief §3A.2) mean furniture is modeled about 10–15% chunkier than real-world sizes. The scale table is in docs/art/style-bible.md.

**D-014 — Mesh budget headroom** (2026-11-28, Technical Artist, accepted)
- The engine limit is 20,000 triangles per mesh; larger meshes are auto-decimated on import.
- SurfaceAppearance maps are at most 1024² (create.roblox.com/docs/en-us/art/modeling/texture-specifications and /onboarding/artists, verified (excerpt)).

Our budgets in brief §3A.3 run from 1,500 triangles for hero furniture down to 120 for tiny props, all far below the limit, so the binding constraint is whole-room performance, not the per-mesh cap. The atlas is 1024².

**D-015 — Paid random items: none planned** (2026-11-28, Economy, accepted)
The policy (create.roblox.com/docs/production/monetization/paid-random-items, updated 2026-10-15, verified (excerpt)) requires:
- numerical odds shown before purchase, updated dynamically with boosts
- gating by `PolicyService.ArePaidRandomItemsRestricted`, which also covers currency bought with Robux

We ship only deterministic purchases. Any future randomized item needs a new decision entry and a QA policy review.

**D-016 — ProcessReceipt** (2026-11-28, Economy, accepted)
- Grant first, save, and return `PurchaseGranted` only once the grant is saved.
- Return `NotProcessedYet` if the profile isn't loaded.
- Keep a PurchaseId ledger in the profile so grants are idempotent.

Roblox now audits ProcessReceipt implementations and hides products that fail (devforum 4910527, verified (excerpt)). QA writes a purchase-replay test.

---

**D-017 — Rooms render client-side only** (2026-11-28, Room, accepted)
The server stores RoomState and gives each plot only an invisible collision slab. Each owner renders their own room locally, and tours, results, the highlight reel and gallery visits render from snapshots. This closes the authorship leak QA found (review #5) and removes the per-change server diffs (#17).

**D-018 — Two snapshot kinds** (2026-11-28, Room + Round, accepted)
`Room:snapshot(userId, viewer)` is used for the tour and never includes canvases. `Room:resultsSnapshot(userId, viewer)` is used from Results on: it includes canvases, drops hidden ones and blurs low-trust authors per viewer. Snapshots blank the owner, submission time and placement times.

**D-019 — Receipt flow is a pure module** (2026-11-28, Economy, accepted)
`Shared/Economy/ReceiptFlow` returns `PurchaseGranted` only after the grant has been committed to a saved profile, and returns `NotProcessedYet` otherwise (QA HIGH #2). Purchase replay is covered by tests.

**D-020 — Fair Judge tiers live only in scoring.json** (2026-11-28, Scoring + Economy, accepted)

**D-021 — "Party" means Roblox friends until a party system exists** (2026-11-28, Scoring, accepted)
Friend pairs get reduced mutual vote weight (`IsFriendsWith`, cached).

**D-022 — Per-player phase** (2026-11-28, Architect, accepted)
`Net.setPhaseProvider(fn(player))`: Freeplay players are gated by their own phase, not the shared round's.

**D-023 — Toolchain verified locally** (2026-11-28, Architect, supersedes parts of D-007 and D-008)
- Rojo 7.7.1 and StyLua 2.6.0 (built with the `luau` feature).
- luau-analyze, built from source. It strictly type-checks all pure shared modules, and CI builds it too.
- Roblox-facing files (services, controllers, renderers) are still not type-checked. That needs luau-lsp plus Roblox definitions (A-4).

**D-024 — Wave 3 integration decisions** (2026-11-28, lead)
- Glass looks have one source, `data/materials.json` "glass", used by both windows and items.
- ReplaceItem keeps the uid.
- Murals stay capped at 2 per room: the compressed worst case is 19.1 KB with fully random colours, and 4 murals would reach 23.2 KB.
- Camera modes moved to Shift+1..6 with V to cycle, so plain 1..9 belong to the inventory hotbar.
- The hotbar and favourite folders persist through `SaveInventoryLayout`, with a dense 9-slot array where "" means empty.
- `addedIn` holds the content drop number (1, 2 or 3).

**D-025: Wave 4 detail and polish** (2026-11-28, lead)
- **Detail levels:** Room shell, Decor and Catalog all use low/med/high. Room Renderer `setCurrentDetail` sets one level per render pass and passes it to Decor and Builder.
- **Who gets which level:** the client follows the World quality tier (low→low, medium→med, high→high). Tours, photo mode and the inventory info-card preview always use high.
- **Materials:** built-in textured Enum.Materials by slot role, with names verified against @lune/roblox. The PBR MaterialVariants (16 sets) are created only once a colour map has been uploaded.
- **Icons:** 91 icons drawn as PNGs (assetId 0 until upload). The fallback is neutral shape glyphs, never emoji or letters, and a test enforces this.
- **UI quality gate:** the UI-Sim layout simulator runs the real client at 6 sizes × 2 text scales. 0 HIGH findings is a CI gate (`tests/uisim/Lint.spec`).
- **Door leaves:** non-colliding.
- **Ceiling on visual quality:** procedural primitives cap how good furniture can look. The next step change is uploading Blender meshes, which needs an Open Cloud key.
