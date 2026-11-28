--!strict
--[[
	RoundsUI — wave-2 round variants on screen.

	Round strip (a row under the HUD top bar, HUD:addRow):
	  [Twist] [Round 2 of 3] [Building with Sam] [Add something purple!] [Secret] [Host]
	  Every pill is a button: the variant pill re-opens the rules card, the
	  twist / secret pills re-open their card, Host opens the host panel.

	Twist reveal (variant "twist", TwistDealt mid-build): scrim, the card back
	slides up, flips to the face, holds rounds.twistCardSeconds, then tucks
	into the strip. Secret (variant "secret", TwistDealt at Briefing): same
	reveal with a "only you can see this" note; Tour reveals each room's
	secret on its presenter card (Tour controller, slot.secret).
	Reduced motion: no slide or flip, fades only.

	Tournament: SeriesStandings after each round shows a standings card
	(rank, name, points, movement ▲▼, own row highlighted); the final one
	(payload.final) shows a 2-1-3 podium and plays Effects "win".

	Host settings: VIP-server owners (game.PrivateServerOwnerId) get a Host
	pill in Intermission: build time, variant and theme pick. Sent through
	the Round remote "HostSettings" (Function) or "SetHostSettings".

	Rules card: Variants rules at Briefing are drawn by Lobby (it owns the
	Briefing card); RoundsUI:showRules() re-opens them from the strip.
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local Icon = require(UI:WaitForChild("Icon")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any
local EmptyState = require(UI:WaitForChild("EmptyState")) :: any
local SearchBox = require(UI:WaitForChild("SearchBox")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local Variants = require(SharedUI:WaitForChild("Variants")) :: any
local Standings = require(SharedUI:WaitForChild("Standings")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any

local RoundsUI = { Priority = 55 }

local registry: any = {}
local refs: any = {}
local lastRanked: any = nil
local twistMini = false
local secretMini = false

local function variantInfo(): any
	return Variants.info(Theme.tokens.variants, Store.variant)
end

local function nameOf(userId: number): string
	local p = Players:GetPlayerByUserId(userId)
	if p then
		return p.DisplayName
	end
	return "Builder"
end

local function isHost(): boolean
	if Store.host and Store.host.isHost then
		return true
	end
	local ok, res = pcall(function()
		return game.PrivateServerId ~= "" and game.PrivateServerOwnerId == Players.LocalPlayer.UserId
	end)
	return ok and res == true
end

-- ------------------------------------------------------------------ strip

local function pill(order: number, name: string, tone: string, onTap: () -> ()): any
	local b = Util.create("TextButton", {
		Name = name,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(0, 36),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = order,
		Visible = false,
		SelectionImageObject = Theme.selectionRing(),
		Parent = refs.strip,
	})
	Theme.paint(b, "BackgroundColor3", tone)
	Style.corner(b, "pill")
	Style.gradient(b, "sheen")
	Util.padding(0, 12).Parent = b
	local l = Util.create("TextLabel", {
		Name = "Label",
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromOffset(0, 36),
		AutomaticSize = Enum.AutomaticSize.X,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = b,
	})
	Theme.text(l, "caption", "inkInverse")
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(260, 36), Parent = b })
	Anim.bindPress(b)
	b.Activated:Connect(function()
		Cues.play("tap")
		onTap()
	end)
	return { button = b, label = l }
end

local function renderStrip()
	if refs.strip == nil then
		return
	end
	-- align with the HUD's chip row while building (one row of chips)
	local inChips = Store.isBuildPhase() and not Store.isSpectator()
	if refs.stripInChips ~= inChips then
		if Util.call(registry.HUD, "placeStrip", refs.strip, inChips) then
			refs.stripInChips = inChips
		end
	end
	local phase = Store.phaseName()
	local inRound = phase ~= "Intermission" and phase ~= "Freeplay"
	local info = variantInfo()
	local hasVariant = Store.variant ~= nil and inRound
	refs.variant.button.Visible = hasVariant
	refs.variant.label.Text = info.label
	Theme.paint(refs.variant.button, "BackgroundColor3", info.tone)
	local series = Store.series
	local seriesText = if type(series) == "table" then Variants.seriesLabel(series.round, series.of) else ""
	refs.series.button.Visible = inRound and seriesText ~= ""
	refs.series.label.Text = `{seriesText}`
	local duo = Store.variant == "duo" or Store.partner ~= nil
	refs.partner.button.Visible = inRound and duo and not Store.isSpectator()
	refs.partner.label.Text = `{Variants.partnerLine(Store.partner and Store.partner.name)}`
	local twist = Store.twist
	-- card reminders matter while building (they would sit on the tour card)
	refs.twist.button.Visible = twist ~= nil and twistMini and Store.isBuildPhase()
	refs.twist.label.Text = `{if twist then Format.truncate(twist.text, 34) else ""}`
	refs.secret.button.Visible = Store.secret ~= nil and secretMini and Store.isBuildPhase()
	refs.secret.label.Text = "Your secret challenge"
	refs.host.button.Visible = isHost() and (phase == "Intermission" or phase == "Results")
	refs.host.label.Text = "Host settings"
	local any = false
	for _, k in { "variant", "series", "partner", "twist", "secret", "host" } do
		any = any or refs[k].button.Visible
	end
	refs.strip.Visible = any
	-- pill text and visibility settle the HUD's height: tell its dependents
	Util.call(registry.HUD, "notifyRows")
end

-- ------------------------------------------------------------------ cards

function RoundsUI:showRules()
	local info = variantInfo()
	Modal.open({
		title = info.label,
		build = function(content: Frame)
			Style.label(content, info.short, "body", "inkSoft", 1)
			for i, line in Variants.rules(info, nil) do
				Style.label(content, `{Theme.glyph("good")}  {line}`, "body", "ink", 1 + i)
			end
		end,
		actions = { { text = "Got it" } },
	})
end

-- Big reveal card: back slides up, flips to the face, then tucks away.
local function reveal(kind: string, card: any, onTucked: () -> ())
	local layer = Root.layer("Overlay")
	local scrim = Util.create("TextButton", {
		Name = "RevealScrim",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = layer,
	})
	Theme.paint(scrim, "BackgroundColor3", "scrim")
	Anim.tween(scrim, "fade", { BackgroundTransparency = 0.5 })
	local secret = kind == "secret"
	local holder, face = Style.card({
		name = "RevealCard",
		elevation = "high",
		size = UDim2.fromOffset(280, math.min(360, Root.safeSize().Y - 40)),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		color = "surface",
		gradient = "sheen",
		zIndex = 6,
		parent = scrim,
	})
	local back = Util.create("Frame", {
		Name = "Back",
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 8,
		-- decoration: parented to the holder, not into the face's list layout
		Parent = holder,
	})
	Style.corner(back, "large")
	Style.gradient(back, if secret then "night" else "accent", 135)
	Icon.new(if secret then "eye_off" else "card", {
		size = 96,
		color = "inkInverse",
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		zIndex = 9,
		parent = back,
	})

	Util.padding(Theme.space("xl")).Parent = face
	Util.list(
		Enum.FillDirection.Vertical,
		Theme.space("m"),
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		face
	local kicker = Style.label(face, if secret then "SECRET CHALLENGE" else "TWIST!", "label", "accent", 1, {
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	local _ = kicker
	Style.label(face, card.text or "", "heading", "ink", 2, { TextXAlignment = Enum.TextXAlignment.Center })
	Style.label(
		face,
		if secret
			then "Only you can see this. It's revealed on your room's tour card."
			else "Follow it for a Theme Match bonus!",
		"caption",
		"inkSoft",
		3,
		{ TextXAlignment = Enum.TextXAlignment.Center }
	)
	local okBtn = Button.new({
		text = "Let's go!",
		style = "primary",
		layoutOrder = 4,
		parent = face,
	})

	Cues.play("reveal")
	local reduced = Theme.reducedMotion()
	if not reduced then
		holder.Position = UDim2.new(0.5, 0, 1.4, 0)
		Anim.tween(holder, "slow", { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Back)
	end
	local flipAt = if reduced then 0 else Anim.duration("slow") + 0.2
	task.delay(flipAt, function()
		Anim.flip(holder, function()
			back.Visible = false
		end)
		if reduced then
			back.Visible = false
		end
		Fx.play("reveal", nil, { kind = kind })
	end)

	local done = false
	local function tuck()
		if done then
			return
		end
		done = true
		Anim.tween(scrim, "fade", { BackgroundTransparency = 1 })
		if not reduced then
			Anim.tween(holder, "normal", { Position = UDim2.new(0.5, 0, 0, -200) })
		end
		task.delay(Anim.duration("normal"), function()
			scrim:Destroy()
			onTucked()
		end)
	end
	okBtn:onActivated(tuck)
	scrim.Activated:Connect(tuck)
	task.delay(flipAt + (Theme.tokens.rounds.twistCardSeconds or 6), tuck)
	task.defer(function()
		pcall(function()
			game:GetService("GuiService"):Select(face)
		end)
	end)
end

local function showCardAgain(kind: string)
	local card = if kind == "secret" then Store.secret else Store.twist
	if not card then
		return
	end
	Modal.open({
		title = if kind == "secret" then "Your secret challenge" else "Twist card",
		body = card.text,
		actions = { { text = "Back to building" } },
	})
end

-- ------------------------------------------------------------------ standings

local function standingsRow(parent: Instance, r: any, delta: number?, order: number)
	local me = Players.LocalPlayer.UserId == r.userId
	local f = Util.create("Frame", {
		Name = "Row" .. r.userId,
		Size = UDim2.new(1, 0, 0, 40),
		LayoutOrder = order,
		Parent = parent,
	})
	Theme.paint(f, "BackgroundColor3", if me then "accentSoft" else "surfaceAlt")
	Style.corner(f, "medium")
	if me then
		Style.stroke(f, "accent", Theme.tokens.stroke.thick)
	end
	Util.padding(0, Theme.space("m")).Parent = f
	local rank = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = if r.tied then `={r.rank}` else Format.ordinal(r.rank),
		Size = UDim2.fromOffset(44, 40),
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = f,
	})
	Theme.text(rank, "label", "ink")
	local name = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = (if me then "You" else (r.name ~= "Builder" and r.name or nameOf(r.userId))),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, -44 - 120, 1, 0),
		Position = UDim2.fromOffset(44, 0),
		Parent = f,
	})
	Theme.text(name, "body", "ink")
	local arrow = Standings.arrow(delta)
	local pts = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = `{arrow}   {r.total} pts`,
		TextXAlignment = Enum.TextXAlignment.Right,
		Size = UDim2.fromOffset(120, 40),
		Position = UDim2.new(1, 0, 0, 0),
		AnchorPoint = Vector2.new(1, 0),
		Parent = f,
	})
	Theme.text(
		pts,
		"label",
		if delta and delta > 0 then "good" elseif delta and delta < 0 then "bad" else "inkSoft"
	)
	return f
