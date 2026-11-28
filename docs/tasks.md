# Sub-agent task lists

IDs are stable. Each task is one PR on a short feature branch, squash-merged with a conventional commit message. "M0" items must land before any gameplay code. Every agent's work depends on the Architect's contracts (A-1 and A-2, done).

Status key: ✅ done in this scaffold · ⏳ next · ☐ later

## Architect (lead)

**Owns:** `src/shared` (contracts), `.github`, tooling, `docs/decisions.md`, `docs/architecture.md`.

| ID | Task | MS | Status |
|---|---|---|---|
| A-1 | `Types.luau`: RoomState, PlacedItem, ItemDef, ThemeDef, TemplateDef, VoteRecord, RoundResult, plus every payload type | M0 | ✅ |
| A-2 | `Remotes/Definitions.luau` with Guard schemas, rate limits and phase gates; `Guard` and `RateLimiter` with unit tests | M0 | ✅ |
| A-3 | Verify Rojo, Wally and luau-lsp versions on a machine with GitHub release access; first `rojo build` to `.rbxl` | M0 | ⏳ |
| A-4 | Strict type-check in CI (`luau-lsp analyze` with sourcemap and Roblox definitions) (D-008) | M0 | ⏳ |
| A-5 | Studio smoke test of require-by-string on server and client (D-009) | M0 | ⏳ |
| A-6 | `src/server/Net.luau`: build remotes from Definitions and run phase gate, rate limit, schema, then handler; anomaly counter feeds Telemetry; Lune tests with fake players | M0 | ⏳ |
| A-7 | `Shared/Config.luau`: typed loader over `data/*.json` that fails loudly on a missing key | M0 | ⏳ |
| A-8 | `Shared/RoomCodec.luau`: compact serialization (target under 20 KB) with a round-trip test | M1 | ☐ |
| A-9 | Telemetry module: event schema from brief §18, plus a `docs/analytics.md` dashboard spec | M2 | ☐ |

## Core Loop

**Owns:** `src/server/services/Round*`, lobby/intermission UI hooks.

| ID | Task | MS | Status |
|---|---|---|---|
| C-1 | Round state machine as a pure transition table plus a service shell driven by `workspace:GetServerTimeNow()`. Uses fake rooms and votes in M0 | M0 | ⏳ |
| C-2 | Theme choice: offer 3 eligible themes, majority wins, ties broken randomly; theme calendar filter (`availability`) | M0 | ⏳ |
| C-3 | Practice-round fallback when fewer than 3 builders; Freeplay mode with no timer or scoring | M1 | ☐ |
| C-4 | Late join means spectator; leaving mid-build keeps the room only if craft completeness is at least 0.40 | M2 | ☐ |
| C-5 | Per-voter tour schedule generator (D-003); Lockout auto-submit | M2 | ☐ |
| C-6 | Results hand-off to Economy; five-consecutive-rounds bot test | M2 | ☐ |

## Room & Placement

**Owns:** `src/server/services/Room*` and `Placement*`, `src/shared/Placement`, `src/client/controllers/Build*`, `data/templates`.

| ID | Task | MS | Status |
|---|---|---|---|
| R-1 | Template geometry builder: floor polygon, walls, door and window cut-outs, ceiling types. Data-driven, using `square_small` first | M0 | ⏳ |
| R-2 | `Shared/Placement`: footprint rasterization on the 0.5-stud grid, bounds, overlap, clearance, surfaces, mounts. Pure, with tests | M1 | ☐ |
| R-3 | Command history (at least 30 steps) with undo and redo; place, move, remove and duplicate as commands | M1 | ☐ |
| R-4 | Client ghost preview: green or red plus an icon (colorblind-safe), drag on touch, rotate on tap | M1 | ☐ |
| R-5 | Item cap (150) and light cap (12) enforcement plus UI counters | M1 | ☐ |
| R-6 | Six templates × S/M/L; layout tweaks with validity checks | M4 | ☐ |
| R-7 | Controller radial menu; 90° room view rotation | M1 | ☐ |

## Catalog & Materials

**Owns:** `data/items`, `src/shared/Catalog`, procedural fallback builders, material handling.

