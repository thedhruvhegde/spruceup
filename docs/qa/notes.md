# QA & Security notes: API decisions and open uncertainties

Owner: QA & Security agent, 2026-11-28. create.roblox.com and devforum.roblox.com can't be fetched from the build container (D-010). The facts below come from search-result excerpts of the official pages, marked "(excerpt)". Re-verify them once the hosts are allowed.

## Text filtering (brief §16)

- **Pipeline.** `TextService:FilterStringAsync(text, fromUserId, Enum.TextFilterContext.PublicChat)` → `TextFilterResult:GetNonChatStringForBroadcastAsync()`. This is the documented server pattern for text shown to everyone on a server-side surface (create.roblox.com/docs/ui/text-filtering, excerpt). Broadcast output applies the strictest filter, which suits a young audience.
- **The author must be in the server.** `FilterStringAsync` throws when `fromUserId` isn't online in the current server. That comes from a docs note quoted in a devforum bug report, where a Roblox staff reply confirmed it is intended (devforum 4908265, excerpt). Consequences:
  - Every call is wrapped in `pcall`. On failure `filterForBroadcast` returns `""`, and `filteredRoomName` returns the friendly default "Room #n" (`data/moderation.json` `defaultRoomName`).
  - Room names of players who left can't be filtered after they leave. `Moderation` therefore **pre-warms** the filter cache for every builder when the round enters Lockout, which also stops `Scoring:computeResults` from making one filter call per room inside the round loop.
  - Gallery visits in another server can't filter the author's name live. Gallery stores the broadcast-filtered name at share time. That is pragmatic, but it means persisting filtered text. Roblox's general guidance is to filter at display time. **Human decision:** accept this, or show only the default name for rooms whose author is offline.
- **Cache.** Successful results are cached in memory for 300 s (FIFO, max 512 entries). Failures are never cached, and the raw text is what gets saved.
- **Empty or all-`#` results** read as broken UI, so the default name is used instead.

## Chat during Build (brief §16 "No chat during Build; quick emotes only")

The chosen approach is minimal and documented, enforced in two layers:
1. **Server enforcement:** `TextChannel.ShouldDeliverCallback`. It is a server-side callback, called once per recipient TextSource, and returning `false` stops delivery (TextChannel reference and in-experience-text-chat guide, excerpt). `Moderation` installs it on every channel under `TextChatService.TextChannels` (including channels added later). It returns `false` while the round phase is Build and the sender is a builder. Spectators can still chat.
   - **Uncertainty:** a devforum thread reports that the *sender* still sees their own message locally. Others never receive it.
   - **Uncertainty:** `ShouldDeliverCallback` holds a single callback per channel. If another system sets it, the last writer wins. No other agent sets it today.
   - Best effort: `TextSource.CanSend` is also set to `false` for builders' TextSources. Whether it can be written from the server isn't confirmed in the excerpts, so the write is pcall'd.
2. **Client UX:** the server fires `ChatPolicy { enabled }` (Ext/Moderation) on every phase change and when a player joins. **Interface request (UI agent):** on `ChatPolicy`, set `TextChatService.ChatInputBarConfiguration.Enabled` and `ChatWindowConfiguration.Enabled` to `enabled`. ChatInputBarConfiguration.Enabled is documented to hide the default input bar (excerpt). A devforum report says console chat can't be hidden this way. The server layer still blocks delivery there.
- This assumes `TextChatService.ChatVersion = TextChatService`, the default for new experiences. Legacy chat isn't supported.
- **Quick emotes:** the `QuickEmote` remote takes a fixed enum (wave, cheer, heart, thumbs_up, think, sparkle) and is allowed in Briefing, Build, Lockout, Practice and Freeplay, rate-limited to a burst of 3 and 0.5/s. The server rebroadcasts `EmoteShown { userId, emote }`. **Interface request (UI):** an emote wheel plus a bubble over the character.
- **Human task:** in the experience's chat settings, keep the age-appropriate chat defaults on.

## Telemetry sink

- `AnalyticsService:LogCustomEvent(player, eventName, value?, customFields?)`. `customFields` accepts at most three keys from `Enum.AnalyticsCustomFieldKeys.CustomField01..03` (passed by `.Name`). Other keys are ignored. There is a cap of 8,000 unique custom-field combinations per experience (create.roblox.com/docs/production/analytics/custom-fields, excerpt).
  - So every dimension is a small enum: remote names, reason codes, phases, theme ids. They are never user ids, round ids or free text.
