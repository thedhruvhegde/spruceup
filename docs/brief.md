# Spruce Up: master build brief (condensed copy for agents)

The source is the master build prompt dated 2026-11-28. Section numbers follow the original.

## 0. Rules
- Verify, don't guess: check the current Roblox API docs, use the fallback named here, and record the decision in docs/decisions.md. Note: create.roblox.com is unreachable from this container, so record unverifiable facts as such.
- Server authority: the client only proposes; the server validates, decides and saves.
- Ship a playable vertical slice first, then depth.
- Everything tunable lives in data files.
- Be honest about what can't be done here (publishing, real playtests, purchase approval). Those go in docs/human-todo.md.

## 1. Product
A round-based multiplayer game. Each round, 6–12 players get the same prompt ("a wizard's study") and the same empty room, and have about 4 minutes to build it: furniture and decor, materials, colours and patterns, lighting, drawing on walls, custom pipe and shelf structures. Then a guided room tour shows each room with a cinematic camera, players rate the rooms, and a fair scoring engine combines peer votes with an automated Theme Match score. Rewards are coins, XP and cosmetic unlocks, plus a personal gallery with sharing. The core loop is sacred; the novelty goes into the build tools, the tour and fairness. Voice: warm, playful, encouraging, never mocking.

## 2. Pillars
1. Instant fun with a deep ceiling: a decent room in 60 s.
2. The reveal is the product.
3. Fair beats fast.
4. Paying never wins: premium items are cosmetic variants with identical theme tags and score impact.
5. Mobile first; console and controller must work.

## 5. Round state machine
Intermission (20 s; theme vote of 3) → Briefing (8 s; prompt card and mood board) → Build (240 s, configurable) → Lockout (3 s; auto-submit) → Tour (about 12 s per room; voting during each room, plus a 10 s final window) → Results (20 s) → Intermission.
- Late joiners spectate and join the next round.
- A player who leaves mid-build has their room dropped unless it is at least 40% complete (craft completeness).
- Fewer than 3 builders means a Practice Round with no scoring or rewards.
- Freeplay mode has no prompt and no timer; save and share live there.
- Every transition is server-driven and logged to telemetry.

## 6. Rooms
- Six templates: small square, long rectangle, L-shape, loft with mezzanine, attic with slanted ceiling, round tower.
- Each template defines a floor polygon, wall heights, window and door slots, and a ceiling type.
- Each has S, M and L sizes plus layout tweaks (move the door, widen or narrow a wall within limits, add or remove a window, raise or lower the ceiling), constrained so the room stays valid.
- The room view rotates in 90° steps.
- Geometry comes from data.
- Everyone in a round gets the same template and size, and templates rotate by prompt difficulty.

## 7. Placement
- Grid first: 0.5-stud floor grid, a vertical wall grid, ceiling slots.
- Each ItemDef has a footprint, height, allowed surfaces (floor, wall, ceiling, on top of another item), rotations, clearance zones and a snapping rule.
- Items sit on other items through named mount points.
- Valid means no footprint overlap (except via mounts) and inside the room; the server validates.
- Controls: tap or click in the palette, drag to place with a ghost (green valid, red invalid, plus an icon); tap an item to rotate, move, recolour, duplicate or delete. Controller radial menu. Multi-select and copy are stretch goals.
- Undo and redo of at least 30 steps.
- Caps: 150 items and 12 lights, both shown in the UI.
- Stretch goal: free-angle rotation unlocked by progression.