| ID | Task | MS | Status |
|---|---|---|---|
| K-1 | `Shared/Catalog`: load and index ItemDefs; `AssetRef` resolver that falls back to a procedural builder when the asset is pending or rejected | M0 | ⏳ |
| K-2 | Procedural Part-based builders for 30 items (the slice's art fallback, and permanent placeholders) | M1 | ☐ |
| K-3 | Slot recolor and material application; MaterialVariant registry under MaterialService (D-006) | M1 | ☐ |
| K-4 | Wood types (oak, walnut, pine, ebony, birch, painted) as MaterialVariants | M1 | ☐ |
| K-5 | Grow the catalog to 120 items across 12 categories (art batches A1–A2) | M4 | ☐ |

## Decor Systems

**Owns:** lighting, wall finishes, canvases, the pipe kit.

| ID | Task | MS | Status |
|---|---|---|---|
| D-1 | Lights: point, spot and surface with clamps, mood presets, warm-to-cool slider; shadow-light cap of 4 | M1 | ☐ |
| D-2 | Wall and floor finishes: paint, pattern, wainscot, baseboard, crown molding, floor styles | M4 | ☐ |
| D-3 | Canvas model and RLE (pure, tested); SurfaceGui frame renderer; EditableImage flag path (D-005) | M4 | ☐ |
| D-4 | Pipe kit: port graph, connectivity, anchoring | M4 | ☐ |

## Scoring

**Owns:** `src/shared/Scoring/*`, `src/server/services/Scoring*`, `data/scoring.json`, `data/themes`, `tools/scoring-simulator`.

| ID | Task | MS | Status |
|---|---|---|---|
| S-1 | Simulator skeleton under Lune: voter archetypes (honest, harsh, generous, random, bomber, colluder), seeded RNG, assertion harness (D-011) | M0 | ⏳ |
| S-2 | PeerScore pipeline in order: eligibility, z-blend, flat-voter down-weight, trimmed mean, Bayesian shrinkage, trust EMA with leave-one-out Spearman, collusion detection | M3 | ☐ |
| S-3 | ThemeMatch: tag coverage with a per-tag cap of 3 and diminishing returns, palette histogram, mood fit, off-theme penalty, anti-stuffing, explanation strings | M3 | ☐ |
| S-4 | Craft score plus the completeness fraction | M3 | ☐ |
| S-5 | Fair Judge multiplier and tiers | M3 | ☐ |
| S-6 | 40 launch themes; theme linter "top quartile with free items" check | M4 | ☐ |

## UI & Tour

**Owns:** `src/client/controllers/{UI,Camera,Tour}*`.

| ID | Task | MS | Status |
|---|---|---|---|
| U-1 | UI shell: timer, prompt, item and light counters; collapsible bottom palette; safe-area aware; tested at a 360×640 phone size | M1 | ☐ |
| U-2 | Catalog browser: tabs, search, favorites, recents | M1 | ☐ |
| U-3 | Tour camera: establishing shot, pan, then detail; reduced-motion variant | M2 | ☐ |
| U-4 | Star voting UI; results screen showing the Theme Match explanation | M2 | ☐ |
| U-5 | Onboarding tutorial (45 s, skippable); photo mode; gallery | M5 | ☐ |

## Economy & Data

**Owns:** `src/server/services/{Economy,Data}*`, `data/economy.json`.

| ID | Task | MS | Status |
|---|---|---|---|
| E-1 | Confirm the ProfileStore release and license, vendor it, define profile schema v1 with a migration chain (D-004) | M0 | ⏳ |
| E-2 | Wallet ledger (append-only, idempotent grant ids); unlock checks used by Placement | M5 | ☐ |
| E-3 | ProcessReceipt with a PurchaseId ledger (D-016); passes; VIP servers | M5 | ☐ |
| E-4 | Quests, streaks, season pass | M5 | ☐ |
| E-5 | Data-loss test: shutdown mid-save | M5 | ☐ |

## QA & Security (read-only on source)

**Owns:** `tests/`, `src/server/services/Moderation*`.

| ID | Task | MS | Status |
|---|---|---|---|
| Q-1 | Exploit test matrix: for each of the 22 client→server remotes, a forged-field, out-of-range, wrong-phase and flood case, run against Net (A-6) | M0 | ⏳ |
| Q-2 | Moderation: text filter wrapper (`FilterStringAsync` then `GetNonChatStringForBroadcastAsync`), report thresholds, server-side canvas hide | M2 | ☐ |
| Q-3 | Sign-off gates: simulator passes; replayed votes, post-lockout submits, unowned items and cap overflow all rejected | M3 | ☐ |
| Q-4 | Soak test and device-matrix checklists | M6 | ☐ |

## Art Director

**Owns:** `docs/art/` (style bible, briefs, review sign-off).

| ID | Task | MS | Status |
|---|---|---|---|
| AD-1 | Style bible v1: look, scale table (1 stud = 0.28 m), bevel family, palettes, axis conventions | A0 | ⏳ (draft started) |
| AD-2 | Brief for batch A0: sofa, bed, desk, lamp, bookshelf, each in 3 theme flavors | A0 | ⏳ |
| AD-3 | Review each batch's contact sheet against the checklist; write notes to `docs/art/review/` | A0+ | ☐ |

## Modeler

**Owns:** `art/blender/lib`, `art/blender/generators`.

| ID | Task | MS | Status |
|---|---|---|---|
| MO-1 | Library: bevel, material-slot, mount-point (`MOUNT_`, `LIGHT_`, `EMISSIVE_` empties), UV and exporter helpers; deterministic seeding | A0 | ⏳ |
| MO-2 | Turntable renderer (front, three-quarter, side, top) and contact-sheet assembler, Cycles CPU (D-012) | A0 | ⏳ |
| MO-3 | Five A0 generators, each writing a sidecar ItemDef JSON | A0 | ☐ |

## Technical Artist

**Owns:** `art/manifest.json`, export and upload, the gallery test place.

| ID | Task | MS | Status |
|---|---|---|---|
| TA-1 | Automatic checks: triangle budget per class, manifold, normals, UVs inside bounds, pivot, slot names | A0 | ⏳ |
| TA-2 | In-engine tint test, 3 tints × Overlay/Opaque (D-006). **Needs Studio** | A0 | ☐ (human-assisted) |
| TA-3 | Open Cloud uploader (`POST /assets/v1/assets`, then poll the operation; `asset:write` scope) with manifest status tracking; import-folder fallback | A1 | ☐ |
| TA-4 | Gallery test place: every item on a pedestal under 3 lighting presets | A1 | ☐ |
