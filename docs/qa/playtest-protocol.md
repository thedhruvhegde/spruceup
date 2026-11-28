# Playtest protocol (for humans)

Scope: the brief's §19B test plan and §19C compliance checks. The condensed `docs/brief.md` doesn't include those sections, so this protocol comes from §1–2, §16, §17, §18 and the §19 vertical-slice gates. Reconcile it with the master brief when that is available. Record each session in `docs/playtest-notes.md`.

## 0. Before every session (15 minutes)
- [ ] The build is from a commit that passes CI: `lune run tests/run` (0 failed), `tools/typecheck.sh`, `python3 tools/validate_data.py` and `rojo build`.
- [ ] `docs/qa/exploit-matrix.md` has been regenerated (`lune run tests/exploit/matrix`), and its header shows no "fixture REJECTED" or "Definitions failed to load".
- [ ] The experience is private or friends-only. The age guidelines questionnaire is done. Chat settings are age-appropriate.
- [ ] Testers are consenting adults, or minors with guardian consent under the studio's policy. **Never** record names or faces of minors. Use tester ids T1–Tn.
- [ ] Telemetry: `[Telemetry]` lines appear in the Studio output, or AnalyticsService events show in the Creator Dashboard. They contain no names or free text.

## 1. Session format (60 minutes, 6–12 players)
1. **Cold start (5 min).** No instructions. Measure **time to first placement** for each tester (the `first_placement` event). Target: under 60 s.
2. **Five Competitive rounds (≈ 40 min).** No coaching. The observer notes confusion points with a timestamp.
3. **Freeplay and gallery (5 min).** Save, share a code, visit another tester's code, like it.
4. **Debrief (10 min)**, using the questions below.

## 2. Observer checklist per round
- [ ] Every phase transition happens: Intermission → Briefing → Build → Lockout → Tour → Results. No player is stuck, and nobody falls out of the world.
- [ ] The timer, prompt, item count and light count are always visible.
- [ ] A late joiner during Build spectates and builds the next round.
- [ ] A leaver mid-build keeps their room only if it was ≥ 40% complete.
- [ ] With fewer than 3 builders the round is a Practice Round, with no rewards.
- [ ] Tour: each voter sees their own order, author names are hidden until Results, there are no running tallies, and votes made before 3 s don't count.
- [ ] Results: the podium, the "why you won or lost" explanation, Fair Judge feedback, and no other player's votes shown.
- [ ] Errors: the server output has no `[Net] ... handler error`, `[Round] hook ... failed` or `[Data] save failed` lines. Copy any you see into the bug log.

## 3. Safety drills (brief §16), once per session
- [ ] **Chat during Build:** builders can't chat. Spectators can.
- [ ] **Text filter:** tester T1 names their room with a fake phone number "555 0100", a URL and a mild swear word. Everyone else confirms they see a filtered or default name.
- [ ] **Report flow:** T1 draws an obviously "rude" doodle (a pre-agreed harmless stand-in). T2 reports it during Results and confirms it vanished for them only. T3 and T4 report it, and everyone confirms it is gone.
- [ ] **Low-trust blur:** a tester on a fresh account (under 1 day old) draws. Others see the drawing blurred at Results until they tap.
- [ ] **Admin hide:** an admin's UserId must first be added to `data/moderation.json` `adminUserIds` (empty by default). Hide a gallery room, then confirm it is unavailable from another server.
- [ ] **Exploit smoke (internal testers only, in a private test place):** run an executor-free check. In Studio Play mode, switch the command bar to the **Client** and send a garbage payload to a remote, e.g. `game.ReplicatedStorage.Remotes.PlaceItem:InvokeServer({ itemId = "x", coins = 1e9 })`. Confirm `{ ok = false, reason = "bad_payload" }` and a `remote_rejected` telemetry line.

## 4. Compliance checks (§19C stand-in)
- [ ] Every piece of player-visible text written by another player goes through TextService (room names, gallery names). No other free text exists: there is no chat-like UI of our own.
- [ ] No paid random items (D-015).
- [ ] Premium items are cosmetic variants with identical theme tags (the CI validator enforces this). A spot check: a free-only room reaches top-quartile Theme Match on 3 random themes.
- [ ] Purchases: buying a developer product grants exactly once, even after you leave and rejoin straight after buying (the receipt retry). Run the purchase-replay test in a test place with test Robux.
- [ ] No PII in telemetry. Spot-check 50 events in the dashboard.
- [ ] Data: after a forced server shutdown mid-round (Studio "Stop" or a server restart), coins, items and gallery are intact on rejoin.

## 5. Debrief questions
1. What did you think you had to do in the first minute?
2. Did you understand why your room got its score? What would make it clearer?
3. Did the voting feel fair? Did you ever feel you knew whose room it was? (This probes review issue #5.)
4. Was anything frustrating on your device, such as controls, text size or performance?
5. Did you see anything that felt unkind or unsafe?

## 6. Severity for bugs
- **S1:** a crash, data loss, a purchase not granted or granted twice, unfiltered text shown to others, or chat during Build. Blocks release.
- **S2:** a round can't complete, an exploit works, voting is unfair, or a tour leaks authorship.
- **S3:** wrong UI state, a performance target missed on one device class.
- **S4:** cosmetic.

## 7. Exit criteria (vertical slice, brief §19)
- [ ] 8 players complete 5 rounds without errors.
- [ ] The exploit suite is green, and every client→server remote appears in `exploit-matrix.md`.
- [ ] The simulator passes.
- [ ] Performance targets hold on D1 and D3 (`device-matrix.md`).
- [ ] Median time to first placement is ≤ 60 s, and testers can explain the game.
