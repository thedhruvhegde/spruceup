# UI layout simulator

Screenshots and lint results for **the real client UI code** (`src/client`). Roblox does not run
here, so `tools/uisim/` runs the controllers under Lune and computes where every GuiObject lands.

> Real UI code, simulated layout. These pictures and numbers are **not engine captures**. Text
> widths come from Nunito font metrics, images and 3D viewports are drawn as placeholders, and the
> room behind the UI is a Blender render from `docs/snapshots/rooms/` or `docs/art/showcase/`.

| What | Where |
| --- | --- |
| Lint report (every state, 6 screen sizes, text scale 1.0 and 1.5) | [report.md](report.md) |
| Screenshots, 844×390 and 390×844 at deviceScaleFactor 2 | `screens/<state>_<landscape\|portrait>.png` |
| HTML each screenshot was taken from | `html/` |

These screenshots replace the hand-written HTML mockups in `docs/snapshots/screens/`.

## How it works

1. **Client stub** (`tools/uisim/ClientStub.luau`). This extends the server stub in
   `tests/stubs/Roblox.luau`, which provides the Rojo tree, `require(instance)`, reflection-checked
   properties and a virtual clock. On top of that it adds:
   - `LocalPlayer` / `PlayerGui`
   - `GuiService` with safe insets: the phones have a notch and Roblox's 58 px top bar is reserved
   - `UserInputService` flags per device
   - `ContextActionService`
   - `TweenService`, which applies end values immediately
   - `RunService` render steps
   - `workspace.CurrentCamera`
   - `TextService:GetTextSize`
   - GuiObject events
   - loopback remotes
2. **Fixtures** (`tools/uisim/fixtures/*.json`). These are recorded from the **real server** by
   `lune run tools/uisim/capture_fixtures`: a full round with five scripted players for each of
   the classic, twist, secret and tournament variants. The client is fed the exact `PhaseChanged`,
   `Briefing`, `TwistDealt`, `TourSchedule`, `Results`, `SeriesStandings`, `GetRoundState`,
   `GetProfileView`… payloads the server sends.
3. **States** (`tools/uisim/States.luau`). These walk the real controllers through 23 states:
   - lobby theme vote and variant vote
   - briefing (twist round)
   - build with the palette at peek, half and full
   - inventory filters, the item info card and an empty search
   - the selection toolbar in fine mode and the slot-pattern (print) picker
   - room view windows, the painting studio and the pipe kit
   - the twist card
   - photo mode, settings and toasts
   - the tour vote, the results podium and tournament standings
   - host settings (VIP owner) and the tutorial

   Each state is reached the way a player gets there: server events, controller APIs
   (`Palette:setSnap`, `Inventory:openInfo`, `Build:select`, `PipeKit:open`…) and clicks on real
   buttons.
4. **Layout engine** (`tools/uisim/Layout.luau`). This computes `AbsolutePosition` and
   `AbsoluteSize` for everything. The values are fed back to the UI code on demand, together with
   `AbsoluteContentSize`, `TextBounds` and so on, so code that measures itself behaves as it would
   in the engine. The supported features are listed in the file header. In short, it models:
   - UDim2, AnchorPoint and AutomaticSize
   - UIListLayout (including Wraps), UIGridLayout and UIPadding
   - UIScale, UISizeConstraint, UIAspectRatioConstraint and UITextSizeConstraint
   - TextScaled, TextWrapped and TextTruncate
   - ScrollingFrame (CanvasSize, AutomaticCanvasSize, CanvasPosition, scroll-bar insets)
   - ClipsDescendants and CanvasGroup
   - Visible and ZIndex (Sibling and Global)
   - ScreenInsets and IgnoreGuiInset

   Approximated or not modelled: Rotation, Flex / UIFlexItem, UIPageLayout, kerning and
   `<font size>` in RichText.
5. **Text metrics** (`tools/uisim/Text.luau`, `FontMetrics.luau`). These are real per-glyph advance
   widths for Nunito at Regular–Black, measured in Chromium by `gen_metrics.js`. Glyphs Nunito
   lacks fall back to DejaVu Sans or Noto Color Emoji, the same fallback the screenshots use, so
   the lint and the pictures agree. Line height is `TextSize × LineHeight`, as in Roblox.
6. **Lint** (`tools/uisim/Checks.luau`). The rules are listed in the file header:
   - text overlapping text or controls (HIGH)
   - labels pushed out of their button by a list layout (HIGH)
   - text overflow or clipping (MEDIUM)
   - controls under 44×44 on touch devices (MEDIUM, or LOW for 36–43 px)
   - elements off-screen or under the notch, home indicator or Roblox's top-bar buttons

   Every finding names the Luau `file:line` that created the element, from a creation-site stack
   recorded on each `Instance.new`.
7. **Renderer** (`tools/uisim/render_html.luau` + `capture.js`). This writes absolutely positioned
   HTML with the real colours, transparency, UICorner, UIStroke, UIGradient, text colour, size and
   weight, and clip rects. Playwright then captures it.

## Commands

```bash
lune run tools/uisim/lint                    # full matrix (12 configs, 4 parallel workers, ~40 s)
lune run tools/uisim/lint -- --quick         # 844x390 + 390x844 at 1.0 (~10 s)
tools/uisim/screens.sh                       # lint + HTML + PNG screenshots
tools/uisim/screens.sh --quick --uploaded-icons --out /tmp/r.md  # icons as they'll look after upload
lune run tools/uisim/inspect phone_landscape 1.5 settings Modal   # debug one state
lune run tools/uisim/capture_fixtures        # re-record server payloads after server changes
lune run tests/run uisim                     # engine tests + the HIGH-finding regression gate
```

`tests/uisim/Lint.spec.luau` fails CI on any HIGH finding at 844×390 or 390×844 (text scale 1.0),
or when a state can no longer be reached.

## Uploaded-icons mode

`--uploaded-icons` pretends every icon in the `data/ui.json` registry has been uploaded. It patches
each `assetId` to a fake id at load time, so the real `ui/Icon` component takes its ImageLabel path
(`ScaleType.Fit`, tinted through `ImageColor3`). The renderer then draws the matching local PNG from
`art/ui/icons/png/` with the same tint: the PNG is used as a CSS mask filled with the ImageColor3
colour, which equals Roblox's multiply on a white icon.

Those screenshots carry the suffix `_icons` and the footer "icons as they'll look after upload".
Without the flag, the screenshots show today's text fallback badges, because every assetId is
still 0.

## Known gaps

- Images (asset ids) and ViewportFrames are placeholders. Bloom, blur and 3D are not drawn.
- Roblox's own core UI is drawn as two pills (menu, chat). The rest of the top bar is not.
- Safe insets are typical values (iPhone notch 47/34 px portrait, 47/21 px landscape; Android
  status bar 24 px), not a specific device database.
- Hover and pressed styles and animation mid-states are not shown, because tweens end instantly.
