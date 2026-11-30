--!strict
--[[
	Tour — the room reveal (brief §13, D-003).

	On TourSchedule the client gets ITS OWN randomized list of TourSlots
	(opaque token, server start/end, author-less RoomSnapshot, isOwn). For each
	slot it decodes the snapshot (Shared/Room/Codec), builds it locally on a
	far-away stage (Shared/Room/Renderer), applies that room's ambient
	(Shared/Decor/Render.ambient, restored afterwards) and runs the cinematic
	camera: wide -> pan across the focal point -> close-up on `focus.uid`.
	Reduced motion = static cuts. Rooms cross-fade.

	Overlay: presenter card (filtered name, theme, mood badge, "3 of 8"),
	StarRating bound to SubmitVote {token, stars} (enabled after the 3 s
	dwell hint; own room shown but not votable), reactions (React), report
	(Report; the reporter stops seeing the target at once), blurred canvases
	with tap-to-reveal, and a final window listing rooms not yet rated.

	Tour:playReel(snapshots, secondsPerRoom, onDone?)  reused by Results for
	the highlight reel (no voting UI).
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local LightingService = game:GetService("Lighting")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Net = require(Client:WaitForChild("Net")) :: any
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any
local StarRating = require(UI:WaitForChild("StarRating")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any
local Style = require(UI:WaitForChild("Style")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local TourPath = require(SharedUI:WaitForChild("TourPath")) :: any
local TourClock = require(SharedUI:WaitForChild("TourClock")) :: any
local Stars = require(SharedUI:WaitForChild("Stars")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any

local Tour = { Priority = 50 }

local registry: any = {}
local refs: any = {}
local slots: { any } = {}
local rated: { [string]: number } = {}
local hiddenTokens: { [string]: string } = {} -- token -> "room" | "canvas" | "room_name"
local currentIndex: number? = nil
local currentToken: string? = nil
local stage: Folder? = nil
local models: { [number]: Model } = {} -- slot index -> built model
local decoded: { [number]: any } = {} -- slot index -> decoded RoomState (for ambient)
local savedLighting: any = nil
local lastReactAt = 0
local heartbeat: RBXScriptConnection? = nil
local reelActive = false

-- ------------------------------------------------------------------ deps

local function optional(...: string): any
	return Util.tryRequire(Util.findModule(Shared, ...))
end

local function codec(): any
	return optional("Room", "Codec")
end
local function renderer(): any
	return optional("Room", "Renderer")
end
local function decorRender(): any
	return optional("Decor", "Render")
end

local function themeTitle(themeId: string?): string
	if not themeId then
		return ""
	end
	local ok, themes = pcall(Config.themes)
	local t = ok and themes[themeId]
	return if t then t.title else Format.prettyId(themeId)
end

-- ------------------------------------------------------------------ stage

local function getStage(): Folder
	if stage and stage.Parent then
		return stage
	end
	local f = Instance.new("Folder")
	f.Name = "SpruceUpTourStage"
	f.Parent = workspace
	stage = f
	return f
end

local function saveLighting()
	if savedLighting == nil then
		savedLighting = {
			ClockTime = LightingService.ClockTime,
			Ambient = LightingService.Ambient,
			OutdoorAmbient = LightingService.OutdoorAmbient,
			Brightness = LightingService.Brightness,
		}
	end
end

local function restoreLighting()
	if savedLighting then
		for k, v in savedLighting do
			(LightingService :: any)[k] = v
		end
		savedLighting = nil
	end
end

local function originFor(index: number): CFrame
	local o = Theme.tokens.tour.stageOrigin
	local spacing = Theme.tokens.tour.stageSpacing
	return CFrame.new(o[1] + (index % 4) * spacing, o[2], o[3])
end

local function decodeSnapshot(snap: any): any
	local C = codec()
	if not C or type(snap) ~= "table" or type(snap.encoded) ~= "string" then
		return nil
	end
	if type(C.tryDecode) == "function" then
		local ok, room = C.tryDecode(snap.encoded)
		return if ok then room else nil
	end
	local ok, room = pcall(C.decode, snap.encoded)
	return if ok then room else nil
end

local function buildRoom(index: number, snap: any): Model?
	if models[index] then
		return models[index]
	end
	local room = decodeSnapshot(snap)
	local R = renderer()
	if not room or not R then
		return nil
	end
	local blur = snap.blurCanvases == true
	local hidden = snap.token and hiddenTokens[snap.token]
	local ok, model = pcall(R.render, room, getStage(), {
		origin = originFor(index),
		blurCanvases = blur,
		includeCanvases = hidden ~= "canvas",
		name = "TourRoom" .. index,
		detail = "high", -- the reveal is the product: tours always show full detail
	})
	if not ok then
		warn("[Tour] render failed: " .. tostring(model))
		return nil
	end
	model:SetAttribute("TourIndex", index)
	models[index] = model
	decoded[index] = room
	return model
end

local function dropModel(index: number)
	local m = models[index]
	if m then
		m:Destroy()
	end
	models[index] = nil
	decoded[index] = nil
end

local function boundsOf(model: Model): any
	local cf, size = model:GetBoundingBox()
	local half = size / 2
	local c = cf.Position
	return {
		min = { c.X - half.X, c.Y - half.Y, c.Z - half.Z },
		max = { c.X + half.X, c.Y + half.Y, c.Z + half.Z },
	}
end

local function focusPoint(model: Model, focus: any): { number }?
	if type(focus) ~= "table" or focus.uid == nil then
		return nil
	end
	local items = model:FindFirstChild("Items")
	local item = items and items:FindFirstChild(tostring(focus.uid))
	if item and item:IsA("Model") then
		local cf, size = item:GetBoundingBox()
		local p = cf.Position
		return { p.X, p.Y + size.Y * 0.1, p.Z }
	elseif item and item:IsA("BasePart") then
		local p = item.Position
		return { p.X, p.Y, p.Z }
	end
	return nil
end

local function revealCanvases(model: Model)
	local D = decorRender()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Blurred") then
			if D and type(D.reveal) == "function" then
				pcall(D.reveal, d)
			end
		end
	end
end

local function hideCanvases(model: Model)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("CanvasData") ~= nil then
			d:Destroy()
		end
	end
end

-- ------------------------------------------------------------------ fade

local function fade(toOpaque: boolean)
	local f = refs.fade
	f.Visible = true
	local tw = Anim.tween(f, "fade", { BackgroundTransparency = if toOpaque then 0 else 1 })
	if tw then
		tw.Completed:Wait()
	end
	if not toOpaque then
		f.Visible = false
	end
end

-- ------------------------------------------------------------------ presentation

local function cameraController(): any
	return registry.Camera
end

local function present(index: number, snap: any, duration: number, elapsed: number, owner: string)
	fade(true)
	for i in table.clone(models) do
		if i ~= index then
			dropModel(i)
		end
	end
	local model = buildRoom(index, snap)
	local cam = cameraController()
	if model then
		local room = decoded[index]
		local D = decorRender()
		if room and room.ambient and D and type(D.ambient) == "function" then
			saveLighting()
			pcall(D.ambient, room.ambient)
		end
		local bounds = boundsOf(model)
		local shots =
			TourPath.build(bounds, focusPoint(model, snap.focus), math.max(duration, 3), Theme.tokens.tour)
		if cam then
			cam:playShots(owner, shots, os.clock() - math.max(0, elapsed), bounds)
		end
		refs.missing.Visible = false
	else
		refs.missing.Visible = true
	end
	task.spawn(fade, false)
	Cues.play("reveal")
end

local function renderCard(snap: any, index: number, total: number)
	local hidden = snap.token and hiddenTokens[snap.token]
	refs.name.Text = if hidden == "room_name" then "A room" else (snap.name ~= "" and snap.name or "A room")
	refs.meta.Text = `{themeTitle(snap.themeId)}  ·  Room {index} of {total}`
	refs.mood.Text = if snap.moodBadge and snap.moodBadge ~= ""
		then "" .. Format.prettyId(snap.moodBadge)
		else ""
	refs.mood.Visible = refs.mood.Text ~= ""
	refs.reveal.instance.Visible = snap.blurCanvases == true and hidden ~= "canvas"
end

-- Variant "secret": each room's hidden challenge (slot.secret, or
-- slot.room.secret) is revealed on its presenter card with a short flip.
local function renderSecret(slot: any)
	local s = refs.secret
	if s == nil then
		return
	end
	local card = (type(slot.secret) == "table" and slot.secret)
		or (type(slot.room) == "table" and type(slot.room.secret) == "table" and slot.room.secret)
		or nil
	if card == nil or type(card.text) ~= "string" then
		s.Visible = false
		return
	end
	local met = card.met
	if met == nil then
		met = slot.secretMet
	end
	s.Visible = true
	refs.secretText.Text = "Secret challenge…"
	local index = currentIndex
	task.delay(if Theme.reducedMotion() then 0 else 1.2, function()
		if currentIndex ~= index then
			return
		end
		Anim.flip(s, function()
			local who = if slot.isOwn then "Your" else "Their"
			local suffix = if met == true then `  {Theme.glyph("good")} done!` else ""
			refs.secretText.Text = `{who} secret: {card.text}{suffix}`
		end)
		Cues.play("reveal")
		Fx.play("reveal", nil, { kind = "secret" })
	end)
end

local function updateVoteUI(slot: any)
	local stars = refs.stars
	if slot.isOwn then
		stars:setValue(nil)
		stars:setEnabled(false, "This is your room! You can't rate it.")
		refs.react.Visible = false
		refs.report.instance.Visible = false
		return
	end
	refs.react.Visible = true
	refs.report.instance.Visible = true
	local now = Store.now()
	local minDwell = Theme.tokens.tour.minDwellSeconds
	local can = Stars.canVote(now, slot.startsAt, minDwell, false)
	if can then
		if not stars.enabled then
			stars:setEnabled(true, if rated[slot.token] then nil else "Rate this room")
		end
	else
		stars:setEnabled(
			false,
			`Take a look… rating opens in {math.ceil(Stars.unlockIn(now, slot.startsAt, minDwell))} s`
		)
	end
end

local function hideCurrent(target: string)
	local token = currentToken
	if not token then
		return
	end
	hiddenTokens[token] = target
	local idx = currentIndex
	if not idx then
		return
	end
	local model = models[idx]
	if target == "room" then
		if model then
			dropModel(idx)
		end
		local cam = cameraController()
		if cam then
			cam:stop("tour")
		end
		refs.missing.Text =
			"You reported this room, so it's hidden for you. Thanks for keeping Spruce Up friendly."
		refs.missing.Visible = true
	elseif target == "canvas" then
		if model then
			hideCanvases(model)
		end
		refs.reveal.instance.Visible = false
	elseif target == "room_name" then
		refs.name.Text = "A room"
	end
end

local function openReport()
	local token = currentToken
	if not token then
		return
	end
	local choice = { target = "room", reason = "inappropriate" }
	Modal.open({
		title = "Report",
		body = "Tell us what's wrong. It's hidden for you right away.",
		build = function(content: Frame)
			local function row(order: number, options: { { string } }, key: string)
				local r = Util.create("Frame", {
					BackgroundTransparency = 1,
					Size = UDim2.fromScale(1, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = order,
					Parent = content,
				})
				local l = Util.list(Enum.FillDirection.Horizontal, 6)
				pcall(function()
					(l :: any).Wraps = true
				end)
				l.Parent = r
				local btns = {}
				for i, o in options do
					btns[o[1]] = Button.new({
						text = o[2],
						role = "caption",
						height = 44,
						layoutOrder = i,
						parent = r,
						onActivated = function()
							choice[key] = o[1]
							for k, b in btns do
								b:setSelected(k == o[1])
							end
						end,
					})
					btns[o[1]]:setSelected(choice[key] == o[1])
				end
			end
			row(
				1,
				{ { "room", "The room" }, { "canvas", "A drawing" }, { "room_name", "The name" } },
				"target"
			)
			row(2, {
				{ "inappropriate", "Inappropriate" },
				{ "offensive", "Offensive" },
				{ "spam", "Spam" },
				{ "other", "Other" },
			}, "reason")
		end,
		actions = {
			{ text = "Cancel" },
			{
				text = "Report",
				onActivated = function()
					local res = SafeNet.invoke(
						"Report",
						{ token = token, target = choice.target, reason = choice.reason }
					)
					if type(res) == "table" and res.ok == false and res.reason ~= "unavailable" then
						Toast.show("Couldn't send the report. It's still hidden for you.", "warn")
					else
						Toast.show("Thanks. We'll take a look.", "good")
					end
					if token == currentToken then
						hideCurrent(choice.target)
					else
						hiddenTokens[token] = choice.target
					end
				end,
			},
		},
	})
end

local function react(kind: string)
	local token = currentToken
	if not token or os.clock() - lastReactAt < Theme.tokens.tour.reactionCooldownSeconds then
		return
	end
	lastReactAt = os.clock()
	Net.send("React", { token = token, reaction = kind })
	-- local float-up flourish
	local g = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = Theme.glyph(kind),
		Size = UDim2.fromOffset(48, 48),
		Position = UDim2.fromScale(0.5 + (math.random() - 0.5) * 0.4, 0.6),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Parent = Root.layer("Overlay"),
	})
	Theme.text(g, "display")
	Anim.tween(g, "slow", { Position = g.Position - UDim2.fromOffset(0, 120), TextTransparency = 1 })
	task.delay(0.6, function()
		g:Destroy()
	end)
end

-- ------------------------------------------------------------------ final window

local function showFinalWindow()
	local panel = refs.final
	for _, c in refs.finalList:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local list = TourClock.unrated(slots, rated)
	if #list == 0 then
		refs.finalTitle.Text = "Thanks for rating every room!"
	else
		refs.finalTitle.Text = "Last chance: rate the rooms you missed"
	end
	for order, i in list do
		local s = slots[i]
		if not hiddenTokens[s.token] then
			local row = Util.create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 96),
				LayoutOrder = order,
				Parent = refs.finalList,
			})
			local l = Util.create("TextLabel", {
				BackgroundTransparency = 1,
				Text = if s.room and s.room.name ~= "" then s.room.name else `Room {i}`,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Size = UDim2.new(1, 0, 0, 22),
				Parent = row,
			})
			Theme.text(l, "label", "ink")
			local sr = StarRating.new({
				size = 48,
				parent = row,
				onRated = function(n)
					rated[s.token] = n
					Fx.play("vote", nil, { stars = n })
					local res = Net.invoke("SubmitVote", { token = s.token, stars = n })
					if type(res) == "table" and res.ok == false then
						Toast.show("That vote didn't go through. Try again.", "warn")
					end
				end,
			})
			sr.instance.Position = UDim2.fromOffset(0, 24)
		end
	end
	panel.Visible = true
	task.defer(function()
		pcall(function()
			game:GetService("GuiService"):Select(panel)
		end)
	end)
