--!strict
--[[
	Studio — the painting studio: the full canvas toolbar shown in the
	palette's Draw tab (Palette:setMode("draw") mounts it).

	  Tools      brush, eraser, line, box, oval (outline / filled), fill,
	             spray, eyedropper, stamp   (data/ui.json studio.tools)
	  Brush      sizes 1 / 2 / 3 for brush, eraser, spray and line
	  Symmetry   off, left-right, up-down, four-way
	  History    undo / redo (client-side stroke history in DecorTools)
	  Colours    16 swatches of the current palette set + set picker
	             (data/decor.json canvas.paletteSets, CanvasSetPalette)
	  Stamps     browser modal: category tabs with counts, search, previews,
	             paged 24 at a time (Shared/UI/StampSearch)
	  Canvas     32 / 64 size toggle (perk mural_canvas), wall picker, clear
	  Hint       "two fingers move the camera" on touch, once per session

	DecorTools (Painting & Decor) methods tried in order, all guarded:
	  setTool(id)  setBrushSize(n)  setFilled(b)  setSymmetry(mode) (else
	  setMirror(mode ~= "none"))  undo() / redo()  setPaletteSet(id)
	  setCanvasSize(n)  setColor(i)  setStamp(id)  stamps()  palette()
	  enterCanvas(wall)  clearCanvas()  getState()  Changed(state)
	Missing methods degrade to a toast; the toolbar never errors.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any
local Tabs = require(UI:WaitForChild("Tabs")) :: any
local Toggle = require(UI:WaitForChild("Toggle")) :: any
local ColorSwatchGrid = require(UI:WaitForChild("ColorSwatchGrid")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local SearchBox = require(UI:WaitForChild("SearchBox")) :: any
local EmptyState = require(UI:WaitForChild("EmptyState")) :: any
local Root = require(UI:WaitForChild("Root")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local StampSearch = require(SharedUI:WaitForChild("StampSearch")) :: any
local Perks = require(SharedUI:WaitForChild("Perks")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any

local Studio = { Priority = 41 }

local registry: any = {}
local maid = Util.maid()
local state = {
	tool = "brush",
	size = 1,
	filled = false,
	symmetry = "none",
	color = 1,
	paletteSet = nil :: string?,
	canvasSize = 32,
	wall = 1,
	stampId = nil :: string?,
	hinted = false,
}
local refs: any = {}

local function tools(): any
	return registry.DecorTools
end

local function studioCfg(): any
	return Theme.tokens.studio
end

local function decorCanvas(): any
	local ok, d = pcall(Config.get, "decor")
	return if ok and type(d) == "table" then d.canvas else nil
end

local function reasonText(reason: string?): string
	local n = Theme.tokens.notices
	return n[reason or ""] or n.default
end

-- Tries each method name on DecorTools; returns (called, result).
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

local function wallCount(): number
	local ok, n = Util.call(registry.Palette, "wallCount")
	return if ok and type(n) == "number" then n else 4
end

local function paletteSets(): { any }
	local ok, list = callAny({ "paletteSets", "canvasPalettes" })
	if ok and type(list) == "table" and #list > 0 then
		return list
	end
	local c = decorCanvas()
	if c and type(c.paletteSets) == "table" then
		return c.paletteSets
	end
	return {}
end

local function currentColors(): { string }
	for _, s in paletteSets() do
		if s.id == state.paletteSet and type(s.colors) == "table" then
			return s.colors
		end
	end
	local ok, pal = callAny({ "palette" })
	if ok and type(pal) == "table" and #pal > 0 then
		return pal
	end
	local c = decorCanvas()
	if c and type(c.palette) == "table" then
		return c.palette
	end
	return Theme.tokens.palette.drawPaletteFallback
end

local function perkGate(id: string): any
	local ok, eco = pcall(Config.get, "economy")
	local perks = if ok and type(eco) == "table" then eco.perks else nil
	return Perks.gate(perks, id, Store.wallet and Store.wallet.level or 1, nil, Theme.tokens.perkLabels)
end

local function stampDefs(): { any }
	local okC, raw = pcall(Config.stamps)
	local defs = if okC and type(raw) == "table" then raw else {}
	local ok, list = callAny({ "stamps" })
	local out = {}
	if ok and type(list) == "table" then
		for _, s in list do
			local d = defs[s.id] or {}
			table.insert(out, {
				id = s.id,
				name = s.name or d.name,
				category = s.category or d.category,
				tags = s.tags or d.tags,
				rows = d.rows,
				key = d.key,
			})
		end
	else
		for id, d in defs do
			table.insert(out, {
				id = id,
				name = d.name,
				category = d.category,
				tags = d.tags,
				rows = d.rows,
				key = d.key,
			})
		end
	end
	return out
end

-- ------------------------------------------------------------------ actions

local function selectTool(id: string)
	state.tool = id
	local called = callAny({ "setTool" }, id)
	if not called then
		Toast.show("Drawing tools are still loading.", "info", 2)
	end
	if id == "rect" or id == "ellipse" then
		callAny({ "setFilled", "setShapeFilled" }, state.filled)
	end
	for tid, b in refs.toolButtons or {} do
		b:setSelected(tid == id)
	end
	if refs.sizeRow then
		refs.sizeRow.Visible = table.find(studioCfg().brushTools, id) ~= nil
	end
	if refs.fillRow then
		refs.fillRow.Visible = table.find(studioCfg().shapeTools, id) ~= nil
	end
	if id == "stamp" and state.stampId == nil then
		Studio:openStamps()
	end
end

local function setSize(n: number)
	state.size = n
	callAny({ "setBrushSize", "setBrush", "setSize" }, n)
	for s, b in refs.sizeButtons or {} do
		b:setSelected(s == n)
	end
end

local function setSymmetry(id: string)
	state.symmetry = id
	local called = callAny({ "setSymmetry" }, id)
	if not called then
		callAny({ "setMirror" }, id ~= "none")
	end
	for sid, b in refs.symButtons or {} do
		b:setSelected(sid == id)
	end
end

local function setColor(i: number)
	state.color = i
	callAny({ "setColor" }, i)
end

local function setPaletteSet(id: string)
	state.paletteSet = id
	local d = tools()
	local called = d ~= nil and type(d.setPaletteSet) == "function"
	if called then
		local okP, ok, reason = pcall(d.setPaletteSet, d, id)
		if okP and ok == false then
			Toast.show(reasonText(reason), "warn")
		end
	else
		task.spawn(function()
			local res = SafeNet.invoke("CanvasSetPalette", { wallIndex = state.wall, palette = id })
			if type(res) == "table" and res.ok == false and res.reason ~= "unavailable" then
				Toast.show(reasonText(res.reason), "warn")
			end
		end)
	end
	if refs.swatches then
		local colors = currentColors()
		refs.swatches:setColors(colors)
		refs.swatches:setSelected(colors[state.color])
	end
	for sid, b in refs.setButtons or {} do
		b:setSelected(sid == id)
	end
end

local function setCanvasSize(n: number)
	if n > 32 then
		local g = perkGate("mural_canvas")
		if g.locked then
			Toast.show(`{g.label}: {g.text}`, "info")
			for s, b in refs.canvasButtons or {} do
				b:setSelected(s == state.canvasSize)
			end
			return
		end
	end
	local d = tools()
	if not (d and type(d.setCanvasSize) == "function") then
		Toast.show(Theme.tokens.notices.not_implemented, "info", 2)
		return
	end
	local okC, ok, reason = pcall(d.setCanvasSize, d, n)
	if not okC or ok == false then
		local g = perkGate("mural_canvas")
		Toast.show(if n > 32 and g.locked then `{g.label}: {g.text}` else reasonText(reason), "warn")
		for s, b in refs.canvasButtons or {} do
			b:setSelected(s == state.canvasSize)
		end
		return
	end
	state.canvasSize = n
	for s, b in refs.canvasButtons or {} do
		b:setSelected(s == n)
	end
end

local function enterWall(i: number)
	state.wall = i
	local d = tools()
	if d and type(d.enterCanvas) == "function" then
		local okE, ok, reason = pcall(d.enterCanvas, d, i)
		if okE and ok == false then
			Toast.show(reasonText(reason), "warn")
		end
	end
	for k, b in refs.wallButtons or {} do
		b:setSelected(k == i)
	end
end

local function twoFingerHint()
	if state.hinted or not UserInputService.TouchEnabled then
		return
	end
	state.hinted = true
	local layer = Root.layer("Overlay")
	local holder, card = Style.card({
		name = "TwoFingerHint",
		elevation = "high",
		size = UDim2.new(1, -48, 0, 0),
		autoY = true,
		position = UDim2.new(0.5, 0, 0, Theme.tokens.layout.hudTopHeight + 70),
		anchor = Vector2.new(0.5, 0),
		color = "ink",
		gradient = false,
		parent = layer,
	})
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(360, math.huge), Parent = holder })
	Util.padding(Theme.space("m"), Theme.space("l")).Parent = card
	Util.list(
		Enum.FillDirection.Horizontal,
		Theme.space("m"),
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	).Parent =
		card
	local icon = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "✌",
		Size = UDim2.fromOffset(40, 40),
		LayoutOrder = 1,
		Parent = card,
	})
	Theme.text(icon, "heading", "inkInverse")
	Style.label(card, "One finger paints. Use two fingers to move the camera.", "body", "inkInverse", 2, {
		Size = UDim2.new(1, -56, 0, 0),
	})
	Anim.open(holder)
	if not Theme.reducedMotion() then
		-- gentle wiggle so the hint is noticed
		local s = holder:FindFirstChildOfClass("UIScale")
		if s then
			task.delay(0.4, function()
				Anim.pop(holder)
			end)
		end
	end
	task.delay(studioCfg().twoFingerHintSeconds or 5, function()
		Anim.close(holder, function()
			holder:Destroy()
		end)
	end)
end

-- ------------------------------------------------------------------ stamps

local function stampPreview(parent: Instance, stamp: any, colors: { string }, px: number)
	local cells = studioCfg().stampPreviewCells or 8
	local grid = StampSearch.preview(stamp, cells)
	local box = Util.create("Frame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(px, px),
		Parent = parent,
	})
	local cell = px / cells
	for y = 1, cells do
		local x = 1
		while x <= cells do
			local v = grid[y][x]
			if v > 0 then
				-- merge horizontal runs to keep the instance count low
				local run = 1
				while x + run <= cells and grid[y][x + run] == v do
					run += 1
				end
				Util.create("Frame", {
					BorderSizePixel = 0,
					BackgroundColor3 = Theme.rgb(colors[v] or "#000000"),
					Size = UDim2.fromOffset(math.ceil(cell * run), math.ceil(cell)),
					Position = UDim2.fromOffset(math.floor((x - 1) * cell), math.floor((y - 1) * cell)),
					Parent = box,
				})
				x += run
			else
				x += 1
			end
		end
	end
	return box
