--!strict
--[[
	HUD — always-on top bar (brief §17: always show timer, prompt, item and
	light counts).

	  [timer ring] [phase · prompt card ...........] []
	  [42/150] [3/12] [How is my room doing?] [] []

	Timer: PhaseInfo.endsAt vs workspace:GetServerTimeNow(); Freeplay
	(endsAt == 0) hides it. Counts come from Build.CountsChanged when the
	Build controller exposes it, else from RoomAssigned. "How is my room
	doing?" calls RequestThemePreview and shows the category breakdown as
	words + pips + glyphs, never a number.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any
local ProgressRing = require(UI:WaitForChild("ProgressRing")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local Icon = require(UI:WaitForChild("Icon")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local Timer = require(SharedUI:WaitForChild("Timer")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any
local ThemeExplain = require(SharedUI:WaitForChild("ThemeExplain")) :: any

local HUD = { Priority = 20 }

local PHASE_LABEL = {
	Intermission = "Vote for a theme",
	Briefing = "Get ready",
	Build = "Build!",
	Lockout = "Time's up!",
	Tour = "Room tour",
	Results = "Results",
	Practice = "Practice round",
	Freeplay = "Freeplay",
}

local registry: any = nil
local refs: any = {}
local lastTick: number? = nil
local previewReadyAt = 0

local function limits(): (number, number)
	local ok, l = pcall(Config.get, "limits")
	if ok and type(l) == "table" then
		return l.itemCap or 150, l.lightCap or 12
	end
	return 150, 12
end

local function chip(parent: Instance, glyph: string, name: string, order: number): any
	local f = Util.create("Frame", {
		Name = name,
		Size = UDim2.fromOffset(0, 36),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = order,
		Parent = parent,
	})
	Theme.paint(f, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("pill")).Parent = f
	Util.padding(0, 12).Parent = f
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		f
	Icon.new(glyph, { size = 20, color = "inkSoft", layoutOrder = 1, parent = f })
	local label = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "0/0",
		Size = UDim2.fromOffset(0, 36),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = 2,
		Parent = f,
	})
	Theme.text(label, "label", "ink")
	local flag = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromOffset(0, 36),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = 3,
		Parent = f,
	})
	Theme.text(flag, "label", "warn")
	return { frame = f, label = label, flag = flag }
end

local function setChip(c: any, n: number, cap: number)
	c.label.Text = Format.count(n, cap)
	local level = Format.capLevel(n, cap)
	-- glyph + colour: "!" near the cap, "✗" when full
	if level == "full" then
		c.flag.Text = Theme.glyph("bad")
		Theme.text(c.flag, "label", "bad")
	elseif level == "near" then
		c.flag.Text = Theme.glyph("warn")
		Theme.text(c.flag, "label", "warn")
	else
		c.flag.Text = ""
	end
end

local function updateCounts(items: number, lights: number)
	local itemCap, lightCap = limits()
	setChip(refs.items, items, itemCap)
	setChip(refs.lights, lights, lightCap)
end

local function showPreview(b: any)
	local glyphs = { good = Theme.glyph("good"), bad = Theme.glyph("bad") }
	Modal.open({
		title = "How is my room doing?",
		build = function(content: Frame)
			for i, row in ThemeExplain.rows(b) do
				local r = Util.create("Frame", {
					BackgroundTransparency = 1,
					Size = UDim2.new(1, 0, 0, 40),
					LayoutOrder = i,
					Parent = content,
				})
				local g = Util.create("TextLabel", {
					Text = Theme.glyph(row.glyph),
					Size = UDim2.fromOffset(28, 28),
					Position = UDim2.fromScale(0, 0.5),
					AnchorPoint = Vector2.new(0, 0.5),
					Parent = r,
				})
				Theme.paint(g, "BackgroundColor3", row.glyph)
				Theme.text(g, "label", "inkInverse")
				Util.corner(14).Parent = g
				local name = Util.create("TextLabel", {
					BackgroundTransparency = 1,
					Text = row.label,
					TextXAlignment = Enum.TextXAlignment.Left,
					Size = UDim2.new(0.5, -36, 1, 0),
					Position = UDim2.fromOffset(36, 0),
					Parent = r,
				})
				Theme.text(name, "body", "ink")
				local pips = string.rep("●", row.pips) .. string.rep("○", 4 - row.pips)
				local lv = Util.create("TextLabel", {
					BackgroundTransparency = 1,
					Text = `{pips}  {ThemeExplain.LEVEL_WORDS[row.level]}`,
					TextXAlignment = Enum.TextXAlignment.Right,
					Size = UDim2.fromScale(0.5, 1),
					Position = UDim2.fromScale(0.5, 0),
					Parent = r,
				})
				Theme.text(lv, "body", "inkSoft")
			end
			local tags = ThemeExplain.tagRows(b.tagHits, glyphs)
			if #tags > 0 then
				local parts = {}
				for _, t in tags do
					table.insert(parts, t.text)
				end
				local tl = Util.create("TextLabel", {
					BackgroundTransparency = 1,
					Text = table.concat(parts, "   "),
					TextWrapped = true,
					TextXAlignment = Enum.TextXAlignment.Left,
					Size = UDim2.fromScale(1, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = 10,
					Parent = content,
				})
				Theme.text(tl, "body", "ink")
			end
			local tip = Util.create("TextLabel", {
				BackgroundTransparency = 1,
				Text = "Tip: " .. ThemeExplain.nextTip(b),
				TextWrapped = true,
				TextXAlignment = Enum.TextXAlignment.Left,
				Size = UDim2.fromScale(1, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 11,
				Parent = content,
			})
			Theme.text(tip, "body", "secondary")
		end,
		actions = { { text = "Keep building" } },
	})
end

local function requestPreview()
	local now = os.clock()
	if now < previewReadyAt then
		Toast.show(`You can check again in {math.ceil(previewReadyAt - now)} s.`, "info", 2)
		return
	end
	previewReadyAt = now + (Theme.tokens.hud.previewCooldownSeconds or 5)
	refs.preview:setEnabled(false)
	local res = SafeNet.invoke("RequestThemePreview", {})
	task.delay(math.max(0, previewReadyAt - os.clock()), function()
		refs.preview:setEnabled(true)
	end)
	if type(res) ~= "table" or res.ok == false or res.tagCoverage == nil then
		local reason = if type(res) == "table" then res.reason else nil
		Toast.show(Theme.tokens.notices[reason or ""] or "The judge is busy. Try again in a moment.", "warn")
		return
	end
	showPreview(res)
end

local function render()
	local info = Store.phase
	local phase = Store.phaseName()
	refs.phase.Text = PHASE_LABEL[phase] or phase
	local theme = Store.theme
	local showPrompt = theme ~= nil and phase ~= "Freeplay" and phase ~= "Intermission"
	refs.prompt.Text = if showPrompt
		then theme.title
		else (if phase == "Freeplay" then "Build anything you like" else "")
	local building = Store.isBuildPhase() and not Store.isSpectator()
	refs.row2Wanted = building
	refs.row2.Visible = building and not HUD:isCompact()
	refs.preview.instance.Visible = building and phase ~= "Freeplay"
	refs.photo.instance.Visible = building or phase == "Results"
	refs.ring:setVisible(info ~= nil and Timer.hasTimer(phase, info.startedAt or 0, info.endsAt or 0))
	lastTick = nil
end

local function tick()
	local info = Store.phase
	if not info or not refs.ring.instance.Visible then
		return
	end
	local now = Store.now()
	local rem = Timer.remaining(info.endsAt, now)
	local frac = Timer.fractionLeft(info.startedAt, info.endsAt, now)
	local urg = Timer.urgency(Theme.tokens.timer, rem)
	refs.ring:set(frac, urg, Format.clock(rem))
	local t = Timer.tickDue(rem, Theme.tokens.timer.urgentSeconds, lastTick)
	if t then
		lastTick = t
		Cues.play("tick")
	end
end

local function build()
	local layer = Root.layer("HUD")
	local bar = Util.create("Frame", {
		Name = "TopBar",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -16, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.fromOffset(8, 8),
		Parent = layer,
	})
	Util.list(Enum.FillDirection.Vertical, 6).Parent = bar
	refs.bar = bar

	local row1 = Util.create("Frame", {
		Name = "Row1",
		BackgroundTransparency = 1,
		-- grows when the prompt card grows (1.5x text): nothing below overlaps it
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = bar,
	})
	Util.create("UISizeConstraint", { MinSize = Vector2.new(0, 56), Parent = row1 })
	refs.ring = ProgressRing.new({ size = 56, parent = row1 })

	local card = Util.create("TextButton", {
		Name = "PromptCard",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(1, -(56 + 8 + 48 + 8), 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.fromOffset(64, 0),
		SelectionImageObject = Theme.selectionRing(),
		Parent = row1,
	})
	Util.create("UISizeConstraint", { MinSize = Vector2.new(0, 56), Parent = card })
	Theme.paint(card, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("medium")).Parent = card
	Style.stroke(card, "stroke")
	Style.gradient(card, "sheen")
	Anim.bindPress(card)
	Util.padding(6, 12).Parent = card
	Util.list(Enum.FillDirection.Vertical, 0).Parent = card
	refs.phase = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Text = "",
		Parent = card,
	})
	Theme.text(refs.phase, "caption", "inkSoft")
	refs.prompt = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Text = "",
		Parent = card,
	})
	Theme.text(refs.prompt, "title", "ink")
	card.Activated:Connect(function()
		local theme = Store.theme
		if theme then
			Modal.open({ title = theme.title, body = theme.blurb, actions = { { text = "Got it" } } })
		end
	end)

	local gear = IconButton.new({
		glyph = "settings",
		label = "Settings",
		parent = row1,
		onActivated = function()
			Util.call(registry.Settings, "open")
		end,
	})
	gear.instance.Position = UDim2.new(1, 0, 0, 4)
	gear.instance.AnchorPoint = Vector2.new(1, 0)

	local row2 = Util.create("Frame", {
		Name = "Row2",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = bar,
	})
	local l2 = Util.list(
		Enum.FillDirection.Horizontal,
		6,
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	)
	pcall(function()
		(l2 :: any).Wraps = true -- wrap onto a second line on narrow phones
	end)
	l2.Parent = row2
	refs.row2 = row2
	refs.items = chip(row2, "seating", "Items", 1)
	refs.lights = chip(row2, "bulb", "Lights", 2)
	refs.preview = Button.new({
		text = "How is my room doing?",
		icon = "sparkle",
		role = "caption",
		height = 44,
		layoutOrder = 3,
		parent = row2,
		onActivated = requestPreview,
	})
	refs.photo = IconButton.new({
		glyph = "camera",
		label = "Photo mode",
		size = 44,
		layoutOrder = 4,
		parent = row2,
		onActivated = function()
			Util.call(registry.PhotoMode, "toggle")
		end,
	})
	refs.emote = IconButton.new({
		glyph = "smile",
		label = "Emotes",
		size = 44,
		layoutOrder = 5,
		parent = row2,
		onActivated = function()
			Modal.open({
				title = "Quick emote",
				build = function(content: Frame, close: () -> ())
					local grid = Util.create("Frame", {
						BackgroundTransparency = 1,
						Size = UDim2.fromScale(1, 0),
						AutomaticSize = Enum.AutomaticSize.Y,
						Parent = content,
					})
					Util.create("UIGridLayout", {
						CellSize = UDim2.fromOffset(64, 64),
						CellPadding = UDim2.fromOffset(8, 8),
						SortOrder = Enum.SortOrder.LayoutOrder,
						Parent = grid,
					})
					local emotes = {
						{ "wave", "smile" },
						{ "cheer", "sparkle" },
						{ "heart", "heart" },
						{ "thumbs_up", "check" },
						{ "think", "info" },
						{ "sparkle", "sparkle" },
					}
					for i, e in emotes do
						IconButton.new({
							glyph = e[2],
							label = e[1],
							size = 60,
							layoutOrder = i,
							parent = grid,
							onActivated = function()
								SafeNet.send("QuickEmote", { emote = e[1] })
								close()
							end,
						})
					end
				end,
			})
		end,
	})