## 8. Customization
- Wood types: oak, walnut, pine, ebony, birch, painted, each with any tint. Other materials: metal, glass, fabric, stone, brick, plaster, tile, marble, leather.
- Per-part recolour through colour slots.
- A saved swatch palette of recent colours plus curated palettes.
- Walls: paint, wallpaper (stripes, damask, geometric, floral, plain) with pattern colour and scale, wainscoting, baseboards, crown molding; settings per wall.
- Floors: planks, herringbone, tiles, carpet, concrete.
- Wall drawing: a 32×32 canvas with a 16-colour palette plus eraser, fill, mirror and premade stamps. EditableImage if allowed, otherwise a SurfaceGui with run-length-merged Frames (we use Frames by default, D-005). Moderated.
- Lighting:
  - Light types: ceiling, floor lamp, table lamp, sconce, strip, candle, neon sign, string lights.
  - Each light has colour, intensity and range, plus a warm-to-cool slider.
  - Mood presets: cozy, bright, moody, neon, candlelit.
  - Room-wide ambient: time of day through the window, within limits.
  - The light cap applies.
- Furniture families: beds with bedding, desks and chairs, sofas and armchairs, storage, dressers, wardrobes, tables, rugs, shelves, plants, mirrors, curtains, kitchen and bath.
- Pipe and shelf kit: straight, elbow, tee, cross, valve, end cap, bracket and board segments, with ports that snap on a 3D grid. A connectivity graph validates that the structure is connected and anchored to a wall, floor or ceiling. Paint and finish apply to the whole structure.
- Wall decor: frames, mirrors, original posters, shelves, clocks, tapestries, hooks, canvases.

## 9. Catalog
- Item JSON is validated in CI. Free and premium variants share theme tags and score weight.
- At least 120 items across 12 categories, built from generator functions.
- A catalog browser with search, category tabs, favourites and recents.

