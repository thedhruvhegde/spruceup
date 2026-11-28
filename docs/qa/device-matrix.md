# Device matrix checklist (for human testers)

The condensed `docs/brief.md` doesn't include §19B or §19C. This checklist comes from §2.5 (mobile first; console and controller must work), §16 (safety), §17 (UI, accessibility and performance targets) and the §19 vertical-slice gates. Reconcile it with the master brief's §19B when that is available.

**How to use it.** Run one full Competitive round per row: Intermission → Results, at least 6 players including bots (`workspace:SetAttribute("SpruceUpBots", 6)` in Studio). Mark each cell ✅, ❌ (with a bug id) or n/a. Record the FPS figures from the Developer Console (F9) or the MicroProfiler.

## Devices

| ID | Device class | Example | OS | Input | Quality |
|---|---|---|---|---|---|
| D1 | Low-end Android phone (≤ 3 GB RAM) | Galaxy A10 / Moto E class | Android 10+ | touch | auto |
| D2 | Mid Android phone | Pixel 6a class | Android 13+ | touch | auto |
| D3 | Old iPhone | iPhone 8 / SE 2 | iOS 16+ | touch | auto |
| D4 | Recent iPhone | iPhone 13+ | iOS 17+ | touch | auto |
| D5 | Tablet | iPad 9th gen / Android tablet | latest | touch | auto |
| D6 | Low-end PC / Chromebook | integrated GPU, 4 GB RAM | Windows / ChromeOS | mouse and keyboard | 1–3 |
| D7 | Gaming PC | discrete GPU | Windows / macOS | mouse and keyboard | 10 |
| D8 | Xbox (One S or Series S) | console | latest | gamepad | auto |
| D9 | PC with gamepad | Xbox or PS controller | Windows | gamepad | auto |
| D10 | VR (optional, smoke only) | Quest | latest | VR | auto |

## Checks per device

### Performance (brief §17)
- [ ] ≥ 30 FPS during Build with **150 items and 12 lights** in your own room (use the `stress_150` saved room, or place with bots). Record the minimum and average.
- [ ] ≥ 30 FPS during the Tour camera path on the heaviest room.
- [ ] Memory under the device budget: no crash and no "low memory" kick across 5 consecutive rounds.
- [ ] Join-to-playable time ≤ 20 s on 4G (D1–D4).

### Controls
- [ ] Place, rotate, move, recolour, duplicate and delete an item. On touch, use a single tap plus the radial menu.
- [ ] Ghost preview: green or red with an icon (colour-blind-safe), matching the server's decision. Watch for any "snap back" (a RoomSync correction).
- [ ] Undo and redo 30 steps.
- [ ] Wall drawing: paint, fill, mirror, stamp and eraser. Strokes feel smooth, with no visible rate-limit drops at normal speed.
- [ ] Lighting sliders and mood presets.
- [ ] Gamepad (D8 and D9): every action is reachable without a mouse, focus is always visible, and the radial menu works.
- [ ] Bottom palette collapses, the room is never fully hidden, and tap targets are ≥ 44 pt.

### Safety (brief §16), on every device
- [ ] **Chat is unavailable during Build for builders.** Try to type: the input bar should be hidden. If your own message still appears locally, note it: nobody else may receive it. Spectators can chat. Chat comes back in the Tour.
- [ ] The quick emote wheel works in Build. Only the 6 fixed emotes exist.
- [ ] Room names: type a name containing a phone number, a URL and a rude word. Other players see the filtered version or "Room #n", never the raw text. Check the tour card, the Results podium and the gallery card.
- [ ] Drawings are never visible to others during the tour. From Results on, a brand-new account's drawing appears blurred until tapped.
- [ ] Report a room or canvas: it disappears for you immediately. With 3 reporters it disappears for everyone.
- [ ] Console (D8): text entry for room names uses the system keyboard and the result is filtered.

### Accessibility (brief §17)
- [ ] Text scale 0.8–1.5 has no clipping on D1 or D5.
- [ ] Reduced motion: the tour uses cuts instead of fast pans, and toasts don't bounce.
- [ ] Colour-blind indicators (ghost valid or invalid, stars) are readable in greyscale.
- [ ] Audio cues for valid and invalid placement, the timer warning and voting.

### Network
- [ ] With 300 ms latency and 2% loss (Studio network simulation or a real poor network), predicted placements reconcile without duplicates or ghost items.
- [ ] Rejoin mid-round: you become a spectator until the next round, and your saved data is intact.

## Sign-off

| Device | Tester | Date | Build | Result | Bugs |
|---|---|---|---|---|---|
| | | | | | |