end

local function podium(parent: Instance, ranked: { any })
	local row = Util.create("Frame", {
		Name = "Podium",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 190),
		LayoutOrder = 2,
		Parent = parent,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		Theme.space("s"),
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Bottom
	).Parent =
		row
	local heights = { [1] = 150, [2] = 112, [3] = 86 }
	for i, p in Standings.podium(ranked, Theme.tokens.rounds.podiumOrder) do
		local col = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(0.31, 0, 1, 0),
			LayoutOrder = i,
			Parent = row,
		})
		local block = Util.create("Frame", {
			Name = "Block",
			BorderSizePixel = 0,
			BackgroundColor3 = Color3.new(1, 1, 1),
			Size = UDim2.new(1, 0, 0, heights[p.place] or 80),
			Position = UDim2.fromScale(0, 1),
			AnchorPoint = Vector2.new(0, 1),
			Parent = col,
		})
		Style.corner(block, "medium")
		Style.gradient(block, if p.place == 1 then "gold" else "secondary")
		Icon.new("medal", {
			size = 28,
			color = "ink",
			position = UDim2.new(0.5, 0, 0, 6),
			anchor = Vector2.new(0.5, 0),
			parent = block,
		})
		local me = Players.LocalPlayer.UserId == p.row.userId
		local nm = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = if me then "You!" else nameOf(p.row.userId),
			TextWrapped = true,
			Size = UDim2.new(1, -8, 0, 40),
			Position = UDim2.fromOffset(4, 40),
			Parent = block,
		})
		Theme.text(nm, "label", "ink")
		local pts = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = `{p.row.total} pts`,
			Size = UDim2.new(1, 0, 0, 20),
			Position = UDim2.new(0, 0, 1, -24),
			Parent = block,
		})
		Theme.text(pts, "caption", "ink")
		if not Theme.reducedMotion() then
			local target = block.Size
			block.Size = UDim2.new(1, 0, 0, 0)
			task.delay(0.15 * i, function()
				Anim.tween(block, "slow", { Size = target }, Enum.EasingStyle.Back)
			end)
		end
	end