end

function Studio:openStamps()
	local all = stampDefs()
	local cats = studioCfg().stampCategories or {}
	local counts = StampSearch.counts(all, cats)
	local colors = currentColors()
	local page = studioCfg().stampPageSize or 24
	local query, category, shown = "", "all", page
	Modal.open({
		title = "⭐ Stamps",
		width = 520,
		build = function(content: Frame, close: () -> ())
			SearchBox.new({
				placeholder = `Search {#all} stamps`,
				layoutOrder = 1,
				parent = content,
				onChanged = function(t)
					query = t
					shown = page
					refs.renderStamps()
				end,
			})
			local tabList = {}
			for _, c in cats do
				local n = counts[c.id] or 0
				if c.id == "all" or n > 0 then
					table.insert(tabList, { id = c.id, label = `{c.label} {n}`, icon = c.icon })
				end
			end
			if (counts.other or 0) > 0 then
				table.insert(tabList, { id = "other", label = `More {counts.other}`, icon = "🎲" })
			end
			Tabs.new({
				tabs = tabList,
				selected = "all",
				height = 44,
				layoutOrder = 2,
				parent = content,
				onChanged = function(id)
					category = id
					shown = page
					refs.renderStamps()
				end,
			})
			local scroller = Util.create("ScrollingFrame", {
				Name = "StampGrid",
				BackgroundTransparency = 1,
				BorderSizePixel = 0,
				Size = UDim2.new(1, 0, 0, 280),
				CanvasSize = UDim2.new(),
				AutomaticCanvasSize = Enum.AutomaticSize.Y,
				ScrollingDirection = Enum.ScrollingDirection.Y,
				ScrollBarThickness = 4,
				LayoutOrder = 3,
				SelectionGroup = true,
				Parent = content,
			})
			Util.create("UIGridLayout", {
				CellSize = UDim2.fromOffset(76, 92),
				CellPadding = UDim2.fromOffset(8, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
				Parent = scroller,
			})
			Util.padding(4).Parent = scroller
			local gridMaid = Util.maid()
			function refs.renderStamps()
				gridMaid:clean()
				scroller.CanvasPosition = Vector2.zero
				local results = StampSearch.search(all, query, category, cats)
				if #results == 0 then
					local holder = Util.create("Frame", {
						BackgroundTransparency = 1,
						Size = UDim2.fromScale(1, 1),
						Parent = scroller,
					})
					gridMaid:give(holder)
					local grid = scroller:FindFirstChildOfClass("UIGridLayout")
					if grid then
						grid.CellSize = UDim2.new(1, -8, 0, 200)
					end
					EmptyState.new(if query ~= "" then "search" else "stamps", { parent = holder })
					return
				end
				local grid = scroller:FindFirstChildOfClass("UIGridLayout")
				if grid then
					grid.CellSize = UDim2.fromOffset(76, 92)
				end
				for i, s in results do
					if i > shown then
						break
					end
					local card = Util.create("TextButton", {
						Name = "Stamp_" .. s.id,
						Text = "",
						AutoButtonColor = false,
						LayoutOrder = i,
						SelectionImageObject = Theme.selectionRing(),
						Parent = scroller,
					})
					gridMaid:give(card)
					Theme.paint(
						card,
						"BackgroundColor3",
						if s.id == state.stampId then "accentSoft" else "surfaceAlt"
					)
					Style.corner(card, "medium")
					Style.stroke(card, if s.id == state.stampId then "accent" else "stroke")
					Anim.bindPress(card)
					local pv = stampPreview(card, s, colors, 48)
					pv.Position = UDim2.new(0.5, 0, 0, 8)
					pv.AnchorPoint = Vector2.new(0.5, 0)
					local name = Util.create("TextLabel", {
						BackgroundTransparency = 1,
						Text = s.name or Format.prettyId(s.id),
						TextTruncate = Enum.TextTruncate.AtEnd,
						Size = UDim2.new(1, -8, 0, 28),
						Position = UDim2.new(0.5, 0, 1, -30),
						AnchorPoint = Vector2.new(0.5, 0),
						Parent = card,
					})
					Theme.text(name, "caption", "ink")
					card.Activated:Connect(function()
						state.stampId = s.id
						state.tool = "stamp"
						callAny({ "setStamp" }, s.id)
						callAny({ "setTool" }, "stamp")
						for tid, b in refs.toolButtons or {} do
							b:setSelected(tid == "stamp")
						end
						close()
						Toast.show(
							`{s.name or Format.prettyId(s.id)} ready: tap the wall to stamp.`,
							"good",
							2
						)
					end)
				end
				if #results > shown then
					local more = Button.new({
						text = `Show more ({#results - shown})`,
						role = "caption",
						height = 44,
						width = UDim.new(1, 0),
						layoutOrder = shown + 1,
						parent = scroller,
						onActivated = function()
							shown += page
							refs.renderStamps()
						end,
					})
					gridMaid:give(more.instance)
				end
			end
			refs.renderStamps()
		end,
		actions = { { text = "Close" } },
	})
end

-- ------------------------------------------------------------------ mount

local function section(parent: Instance, text: string, order: number)
	local l = Style.label(parent, text, "caption", "inkSoft", order)
	maid:give(l)
	return l
end

local function hRow(parent: Instance, order: number, height: number?): ScrollingFrame
	local s = Util.create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, (height or 64) + 4),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = order,
		SelectionGroup = true,
		Parent = parent,
	})
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		s
	maid:give(s)
	return s
