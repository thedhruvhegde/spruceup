--!strict
--[[
	SelectionBar — floating toolbar for selected items (one or a group).

	  [ 3 selected ] [✥ Move] [⟳ Rotate] [⧉ Duplicate] [Copy] [Paste]
	  [Recolour all] [Delete] [Fine] [✕]

	Fine mode (one item) opens a card above the bar with an angle dial (15°
	snaps), a nudge pad (±1 eighth-grid step, range from data/ui.json
	selection.nudgeRange) and a scale slider. Each is gated by its perk
	(data/economy.json "perks": free_rotate for angle + nudge, resize for
	scale) with a friendly "Unlocks at level N" message (Shared/UI/Perks).
	Group operations need multi_select.

	Consumes Build (Interaction), every call guarded:
	  getSelection() -> {Uid} | {uids} | {uid}   SelectionChanged(sel)
	  clearSelection()  copy()  paste()  setFineMode(on)  nudge(dx, dz)
	  setAngle(deg)  setScale(s)  rotate()  moveSelected()
	  duplicateSelected()  deleteSelected()  getRoom()
	Falls back to the Rooms remotes SelectionOp / Paste / SetFineTransform
	through SafeNet when Build lacks a method.
	Effects: Fx.play("place") after duplicate / paste succeed.

	Wave 3: [Replace with…] opens the Inventory in picker mode (same
	category) -> Build:replaceSelected(itemId); [Copy style] copies the
	first selected item's look onto the rest (Build:copyStyle), or with one
	item turns on the eyedropper (Build:setEyedropper); [Match colours]
	recolours the selection from the room's own palette
	(Shared/UI/Inventory/MatchColors).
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
local Slider = require(UI:WaitForChild("Slider")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local Dial = require(UI:WaitForChild("Dial")) :: any
local ColorSwatchGrid = require(UI:WaitForChild("ColorSwatchGrid")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local Toolbar = require(SharedUI:WaitForChild("Toolbar")) :: any
local Perks = require(SharedUI:WaitForChild("Perks")) :: any
local AngleDial = require(SharedUI:WaitForChild("AngleDial")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any
local MatchColors = require(SharedUI:WaitForChild("Inventory"):WaitForChild("MatchColors")) :: any

local SelectionBar = { Priority = 46 }

local registry: any = {}
local refs: any = {}
local uids: { number } = {}
local fine = false
local fineMaid = Util.maid()

local function build(): any
	return registry.Build
end

local function selCfg(): any
	return Theme.tokens.selection
end

local function perksCfg(): any
	local ok, eco = pcall(Config.get, "economy")
	return if ok and type(eco) == "table" then eco.perks else nil
end

local function ownedPerks(): { [string]: boolean }?
	local list = Store.profile and Store.profile.perks
	if type(list) ~= "table" then
		return nil
	end
	local set = {}
	for k, v in list do
		if type(k) == "string" and v == true then
			set[k] = true
		elseif type(v) == "string" then
			set[v] = true
		end
	end
	return set
end

local function gate(id: string): any
	local level = Store.wallet and Store.wallet.level or 1
	return Perks.gate(perksCfg(), id, level, ownedPerks(), Theme.tokens.perkLabels)
end

local function reasonText(reason: string?): string
	local n = Theme.tokens.notices
	return n[reason or ""] or n.default
end

local function report(res: any)
	if type(res) == "table" and res.ok == false then
		Toast.show(reasonText(res.reason), "warn")
	end
end

-- Normalises Build:getSelection() / SelectionChanged payloads into {Uid}.
local function readSelection(sel: any): { number }
	local ok, cur = Util.call(build(), "getSelection")
	local src = if ok then cur else sel
	local out = {}
	if type(src) == "table" then
		if type(src.uids) == "table" then
			src = src.uids
		elseif type(src.uid) == "number" and (src.kind == nil or src.kind == "item") then
			src = { src.uid }
		end
		for _, u in src do
			if type(u) == "number" then
				table.insert(out, u)
			end
		end
	end
	return out
end

local function placed(uid: number): any
	local ok, room = Util.call(build(), "getRoom")
	if ok and type(room) == "table" and type(room.items) == "table" then
		return room.items[uid]
	end
	return nil
end

-- Calls Build:<method>(...) when present, else the fallback; reports OpResults.
local function via(method: string, args: { any }, fallback: (() -> any)?): any
	local b = build()
	if b and type(b[method]) == "function" then
		local ok, res = pcall(b[method], b, table.unpack(args))
		if ok then
			report(res)
			return if res == nil then true else res
		end
		warn("[SelectionBar] Build:" .. method .. " failed: " .. tostring(res))
	end
	if fallback then
		local res = fallback()
		report(res)
		return res
	end
	Toast.show(Theme.tokens.notices.not_implemented, "info", 2)
	return nil
end

local function groupAllowed(): boolean
	if #uids <= 1 then
		return true
	end
	local g = gate("multi_select")
	if g.locked then
		Toast.show(`{g.label}: {g.text}`, "info")
		return false
	end
	return true
end

local function selectionOp(op: string, extra: { [string]: any }?): any
	local payload: { [string]: any } = { op = op, uids = table.clone(uids) }
	for k, v in extra or {} do
		payload[k] = v
	end
	return SafeNet.invoke("SelectionOp", payload)
end

local function ok(res: any): boolean
	return res == true or (type(res) == "table" and res.ok ~= false)
end

local actions: { [string]: () -> () } = {}

function actions.move()
	if not groupAllowed() then
		return
	end
	via("moveSelected", {})
end

function actions.rotate()
	if not groupAllowed() then
		return
	end
	via("rotate", {}, function()
		return selectionOp("rotate", { rotation = 1 })
	end)
end

function actions.duplicate()
	if not groupAllowed() then
		return
	end
	local res = via("duplicateSelected", {}, function()
		return selectionOp("duplicate", { delta = { x = 2, y = 0, z = 2 } })
	end)
	if ok(res) then
		Fx.play("place", nil, { count = #uids })
	end
end

function actions.copy()
	if not groupAllowed() then
		return
	end
	local res = via("copy", {}, function()
		return selectionOp("copy")
	end)
	if ok(res) then
		refs.copied = true
		refs.buttons.paste:setEnabled(true)
		Toast.show(
			if #uids == 1 then "Copied! Tap Paste to drop a copy." else `Copied {#uids} items!`,
			"good",
			2
		)
	end
end

function actions.paste()
	local res = via("paste", {})
	if ok(res) then
		Fx.play("place", nil, { paste = true })
	elseif type(res) == "table" and res.reason == "empty" then
		Toast.show(Theme.tokens.notices.clipboard_empty, "info")
	end
end

function actions.delete()
	if not groupAllowed() then
		return
	end
	local function go()
		via("deleteSelected", {}, function()
			return selectionOp("remove")
		end)
	end
	if #uids > 3 then
		Modal.confirm(`Remove {#uids} items?`, "You can undo this.", "Remove", go)
	else
		go()
	end
end

function actions.recolor()
	if not groupAllowed() then
		return
	end
	Modal.open({
		title = if #uids == 1 then "Recolour item" else `Recolour {#uids} items`,
		build = function(content: Frame, close: () -> ())
			ColorSwatchGrid.new({
				colors = Theme.tokens.palette.curatedSwatches,
				parent = content,
				onPicked = function(hex)
					close()
					task.spawn(function()
						local b = build()
						local res
						if b and type(b.recolorSelection) == "function" then
							res = via("recolorSelection", { hex })
						elseif SafeNet.has("SelectionOp") then
							res = selectionOp("recolor", { color = hex })
							report(res)
						else
							res = via("recolorSelected", { nil, hex })
						end
						if ok(res) then
							Store.emit("recolor", hex)
							Util.call(registry.DecorTools, "pushRecentColor", hex)
						end
					end)
				end,
			})
		end,
		actions = { { text = "Cancel" } },
	})
end

function actions.replace()
	if not groupAllowed() then
		return
	end
	local inv = registry.Inventory
	local first = placed(uids[1])
	if inv == nil or type(inv.pick) ~= "function" then
		Toast.show(Theme.tokens.notices.not_implemented, "info", 2)
		return
	end
	local okI, items = pcall(Config.items)
	local def = okI and first and items[first.itemId]
	local n = #uids
	inv:pick(
		if n == 1 then "Replace with…" else `Replace {n} items with…`,
		if def then { category = def.category } else nil,
		function(itemId: string)
			local res = via("replaceSelected", { itemId }, function()
				local last
				for _, u in uids do
					last = SafeNet.invoke("ReplaceItem", { uid = u, itemId = itemId })
				end
				return last
			end)
			if ok(res) then
				Fx.play("place", nil, { replace = true })
				Toast.show("Swapped! Colours carried over where they fit.", "good", 2)
			end
		end
	)
end

function actions.style()
	if #uids >= 2 then
		local res = via("copyStyle", { uids[1], { table.unpack(uids, 2) } }, function()
			return SafeNet.invoke("CopyStyle", { fromUid = uids[1], toUids = { table.unpack(uids, 2) } })
		end)
		if ok(res) then
			Toast.show(`Copied the first item's look onto {#uids - 1} more.`, "good", 2)
		end
		return
	end
	local b = build()
	if b and type(b.setEyedropper) == "function" then
		local okE, on = Util.call(b, "isEyedropper")
		local turnOn = not (okE and on == true)
		local _, res = Util.call(b, "setEyedropper", turnOn)
		if type(res) == "table" and res.ok == false then
			report(res)
			return
		end
		if turnOn then
			Toast.show("Tap the item whose look you want to copy.", "info", 3)
		end
	else
		Toast.show("Select two or more items: the first lends its look to the rest.", "info", 3)
	end
end

function actions.match()
	local okR, room = Util.call(build(), "getRoom")
	local okI, items = pcall(Config.items)
	if not okR or type(room) ~= "table" or not okI then
		Toast.show(Theme.tokens.notices.no_room, "info", 2)
		return
	end
	local palette = MatchColors.roomPalette(room, items, 6)
	if #palette == 0 then
		Toast.show("Paint a wall or the floor first, then match to it.", "info", 2)
		return
	end
	local list = table.clone(uids)
	task.spawn(function()
		for _, u in list do
			local it = room.items and room.items[u]
			local def = it and items[it.itemId]
			if def then
				local colors = MatchColors.assign(def, palette, it.colors)
				for slot, hex in colors do
					if #list == 1 then
						via("recolorSelected", { slot, hex })
					else
						report(SafeNet.invoke("SetItemSlot", { uid = u, slot = slot, color = hex }))
						task.wait(0.12)
					end
				end
			end
		end
		Store.emit("recolor", palette[1])
		Toast.show("Matched to your room's colours.", "good", 2)
	end)
end

function actions.clear()
	via("clearSelection", {}, function()
		Util.call(build(), "cancel")
		return true
	end)
end

-- ------------------------------------------------------------------ fine mode

local function lockedNote(parent: Instance, g: any, order: number)
	local f = Util.create("Frame", {
		Name = "Locked_" .. g.id,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order,
		Parent = parent,
	})
	Theme.paint(f, "BackgroundColor3", "surfaceAlt")
	Style.corner(f, "medium")
	Util.padding(Theme.space("s"), Theme.space("m")).Parent = f
	Style.label(
		f,
		`{Theme.glyph("lock")}  {g.label}: {g.text}`,
		"caption",
		"inkSoft",
		1,
		{ TextXAlignment = Enum.TextXAlignment.Center }
	)
	return f
end

local function renderFine()
	fineMaid:clean()
	local card = refs.fineCard
	refs.fineHolder.Visible = fine and #uids > 0
	if not fine or #uids == 0 then
		return
	end
	local body = refs.fineBody
	local add = function(i: Instance)
		fineMaid:give(i)
	end
	if #uids > 1 then
		add(Style.label(body, "Fine tweaks work on one item at a time.", "body", "inkSoft", 1))
		return
	end
	local uid = uids[1]
	local p = placed(uid) or {}
	local cfg = selCfg()

	local rot = gate("free_rotate")
	add(Style.label(body, "Angle", "caption", "inkSoft", 1))
	-- The dial is drawn clockwise from 12 o'clock; world yaw (PlacedItem.angle)
	-- grows counter-clockwise seen from above, the same as rotation*90 and
	-- CFrame.Angles(0, rad, 0). Mirror between the two so turning the dial
	-- clockwise turns the item clockwise in a top-down view.
	local function toDial(worldDeg: number): number
		return (360 - math.floor(worldDeg + 0.5) % 360) % 360
	end
	local toWorld = toDial -- the mirror is its own inverse
	local startAngle = toDial(p.angle or ((p.rotation or 0) * 90))
	local dial = Dial.new({
		value = startAngle,
		step = cfg.angleStep,
		size = cfg.dialSize,
		layoutOrder = 2,
		parent = body,
		onChanged = function(deg, final)
			if final then
				local world = toWorld(deg)
				via("setAngle", { world }, function()
					return SafeNet.invoke("SetFineTransform", { uid = uid, angle = world })
				end)
			end
		end,
	})
	add(dial.instance)
	dial:setEnabled(not rot.locked)
	if rot.locked then
		add(lockedNote(body, rot, 3))
	end

	add(Style.label(body, "Nudge", "caption", "inkSoft", 4))
	local pad = Util.create("Frame", {
		Name = "NudgePad",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44 * 3 + 8),
		LayoutOrder = 5,
		Parent = body,
	})
	add(pad)
	local cur = { (p.fine and p.fine[1]) or 0, (p.fine and p.fine[2]) or 0 }
	local readout = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Text = "",
		Parent = pad,
	})
	Theme.text(readout, "caption", "inkSoft")
	local function showFine()
		readout.Text = `{cur[1]},{cur[2]}`
	end
	showFine()
	local arrows = {
		{ "▲", "Nudge back", 0, -1, 0.5, 0 },
		{ "▼", "Nudge forward", 0, 1, 0.5, 1 },
		{ "◀", "Nudge left", -1, 0, 0.5 - 0.3, 0.5 },
		{ "▶", "Nudge right", 1, 0, 0.5 + 0.3, 0.5 },
	}
	for _, a in arrows do
		local b = IconButton.new({
			glyph = a[1],
			label = a[2],
			size = 44,
			parent = pad,
			onActivated = function()
				local nextFine, changed = AngleDial.nudge(cur, a[3], a[4], cfg.nudgeRange)
				if not changed then
					Toast.show("That's as far as a nudge goes. Move it to go further.", "info", 2)
					return
				end
				cur = nextFine
				showFine()
				via("nudge", { a[3], a[4] }, function()
					return SafeNet.invoke(
						"SetFineTransform",
						{ uid = uid, fine = { dx = cur[1], dz = cur[2] } }
					)
				end)
			end,
		})
		b.instance.Position = UDim2.fromScale(a[5], a[6])
		b.instance.AnchorPoint = Vector2.new(0.5, a[6])
		b:setEnabled(not rot.locked)
	end
	if rot.locked then
		add(lockedNote(body, rot, 6))
	end

	local rs = gate("resize")
	local slider = Slider.new({
		label = "Size",
		min = cfg.scaleMin,
		max = cfg.scaleMax,
		step = cfg.scaleStep,
		value = p.scale or 1,
		format = AngleDial.scaleLabel,
		leftLabel = "Smaller",
		rightLabel = "Bigger",
		layoutOrder = 7,
		parent = body,
		onChanged = function(v, final)
			if final then
				local s = AngleDial.clampScale(v, cfg.scaleMin, cfg.scaleMax, cfg.scaleStep)
				via("setScale", { s }, function()
					return SafeNet.invoke("SetFineTransform", { uid = uid, scale = s })
				end)
			end
		end,
	})
	add(slider.instance)
	slider:setEnabled(not rs.locked)
	if rs.locked then
		add(lockedNote(body, rs, 8))
	end
	local _ = card
end

local function setFine(on: boolean)
	fine = on
	refs.buttons.fine:setSelected(on)
	Util.call(build(), "setFineMode", on)
	renderFine()
	if on and refs.fineHolder.Visible then
		Anim.open(refs.fineHolder)
	end
end

function actions.fine()
	if #uids > 1 then
		Toast.show("Fine tweaks work on one item at a time.", "info", 2)
		return
	end
	setFine(not fine)
end

-- ------------------------------------------------------------------ layout

-- Live palette size (snap points make it vary): height when docked at the
-- bottom, width when docked at the side.
local function paletteExtent(bp: any): number
	local okX, extent = Util.call(registry.Palette, "getExtent")
	if okX and type(extent) == "number" and extent > 0 then
		return extent
	end
	local okF, frame = Util.call(registry.Palette, "getFrame")
	if okF and frame and frame.Visible then
		local sz = frame.AbsoluteSize
		local v = if bp.paletteDock == "bottom" then sz.Y else sz.X
		if v > 0 then
			return v
		end
	end
	local okP, collapsed = pcall(function()
		local pal = registry.Palette
		return pal and pal.isCollapsed and pal:isCollapsed()
	end)
	return if okP and collapsed then bp.paletteCollapsedSize else bp.paletteSize
end

local function layout()
	if refs.root == nil then
		return
	end
	local bp = Root.breakpoint()
	local cam = workspace.CurrentCamera
	local size = Root.safeSize()
	local scr = {
		w = size.X,
		h = size.Y,
		dock = bp.paletteDock,
		paletteSize = paletteExtent(bp),
		top = Theme.tokens.layout.hudTopHeight + 60,
	}
	local tb = Theme.tokens.toolbar
	local gutter = tb.button + tb.margin
	local h = Theme.tap() + 28 + 16
	-- right gutter in both docks: the undo/redo column (Toolbar.aboveDock)
	local rect = Toolbar.aboveDock(tb, scr, h, gutter, gutter)
	-- compact (actions only) when a tall sheet leaves too little room under the HUD
	local compact = rect.y < Root.hudBottom() + 4
	if refs.head then
		refs.head.Visible = not compact
	end
	if compact then
		h = Theme.tap() + 16
		rect = Toolbar.aboveDock(tb, scr, h, gutter, gutter)
		if rect.y < Root.hudBottom() + 4 then
			-- still no room: a full sheet steps down to half (LayoutChanged re-runs us)
			local okS, snap = Util.call(registry.Palette, "getSnap")
			if okS and snap == "full" then
				Util.call(registry.Palette, "setSnap", "half")
				return
			end
		end
	end
	refs.root.Position = UDim2.fromOffset(rect.x, rect.y)
	refs.root.Size = UDim2.fromOffset(math.min(rect.w, 560), rect.h)
	refs.fineHolder.Position = UDim2.fromOffset(rect.x, rect.y - 8)
	refs.fineHolder.Size = UDim2.fromOffset(math.min(rect.w, 340), 0)
end

local function render()
	local active = #uids > 0 and Store.isBuildPhase() and not Store.isSpectator()
	if active and not refs.root.Visible then
		-- a full sheet leaves no room above it: drop to half first
		local okS, snap = Util.call(registry.Palette, "getSnap")
		if okS and snap == "full" then
			Util.call(registry.Palette, "setSnap", "half")
		end
		layout()
		Anim.open(refs.root)
	elseif not active then
		refs.root.Visible = false
	end
	if not active and fine then
		setFine(false)
	end
	Util.call(registry.CameraBar, "suppress", active)
	refs.count.Text = if #uids == 1 then "1 selected" else `{#uids} selected`
	local item = #uids == 1 and placed(uids[1])
	if item then
		local okI, items = pcall(Config.items)
		local def = okI and items[item.itemId]
		refs.count.Text = if def and def.name then def.name else Format.prettyId(item.itemId or "item")
	end
	local group = #uids > 1
	local multi = gate("multi_select")
	for _, id in { "move", "rotate", "duplicate", "copy", "delete", "recolor", "match", "replace" } do
		refs.buttons[id]:setEnabled(not group or not multi.locked)
	end
	refs.buttons.fine:setEnabled(not group)
	refs.lock.Visible = group and multi.locked
	refs.lock.Text = `{Theme.glyph("lock")} {multi.text}`
	if fine then
		renderFine()
	end
end

local function onSelection(sel: any)
	local prev = uids
	uids = readSelection(sel)
	local max = selCfg().maxGroup or 50
	if #uids > max then
		Toast.show(Format.template(Theme.tokens.notices.group_too_big, { max }), "warn")
	end
	if #prev ~= #uids and #uids > 0 then
		Anim.pop(refs.countPill)
	end
	render()
end

local BUTTONS = {
	{ "move", "✥", "Move" },
	{ "rotate", "⟳", "Rotate" },
	{ "duplicate", "⧉", "Duplicate" },
	{ "copy", "copy", "Copy" },
	{ "paste", "paste", "Paste" },
	{ "recolor", "palette", "Recolour all" },
	{ "match", "wand", "Match colours" },
	{ "style", "brush", "Copy style" },
	{ "replace", "swap", "Replace with…" },
	{ "delete", "trash", "Delete" },
	{ "fine", "target", "Fine" },
	{ "clear", "✕", "Done" },
}

local function buildUI()
	local layer = Root.layer("Panels")
	local holder, card = Style.card({
		name = "SelectionBar",
		elevation = "high",
		radius = "large",
		visible = false,
		parent = layer,
	})
	holder.SelectionGroup = true
	refs.root = holder
	Util.padding(6, Theme.space("s")).Parent = card
	Util.list(Enum.FillDirection.Vertical, 4).Parent = card

	local head = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 24),
		LayoutOrder = 1,
		Parent = card,
	})
	refs.head = head
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		head
	refs.countPill = Style.pill(head, "✓", "accent", 1)
	refs.count = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.new(1, -40, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 2,
		Parent = head,
	})
	Theme.text(refs.count, "label", "ink")
	refs.lock = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.fromOffset(0, 24),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		LayoutOrder = 3,
		Parent = head,
	})
	Theme.text(refs.lock, "caption", "inkSoft")

	local row = Util.create("ScrollingFrame", {
		Name = "Actions",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, Theme.tap() + 4),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = 2,
		SelectionGroup = true,
		Parent = card,
	})
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		row
	refs.buttons = {}
	for i, b in BUTTONS do
		refs.buttons[b[1]] = IconButton.new({
			glyph = b[2],
			label = b[3],
			style = if b[1] == "clear" then "primary" else nil,
			layoutOrder = i,
			parent = row,
			onActivated = actions[b[1]],
		})
	end

	-- fine card (anchored above the bar)
	local fh, fc = Style.card({
		name = "FineMode",
		elevation = "high",
		autoY = true,
		visible = false,
		anchor = Vector2.new(0, 1),
		parent = layer,
	})
	fh.SelectionGroup = true
	refs.fineHolder, refs.fineCard = fh, fc
	Util.padding(Theme.space("m")).Parent = fc
	Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = fc
	local title =
		Style.header(fc, "Fine mode", { icon = "target", subtitle = "Small, precise tweaks", order = 0 })
	local _ = title
	local body = Util.create("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = fc,
	})
	Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = body
	refs.fineBody = body