end

local function showStandings(payload: any)
	local rows = Standings.normalize(payload)
	local ranked = Standings.ranked(rows)
	local moves = Standings.movement(lastRanked, ranked)
	local final = type(payload) == "table" and payload.final == true
	lastRanked = if final then nil else ranked
	local title = if final
		then "Tournament champions"
		else `Standings · {Variants.seriesLabel(payload and payload.round, payload and payload.of)}`
	Modal.open({
		title = title,
		width = 460,
		build = function(content: Frame)
			if #ranked == 0 then
				EmptyState.new("standings", { parent = content })
				return
			end
			if final then
				podium(content, ranked)
			end
			local list = Util.create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 3,
				Parent = content,
			})
			Util.list(Enum.FillDirection.Vertical, 6).Parent = list
			for i, r in ranked do
				if i > 8 then
					local mine = Standings.find(ranked, Players.LocalPlayer.UserId)
					if mine and mine.rank > 8 then
						standingsRow(list, mine, moves[mine.userId], 99)
					end
					break
				end
				local f = standingsRow(list, r, moves[r.userId], i)
				if not Theme.reducedMotion() then
					f.BackgroundTransparency = 1
					task.delay(0.05 * i, function()
						Anim.tween(f, "fade", { BackgroundTransparency = 0 })
					end)
				end
			end
		end,
		actions = { { text = if final then "Hooray!" else "Next round" } },
	})
	if final then
		local winner = ranked[1]
		local me = winner and winner.userId == Players.LocalPlayer.UserId
		Fx.play("win", nil, { userId = winner and winner.userId, isMe = me, series = true })
		Cues.play("reward")
	end