## 10. Themes
- Theme JSON: required, bonus and off-theme tags; palette hue ranges and saturation; mood brightness and warmth; difficulty; template.
- 40 launch themes across these families: fantasy, sci-fi, cozy, luxury, spooky, kids, nature, retro decades, seasonal, and weird (an underwater bakery, a villain's break room).
- The theme linter checks that required tags are reachable, that free items alone can reach a good score, and that palette and mood are consistent.
- Players vote for one of 3 themes.
- A seasonal calendar is loaded from data.

## 11. Scoring
Final score = 60% peer + 25% Theme Match + 15% Craft. Weights are in data/scoring.json.

### 11.1 Peer score
Applied in this order:
1. Eligibility: no self-votes; spectators count 0.5; the voter must have viewed the room for at least 3 s.
2. Blind presentation: order randomized per voter, authors hidden until results, no running tallies.
3. Per-voter normalization: 50/50 blend of raw stars and the voter's z-score. A voter who gave every room the same rating is down-weighted.
4. Trimmed mean: with 10 or more votes, drop the top and bottom 10%.
5. Bayesian shrinkage toward the round mean, k = 3.
6. Trust weight from 0.4 to 1.2: an EMA of leave-one-out Spearman agreement with consensus.
7. Collusion detection: mutual 5-star votes plus low scores for everyone else, or identical patterns across rounds. Down-weight and flag. Party and friend pairs get reduced mutual weight.
8. Tie-break: Theme Match, then Craft, then earlier submission.

### 11.2 Theme Match (0–100, deterministic, explainable)
- Tag coverage (50): each tag is capped at 3 items, with diminishing returns.
- Palette fit (20): surface-area-weighted hue histogram against the target hues and saturation.
- Mood fit (20): light brightness and warmth against targets.
- Off-theme penalty: up to −10.
- Anti-stuffing: per-tag cap, at least 4 distinct categories, duplicate penalty. The simulator must show that no spam strategy beats a balanced room.
- Explanations, e.g. "books ✓✓, candlelight ✓, palette ✓, mood ✗ too bright".
- Optional AI judge is post-launch only.

### 11.3 Craft
Floor and walls treated, a focal point, lighting present and balanced, seating or function, a walkable path, no overlaps, item variety.

### 11.4 Simulator
Thousands of synthetic rounds with honest, harsh, generous, random, bomber and colluding voters. Assert that honest quality rises, bombers and colluders lose influence, stuffing fails, and variance stays bounded.

## 12. Fair Judge rewards
- Judge XP and coins times a multiplier (up to 2×) built from: dwell of at least 3 s, thoughtful use of the rating scale, consistent leave-one-out agreement, and no collusion flags.
- Don't reward matching the crowd exactly.
- Tiers unlock badges, a gavel emote and name-plate flair.
- Show players their own score and how to improve it. Never expose other players' votes.

## 13. Tour
- A camera path per room: establishing wide shot, slow pan across the focal point, then a close-up of a detail (the highest-tagged item or the most colourful corner).
- Presenter card: filtered room name, theme, mood badge. Smooth transitions, optional music and ambient audio.
- Photo mode: free camera in your own room, filters, one-tap save to the gallery with a themed frame.
- Highlight reel of the winner and runner-up, plus a podium sequence.
- Cosmetic reactions.

## 14. Economy
- Coins come from placement, participation, Fair Judge and daily quests, and are spent on item unlocks and finishes.
- Robux buys cosmetic packs, extra templates, save slots, VIP servers, a VIP pass with a monthly exclusive set, and seasonal items.
- Premium never changes weights or tags, and VIP gives no voting weight. Free players can always build a theme-fitting room.
- No paid random items (D-015).
- Daily and weekly quests, a season pass (free and paid tracks), and login streaks, none of them harsh.
- Receipts are validated on the server and grants are idempotent.

## 15. Persistence
- Session-locked, versioned schema with migrations.
- Per player: coins, XP, owned items, favourites, swatches, Fair Judge stats, saved rooms (capped and compressed), settings.
- Room serialization under 20 KB.
- Autosave on a timer and on leave, retries with backoff, and a data-loss test that simulates shutdown mid-save.

## 16. Safety
- All player text goes through the TextService filter before others see it.
- Drawings: small canvas, limited palette, no uploads, report and hide on every drawing and room. Drawings are visible to others only after the round ends, flagged canvases can be hidden instantly, and canvases from low-trust players are blurred until tapped.
- No chat during Build; quick emotes only.
- The client never sends scores, coins or grants. Every remote has a schema, range checks, ownership checks and a rate limit.
- QA attacks every remote: unowned items, caps, post-lockout submits, vote replay. Placement, voting and canvas strokes are rate-limited, and anomalies are logged.

## 17. UI
- Thumb-reachable controls, a collapsible bottom palette, large tap targets; don't hide the room; full controller navigation.
- Warm, soft, rounded, one typeface family.
- A 45 s skippable tutorial (place, recolour, light, rate).
- Always show the timer, prompt, item count and light count.
- A "how is my room doing?" button shows the live Theme Match category breakdown.
- Accessibility: colour-blind-safe indicators, scalable text, reduced motion, audio cues.
- Performance: 30 FPS on a low-end phone with 150 items and 12 lights. Merge static geometry after Build and cap shadow-casting lights.

## 18. Telemetry
session start, round join, first placement time, items per minute, Theme Match distribution, votes and dwell, tour abandon, store views and purchases, D1 and D7, session length.

## 19. Milestones
- M0: scaffold.
- M1: solo builder (grid placement, 30 items, slots, undo, lights).
- M2: multiplayer round, tour, voting, results.
- M3: fair scoring and simulator.
- M4: depth (drawing, wallpaper, pipes, 120 items, 6 templates, tweaks, 40 themes).
- M5: economy, saves, store, VIP, gallery, photo mode.
- M6: hardening.
- M7: soft launch.

Vertical slice done (M0–M3) means:
- 8 players complete 5 rounds without errors.
- Every remote is validated, rate-limited and exploit-tested.
- The simulator passes.
- Free items reach a top-quartile Theme Match on every theme.
- Performance targets hold.
- A new player understands the game within 60 s.

## 19A. Growth
- Photo mode, podium, a before-and-after slider, and a "copy room code".
- A visit-a-room gallery with likes (moderated).
- Party play (collusion safeguards still apply), spectators who can vote.
- Content cadence from data.
- A news board and a theme suggestion box (human-reviewed).