- Events without a Player are counted in memory and printed only in Studio.
- `TelemetrySchema` types every field (number, boolean, snake_case id or code name, at most 32 characters). Free text, names, user ids and Guard failure details (which echo payload values) can't pass, by construction. The test suite checks this.
- **Interface request (Economy/Store):** pass the `Player` as the third argument to `Telemetry:log`. Today those events carry only `userId` (stripped), so they reach aggregates but not AnalyticsService. Round already passes the Player.

## Canvas visibility (brief §16)

`Moderation:canvasPolicy(authorUserId, viewerUserId, context)`, built on the pure `Moderation/Visibility.canvasPolicy`, returns `{ include, blur }`:
- The author always sees their own canvases.
- A hidden canvas (reported, auto-hidden or admin-hidden) is never sent to anyone else.
- Other viewers get canvases only in the `results` or `gallery` contexts, or once the phase is Results. Never during the tour.
- Authors below trust tier 1 are blurred until the viewer taps.

**Interface request (Room):** `Room:snapshot(ownerUserId, viewer)` should call `Moderation:canvasPolicy(owner, viewer.UserId, "tour")` and strip canvases when `include` is false. Tour snapshots are built at Tour start, so they will have no canvases. A separate Results reveal should send them. Today `Round` caches snapshots by `{owner}:{viewerTrustTier}`. The blur rule depends on the **author's** trust, not the viewer's, and personal hides depend on the viewer, so the cache key should be `{owner}:{viewerUserId}` or carry no viewer data. The reporter's own hide also reaches the client through the `ContentHidden` echo.

## Trust tier

`Moderation/Trust`: the score starts at a baseline of 0.3, then:
- account age adds up to +0.5 at 60 days
- a clean-history bonus adds up to +0.2
- each upheld report costs −0.25, each Fair Judge flag −0.1, each session anomaly flag −0.1

Tiers are set at 0.35, 0.6 and 0.85. A brand-new account is tier 0 (blurred). Inputs are server-derived only.
- **Interface request (Scoring/Economy):** call `Moderation:noteFairJudgeFlag(userId)` for flagged voters. Today only Telemetry anomaly flags feed it.
- **Interface request (Data):** persist `upheld` counts. Today they reset per server.

## Reports

- Reporting hides the target for the reporter immediately: the response carries `hidden`, plus a `ContentHidden` echo.
- 3 distinct reporters in a round hide the target for the whole server.
- Per reporter, at most 8 counted reports per round. Duplicates count once, and self-reports are refused.
- Gallery hides persist in the DataStore `SpruceUpModerationHidden_v1` (`<kind>|g:<CODE>`) and load lazily on the first `isHidden` call for a code.
- Personal gallery hides persist on the reporter's profile as `profile.moderation.hidden`, capped at 200, through `Data:update`.
- **Interface request (Data):** add `moderation = { hidden = {} }` to Schema v1 so the field is declared. Today it survives only because `reconcile` keeps unknown keys.
- **Admin hooks:**
  - A server-only `ServerStorage.ModerationAdmin` BindableFunction: `("hide" | "unhide", kind, "g:<CODE>" | roundKey)`.
  - The `AdminHide` remote is refused unless the caller's UserId is in `data/moderation.json` `adminUserIds`, which defaults to empty.
- **Human task:** a review queue for auto-hidden content. Today, auto-hidden gallery rooms stay hidden until an admin unhides them.

## Tooling notes

- **Selene:** the `roblox` std can't be generated here because the API dump download is blocked. QA lints its files with a scratch std that extends `luau` with the Roblox globals: `game`, `workspace`, `script`, `task`, `Instance`, `Enum`, `typeof`, `warn`.
- **StyLua:** `~/.cargo/bin/stylua` was swapped at 18:32 during the parallel run. For a while it failed to parse Luau `::` casts. By the end of the run it parsed and formatted every QA file. **Lead:** run `stylua --check` over the whole tree once more before committing.
- `tests/exploit/RobloxStub.luau` runs the Moderation and Telemetry services under Lune with stubbed Roblox services. That is not a substitute for a Studio test, which is a human task.