end

-- ------------------------------------------------------------------ host

local function sendHost(req: any)
	task.spawn(function()
		local name = if SafeNet.isFunction("HostSettings")
			then "HostSettings"
			elseif SafeNet.isFunction("SetHostSettings") then "SetHostSettings"
			else nil
		if name == nil then
			Toast.show(Theme.tokens.notices.not_implemented, "info")
			return
		end
		local res = SafeNet.invoke(name, req)
		if type(res) == "table" and res.ok == false then
			local n = Theme.tokens.notices
			Toast.show(n[res.reason or ""] or n.default, "warn")
			return
		end
		local settings = if type(res) == "table" then (res.settings or res) else req
		Store.host = { settings = settings, isHost = true }
		Store.HostChanged:fire(Store.host)
		Toast.show("Saved! It applies from the next round.", "good", 2)
	end)
end

local function buildTimes(): { number }
	local okR, round = pcall(Config.get, "round")
	local range = okR and round and round.hostSettings and round.hostSettings.buildSeconds or { 60, 600 }
	local out = {}
	for _, t in Theme.tokens.host.buildTimes do
		if t >= range[1] and t <= range[2] then
			table.insert(out, t)
		end
	end
	return out
end

function RoundsUI:openHost()
	if not isHost() then
		Toast.show(Theme.tokens.notices.not_host, "info")
		return
	end
	local cur = (Store.host and Store.host.settings) or {}
	Modal.open({
		title = "Host settings",
		width = 480,
		build = function(content: Frame)
			Style.label(
				content,
				"These change the round for everyone here. They never change scores.",
				"caption",
				"inkSoft",
				1
			)
			local function row(order: number): ScrollingFrame
				local s = Util.create("ScrollingFrame", {
					BackgroundTransparency = 1,
					BorderSizePixel = 0,
					Size = UDim2.new(1, 0, 0, 60),
					CanvasSize = UDim2.new(),
					AutomaticCanvasSize = Enum.AutomaticSize.X,
					ScrollingDirection = Enum.ScrollingDirection.X,
					ScrollBarThickness = 0,
					LayoutOrder = order,
					SelectionGroup = true,
					Parent = content,
				})
				Util.list(
					Enum.FillDirection.Horizontal,
					6,
					Enum.HorizontalAlignment.Left,
					Enum.VerticalAlignment.Center
				).Parent =
					s
				return s
			end
			local function choices(order: number, list: { any }, current: any, send: (any) -> ()): Instance
				local r = row(order)
				local btns = {}
				for i, c in list do
					btns[i] = Button.new({
						text = c.label,
						role = "caption",
						height = 44,
						layoutOrder = i,
						parent = r,
						onActivated = function()
							for k, b in btns do
								b:setSelected(k == i)
							end
							send(c.value)
						end,
					})
					btns[i]:setSelected(c.value == current)
				end
				return r
			end
			Style.label(content, "Build time", "label", "ink", 2)
			local times = { { label = "Auto", value = 0 } }
			for _, t in buildTimes() do
				table.insert(times, { label = Variants.formatSeconds(t), value = t })
			end
			choices(3, times, cur.buildSeconds or 0, function(v)
				sendHost({ buildSeconds = v })
			end)
			Style.label(content, "Round type", "label", "ink", 4)
			local vs = { { label = "Auto", value = "auto" } }
			for _, v in Theme.tokens.host.variants do
				local info = Variants.info(Theme.tokens.variants, v)
				table.insert(vs, { label = info.label, value = v })
			end
			choices(5, vs, cur.variant or "auto", function(v)
				sendHost({ variant = v })
			end)
			Style.label(content, "Theme", "label", "ink", 6)
			local okT, themes = pcall(Config.themes)
			local list = {}
			for id, t in (if okT and type(themes) == "table" then themes else {}) do
				table.insert(list, { id = id, title = t.title or Format.prettyId(id) })
			end
			table.sort(list, function(a, b)
				return a.title < b.title
			end)
			local themeRow: any = nil
			local function renderThemes(q: string)
				if themeRow then
					themeRow:Destroy()
				end
				local items = { { label = "Players vote", value = "auto" } }
				local needle = string.lower(q)
				for _, t in list do
					if #items > (Theme.tokens.host.themePickLimit or 30) then
						break
					end
					if needle == "" or string.find(string.lower(t.title), needle, 1, true) then
						table.insert(items, { label = t.title, value = t.id })
					end
				end
				themeRow = choices(8, items, cur.themeId or "auto", function(v)
					sendHost({ themeId = v })
				end)
			end
			SearchBox.new({
				placeholder = "Find a theme",
				layoutOrder = 7,
				parent = content,
				onChanged = renderThemes,
			})
			renderThemes("")
			Button.new({
				text = "Reset to defaults",
				style = "ghost",
				role = "caption",
				height = 44,
				layoutOrder = 9,
				parent = content,
				onActivated = function()
					sendHost({ clear = true })
				end,
			})
		end,
		actions = { { text = "Done" } },
	})