end

-- ------------------------------------------------------------------ loop

local function cleanup()
	Root.setHudVisible(true, "tour")
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	for i in table.clone(models) do
		dropModel(i)
	end
	if stage then
		stage:Destroy()
		stage = nil
	end
	local cam = cameraController()
	if cam then
		cam:release("tour")
	end
	restoreLighting()
	refs.overlay.Visible = false
	refs.final.Visible = false
	currentIndex, currentToken = nil, nil
end

local function onSlotChanged(index: number)
	currentIndex = index
	local slot = slots[index]
	currentToken = slot.token
	renderCard(slot.room or {}, index, #slots)
	renderSecret(slot)
	refs.stars:setValue(rated[slot.token])
	refs.stars.enabled = true -- force a refresh in updateVoteUI
	updateVoteUI(slot)
	refs.missing.Text = "This room couldn't be shown on your device."
	local hidden = hiddenTokens[slot.token]
	if hidden == "room" then
		refs.missing.Text = "You reported this room, so it's hidden for you."
		refs.missing.Visible = true
		return
	end
	local snap = table.clone(slot.room or {})
	snap.token = slot.token
	task.spawn(present, index, snap, slot.endsAt - slot.startsAt, Store.now() - slot.startsAt, "tour")
end

local function startTour(list: any)
	if type(list) ~= "table" or #list == 0 then
		return
	end
	cleanup()
	slots = TourClock.sorted(list)
	rated = {}
	local theme = Store.theme
	local first = slots[1] and slots[1].room
	Fx.preset((theme and (theme.id or theme.themeId)) or (first and first.themeId), "tour")
	refs.overlay.Visible = true
	local cam = cameraController()
	if cam then
		cam:take("tour")
	end
	local finalShown = false
	heartbeat = RunService.Heartbeat:Connect(function()
		local st = TourClock.at(slots, Store.now(), 1.5)
		if st.prefetch and models[st.prefetch] == nil then
			local s = slots[st.prefetch]
			if s and s.room and not hiddenTokens[s.token] and st.prefetch ~= currentIndex then
				local snap = table.clone(s.room)
				snap.token = s.token
				buildRoom(st.prefetch, snap)
			end
		end
		if st.status == "room" and st.index ~= currentIndex then
			onSlotChanged(st.index :: number)
		elseif st.status == "room" and currentIndex then
			updateVoteUI(slots[currentIndex])
		elseif st.status == "final" and not finalShown then
			finalShown = true
			refs.card.Visible = false
			showFinalWindow()
		end
	end)
	refs.card.Visible = true
	-- big text on a short screen: if the presenter card reaches the HUD, the
	-- HUD steps aside for the tour (the card shows the theme and room count)
	task.defer(function()
		if refs.card.Visible then
			local top = Root.toSafeY(refs.card.AbsolutePosition.Y)
			Root.setHudVisible(top > Root.hudBottom() + 4, "tour")
		end
	end)
end

function Tour:playReel(snapshots: { any }, secondsPerRoom: number, onDone: (() -> ())?)
	if reelActive then
		return
	end
	reelActive = true
	local cam = cameraController()
	if cam then
		cam:take("reel")
	end
	for i, snap in snapshots do
		if not reelActive then
			break
		end
		present(1000 + i, snap, secondsPerRoom, 0, "reel")
		task.wait(secondsPerRoom)
		dropModel(1000 + i)
	end
	if cam then
		cam:release("reel")
	end
	restoreLighting()
	reelActive = false
	if onDone then
		task.spawn(onDone)
	end
end

function Tour:stopReel()
	reelActive = false
end

-- ------------------------------------------------------------------ build UI

local function build()
	local fadeFrame = Util.create("Frame", {
		Name = "TourFade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(20, 16, 12),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = Root.layer("Fade"),
	})
	refs.fade = fadeFrame

	local overlay = Util.create("Frame", {
		Name = "Tour",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = Root.layer("Overlay"),
	})
	refs.overlay = overlay

	refs.missing = Util.create("TextLabel", {
		BackgroundTransparency = 0.1,
		Text = "",
		TextWrapped = true,
		Size = UDim2.new(1, -48, 0, 90),
		Position = UDim2.fromScale(0.5, 0.4),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Parent = overlay,
	})
	Theme.paint(refs.missing, "BackgroundColor3", "surface")
	Theme.text(refs.missing, "body", "ink")
	Util.corner(Theme.radius("medium")).Parent = refs.missing
	Util.padding(12).Parent = refs.missing

	-- bottom card: presenter + stars + reactions
	local card = Util.create("Frame", {
		Name = "PresenterCard",
		Size = UDim2.new(1, -16, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.new(0.5, 0, 1, -8),
		AnchorPoint = Vector2.new(0.5, 1),
		Active = true,
		Parent = overlay,
	})
	Theme.paint(card, "BackgroundColor3", "surface")
	card.BackgroundTransparency = 0.05
	Util.corner(Theme.radius("large")).Parent = card
	Util.padding(12, 14).Parent = card
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(520, math.huge), Parent = card })
	Util.list(Enum.FillDirection.Vertical, 6, Enum.HorizontalAlignment.Center).Parent = card
	refs.card = card

	local top = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = card,
	})
	Util.create("UISizeConstraint", { MinSize = Vector2.new(0, 48), Parent = top })
	-- name above meta in a list, so 1.5x text pushes down instead of overlapping
	local titles = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -56, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = top,
	})
	Util.list(Enum.FillDirection.Vertical, 2).Parent = titles
	refs.name = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = titles,
	})
	Theme.text(refs.name, "title", "ink")
	refs.meta = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = titles,
	})
	Theme.text(refs.meta, "caption", "inkSoft")
	refs.report = IconButton.new({
		glyph = "⚑",
		label = "Report",
		size = 44,
		parent = top,
		onActivated = openReport,
	})
	refs.report.instance.Position = UDim2.fromScale(1, 0)
	refs.report.instance.AnchorPoint = Vector2.new(1, 0)

	local badges = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = card,
	})
	Util.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		badges
	refs.mood = Util.create("TextLabel", {
		Text = "",
		Size = UDim2.fromOffset(0, 28),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = 1,
		Parent = badges,
	})
	Theme.paint(refs.mood, "BackgroundColor3", "secondarySoft")
	Theme.text(refs.mood, "caption", "ink")
	Util.corner(14).Parent = refs.mood
	Util.padding(0, 10).Parent = refs.mood
	refs.reveal = Button.new({
		text = "Tap to show drawings",
		icon = "eye",
		role = "caption",
		height = 44,
		layoutOrder = 2,
		parent = badges,
		onActivated = function()
			local m = currentIndex and models[currentIndex]
			if m then
				revealCanvases(m)
			end
			refs.reveal.instance.Visible = false
		end,
	})

	-- secret challenge strip (variant "secret")
	local secret = Util.create("Frame", {
		Name = "Secret",
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 3,
		Visible = false,
		Parent = card,
	})
	Theme.paint(secret, "BackgroundColor3", "surfaceAlt")
	Style.corner(secret, "medium")
	Style.stroke(secret, "info", Theme.tokens.stroke.thick)
	Util.padding(8, 12).Parent = secret
	refs.secretText = Style.label(secret, "", "body", "ink", 1)
	refs.secret = secret

	refs.stars = StarRating.new({
		size = 54,
		layoutOrder = 4,
		parent = card,
		onRated = function(n)
			local token = currentToken
			if not token then
				return
			end
			rated[token] = n
			Store.emit("tutorial", "rate")
			Fx.play("vote", nil, { stars = n })
			local res = Net.invoke("SubmitVote", { token = token, stars = n })
			if type(res) == "table" and res.ok == false then
				Toast.show(
					Theme.tokens.notices[res.reason or ""] or "That vote didn't go through. Try again.",
					"warn"
				)
			end
		end,
	})

	local reactRow = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 48),
		LayoutOrder = 5,
		Parent = card,
	})
	Util.list(Enum.FillDirection.Horizontal, 10, Enum.HorizontalAlignment.Center).Parent = reactRow
	for i, kind in Theme.tokens.tour.reactions do
		IconButton.new({
			glyph = Theme.glyph(kind),
			label = Format.prettyId(kind),
			size = 48,
			layoutOrder = i,
			parent = reactRow,
			onActivated = function()
				react(kind)
			end,
		})
	end
	refs.react = reactRow

	-- final window
	local final = Util.create("Frame", {
		Name = "FinalWindow",
		Size = UDim2.new(1, -32, 0.6, 0),
		Position = UDim2.fromScale(0.5, 0.55),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Active = true,
		SelectionGroup = true,
		Parent = overlay,
	})
	Theme.paint(final, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("large")).Parent = final
	Util.padding(14).Parent = final
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(520, 600), Parent = final })
	refs.finalTitle = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 30),
		Parent = final,
	})
	Theme.text(refs.finalTitle, "title", "ink")
	local list = Util.create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -36),
		Position = UDim2.fromOffset(0, 36),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		Parent = final,
	})
	Util.list(Enum.FillDirection.Vertical, 8).Parent = list
	refs.final, refs.finalList = final, list
end

function Tour:Init(reg: any)
	registry = reg
end

function Tour:Start()
	build()
	Store.Tour:connect(startTour)
	Store.PhaseChanged:connect(function(info)
		if info.phase ~= "Tour" then
			cleanup()
		end
	end)
	Store.ContentHidden:connect(function(info)
		if type(info) ~= "table" or type(info.token) ~= "string" then
			return
		end
		if info.token == currentToken then
			hideCurrent(info.target or "room")
		else
			hiddenTokens[info.token] = info.target or "room"
		end
	end)
	if Store.tour and Store.phaseName() == "Tour" then
		startTour(Store.tour)
	end
end

return Tour