end

function SelectionBar:Init(reg: any)
	registry = reg
end

function SelectionBar:getSelection(): { number }
	return table.clone(uids)
end

function SelectionBar:Start()
	buildUI()
	layout()
	Store.PhaseChanged:connect(render)
	Store.RoleChanged:connect(render)
	Store.WalletChanged:connect(function()
		if #uids > 0 then
			render()
		end
	end)
	Root.BreakpointChanged:connect(layout)
	task.defer(function()
		Util.connect(build(), "SelectionChanged", onSelection)
		Util.connect(build(), "RoomChanged", function()
			if fine and #uids == 1 then
				-- keep dial/scale readouts in sync with server-confirmed values
				task.defer(renderFine)
			end
		end)
		Util.connect(registry.Palette, "CollapsedChanged", layout)
		Util.connect(registry.Palette, "LayoutChanged", layout)
		local okF, frame = Util.call(registry.Palette, "getFrame")
		if okF and frame then
			frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
		end
		-- eyedropper on/off (copy style) shows on the Copy style button
		Util.connect(build(), "ModeChanged", function(m: any)
			if type(m) == "table" and refs.buttons.style then
				refs.buttons.style:setSelected(m.eyedropper == true)
				if m.eyedropper == false and refs.eyedropperWasOn then
					Toast.show("Style copied!", "good", 1.5)
				end
				refs.eyedropperWasOn = m.eyedropper == true
			end
		end)
		local b = build()
		refs.buttons.paste:setEnabled(b ~= nil and type(b.paste) == "function")
	end)
	-- Gamepad fine-mode toggle belongs to Interaction (ButtonSelect -> Build:setFineMode).
end

return SelectionBar