end

local function refreshHistory()
	if refs.undo then
		local okU, canU = Util.call(tools(), "canUndoStroke")
		local okR, canR = Util.call(tools(), "canRedoStroke")
		refs.undo:setEnabled(not okU or canU ~= false)
		refs.redo:setEnabled(not okR or canR ~= false)
	end
end

-- Builds the studio into `view` (the palette's Draw scroller). Idempotent.
function Studio:mount(view: Instance)
	maid:clean()
	refs = {}
	local cfg = studioCfg()
	local d = tools()
	local okS, st = Util.call(d, "getState")
	if okS and type(st) == "table" then
		state.tool = st.tool or state.tool
		state.color = st.color or state.color
		state.stampId = st.stampId or state.stampId
		state.size = st.brushSize or st.size or state.size
		state.symmetry = st.symmetry or (if st.mirror then "horizontal" else state.symmetry)
		state.paletteSet = st.paletteId or st.paletteSet or state.paletteSet
		state.canvasSize = st.canvasSize or state.canvasSize
		if type(st.filled) == "boolean" then
			state.filled = st.filled
		end
	end
	if state.paletteSet == nil then
		local c = decorCanvas()
		state.paletteSet = c and c.defaultPalette or nil
	end

	-- history + utility strip
	local top = hRow(view, 1, 48)
	local function util(order: number, glyph: string, label: string, fn: () -> ()): any
		return IconButton.new({
			glyph = glyph,
			label = label,
			layoutOrder = order,
			parent = top,
			onActivated = fn,
		})
	end
	refs.undo = util(1, "↶", "Undo stroke", function()
		if not callAny({ "undoStroke", "undo" }) then
			Toast.show(Theme.tokens.notices.not_implemented, "info", 2)
		end
		refreshHistory()
	end)
	refs.redo = util(2, "↷", "Redo stroke", function()
		if not callAny({ "redoStroke", "redo" }) then
			Toast.show(Theme.tokens.notices.not_implemented, "info", 2)
		end
		refreshHistory()
	end)
	util(3, "⭐", "Stamps", function()
		Studio:openStamps()
	end)
	util(4, "🧹", "Clear wall", function()
		Modal.confirm(
			"Clear this wall?",
			"This erases the drawing on this wall. You can undo it.",
			"Clear",
			function()
				local ok = callAny({ "clearCanvas" })
				if not ok then
					SafeNet.send("CanvasOp", { wallIndex = state.wall, op = "clear" })
				end
			end
		)
	end)

	-- tools
	section(view, "Tools", 2)
	local toolRow = hRow(view, 3, 64)
	refs.toolButtons = {}
	for i, t in cfg.tools do
		refs.toolButtons[t.id] = IconButton.new({
			glyph = t.icon,
			label = t.label,
			showLabel = true,
			layoutOrder = i,
			parent = toolRow,
			onActivated = function()
				selectTool(t.id)
			end,
		})
	end

	-- brush size (brush-like tools) / filled (shapes)
	local sizeRow = hRow(view, 4, 48)
	refs.sizeRow = sizeRow
	refs.sizeButtons = {}
	for i, n in cfg.brushSizes do
		refs.sizeButtons[n] = Button.new({
			text = `Size {n}`,
			icon = string.rep("●", n),
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = sizeRow,
			onActivated = function()
				setSize(n)
			end,
		})
	end
	local fillRow = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, Theme.tap()),
		LayoutOrder = 5,
		Parent = view,
	})
	maid:give(fillRow)
	refs.fillRow = fillRow
	Toggle.new({
		label = "Filled shapes",
		value = state.filled,
		parent = fillRow,
		onChanged = function(v)
			state.filled = v
			callAny({ "setFilled", "setShapeFilled" }, v)
		end,
	})

	-- symmetry
	section(view, "Symmetry", 6)
	local symRow = hRow(view, 7, 64)
	refs.symButtons = {}
	for i, s in cfg.symmetry do
		refs.symButtons[s.id] = IconButton.new({
			glyph = s.icon,
			label = s.label,
			showLabel = true,
			layoutOrder = i,
			parent = symRow,
			onActivated = function()
				setSymmetry(s.id)
			end,
		})
	end

	-- colours + palette sets
	local colors = currentColors()
	refs.swatches = ColorSwatchGrid.new({
		title = "Colours",
		colors = colors,
		selected = colors[state.color],
		layoutOrder = 8,
		parent = view,
		onPicked = function(hex)
			local cur = currentColors()
			setColor(table.find(cur, hex) or 1)
		end,
	})
	maid:give(refs.swatches.instance)
	local sets = paletteSets()
	if #sets > 1 then
		section(view, "Palette sets", 9)
		local setRow = hRow(view, 10, 52)
		refs.setButtons = {}
		for i, s in sets do
			local b = Button.new({
				text = s.name or Format.prettyId(s.id),
				role = "caption",
				height = 48,
				layoutOrder = i,
				parent = setRow,
				onActivated = function()
					setPaletteSet(s.id)
				end,
			})
			-- tiny colour strip so sets are recognisable at a glance
			local strip = Util.create("Frame", {
				Name = "Strip",
				BackgroundTransparency = 1,
				Size = UDim2.fromOffset(40, 10),
				LayoutOrder = 3,
				Parent = b.instance,
			})
			Util.list(Enum.FillDirection.Horizontal, 0).Parent = strip
			for k = 1, math.min(5, #(s.colors or {})) do
				local c = Util.create("Frame", {
					BorderSizePixel = 0,
					BackgroundColor3 = Theme.rgb(s.colors[k + 1] or s.colors[k]),
					Size = UDim2.fromOffset(8, 10),
					LayoutOrder = k,
					Parent = strip,
				})
				local _ = c
			end
			refs.setButtons[s.id] = b
		end
	end

	-- canvas size + wall
	section(view, "Canvas", 11)
	local canvasRow = hRow(view, 12, 48)
	refs.canvasButtons = {}
	local sizes = (decorCanvas() and decorCanvas().sizes) or cfg.canvasSizes
	local mural = perkGate("mural_canvas")
	for i, n in sizes do
		local locked = n > 32 and mural.locked
		refs.canvasButtons[n] = Button.new({
			text = if locked then `{n}×{n}  {Theme.glyph("lock")} {mural.short}` else `{n}×{n}`,
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = canvasRow,
			onActivated = function()
				setCanvasSize(n)
			end,
		})
	end
	if mural.locked then
		maid:give(
			Style.label(view, `{Theme.glyph("lock")} {mural.label}: {mural.text}`, "caption", "inkSoft", 13)
		)
	end
	local wallRow = hRow(view, 14, 44)
	refs.wallButtons = {}
	for i = 1, wallCount() do
		refs.wallButtons[i] = Button.new({
			text = `Wall {i}`,
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = wallRow,
			onActivated = function()
				enterWall(i)
			end,
		})
	end

	-- reflect current state
	for tid, b in refs.toolButtons do
		b:setSelected(tid == state.tool)
	end
	for s, b in refs.sizeButtons do
		b:setSelected(s == state.size)
	end
	for sid, b in refs.symButtons do
		b:setSelected(sid == state.symmetry)
	end
	for sid, b in refs.setButtons or {} do
		b:setSelected(sid == state.paletteSet)
	end
	for s, b in refs.canvasButtons do
		b:setSelected(s == state.canvasSize)
	end
	for k, b in refs.wallButtons do
		b:setSelected(k == state.wall)
	end
	sizeRow.Visible = table.find(cfg.brushTools, state.tool) ~= nil
	fillRow.Visible = table.find(cfg.shapeTools, state.tool) ~= nil
end

-- Palette calls these when the Draw tab opens / closes.
function Studio:onEnter(wall: number?)
	if wall then
		state.wall = wall
	end
	enterWall(state.wall)
	callAny({ "setTool" }, state.tool)
	callAny({ "setColor" }, state.color)
	twoFingerHint()
end

function Studio:onExit()
	callAny({ "exit" })
end

function Studio:getWall(): number
	return state.wall
end

function Studio:Init(reg: any)
	registry = reg
end

-- DecorTools:setPerks is a UI hint (server decides); keep it in step with the level.
local function pushPerks()
	local d = tools()
	if d and type(d.setPerks) == "function" then
		Util.call(d, "setPerks", {
			mural_canvas = not perkGate("mural_canvas").locked,
			light_anim = not perkGate("light_anim").locked,
		})
	end
end

function Studio:Start()
	pushPerks()
	Store.WalletChanged:connect(pushPerks)
	Util.connect(tools(), "CanvasChanged", refreshHistory)
	task.defer(function()
		-- eyedropper and server corrections flow back through Changed
		Util.connect(tools(), "Changed", function(st: any)
			if type(st) ~= "table" then
				return
			end
			if type(st.color) == "number" and st.color ~= state.color then
				state.color = st.color
				if refs.swatches then
					refs.swatches:setSelected(currentColors()[st.color])
				end
			end
			if type(st.tool) == "string" and st.tool ~= state.tool and refs.toolButtons then
				state.tool = st.tool
				for tid, b in refs.toolButtons do
					b:setSelected(tid == st.tool)
				end
			end
		end)
	end)
end

return Studio