end

-- ------------------------------------------------------------------ boot

local function buildStrip()
	local strip = Util.create("Frame", {
		Name = "RoundStrip",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		SelectionGroup = true,
	})
	local l = Util.list(
		Enum.FillDirection.Horizontal,
		6,
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	)
	pcall(function()
		(l :: any).Wraps = true
	end)
	l.Parent = strip
	refs.strip = strip
	refs.variant = pill(1, "Variant", "secondary", function()
		RoundsUI:showRules()
	end)
	refs.series = pill(2, "Series", "warn", function()
		if Store.standings then
			showStandings(Store.standings)
		else
			Toast.show(Theme.tokens.emptyStates.standings.body, "info")
		end
	end)
	refs.partner = pill(3, "Partner", "accent", function()
		Toast.show("You share this room: either of you can build, paint and light it.", "info")
	end)
	refs.twist = pill(4, "Twist", "info", function()
		showCardAgain("twist")
	end)
	refs.secret = pill(5, "Secret", "ink", function()
		showCardAgain("secret")
	end)
	refs.host = pill(6, "Host", "accent", function()
		RoundsUI:openHost()
	end)
	local ok = Util.call(registry.HUD, "addRow", strip, 3)
	if not ok then
		strip.Position = UDim2.fromOffset(8, Theme.tokens.layout.hudTopHeight + 60)
		strip.Size = UDim2.new(1, -16, 0, 0)
		strip.Parent = Root.layer("HUD")
	end
end

function RoundsUI:Init(reg: any)
	registry = reg
end

function RoundsUI:Start()
	buildStrip()
	renderStrip()
	Store.PhaseChanged:connect(function(info)
		if info.phase == "Intermission" then
			twistMini, secretMini = false, false
		end
		renderStrip()
	end)
	Store.VariantChanged:connect(renderStrip)
	Store.PartnerChanged:connect(function(p)
		renderStrip()
		if p and Store.isBuildPhase() then
			Toast.show(`{Variants.partnerLine(p.name)}!`, "good")
		end
	end)
	Store.HostChanged:connect(renderStrip)
	Store.RoleChanged:connect(renderStrip)
	Store.TwistDealt:connect(function(card)
		twistMini = false
		renderStrip()
		reveal("twist", card, function()
			twistMini = true
			renderStrip()
			Anim.pop(refs.twist.button)
		end)
	end)
	Store.SecretAssigned:connect(function(card)
		secretMini = false
		renderStrip()
		reveal("secret", card, function()
			secretMini = true
			renderStrip()
			Anim.pop(refs.secret.button)
		end)
	end)
	Store.SeriesStandings:connect(function(p)
		renderStrip()
		task.delay(if Store.phaseName() == "Results" then 2 else 0, function()
			showStandings(p)
		end)
	end)
end

return RoundsUI