end

function HUD:Init(reg: any)
	registry = reg
end

-- Extra rows under the top bar (RoundsUI's variant strip). Returns true when added.
function HUD:addRow(frame: GuiObject, order: number): boolean
	if refs.bar == nil then
		return false
	end
	frame.LayoutOrder = 2 + order
	frame.Parent = refs.bar
	refs.extraRows = refs.extraRows or {}
	table.insert(refs.extraRows, frame)
	HUD:fitRows()
	return true
end

-- The round strip (variant / twist pills) sits IN the chip row while
-- building, aligned with the item and light chips; outside building it is
-- its own row under the prompt card.
HUD.RowsChanged = Signal.new() -- the HUD's height may have changed (strip moved, compact)

-- Rows' content changed (pill text, wrapping): let dependent layouts re-run.
function HUD:notifyRows()
	HUD.RowsChanged:fire()
	Root.LaneChanged:fire()
end

function HUD:placeStrip(frame: GuiObject, inChipRow: boolean): boolean
	if refs.bar == nil or refs.row2 == nil then
		return false
	end
	if inChipRow then
		frame.Parent = refs.row2
		frame.LayoutOrder = 10
		frame.Size = UDim2.fromOffset(0, 0)
		frame.AutomaticSize = Enum.AutomaticSize.XY
	else
		frame.Parent = refs.bar
		frame.LayoutOrder = 5
		frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.Size = UDim2.fromScale(1, 0)
		HUD:fitRows()
	end
	HUD.RowsChanged:fire()
	Root.LaneChanged:fire()
	return true
end

-- Temporary compact HUD: row 2 and extra rows step aside while a flow
-- needs the space (the 45 s tutorial). Reasons stack.
local compactReasons: { [string]: boolean } = {}
function HUD:setCompact(reason: string, on: boolean)
	compactReasons[reason] = if on then true else nil
	HUD.RowsChanged:fire()
	local compact = next(compactReasons) ~= nil
	if refs.row2 then
		refs.row2.Visible = not compact and refs.row2Wanted ~= false
	end
	for _, f in refs.extraRows or {} do
		f.Visible = not compact and f:GetAttribute("Wanted") ~= false
	end
end

function HUD:isCompact(): boolean
	return next(compactReasons) ~= nil
end

-- Side-dock (landscape) layouts: rows under the top bar stop short of the
-- palette panel, which starts right below row 1, so they wrap instead of
-- hiding under it.
function HUD:fitRows()
	if refs.row2 == nil then
		return
	end
	local bp = Root.breakpoint()
	local width = if bp.paletteDock == "side" then UDim.new(1, -(bp.paletteSize + 16)) else UDim.new(1, 0)
	refs.row2.Size = UDim2.new(width, UDim.new(0, 0))
	for _, f in refs.extraRows or {} do
		if f.Parent == refs.bar then -- rows only (the strip may sit in the chip row)
			f.Size = UDim2.new(width, f.Size.Y)
		end
	end
end

function HUD:Start()
	build()
	render()
	Store.PhaseChanged:connect(render)
	Store.Briefing:connect(render)
	Store.RoleChanged:connect(render)

	HUD:fitRows()
	Root.BreakpointChanged:connect(function()
		HUD:fitRows()
	end)
	Store.CountsChanged:connect(updateCounts)
	updateCounts(Store.counts.items, Store.counts.lights)
	-- Build.CountsChanged: (items, lights) or ({ items, lights })
	task.defer(function()
		Util.connect(registry.Build, "CountsChanged", function(a: any, b: any)
			local items, lights = a, b
			if type(a) == "table" then
				items, lights = a.items or a.itemCount or 0, a.lights or a.lightCount or 0
			end
			local before = Store.counts.items
			Store.counts = { items = items or 0, lights = lights or 0 }
			Store.CountsChanged:fire(Store.counts.items, Store.counts.lights)
			if (items or 0) > before then
				Fx.play("place", nil, { items = items })
			end
		end)
	end)

	SafeNet.on("EmoteShown", function(e)
		if type(e) == "table" and type(e.emote) == "string" then
			Toast.show(`Someone sent {string.gsub(e.emote, "_", " ")}!`, "info", 1.5)
		end
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.2 then
			acc = 0
			tick()
		end
	end)
end

return HUD
