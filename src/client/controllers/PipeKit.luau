--!strict
--[[
	PipeKit — the pipe-kit panel (decor pipes: shelves, rails, industrial runs).

	  [┃ Straight] [┗ Elbow] [┣ Tee] [╋ Cross] [⊗ Valve] [╹ Cap] [⊓ Bracket] [▬ Board]
	  [⟳ Turn] [⤾ Tilt] [− length 2 +] [Place | Remove] [✓ Done]
	  Finish: steel copper brass …     "3 / 48 segments · ✓ snapped"
	  (empty state until the first segment is placed)

	Opened from the palette's Room tab; while open the palette collapses so
	the room stays visible, and it closes on phase change.

	DecorTools pipe kit (Painting & Decor), every call guarded:
	  enterPipes() -> (ok, reason?)   exit()   pipeSetKind(kind)
	  pipeRotate("y" | "x")   pipeLength(±1)   pipeSetMode("place" | "remove")
	  pipePlace() -> OpResult (gamepad / button; taps also place)
	  pipeFinish({ material }, color) -> OpResult   pipeState()   PipeChanged(state)
	Segment ids: data/ui.json pipes.segments (Decor/Pipes.KINDS). Count from
	room.pipes; limit data/decor.json pipes.maxSegmentsPerRoom.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local EmptyState = require(UI:WaitForChild("EmptyState")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any
local Format =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Format")) :: any

local PipeKit = { Priority = 47 }

local registry: any = {}
local refs: any = {}
local open = false
local state = { segment = "straight", finish = "metal", mode = "place" }

local function tools(): any
	return registry.DecorTools
end

local function reasonText(reason: string?): string
	local n = Theme.tokens.notices
	return n[reason or ""] or n.default
end

local function callAny(names: { string }, ...: any): (boolean, any)
	local d = tools()
	for _, n in names do
		if d and type(d[n]) == "function" then
			local ok, res = Util.call(d, n, ...)
			if ok and type(res) == "table" and res.ok == false then
				Toast.show(reasonText(res.reason), "warn")
			end
			return ok, res
		end
	end
	return false, nil
end

local function segments(): { any }
	return Theme.tokens.pipes.segments
end

local function maxSegments(): number
	local ok, d = pcall(Config.get, "decor")
	return if ok and d and d.pipes then d.pipes.maxSegmentsPerRoom or 48 else 48
end

local function segmentCount(): number
	local okR, room = Util.call(registry.Build, "getRoom")
	local count = 0
	if okR and type(room) == "table" and type(room.pipes) == "table" then
		for _, s in room.pipes do
			count += if type(s) == "table" and type(s.segments) == "table" then #s.segments else 0
		end
	end
	return count
end

local function renderCount()
	if not refs.count then
		return
	end
	local n = segmentCount()
	local okS, st = callAny({ "pipeState" })
	local status = ""
	if okS and type(st) == "table" and st.mode ~= "remove" then
		status = if st.snapped
			then `  ·  {Theme.glyph("good")} snapped`
			elseif st.valid == false then `  ·  {Theme.glyph("warn")} {Format.prettyId(
				st.reason or "blocked"
			)}`
			else ""
		if refs.length and type(st.length) == "number" then
			refs.length.Text = `Length {st.length}`
		end
	end
	refs.count.Text = `{n} / {maxSegments()}{status}`
	refs.empty.Visible = n == 0
end

local function finishDef(id: string): any
	for _, f in Theme.tokens.pipes.finishes do
		if f.id == id then
			return f
		end
	end
	return Theme.tokens.pipes.finishes[1]
end

local function setMode(mode: string)
	state.mode = mode
	callAny({ "pipeSetMode" }, mode)
	if refs.modeBtn then
		refs.modeBtn:setText(if mode == "remove" then "Removing" else "Remove")
		refs.modeBtn:setSelected(mode == "remove")
		refs.placeBtn:setEnabled(mode == "place")
	end
	renderCount()
end

local function pickSegment(id: string)
	state.segment = id
	callAny({ "pipeSetKind" }, id)
	setMode("place")
	for sid, b in refs.segButtons do
		b:setSelected(sid == id)
	end
	refs.lengthRow.Visible = id == "straight" or id == "board"
end

local function pickFinish(id: string)
	state.finish = id
	local f = finishDef(id)
	local material = if id == "metal" or id == "copper" or id == "brass" then "metal" else "plastic"
	state.finishSpec = { material = material, color = f.color }
	if segmentCount() > 0 then
		callAny({ "pipeFinish" }, { material = material }, f.color)
	end
	for fid, b in refs.finishButtons do
		b:setSelected(fid == id)
	end
end

function PipeKit:isOpen(): boolean
	return open
end

function PipeKit:close()
	if not open then
		return
	end
	open = false
	Util.call(registry.Palette, "setFloatingHidden", "pipekit", false)
	callAny({ "exit" })
	Anim.close(refs.root)
	Util.call(registry.Palette, "setCollapsed", false)
end

function PipeKit:open()
	if open then
		return
	end
	if not Store.isBuildPhase() or Store.isSpectator() then
		Toast.show(Theme.tokens.notices.wrong_phase, "info", 2)
		return
	end
	local d = tools()
	if not (d and type(d.enterPipes) == "function") then
		Toast.show("The pipe kit is still being unpacked. Try again soon!", "info")
		return
	end
	-- leave the canvas first: DecorTools runs one tool mode at a time
	Util.call(registry.Palette, "setMode", "room")
	local okE, ok, reason = pcall(d.enterPipes, d)
	if not okE or ok == false then
		Toast.show(reasonText(reason), "warn")
		return
	end
	open = true
	-- the kit spans the width: the floating tools step aside while it is open
	Util.call(registry.Palette, "setFloatingHidden", "pipekit", true)
	if refs.fitHeight then
		refs.fitHeight()
	end
	refs.lastCount = segmentCount()
	pickSegment(state.segment)
	for fid, b in refs.finishButtons do
		b:setSelected(fid == state.finish)
	end
	Util.call(registry.Palette, "setCollapsed", true)
	renderCount()
	Anim.open(refs.root)
	pcall(function()
		game:GetService("GuiService"):Select(refs.root)
	end)
end

local function buildUI()
	local holder, card = Style.card({
		name = "PipeKit",
		elevation = "high",
		size = UDim2.new(1, -16, 0, 200),
		position = UDim2.new(0.5, 0, 1, -(Theme.tokens.layout.paletteCollapsedHeight + 16)),
		anchor = Vector2.new(0.5, 1),
		visible = false,
		parent = Root.layer("Panels"),
	})
	holder.SelectionGroup = true
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(560, math.huge), Parent = holder })
	refs.root = holder
	Util.padding(Theme.space("m")).Parent = card
	Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = card

	local head = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 36),
		LayoutOrder = 1,
		Parent = card,
	})
	local title = Style.header(head, "Pipe kit", { icon = "pipe", order = 1 })
	title.Size = UDim2.new(0.6, 0, 0, 0)
	local _ = title
	refs.count = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Right,
		Size = UDim2.new(0.5, 0, 1, 0),
		Position = UDim2.fromScale(0.5, 0),
		Parent = head,
	})
	Theme.text(refs.count, "caption", "inkSoft")

	-- everything under the header scrolls, so the card fits a 390 px tall
	-- landscape safe area (header and Done stay reachable)
	local surface = card
	local body = Util.create("ScrollingFrame", {
		Name = "Body",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -(36 + Theme.space("s"))),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		LayoutOrder = 2,
		SelectionGroup = true,
		Parent = surface,
	})
	body.ScrollBarImageColor3 = Theme.color("stroke")
	local bodyList = Util.list(Enum.FillDirection.Vertical, Theme.space("s"))
	bodyList.Parent = body
	card = body
	-- Anchored to the top of the free area (right under the HUD rows) and
	-- capped above the collapsed palette: never under the HUD, never off-screen.
	local function fitHeight()
		local safe = Root.safeSize()
		local bottomGap = Theme.tokens.layout.paletteCollapsedHeight + 16
		local top = Root.hudBottom() + 8
		local maxH = safe.Y - bottomGap - top
		local want = 36 + Theme.space("s") + bodyList.AbsoluteContentSize.Y + Theme.space("m") * 2 + 4
		holder.AnchorPoint = Vector2.new(0.5, 0)
		holder.Position = UDim2.new(0.5, 0, 0, top)
		holder.Size = UDim2.new(1, -16, 0, math.max(96, math.min(want, maxH)))
	end
	bodyList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fitHeight)
	refs.fitHeight = fitHeight

	local function row(order: number, h: number): ScrollingFrame
		local s = Util.create("ScrollingFrame", {
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, h + 12),
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.X,
			ScrollingDirection = Enum.ScrollingDirection.X,
			ScrollBarThickness = 0,
			LayoutOrder = order,
			SelectionGroup = true,
			Parent = card,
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

	local segRow = row(2, IconButton.labeledHeight())
	refs.segButtons = {}
	for i, s in segments() do
		refs.segButtons[s.id] = IconButton.new({
			glyph = s.icon,
			label = s.label,
			showLabel = true,
			layoutOrder = i,
			parent = segRow,
			onActivated = function()
				pickSegment(s.id)
			end,
		})
	end

	local actRow = row(3, 48)
	local function act(order: number, glyph: string, label: string, fn: () -> ()): any
		return IconButton.new({
			glyph = glyph,
			label = label,
			layoutOrder = order,
			parent = actRow,
			onActivated = fn,
		})
	end
	act(1, "⟳", "Turn", function()
		callAny({ "pipeRotate" }, "y")
	end)
	act(2, "⤾", "Tilt", function()
		callAny({ "pipeRotate" }, "x")
	end)
	local lengthRow = Util.create("Frame", {
		Name = "Length",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(0, 48),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = 3,
		Parent = actRow,
	})
	Util.list(Enum.FillDirection.Horizontal, 4, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		lengthRow
	refs.lengthRow = lengthRow
	IconButton.new({
		glyph = "−",
		label = "Shorter",
		size = 44,
		layoutOrder = 1,
		parent = lengthRow,
		onActivated = function()
			callAny({ "pipeLength" }, -1)
			renderCount()
		end,
	})
	refs.length = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Length",
		Size = UDim2.fromOffset(72, 44),
		LayoutOrder = 2,
		Parent = lengthRow,
	})
	Theme.text(refs.length, "caption", "ink")
	IconButton.new({
		glyph = "+",
		label = "Longer",
		size = 44,
		layoutOrder = 3,
		parent = lengthRow,
		onActivated = function()
			callAny({ "pipeLength" }, 1)
			renderCount()
		end,
	})
	refs.placeBtn = Button.new({
		text = "Place",
		icon = "plus",
		role = "caption",
		layoutOrder = 4,
		parent = actRow,
		onActivated = function()
			local _, res = callAny({ "pipePlace" })
			if type(res) == "table" and res.ok then
				local f = state.finishSpec
				if f and state.finish ~= "metal" then
					callAny({ "pipeFinish" }, { material = f.material }, f.color)
				end
			end
		end,
	})
	refs.modeBtn = Button.new({
		text = "Remove",
		icon = "trash",
		style = "danger",
		role = "caption",
		layoutOrder = 5,
		parent = actRow,
		onActivated = function()
			setMode(if state.mode == "remove" then "place" else "remove")
			if state.mode == "remove" then
				Toast.show("Tap a segment to remove it.", "info", 2)
			end
		end,
	})
	Button.new({
		text = "Done",
		icon = Theme.glyph("good"),
		style = "primary",
		role = "caption",
		layoutOrder = 6,
		parent = actRow,
		onActivated = function()
			PipeKit:close()
		end,
	})

	Style.label(card, "Finish", "caption", "inkSoft", 4)
	local finRow = row(5, 44)
	refs.finishButtons = {}
	for i, f in Theme.tokens.pipes.finishes do
		local b = Button.new({
			text = f.label,
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = finRow,
			onActivated = function()
				pickFinish(f.id)
			end,
		})
		local dot = Util.create("Frame", {
			Name = "Dot",
			BorderSizePixel = 0,
			BackgroundColor3 = Theme.rgb(f.color),
			Size = UDim2.fromOffset(16, 16),
			LayoutOrder = 1,
			Parent = b.content,
		})
		Util.corner(8).Parent = dot
		Style.stroke(dot, "stroke")
		refs.finishButtons[f.id] = b
	end

	refs.empty = EmptyState.new("pipes", { parent = card, layoutOrder = 6 })
end

function PipeKit:Init(reg: any)
	registry = reg
end

function PipeKit:Start()
	buildUI()
	Store.PhaseChanged:connect(function()
		if not Store.isBuildPhase() then
			PipeKit:close()
		end
	end)
	task.defer(function()
		Util.connect(tools(), "PipeChanged", function()
			if open then
				renderCount()
			end
		end)
		Util.connect(registry.Build, "RoomChanged", function()
			if open then
				local before = refs.lastCount or 0
				renderCount()
				local now = segmentCount()
				refs.lastCount = now
				if now > before then
					Fx.play("place", nil, { kind = "pipe" })
				end
			end
		end)
	end)
end

return PipeKit
