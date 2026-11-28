--!strict
--[[
	Palette — the collapsible build palette (brief §7–9, §17).

	Portrait: docked at the bottom, at most ~1/3 of the screen, collapsing to
	a 64 px bar. Landscape: docked on the right as a side panel. The room
	always stays visible.

	Modes (header tabs): Items | Room (walls & floor) | Mood (ambient) | Draw
	  Items   search, Favourites, Recents, 12 category tabs, card grid.
	          Tapping a card calls Build:selectItem(id) (Build owns the ghost).
	  Context shown when Build reports a selected placed item: rotate, move,
	          duplicate, delete, per-slot colour (curated + recent swatches),
	          material / wood choice, and light controls for lights
	          (colour, warm<->cool, intensity, range).
	  Room    per-wall paint, wallpaper pattern/colour/scale, wainscoting,
	          baseboard, crown molding; floor style/colour/wood.
	  Mood    mood presets + time of day (SetAmbient).
	  Draw    the painting studio (Studio controller mounts its full canvas
	          toolbar here; the old compact toolbar is the fallback).
	Wave 2: Room view adds wall styles (accent, two-tone, ombré, stencil), the
	new patterns, floor patterns + inlay borders and a Pipe kit button
	(PipeKit controller); light items get FX (anim + speed, perk light_anim).
	Palette.CollapsedChanged(collapsed), Palette:isCollapsed(), Palette:wallCount().
	Wave 3: the Items tab hosts the Inventory controller; the sheet has peek /
	half / full snap points (drag the header grabber, or the ▲▼ button cycles
	them: also the gamepad path). Palette:setSnap(s), Palette:getSnap(),
	Palette:getFrame(). Room view adds Windows (style, glass, frame, tint,
	treatment) and the item context adds slot prints (patterns).
	Floating column (thumb side): undo, redo, rotate room view, room name.
	Gamepad: Y (via Input/Build.RadialRequested) opens the radial menu;
	View/Select button jumps into the palette. LB/RB stay with Input (view turn).

	Integration (Build.luau's documented API; every call guarded):
	  Build:selectItem(id)  Build:select(uid?)  Build:cancel()  Build:getRoom()
	  Build:rotate()  Build:moveSelected()  Build:duplicateSelected()  Build:deleteSelected()
	  Build:recolorSelected(slot, color?, material?)  Build:undo()  Build:redo()  Build:rotateView(dir)
	  Build.SelectionChanged(sel)  sel.kind == "item" opens the context panel
	  Build.RadialRequested(uid?)  Input's gamepad Y; opens the radial menu (stick picks, A acts, B closes)
	  -> each falls back to the base remote when Build lacks it.
	  DecorTools (src/client/controllers/DecorTools.luau, real API):
	  :enterCanvas(wallIndex) :exit() :setTool(name) :setColor(i) :setMirror(b)
	  :setStamp(id) :clearCanvas() :palette() :stamps()
	  :setLight(uid, s) :setWallFinish(i, f) :setFloorFinish(f) :setAmbient(a)
	  :applyPreset(name) :pushRecentColor(hex)
	  -> lights/finishes/ambient go through DecorTools, else the base remote.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any
local Tabs = require(UI:WaitForChild("Tabs")) :: any
local Slider = require(UI:WaitForChild("Slider")) :: any
local Toggle = require(UI:WaitForChild("Toggle")) :: any
local ColorSwatchGrid = require(UI:WaitForChild("ColorSwatchGrid")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local PaletteModel = require(SharedUI:WaitForChild("PaletteModel")) :: any
local Recents = require(SharedUI:WaitForChild("Recents")) :: any
local ColorUI = require(SharedUI:WaitForChild("Color")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any
local Radial = require(SharedUI:WaitForChild("Radial")) :: any

local Palette = { Priority = 40 }
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Perks = require(SharedUI:WaitForChild("Perks")) :: any
local Sheet = require(SharedUI:WaitForChild("Inventory"):WaitForChild("Sheet")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local Icon = require(UI:WaitForChild("Icon")) :: any
local EmptyState = require(UI:WaitForChild("EmptyState")) :: any
Palette.CollapsedChanged = Signal.new()
Palette.LayoutChanged = Signal.new() -- (dock, extent px): fired with the TARGET size, before any tween ends

local registry: any = {}
local refs: any = {}
local floatHidden: { [string]: boolean } = {} -- reasons the floating tools step aside
local state = {
	mode = "items",
	tab = "seating",
	query = "",
	collapsed = false,
	snap = "half", -- wave 3 bottom sheet: "peek" | "half" | "full"
	selectedUid = nil :: number?,
	slot = nil :: string?,
	lastCatalogId = nil :: string?,
	wall = 0, -- 0 = all walls
	roomPart = "walls",
	drawTool = "brush",
	drawColor = 1,
	drawMirror = false,
	drawWall = 1,
}
local gridMaid = Util.maid()
local contextMaid = Util.maid()
local roomMaid = Util.maid()

-- ------------------------------------------------------------------ deps

local function tokens(): any
	return Theme.tokens
end

local function build(): any
	return registry.Build
end

local function decorTools(): any
	return registry.DecorTools
end

-- Calls DecorTools:<method>(...) and surfaces a failed OpResult; else runs fallback.
local reasonText: (string?) -> string
local function viaDecor(method: string, args: { any }, fallback: (() -> any)?): any
	local d = decorTools()
	if d and type(d[method]) == "function" then
		local ok, res = pcall(d[method], d, table.unpack(args))
		if ok then
			if type(res) == "table" and res.ok == false then
				Cues.play("error")
				Toast.show(reasonText(res.reason), "warn")
			end
			return res
		end
		warn("[Palette] DecorTools:" .. method .. " failed: " .. tostring(res))
	end
	if fallback then
		return fallback()
	end
	return nil
end

local catalog: any = false -- false = not tried yet
local function getCatalog(): any
	if catalog ~= false then
		return catalog
	end
	catalog = nil
	local node = Shared:FindFirstChild("Catalog")
	local mod = nil
	if node and node:IsA("ModuleScript") then
		mod = Util.tryRequire(node)
	elseif node then
		mod = Util.tryRequire(node:FindFirstChild("Catalog")) or Util.tryRequire(node:FindFirstChild("Index"))
	end
	if mod and type(mod.new) == "function" then
		local ok, c = pcall(mod.new, Config.items())
		if ok then
			catalog = c
		end
	end
	return catalog
end

local builderMod: any = false
local function getBuilder(): any
	if builderMod ~= false then
		return builderMod
	end
	local node = Shared:FindFirstChild("Catalog")
	builderMod = node and Util.tryRequire(node:FindFirstChild("Builder")) or nil
	return builderMod
end

local function allItems(): { [string]: any }
	local ok, items = pcall(Config.items)
	return if ok and type(items) == "table" then items else {}
end

local function defOf(id: string): any
	local c = getCatalog()
	if c and type(c.get) == "function" then
		local ok, d = pcall(c.get, c, id)
		if ok and d then
			return d
		end
	end
	return allItems()[id]
end

local function limits(): any
	local ok, l = pcall(Config.get, "limits")
	return if ok then l else {}
end

local function decorCfg(): any
	local ok, d = pcall(Config.get, "decor")
	return if ok then d else nil
end

local function room(): any
	local ok, r = Util.call(build(), "getRoom")
	if ok and type(r) == "table" then
		return r
	end
	return Store.room
end

local function placed(uid: number?): any
	local r = room()
	if not r or not uid or type(r.items) ~= "table" then
		return nil
	end
	return r.items[uid] or r.items[tostring(uid)]
end

function reasonText(reason: string?): string
	local n = tokens().notices
	return n[reason or ""]
		or ("That didn't work" .. (if reason then ` ({Format.prettyId(reason)})` else "") .. ".")
end

local function remote(name: string, payload: any): any
	local res = SafeNet.invoke(name, payload)
	if type(res) == "table" and res.ok == false then
		Cues.play("error")
		Toast.show(reasonText(res.reason), "warn")
	end
	return res
end

-- Prefer the Build controller (keeps its optimistic mirror right), else the remote.
local function viaBuild(method: string, args: { any }, fallback: (() -> any)?): any
	local b = build()
	if b and type(b[method]) == "function" then
		local ok, res = pcall(b[method], b, table.unpack(args))
		if ok then
			return res
		end
		warn("[Palette] Build:" .. method .. " failed: " .. tostring(res))
	end
	if fallback then
		return fallback()
	end
	return nil
end

-- ------------------------------------------------------------------ actions

local function selectCatalogItem(id: string)
	local def = defOf(id)
	if not def then
		return
	end
	Store.profile.recents = Recents.push(Store.profile.recents, id, tokens().palette.recentsMax)
	state.lastCatalogId = id
	local ok = Util.call(build(), "selectItem", id)
	if not ok then
		Toast.show("Building tools are still loading. Try again in a moment.", "info")
	end
	Store.emit("catalogSelected", id)
	if refs.favStrip then
		refs.favStrip.Visible = true
		refs.favLabel.Text = def.name or Format.prettyId(id)
		refs.favBtn:setSelected(Recents.has(Store.profile.favorites, id))
	end
	-- portrait phones: tuck the palette away so the room is free for placing
	if Root.breakpoint().paletteDock == "bottom" then
		Palette:setCollapsed(true)
	end
end

local function toggleFavorite()
	local id = state.lastCatalogId
	if not id then
		return
	end
	local list, ok = Recents.toggle(Store.profile.favorites, id, tokens().palette.favoritesMax)
	if not ok then
		Toast.show("Your favourites are full. Remove one first.", "warn")
		return
	end
	Store.profile.favorites = list
	local on = Recents.has(list, id)
	refs.favBtn:setSelected(on)
	task.spawn(remote, "SetFavourite", { itemId = id, on = on })
	if state.tab == "favorites" then
		Palette:refreshGrid()
	end
end

local function rememberColor(hex: string)
	Store.profile.swatches = Recents.pushColor(Store.profile.swatches, hex, tokens().palette.recentColorsMax)
	task.spawn(SafeNet.invoke, "AddSwatch", { color = string.upper(hex) })
	Util.call(decorTools(), "pushRecentColor", string.upper(hex))
end

local function ensureSelected(uid: number)
	if state.selectedUid ~= uid then
		Util.call(build(), "select", uid)
	end
end

local function rotateItem(uid: number)
	ensureSelected(uid)
	viaBuild("rotate", {}, function()
		local p = placed(uid)
		if not p then
			return nil
		end
		return remote("MoveItem", {
			uid = uid,
			surface = p.surface,
			cell = p.cell,
			rotation = ((p.rotation or 0) + 1) % 4,
			wallIndex = p.wallIndex,
			parentUid = p.parentUid,
			mountPoint = p.mountPoint,
		})
	end)
end

local function moveItem(uid: number)
	ensureSelected(uid)
	viaBuild("moveSelected", {}, function()
		Toast.show("Drag the item to move it.", "info")
		return nil
	end)
	if Root.breakpoint().paletteDock == "bottom" then
		Palette:setCollapsed(true)
	end
end

local function duplicateItem(uid: number)
	ensureSelected(uid)
	viaBuild("duplicateSelected", {}, function()
		local p = placed(uid)
		if not p then
			return nil
		end
		local def = defOf(p.itemId)
		local step = if def and def.footprint then math.max(1, math.ceil(def.footprint[1] / 0.5)) else 2
		return remote("DuplicateItem", {
			uid = uid,
			cell = { x = p.cell.x + step, y = p.cell.y, z = p.cell.z },
			rotation = p.rotation or 0,
		})
	end)
end

local function removeItem(uid: number)
	ensureSelected(uid)
	viaBuild("deleteSelected", {}, function()
		return remote("RemoveItem", { uid = uid })
	end)
	Palette:showContext(nil)
end

local function undo()
	viaBuild("undo", {}, function()
		return remote("Undo", {})
	end)
end

local function redo()
	viaBuild("redo", {}, function()
		return remote("Redo", {})
	end)
end

local function rotateView()
	local done = viaBuild("rotateView", { 1 }, function()
		local ok = Util.call(registry.Input, "rotateView", 1)
		if not ok then
			Toast.show(tokens().notices.not_implemented, "info")
		end
		return ok
	end)
	return done
end

local function setSlot(uid: number, slot: string, color: string?, material: any?)
	ensureSelected(uid)
	local res = viaBuild("recolorSelected", { slot, color, material }, function()
		return remote("SetItemSlot", { uid = uid, slot = slot, color = color, material = material })
	end)
	if color then
		rememberColor(color)
	end
	if res == nil or (type(res) == "table" and res.ok ~= false) or res == true then
		Store.emit("tutorial", "recolor")
	end
end

local lightPending: any = nil
local function setLight(uid: number, settings: any)
	lightPending = settings
	task.delay(0.15, function()
		if lightPending ~= settings then
			return -- a newer value superseded this one
		end
		lightPending = nil
		local l = limits()
		local b = l.lightBrightness or { 0, 5 }
		local r = l.lightRange or { 2, 30 }
		local payload = {
			uid = uid,
			color = settings.color,
			brightness = math.clamp(settings.brightness, b[1], b[2]),
			range = math.clamp(settings.range, r[1], r[2]),
		}
		viaDecor("setLight", { uid, payload }, function()
			return remote("SetLight", payload)
		end)
		Store.emit("tutorial", "light")
	end)
end

local function temperatureHex(t: number): string
	local d = decorCfg()
	local stops = d and d.lighting and d.lighting.temperatureStops
	local node = Shared:FindFirstChild("Decor")
	local L = node and Util.tryRequire(node:FindFirstChild("Lighting"))
	if L and stops and type(L.temperatureToHex) == "function" then
		local ok, hex = pcall(L.temperatureToHex, t, stops)
		if ok and ColorUI.isHex(hex) then
			return hex
		end
	end
	return ColorUI.temperature(t, tokens().palette.warmColor, tokens().palette.coolColor)
end

local function temperatureOf(hex: string): number
	local d = decorCfg()
	local stops = d and d.lighting and d.lighting.temperatureStops
	local node = Shared:FindFirstChild("Decor")
	local L = node and Util.tryRequire(node:FindFirstChild("Lighting"))
	if L and stops and type(L.hexToTemperature) == "function" then
		local ok, t = pcall(L.hexToTemperature, hex, stops)
		if ok and type(t) == "number" then
			return t
		end
	end
	return ColorUI.temperatureOf(hex)
end

-- ------------------------------------------------------------------ UI helpers

-- Short labels are section headers (the one Style.section look); longer
-- strings are hints, wrapped so they never run under the next control.
local function sectionLabel(parent: Instance, text: string, order: number): TextLabel
	if utf8.len(text) and (utf8.len(text) :: number) <= 28 then
		return Style.section(parent, text, order)
	end
	return Style.label(parent, text, "caption", "inkSoft", order)
end

local function hScroll(parent: Instance, order: number, height: number?): ScrollingFrame
	local s = Util.create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, (height or Theme.tap()) + 12),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = order,
		Parent = parent,
	})
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		s
	return s
end

local function vScroll(parent: Instance, name: string): ScrollingFrame
	local s = Util.create("ScrollingFrame", {
		Name = name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		Visible = false,
		Parent = parent,
	})
	s.ScrollBarImageColor3 = Theme.color("stroke")
	Util.list(Enum.FillDirection.Vertical, 8).Parent = s
	Util.padding(4, 2, 12, 2).Parent = s
	return s
end

local function choiceRow(
	parent: Instance,
	order: number,
	options: { string },
	current: string?,
	onPick: (string) -> ()
): any
	local row = hScroll(parent, order)
	local buttons = {}
	for i, opt in options do
		buttons[opt] = Button.new({
			text = Format.prettyId(opt),
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = row,
			onActivated = function()
				for o, b in buttons do
					b:setSelected(o == opt)
				end
				onPick(opt)
			end,
		})
		buttons[opt]:setSelected(opt == current)
	end
	return { instance = row, buttons = buttons }
end

-- ------------------------------------------------------------------ thumbnails

local function thumbnail(card: Instance, def: any, size: number, allowViewport: boolean)
	local hex = "#D8C8B4"
	if type(def.defaultColors) == "table" then
		for _, slot in def.colorSlots or {} do
			if def.defaultColors[slot] then
				hex = def.defaultColors[slot]
				break
			end
		end
	end
	local tile = Util.create("Frame", {
		Name = "Thumb",
		BackgroundColor3 = Theme.rgb(hex),
		Size = UDim2.fromOffset(size - 12, size - 12),
		Position = UDim2.fromOffset(6, 6),
		Parent = card,
	})
	Util.corner(Theme.radius("medium")).Parent = tile
	-- fallback: the category icon (never initials; snapshot bug "BD" / "BS")
	local catIcon = "sparkle"
	for _, c in tokens().palette.categories do
		if c.id == def.category then
			catIcon = c.icon
		end
	end
	local initials = Icon.new(catIcon, {
		size = math.floor((size - 12) * 0.45),
		color = "ink",
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		parent = tile,
	})
	if not allowViewport then
		return
	end
	local B = getBuilder()
	if not B or type(B.build) ~= "function" then
		return
	end
	task.defer(function()
		if tile.Parent == nil then
			return
		end
		local ok, model = pcall(B.build, def, nil)
		if not ok or typeof(model) ~= "Instance" then
			return
		end
		local vp = Util.create("ViewportFrame", {
			Name = "Viewport",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Ambient = Color3.fromRGB(200, 190, 180),
			LightColor = Color3.fromRGB(255, 244, 230),
			LightDirection = Vector3.new(-1, -2, -1),
		})
		local cam = Instance.new("Camera")
		cam.FieldOfView = 40
		cam.Parent = vp
		vp.CurrentCamera = cam
		model.Parent = vp
		local cf, ext = model:GetBoundingBox()
		local radius = math.max(ext.X, ext.Y, ext.Z)
		local centre = cf.Position
		local eye = centre + Vector3.new(0.9, 0.7, -1.1).Unit * (radius * 1.6 + 1)
		cam.CFrame = CFrame.lookAt(eye, centre)
		initials.Visible = false
		vp.Parent = tile
	end)
end

-- ------------------------------------------------------------------ items view

function Palette:refreshGrid()
	if refs.inventoryMounted then
		return -- the Inventory controller owns the Items tab
	end
	gridMaid:clean()
	local grid = refs.grid
	local items = allItems()
	local c = getCatalog()
	local query = {
		tab = state.tab,
		text = state.query,
		favorites = Store.profile.favorites,
		recents = Store.profile.recents,
		search = if c and type(c.search) == "function"
			then function(text: string)
				local ok, res = pcall(c.search, c, text)
				return if ok and type(res) == "table" then res else {}
			end
			else nil,
	}
	local list = PaletteModel.list(items, query)
	local bp = Root.breakpoint()
	local cardSize = math.clamp(bp.cardSize, 72, 120)
	refs.gridLayout.CellSize = UDim2.fromOffset(cardSize, cardSize + 22)
	local owned: { [string]: boolean } = {}
	for _, id in Store.profile.owned or {} do
		owned[id] = true
	end

	refs.empty.Visible = #list == 0
	if #list == 0 then
		if next(items) == nil then
			refs.empty.Text = "The catalog is still loading…"
		elseif state.query ~= "" then
			refs.empty.Text = `Nothing matches "{state.query}". Try another word.`
		elseif state.tab == "favorites" then
			refs.empty.Text = "Tap an item, then ★ to keep it here."
		elseif state.tab == "recents" then
			refs.empty.Text = "Items you pick show up here."
		else
			refs.empty.Text = "No items in this category yet."
		end
	end

	local budget = tokens().palette.thumbnailBudget
	for i, def in list do
		local locked = def.unlock and def.unlock.type ~= "free" and not owned[def.id]
		local card = Util.create("TextButton", {
			Name = def.id,
			Text = "",
			AutoButtonColor = false,
			LayoutOrder = i,
			SelectionImageObject = Theme.selectionRing(),
			Parent = grid,
		})
		gridMaid:give(card)
		Theme.paint(card, "BackgroundColor3", "surfaceAlt")
		Util.corner(Theme.radius("medium")).Parent = card
		thumbnail(card, def, cardSize, i <= budget)
		local name = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = def.name or Format.prettyId(def.id),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(1, -6, 0, 20),
			Position = UDim2.new(0, 3, 1, -21),
			Parent = card,
		})
		Theme.text(name, "caption", "ink")
		if locked then
			local lock = Util.create("TextLabel", {
				Text = Theme.glyph("lock"),
				Size = UDim2.fromOffset(26, 26),
				Position = UDim2.fromOffset(4, 4),
				ZIndex = 3,
				Parent = card,
			})
			Theme.paint(lock, "BackgroundColor3", "surface")
			Theme.text(lock, "caption", "ink")
			Util.corner(13).Parent = lock
		end
		card.Activated:Connect(function()
			if locked then
				local cost = def.cost and def.cost.coins
				Toast.show(
					if cost and cost > 0
						then `Unlock {def.name} for {cost} coins in the shop.`
						else `{def.name} isn't unlocked yet.`,
					"info"
				)
				return
			end
			Cues.play("select")
			selectCatalogItem(def.id)
		end)
	end
end

local function buildItemsView(body: Frame)
	local view = Util.create(
		"Frame",
		{ Name = "Items", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = body }
	)
	refs.itemsView = view
	Util.list(Enum.FillDirection.Vertical, 6).Parent = view

	-- search
	local search = Util.create("TextBox", {
		Name = "Search",
		Text = "",
		PlaceholderText = "Search items",
		ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 44),
		LayoutOrder = 1,
		SelectionImageObject = Theme.selectionRing(),
		Parent = view,
	})
	Theme.paint(search, "BackgroundColor3", "surface")
	Theme.text(search, "body", "ink")
	search.PlaceholderColor3 = Theme.color("inkSoft")
	Util.corner(Theme.radius("pill")).Parent = search
	Util.padding(0, 14).Parent = search
	Util.stroke(Theme.color("stroke"), 1).Parent = search
	local pending = 0
	search:GetPropertyChangedSignal("Text"):Connect(function()
		pending += 1
		local mine = pending
		task.delay(0.2, function()
			if mine == pending then
				state.query = search.Text
				Palette:refreshGrid()
			end
		end)
	end)
	refs.search = search

	-- category tabs: favourites, recents, then the 12 categories
	local tabs = {
		{ id = "favorites", label = "Favourites", icon = Theme.glyph("star") },
		{ id = "recents", label = "Recent", icon = "clock" },
	}
	for _, c in tokens().palette.categories do
		table.insert(tabs, { id = c.id, label = c.label, icon = c.icon })
	end
	refs.catTabs = Tabs.new({
		tabs = tabs,
		selected = state.tab,
		height = 44,
		layoutOrder = 2,
		parent = view,
		onChanged = function(id)
			state.tab = id
			if state.query ~= "" then
				search.Text = "" -- leaving search: show the tab's items
			end
			Palette:refreshGrid()
		end,
	})

	-- favourite strip for the last picked item (keeps ★ a full-size tap target)
	local strip = Util.create("Frame", {
		Name = "FavStrip",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44),
		LayoutOrder = 3,
		Visible = false,
		Parent = view,
	})
	Util.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		strip
	refs.favLabel = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, -150, 1, 0),
		LayoutOrder = 1,
		Parent = strip,
	})
	Theme.text(refs.favLabel, "label", "ink")
	refs.favBtn = Button.new({
		text = "Favourite",
		icon = Theme.glyph("star"),
		role = "caption",
		height = 44,
		layoutOrder = 2,
		parent = strip,
		onActivated = toggleFavorite,
	})
	refs.favStrip = strip

	local gridHolder = Util.create("ScrollingFrame", {
		Name = "Grid",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -(44 + 50 + 12)),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		LayoutOrder = 4,
		SelectionGroup = true,
		Parent = view,
	})
	gridHolder.ScrollBarImageColor3 = Theme.color("stroke")
	refs.gridLayout = Util.create("UIGridLayout", {
		CellSize = UDim2.fromOffset(96, 118),
		CellPadding = UDim2.fromOffset(tokens().layout.cardGap, tokens().layout.cardGap),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = gridHolder,
	})
	refs.grid = gridHolder
	refs.empty = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 60),
		Visible = false,
		LayoutOrder = 5,
		Parent = view,
	})
	Theme.text(refs.empty, "body", "inkSoft")
	strip:GetPropertyChangedSignal("Visible"):Connect(function()
		gridHolder.Size = UDim2.new(1, 0, 1, -(44 + 50 + 12 + (if strip.Visible then 50 else 0)))
	end)
end

-- ------------------------------------------------------------------ context view

function Palette:showContext(uid: number?)
	contextMaid:clean()
	state.selectedUid = uid
	local p = placed(uid)
	local def = p and defOf(p.itemId)
	if not uid or not p or not def then
		if state.mode == "context" then
			self:setMode("items")
		end
		return
	end
	self:setMode("context")
	if state.collapsed then
		self:setCollapsed(false)
	end
	local view = refs.contextView
	local function add(inst: Instance): Instance
		contextMaid:give(inst)
		return inst
	end

	-- title + done
	local head = add(Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 44),
		LayoutOrder = 1,
		Parent = view,
	}))
	local title = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = def.name or Format.prettyId(def.id),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, -110, 1, 0),
		Parent = head,
	})
	Theme.text(title, "title", "ink")
	local done = Button.new({
		text = "Done",
		style = "primary",
		height = 44,
		parent = head,
		onActivated = function()
			Util.call(build(), "cancel")
			self:showContext(nil)
		end,
	})
	done.instance.Position = UDim2.new(1, 0, 0, 0)
	done.instance.AnchorPoint = Vector2.new(1, 0)

	-- actions: the floating selection toolbar already offers them; only
	-- show this row when that controller is missing (one place per action)
	local actions = add(hScroll(view, 2, IconButton.labeledHeight()))
	actions.Visible = registry.SelectionBar == nil
	local acts = {
		{ "rotate", "Rotate", rotateItem },
		{ "move", "Move", moveItem },
		{ "duplicate", "Copy", duplicateItem },
		{ "trash", "Delete", removeItem },
	}
	for i, a in acts do
		IconButton.new({
			glyph = a[1],
			label = a[2],
			showLabel = true,
			layoutOrder = i,
			parent = actions,
			onActivated = function()
				a[3](uid)
			end,
		})
	end

	-- slots
	local slots = def.colorSlots or {}
	if #slots > 0 then
		state.slot = if state.slot and table.find(slots, state.slot) then state.slot else slots[1]
		local swatchGrid: any = nil
		local recentGrid: any = nil
		local matRow: any = nil
		local woodRow: any = nil
		local function currentColor(slot: string): string?
			local cur = placed(uid)
			return (cur and cur.colors and cur.colors[slot])
				or (def.defaultColors and def.defaultColors[slot])
		end
		local function currentMaterial(slot: string): any
			local cur = placed(uid)
			return cur and cur.materials and cur.materials[slot]
		end
		local function renderSlot()
			local slot = state.slot :: string
			local col = currentColor(slot)
			if swatchGrid then
				swatchGrid:setSelected(col)
			end
			if recentGrid then
				recentGrid:setColors(Store.profile.swatches)
				recentGrid:setSelected(col)
				recentGrid.instance.Visible = #Store.profile.swatches > 0
			end
			if matRow then
				matRow.instance:Destroy()
				matRow = nil
			end
			if woodRow then
				woodRow.instance:Destroy()
				woodRow = nil
			end
			local mats = def.materialOptions and def.materialOptions[slot]
			local curMat = currentMaterial(slot)
			if mats and #mats > 1 then
				matRow = choiceRow(view, 7, mats, curMat and curMat.material or mats[1], function(m)
					local choice = { material = m, wood = if m == "wood" then "oak" else nil }
					setSlot(uid, slot, nil, choice)
					task.delay(0.3, renderSlot)
				end)
				contextMaid:give(matRow.instance)
			end
			local isWood = (curMat and curMat.material == "wood")
				or (mats and mats[1] == "wood" and not curMat)
			if isWood then
				woodRow = choiceRow(
					view,
					8,
					tokens().palette.woodTypes,
					curMat and curMat.wood or "oak",
					function(w)
						setSlot(uid, slot, nil, { material = "wood", wood = w })
					end
				)
				contextMaid:give(woodRow.instance)
			end
		end
		if #slots > 1 then
			local slotTabs = {}
			for _, s in slots do
				table.insert(slotTabs, { id = s, label = Format.prettyId(s) })
			end
			add(Tabs.new({
				tabs = slotTabs,
				selected = state.slot,
				height = 44,
				layoutOrder = 3,
				parent = view,
				onChanged = function(id)
					state.slot = id
					renderSlot()
				end,
			}).instance)
		end
		recentGrid = ColorSwatchGrid.new({
			title = "Recent colours",
			colors = Store.profile.swatches,
			layoutOrder = 4,
			parent = view,
			onPicked = function(hex)
				setSlot(uid, state.slot :: string, hex, nil)
				swatchGrid:setSelected(hex)
			end,
		})
		add(recentGrid.instance)
		swatchGrid = ColorSwatchGrid.new({
			title = "Colours",
			colors = tokens().palette.curatedSwatches,
			layoutOrder = 5,
			parent = view,
			onPicked = function(hex)
				setSlot(uid, state.slot :: string, hex, nil)
				recentGrid:setColors(Store.profile.swatches)
				recentGrid.instance.Visible = true
				recentGrid:setSelected(hex)
			end,
		})
		add(swatchGrid.instance)
		add(sectionLabel(view, "Material", 6))
		renderSlot()

		-- wave 3: fabric/surface print for the current slot (data/patterns.json)
		local prints = Palette.patternList()
		add(sectionLabel(view, "Print", 9))
		if #prints == 0 then
			add(EmptyState.new("patterns", { parent = view, layoutOrder = 10 }))
		else
			local function curPattern(): any
				local cur = placed(uid)
				return cur and cur.patterns and cur.patterns[state.slot :: string]
			end
			local pp = curPattern()
			local pr = {
				id = pp and pp.id or "none",
				color = pp and pp.color or "#FFFFFF",
				scale = pp and pp.scale or 1,
			}
			local function send()
				local slot = state.slot :: string
				task.spawn(viaDecor, "setSlotPattern", { uid, slot, pr.id, pr.color, pr.scale }, function()
					return remote(
						"SetSlotPattern",
						{ uid = uid, slot = slot, pattern = pr.id, color = pr.color, scale = pr.scale }
					)
				end)
			end
			local ids = { "none" }
			for _, p in prints do
				table.insert(ids, p.id)
			end
			add(choiceRow(view, 10, ids, pr.id, function(id)
				pr.id = id
				send()
			end).instance)
			add(ColorSwatchGrid.new({
				title = "Print colour",
				colors = tokens().palette.curatedSwatches,
				selected = pr.color,
				layoutOrder = 11,
				parent = view,
				onPicked = function(hex)
					pr.color = hex
					if pr.id ~= "none" then
						send()
					end
				end,
			}).instance)
			add(Slider.new({
				label = "Print size",
				min = 0.5,
				max = 2,
				step = 0.25,
				value = pr.scale,
				format = function(v: number): string
					return string.format("×%.2g", v)
				end,
				layoutOrder = 12,
				parent = view,
				onChanged = function(v, final)
					pr.scale = v
					if final and pr.id ~= "none" then
						send()
					end
				end,
			}).instance)
		end
	end

	-- light controls
	if def.light then
		local cur = p.light
			or {
				color = def.light.defaultColor,
				brightness = def.light.defaultBrightness,
				range = def.light.defaultRange,
			}
		local settings = {
			color = cur.color,
			brightness = cur.brightness,
			range = cur.range,
			anim = cur.anim,
			animSpeed = cur.animSpeed,
		}
		add(sectionLabel(view, "Light", 20))
		local tempSlider: any
		local lightGrid = ColorSwatchGrid.new({
			colors = {
				"#FFF1DC",
				"#FFD9A8",
				"#FFB46B",
				"#FFFFFF",
				"#D6E6FF",
				"#BFD9FF",
				"#FFB3C7",
				"#B8F2C9",
			},
			selected = settings.color,
			layoutOrder = 21,
			parent = view,
			onPicked = function(hex)
				settings.color = hex
				tempSlider:set(temperatureOf(hex), true)
				setLight(uid, table.clone(settings))
			end,
		})
		add(lightGrid.instance)
		local l = limits()
		local warm, cool = tokens().palette.warmColor, tokens().palette.coolColor
		tempSlider = Slider.new({
			label = "Warm ↔ Cool",
			min = 0,
			max = 1,
			step = 0.05,
			value = temperatureOf(settings.color),
			leftLabel = "Warm",
			rightLabel = "Cool",
			gradient = { Theme.rgb(warm), Theme.rgb(cool) },
			format = function(v: number): string
				return if v < 0.4 then "Warm" elseif v > 0.6 then "Cool" else "Neutral"
			end,
			layoutOrder = 22,
			parent = view,
			onChanged = function(v, final)
				settings.color = temperatureHex(v)
				lightGrid:setSelected(nil)
				if final then
					setLight(uid, table.clone(settings))
				end
			end,
		})
		add(tempSlider.instance)
		local bRange = l.lightBrightness or { 0, 5 }
		add(Slider.new({
			label = "Intensity",
			min = bRange[1],
			max = bRange[2],
			step = 0.1,
			value = settings.brightness,
			layoutOrder = 23,
			parent = view,
			onChanged = function(v, final)
				settings.brightness = v
				if final then
					setLight(uid, table.clone(settings))
				end
			end,
		}).instance)
		local rRange = l.lightRange or { 2, 30 }
		add(Slider.new({
			label = "Range",
			min = rRange[1],
			max = rRange[2],
			step = 1,
			value = settings.range,
			format = function(v: number): string
				return `{math.floor(v + 0.5)} studs`
			end,
			layoutOrder = 24,
			parent = view,
			onChanged = function(v, final)
				settings.range = v
				if final then
					setLight(uid, table.clone(settings))
				end
			end,
		}).instance)

		-- wave 2 light FX (perk light_anim)
		local okE, eco = pcall(Config.get, "economy")
		local fx = Perks.gate(
			if okE and type(eco) == "table" then eco.perks else nil,
			"light_anim",
			Store.wallet and Store.wallet.level or 1,
			nil,
			tokens().perkLabels
		)
		add(sectionLabel(view, "Light effect", 25))
		local fxRow = add(hScroll(view, 26, IconButton.labeledHeight()))
		local fxBtns = {}
		local speedSlider: any = nil
		for i, a in tokens().lightAnims or {} do
			fxBtns[a.id] = IconButton.new({
				glyph = a.icon,
				label = a.label,
				showLabel = true,
				layoutOrder = i,
				parent = fxRow,
				onActivated = function()
					if fx.locked and a.id ~= "none" then
						Toast.show(`{fx.label}: {fx.text}`, "info")
						return
					end
					for k, b in fxBtns do
						b:setSelected(k == a.id)
					end
					settings.anim = if a.id == "none" then nil else a.id
					if speedSlider then
						speedSlider:setEnabled(settings.anim ~= nil)
					end
					task.spawn(viaDecor, "setLightFx", { uid, a.id, settings.animSpeed or 1 })
				end,
			})
			fxBtns[a.id]:setSelected(a.id == (settings.anim or "none"))
			if fx.locked and a.id ~= "none" then
				fxBtns[a.id]:setBadge(Theme.glyph("lock"))
			end
		end
		local sp = tokens().lightAnimSpeed or { 0.25, 4, 0.25 }
		speedSlider = Slider.new({
			label = "Effect speed",
			min = sp[1],
			max = sp[2],
			step = sp[3],
			value = math.clamp(settings.animSpeed or 1, sp[1], sp[2]),
			leftLabel = "Slow",
			rightLabel = "Fast",
			format = function(v: number): string
				return string.format("×%.2g", v)
			end,
			layoutOrder = 27,
			parent = view,
			onChanged = function(v, final)
				settings.animSpeed = v
				if final and settings.anim then
					task.spawn(viaDecor, "setLightFx", { uid, settings.anim, v })
				end
			end,
		})
		add(speedSlider.instance)
		speedSlider:setEnabled(settings.anim ~= nil and not fx.locked)
		if fx.locked then
			add(sectionLabel(view, `{Theme.glyph("lock")} {fx.label}: {fx.text}`, 28))
		end
	end
	view.CanvasPosition = Vector2.zero
end

-- ------------------------------------------------------------------ room view

local function wallCount(): number
	local r = room()
	if not r then
		return 4
	end
	local node = Shared:FindFirstChild("Room")
	local Geometry = node and Util.tryRequire(node:FindFirstChild("Geometry"))
	if Geometry and type(Geometry.cached) == "function" then
		local okT, templates = pcall(Config.templates)
		local template = okT and templates[r.templateId]
		if template then
			local ok, geo = pcall(Geometry.cached, template, r.size, r.tweaks, limits())
			if ok and type(geo) == "table" and type(geo.walls) == "table" and #geo.walls > 0 then
				return #geo.walls
			end
		end
	end
	local n = 0
	for _ in r.walls or {} do
		n += 1
	end
	return if n > 0 then n else 4
end

local function wallFinish(i: number): any
	local r = room()
	local w = r and r.walls and (r.walls[i] or r.walls[tostring(i)])
	local base = table.clone(tokens().palette.defaultWallFinish)
	if type(w) == "table" then
		for k, v in w do
			base[k] = v
		end
	end
	return base
end

local wallLocal: { [number]: any } = {}
local function applyWall(change: (any) -> ())
	local targets = {}
	if state.wall == 0 then
		for i = 1, wallCount() do
			table.insert(targets, i)
		end
	else
		targets = { state.wall }
	end
	task.spawn(function()
		for _, i in targets do
			local f = wallLocal[i] or wallFinish(i)
			change(f)
			wallLocal[i] = f
			local finish = {
				paint = f.paint,
				pattern = f.pattern,
				patternColor = f.patternColor,
				patternScale = math.clamp(f.patternScale or 1, 0.5, 2),
				wainscoting = f.wainscoting == true,
				wainscotColor = f.wainscotColor,
				baseboard = f.baseboard == true,
				crownMolding = f.crownMolding == true,
			}
			viaDecor("setWallFinish", { i, finish }, function()
				return remote("SetWallFinish", { wallIndex = i, finish = finish })
			end)
			task.wait(0.26) -- stays inside SetWallFinish's 4/s refill
		end
	end)
end

local floorLocal: any = nil
local function applyFloor(change: (any) -> ())
	local r = room()
	local f = floorLocal or table.clone((r and r.floor) or tokens().palette.defaultFloorFinish)
	f.material = table.clone(f.material or { material = "wood", wood = "oak" })
	change(f)
	floorLocal = f
	local finish = { style = f.style, color = f.color, material = f.material }
	viaDecor("setFloorFinish", { finish }, function()
		return remote("SetFloorFinish", { finish = finish })
	end)
end

-- Wave 2 finishes go through DecorTools' patch API (SetWallFinish2 /
-- SetFloorFinish2, Decor/Finishes WallFinish2 / FloorFinish2): a patch only
-- carries the fields that change; "" clears a field.
local function finishes2(): any
	local d = decorCfg()
	return (d and d.finishes) or {}
end

local function applyWall2(patch: any): boolean
	local d = decorTools()
	if not (d and type(d.setWallFinish2) == "function") then
		Toast.show(tokens().notices.not_implemented, "info", 2)
		return false
	end
	local targets = {}
	if state.wall == 0 then
		for i = 1, wallCount() do
			table.insert(targets, i)
		end
	else
		targets = { state.wall }
	end
	for _, i in targets do
		local f = wallLocal[i] or wallFinish(i)
		for k, v in patch do
			f[k] = if v == "" then nil else v
		end
		wallLocal[i] = f
	end
	local idx = if state.wall == 0 then 1 else state.wall
	local scope = if state.wall == 0 then "all" else "one"
	task.spawn(viaDecor, "setWallFinish2", { idx, patch, scope })
	return true
end

local function applyFloor2(patch: any): boolean
	local d = decorTools()
	if not (d and type(d.setFloorFinish2) == "function") then
		Toast.show(tokens().notices.not_implemented, "info", 2)
		return false
	end
	local r = room()
	local f = floorLocal or table.clone((r and r.floor) or tokens().palette.defaultFloorFinish)
	for k, v in patch do
		f[k] = if v == "" then nil else v
	end
	floorLocal = f
	task.spawn(viaDecor, "setFloorFinish2", { patch })
	return true
end

local function wallStyleOf(f: any): string
	if f.stencil then
		return "stencil"
	elseif f.treatment == "split" then
		return "two_tone"
	elseif f.treatment == "ombre" then
		return "ombre"
	elseif f.accent then
		return "accent"
	end
	return "plain"
end

-- ------------------------------------------------------------------ windows (wave 3)

-- Window openings of the current template: { {slot = index in template.slots, wall} }.
local function windowSlots(): { any }
	local okD, fromDecor = Util.call(decorTools(), "windowSlots")
	if okD and type(fromDecor) == "table" and #fromDecor > 0 then
		local out = {}
		for _, s in fromDecor do
			table.insert(out, { slot = s.slot, wall = s.wallIndex, finish = s.finish, kind = s.kind })
		end
		return out
	end
	local r = room()
	local okT, templates = pcall(Config.templates)
	local t = r and okT and templates and templates[r.templateId]
	local out = {}
	for i, s in (t and t.slots) or {} do
		if s.kind == "window" then
			table.insert(out, { slot = i, wall = s.wallIndex, finish = s.finish })
		end
	end
	return out
end

local function windowOptions(method: string, key: string): { string }
	local okD, list = Util.call(decorTools(), method)
	local out = {}
	if okD and type(list) == "table" then
		for _, v in list do
			table.insert(out, if type(v) == "table" then v.id else v)
		end
	end
	if #out == 0 then
		local okW, w = pcall(Config.get, "windows")
		local src = okW and type(w) == "table" and (w[key] or w[key .. "s"])
		if type(src) == "table" then
			for k, v in src do
				table.insert(out, if type(k) == "string" then k else (if type(v) == "table" then v.id else v))
			end
			table.sort(out)
		end
	end
	if #out == 0 then
		out = table.clone(tokens().windows[key] or {})
	end
	return out
end

local windowLocal: { [number]: any } = {}
local windowPick = 0 -- 0 = all windows

local function windowFinish(slot: number, templateFinish: any?): any
	local r = room()
	local cur = windowLocal[slot]
		or (r and r.windows and (r.windows[slot] or r.windows[tostring(slot)]))
		or templateFinish
	local f = table.clone(tokens().windows.default)
	for k, v in cur or {} do
		f[k] = v
	end
	return f
end

local function applyWindow(slots: { any }, change: (any) -> ())
	local targets = {}
	for _, s in slots do
		if windowPick == 0 or windowPick == s.slot then
			table.insert(targets, s)
		end
	end
	task.spawn(function()
		for _, s in targets do
			local f = windowFinish(s.slot, s.finish)
			change(f)
			if f.treatment == "none" then
				f.treatmentColor = nil
			end
			windowLocal[s.slot] = f
			viaDecor("setWindowFinish", { s.slot, f }, function()
				return remote("SetWindowFinish", { slot = s.slot, finish = f })
			end)
			task.wait(0.25)
		end
	end)
end

function Palette:renderWindows(view: Instance, add: (Instance) -> (), swatches: { string })
	local slots = windowSlots()
	if #slots == 0 then
		add(EmptyState.new("windows", { parent = view, layoutOrder = 2 }))
		return
	end
	local pickRow = hScroll(view, 2, 44)
	add(pickRow)
	local pickBtns = {}
	local opts = { { 0, "All windows" } }
	for i, s in slots do
		table.insert(opts, {
			s.slot,
			if s.kind == "ceiling" then `Skylight {i}` else `Window {i} · wall {s.wall or "?"}`,
		})
	end
	for i, o in opts do
		pickBtns[o[1]] = Button.new({
			text = o[2],
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = pickRow,
			onActivated = function()
				windowPick = o[1]
				self:renderRoomView()
			end,
		})
		pickBtns[o[1]]:setSelected(o[1] == windowPick)
	end
	local first = slots[1]
	for _, s in slots do
		if s.slot == windowPick then
			first = s
		end
	end
	local cur = windowFinish(first.slot, first.finish)
	local function rerender()
		task.delay(0.1, function()
			self:renderRoomView()
		end)
	end
	add(sectionLabel(view, "Window style", 3))
	add(choiceRow(view, 4, windowOptions("windowStyles", "styles"), cur.style, function(v)
		applyWindow(slots, function(f)
			f.style = v
		end)
	end).instance)
	add(sectionLabel(view, "Glass", 5))
	add(choiceRow(view, 6, windowOptions("glassTypes", "glass"), cur.glass, function(v)
		applyWindow(slots, function(f)
			f.glass = v
			if table.find(tokens().windows.tinted, v) and f.tint == nil then
				f.tint = swatches[10]
			end
		end)
		rerender()
	end).instance)
	add(ColorSwatchGrid.new({
		title = "Frame colour",
		colors = swatches,
		selected = cur.frameColor,
		layoutOrder = 7,
		parent = view,
		onPicked = function(hex)
			applyWindow(slots, function(f)
				f.frameColor = hex
			end)
		end,
	}).instance)
	if table.find(tokens().windows.tinted, cur.glass) then
		add(ColorSwatchGrid.new({
			title = "Glass tint",
			colors = swatches,
			selected = cur.tint,
			layoutOrder = 8,
			parent = view,
			onPicked = function(hex)
				applyWindow(slots, function(f)
					f.tint = hex
				end)
			end,
		}).instance)
	end
	add(sectionLabel(view, "Curtains & blinds", 9))
	add(
		choiceRow(
			view,
			10,
			windowOptions("windowTreatments", "treatments"),
			cur.treatment or "none",
			function(v)
				applyWindow(slots, function(f)
					f.treatment = v
					if v ~= "none" and f.treatmentColor == nil then
						f.treatmentColor = swatches[1]
					end
				end)
				rerender()
			end
		).instance
	)
	if cur.treatment and cur.treatment ~= "none" then
		add(ColorSwatchGrid.new({
			title = "Curtain colour",
			colors = swatches,
			selected = cur.treatmentColor,
			layoutOrder = 11,
			parent = view,
			onPicked = function(hex)
				applyWindow(slots, function(f)
					f.treatmentColor = hex
				end)
			end,
		}).instance)
	end
end

function Palette:renderRoomView()
	roomMaid:clean()
	local view = refs.roomView
	local function add(i: Instance)
		roomMaid:give(i)
	end
	local part = choiceRow(view, 1, { "walls", "floor", "windows" }, state.roomPart, function(v)
		state.roomPart = v
		self:renderRoomView()
	end)
	add(part.instance)
	local swatches = tokens().palette.curatedSwatches
	if state.roomPart == "walls" then
		local opts = { "all" }
		for i = 1, wallCount() do
			table.insert(opts, tostring(i))
		end
		local wallRow = hScroll(view, 2, 44)
		add(wallRow)
		local wallBtns = {}
		for i, o in opts do
			local idx = if o == "all" then 0 else tonumber(o) :: number
			wallBtns[idx] = Button.new({
				text = if o == "all" then "All walls" else `Wall {o}`,
				role = "caption",
				height = 44,
				layoutOrder = i,
				parent = wallRow,
				onActivated = function()
					state.wall = idx
					for k, b in wallBtns do
						b:setSelected(k == idx)
					end
				end,
			})
			wallBtns[idx]:setSelected(idx == state.wall)
		end
		local cur = wallFinish(if state.wall == 0 then 1 else state.wall)
		add(ColorSwatchGrid.new({
			title = "Paint",
			colors = swatches,
			selected = cur.paint,
			layoutOrder = 3,
			parent = view,
			onPicked = function(hex)
				rememberColor(hex)
				applyWall(function(f)
					f.paint = hex
				end)
			end,
		}).instance)
		add(sectionLabel(view, "Wallpaper", 4))
		add(
			choiceRow(
				view,
				5,
				(finishes2().wall2 or {}).patterns or tokens().palette.patterns,
				cur.pattern,
				function(pat)
					if not applyWall2({ pattern = pat }) then
						applyWall(function(f)
							f.pattern = pat
						end)
					end
				end
			).instance
		)
		add(ColorSwatchGrid.new({
			title = "Pattern colour",
			colors = swatches,
			selected = cur.patternColor,
			layoutOrder = 6,
			parent = view,
			onPicked = function(hex)
				applyWall(function(f)
					f.patternColor = hex
				end)
			end,
		}).instance)
		add(Slider.new({
			label = "Pattern size",
			min = 0.5,
			max = 2,
			step = 0.25,
			value = cur.patternScale or 1,
			format = function(v: number): string
				return string.format("×%.2g", v)
			end,
			layoutOrder = 7,
			parent = view,
			onChanged = function(v, final)
				if final then
					applyWall(function(f)
						f.patternScale = v
					end)
				end
			end,
		}).instance)
		local toggles = {
			{ "wainscoting", "Wainscoting" },
			{ "baseboard", "Baseboard" },
			{ "crownMolding", "Crown molding" },
		}
		for i, t in toggles do
			add(Toggle.new({
				label = t[2],
				value = cur[t[1]] == true,
				layoutOrder = 7 + i,
				parent = view,
				onChanged = function(v)
					applyWall(function(f)
						f[t[1]] = v
					end)
				end,
			}).instance)
		end
		-- wave 2 wall styles: accent, two-tone, ombré, stencil (WallFinish2)
		local w2 = finishes2().wall2 or {}
		add(sectionLabel(view, "Wall style", 20))
		local styleRow = hScroll(view, 21, IconButton.labeledHeight())
		add(styleRow)
		local styleBtns = {}
		local curStyle = wallStyleOf(cur)
		local second = cur.secondColor or swatches[10]
		local function stampIds(): { string }
			local ids = {}
			local okT, list = Util.call(decorTools(), "stamps")
			for _, st in (if okT and type(list) == "table" then list else {}) do
				table.insert(ids, st.id)
			end
			return ids
		end
		local PATCH = {
			plain = function()
				return { treatment = "", accent = false, stencil = "" }
			end,
			accent = function()
				return { accent = true }
			end,
			two_tone = function()
				return {
					treatment = "split",
					secondColor = second,
					splitHeight = cur.splitHeight or w2.defaultSplitHeight,
				}
			end,
			ombre = function()
				return { treatment = "ombre", secondColor = second }
			end,
			stencil = function()
				local ids = stampIds()
				return { stencil = cur.stencil or ids[1] or "", patternColor = cur.patternColor }
			end,
		}
		for i, st in tokens().finishes.wallStyles or {} do
			styleBtns[st.id] = IconButton.new({
				glyph = st.icon,
				label = st.label,
				showLabel = true,
				layoutOrder = i,
				parent = styleRow,
				onActivated = function()
					if st.id == "accent" and state.wall == 0 then
						Toast.show("Pick one wall above to make it the accent wall.", "info")
						return
					end
					local mk = PATCH[st.id]
					if mk and applyWall2(mk()) then
						for k, b in styleBtns do
							b:setSelected(k == st.id)
						end
						task.delay(0.1, function()
							self:renderRoomView()
						end)
					end
				end,
			})
			styleBtns[st.id]:setSelected(st.id == curStyle)
		end
		if curStyle == "accent" then
			add(sectionLabel(view, "The accent wall stands out: give it a bold paint colour above.", 22))
		elseif curStyle == "two_tone" or curStyle == "ombre" then
			add(ColorSwatchGrid.new({
				title = if curStyle == "ombre" then "Fade to (top)" else "Upper colour",
				colors = swatches,
				selected = cur.secondColor,
				layoutOrder = 22,
				parent = view,
				onPicked = function(hex)
					rememberColor(hex)
					applyWall2({ secondColor = hex })
				end,
			}).instance)
		end
		if curStyle == "two_tone" then
			local range = w2.splitHeight or tokens().finishes.splitRange or { 0.2, 0.8 }
			add(Slider.new({
				label = "Split height",
				min = range[1],
				max = range[2],
				step = 0.05,
				value = math.clamp(cur.splitHeight or w2.defaultSplitHeight or 0.4, range[1], range[2]),
				leftLabel = "Low",
				rightLabel = "High",
				format = function(v: number): string
					return `{math.floor(v * 100 + 0.5)}%`
				end,
				layoutOrder = 23,
				parent = view,
				onChanged = function(v, final)
					if final then
						applyWall2({ splitHeight = v })
					end
				end,
			}).instance)
		elseif curStyle == "stencil" then
			local ids = stampIds()
			if #ids == 0 then
				add(EmptyState.new("stamps", { parent = view, layoutOrder = 23 }))
			else
				add(sectionLabel(view, "Stencil shape (uses the pattern colour)", 23))
				add(choiceRow(view, 24, ids, cur.stencil, function(id)
					applyWall2({ stencil = id })
				end).instance)
				local sp = w2.stencilSpacing or { 4, 24 }
				add(Slider.new({
					label = "Stencil spacing",
					min = sp[1],
					max = sp[2],
					step = 1,
					value = math.clamp(cur.stencilSpacing or w2.defaultStencilSpacing or 10, sp[1], sp[2]),
					leftLabel = "Tight",
					rightLabel = "Airy",
					format = function(v: number): string
						return tostring(math.floor(v + 0.5))
					end,
					layoutOrder = 25,
					parent = view,
					onChanged = function(v, final)
						if final then
							applyWall2({ stencilSpacing = math.floor(v + 0.5) })
						end
					end,
				}).instance)
			end
		end
	elseif state.roomPart == "windows" then
		self:renderWindows(view, add, swatches)
	else
		local r = room()
		local fl = floorLocal or (r and r.floor) or tokens().palette.defaultFloorFinish
		add(sectionLabel(view, "Floor style", 2))
		add(choiceRow(view, 3, tokens().palette.floorStyles, fl.style, function(s)
			applyFloor(function(f)
				f.style = s
				if s == "carpet" then
					f.material = { material = "fabric" }
				elseif s == "tiles" then
					f.material = { material = "tile" }
				elseif s == "concrete" or s == "stone" then
					f.material = { material = "stone" }
				elseif f.material.material ~= "wood" then
					f.material = { material = "wood", wood = "oak" }
				end
			end)
			task.delay(0.1, function()
				self:renderRoomView()
			end)
		end).instance)
		add(ColorSwatchGrid.new({
			title = "Floor colour",
			colors = swatches,
			selected = fl.color,
			layoutOrder = 4,
			parent = view,
			onPicked = function(hex)
				rememberColor(hex)
				applyFloor(function(f)
					f.color = hex
				end)
			end,
		}).instance)
		if fl.style == "planks" or fl.style == "herringbone" then
			add(sectionLabel(view, "Wood", 5))
			add(
				choiceRow(
					view,
					6,
					tokens().palette.woodTypes,
					fl.material and fl.material.wood or "oak",
					function(w)
						applyFloor(function(f)
							f.material = { material = "wood", wood = w }
						end)
					end
				).instance
			)
		end
		-- wave 2 floors: patterns + inlay border (FloorFinish2)
		local f2 = finishes2().floor2 or {}
		add(sectionLabel(view, "Floor pattern", 7))
		add(choiceRow(view, 8, f2.patterns or { "none" }, fl.pattern or "none", function(p)
			applyFloor2({
				pattern = if p == "none" then "" else p,
				patternColor = fl.patternColor or swatches[3],
			})
		end).instance)
		if fl.pattern and fl.pattern ~= "none" then
			add(ColorSwatchGrid.new({
				title = "Pattern colour",
				colors = swatches,
				selected = fl.patternColor,
				layoutOrder = 9,
				parent = view,
				onPicked = function(hex)
					applyFloor2({ patternColor = hex })
				end,
			}).instance)
		end
		local border = table.clone(
			fl.border or f2.defaultBorder or { enabled = false, color = "#6B4A2F", width = 0.75, inset = 1 }
		)
		border.enabled = fl.border ~= nil and fl.border.enabled ~= false
		add(Toggle.new({
			label = "Inlay border",
			value = border.enabled,
			layoutOrder = 10,
			parent = view,
			onChanged = function(v)
				border.enabled = v
				applyFloor2({ border = table.clone(border) })
				task.delay(0.1, function()
					self:renderRoomView()
				end)
			end,
		}).instance)
		if border.enabled then
			add(ColorSwatchGrid.new({
				title = "Border colour",
				colors = swatches,
				selected = border.color,
				layoutOrder = 11,
				parent = view,
				onPicked = function(hex)
					border.color = hex
					applyFloor2({ border = table.clone(border) })
				end,
			}).instance)
			local bw = f2.borderWidth or { 0.25, 3 }
			add(Slider.new({
				label = "Border width",
				min = bw[1],
				max = bw[2],
				step = 0.25,
				value = math.clamp(border.width or 0.75, bw[1], bw[2]),
				format = function(v: number): string
					return string.format("%.2g studs", v)
				end,
				layoutOrder = 12,
				parent = view,
				onChanged = function(v, final)
					if final then
						border.width = v
						applyFloor2({ border = table.clone(border) })
					end
				end,
			}).instance)
		end
	end
	-- pipe kit lives with the room's structure
	if registry.PipeKit then
		add(Button.new({
			text = "Pipe kit",
			icon = "pipe",
			width = UDim.new(1, 0),
			layoutOrder = 90,
			parent = view,
			onActivated = function()
				Util.call(registry.PipeKit, "open")
			end,
		}).instance)
	end
end

-- ------------------------------------------------------------------ mood view

local function buildMoodView()
	local view = refs.moodView
	sectionLabel(view, "Mood presets", 1)
	local r = room()
	local amb = (r and r.ambient) or { timeOfDay = 18, preset = "cozy" }
	local current = { timeOfDay = amb.timeOfDay or 18, preset = amb.preset or "cozy" }
	local presetGlyph =
		{ cozy = "seating", bright = "sun", moody = "moon", neon = "palette", candlelit = "bulb" }
	local row = hScroll(view, 2, IconButton.labeledHeight())
	local btns = {}
	for i, p in tokens().palette.moodPresets do
		btns[p] = IconButton.new({
			glyph = presetGlyph[p] or "sparkle",
			label = Format.prettyId(p),
			showLabel = true,
			layoutOrder = i,
			parent = row,
			onActivated = function()
				current.preset = p
				for k, b in btns do
					b:setSelected(k == p)
				end
				viaDecor("applyPreset", { p }, function()
					return remote("SetAmbient", { timeOfDay = current.timeOfDay, preset = p })
				end)
				Store.emit("tutorial", "light")
			end,
		})
		btns[p]:setSelected(p == current.preset)
	end
	local range = limits().ambientTime or { 6, 22 }
	Slider.new({
		label = "Time of day (window)",
		min = range[1],
		max = range[2],
		step = 0.5,
		value = math.clamp(current.timeOfDay, range[1], range[2]),
		format = function(v: number): string
			local h = math.floor(v)
			local m = if v - h >= 0.5 then "30" else "00"
			return `{h}:{m}`
		end,
		layoutOrder = 3,
		parent = view,
		onChanged = function(v, final)
			if final then
				current.timeOfDay = v
				current.preset = "custom"
				for _, b in btns do
					b:setSelected(false)
				end
				local custom = { timeOfDay = v, preset = "custom" }
				viaDecor("setAmbient", { custom }, function()
					return remote("SetAmbient", custom)
				end)
			end
		end,
	})
	local hint = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Tip: pick a placed lamp to change its colour and brightness.",
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 4,
		Parent = view,
	})
	Theme.text(hint, "caption", "inkSoft")
end

-- ------------------------------------------------------------------ draw view

local function drawPalette(): { string }
	local okP, fromTools = Util.call(decorTools(), "palette")
	if okP and type(fromTools) == "table" and #fromTools > 0 then
		return fromTools
	end
	local d = decorCfg()
	local p = d and d.canvas and d.canvas.palette
	if type(p) == "table" and #p > 0 then
		return p
	end
	return tokens().palette.drawPaletteFallback
end

local function buildDrawView()
	local view = refs.drawView
	local tools = {
		{ "brush", "brush", "Brush" },
		{ "eraser", "eraser", "Eraser" },
		{ "fill", "fill", "Fill" },
		{ "stamp", "star", "Stamp" },
	}
	local row = hScroll(view, 1, 64)
	local btns = {}
	for i, t in tools do
		btns[t[1]] = IconButton.new({
			glyph = t[2],
			label = t[3],
			showLabel = true,
			layoutOrder = i,
			parent = row,
			onActivated = function()
				state.drawTool = t[1]
				for k, b in btns do
					b:setSelected(k == t[1])
				end
				Util.call(decorTools(), "setTool", t[1])
			end,
		})
		btns[t[1]]:setSelected(t[1] == state.drawTool)
	end
	local mirror = IconButton.new({
		glyph = "⇋",
		label = "Mirror",
		showLabel = true,
		layoutOrder = 5,
		parent = row,
		onActivated = function() end,
	})
	mirror:onActivated(function()
		state.drawMirror = not state.drawMirror
		mirror:setSelected(state.drawMirror)
		Util.call(decorTools(), "setMirror", state.drawMirror)
	end)
	IconButton.new({
		glyph = "eraser",
		label = "Clear",
		showLabel = true,
		layoutOrder = 6,
		parent = row,
		onActivated = function()
			Modal.confirm(
				"Clear this wall?",
				"This erases the drawing on this wall. You can undo it.",
				"Clear",
				function()
					local ok = Util.call(decorTools(), "clearCanvas")
					if not ok then
						remote("CanvasOp", { wallIndex = state.drawWall, op = "clear" })
					end
				end
			)
		end,
	})
	local pal = drawPalette()
	local grid = ColorSwatchGrid.new({
		title = "Colours",
		colors = pal,
		selected = pal[state.drawColor],
		layoutOrder = 2,
		parent = view,
		onPicked = function(hex)
			local idx = table.find(pal, hex) or 1
			state.drawColor = idx
			Util.call(decorTools(), "setColor", idx)
		end,
	})
	local _ = grid
	local wallRow = hScroll(view, 3, 44)
	local wallBtns = {}
	for i = 1, wallCount() do
		wallBtns[i] = Button.new({
			text = `Wall {i}`,
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = wallRow,
			onActivated = function()
				state.drawWall = i
				for k, b in wallBtns do
					b:setSelected(k == i)
				end
				if state.mode == "draw" then
					local _, ok, reason = pcall(function()
						return decorTools() and decorTools():enterCanvas(i)
					end)
					if ok == false then
						Toast.show(reasonText(reason), "warn")
					end
				end
			end,
		})
		wallBtns[i]:setSelected(i == state.drawWall)
	end
	local ids = {}
	local okT, list = Util.call(decorTools(), "stamps")
	if okT and type(list) == "table" then
		for _, st in list do
			table.insert(ids, st.id)
		end
	else
		local okS, stamps = pcall(Config.stamps)
		if okS and type(stamps) == "table" then
			for id in stamps do
				table.insert(ids, id)
			end
			table.sort(ids)
		end
	end
	if #ids > 0 then
		sectionLabel(view, "Stamps", 4)
		choiceRow(view, 5, ids, nil, function(id)
			state.drawTool = "stamp"
			for k, b in btns do
				b:setSelected(k == "stamp")
			end
			Util.call(decorTools(), "setTool", "stamp")
			Util.call(decorTools(), "setStamp", id)
		end)
	end
end

-- ------------------------------------------------------------------ shell

function Palette:setMode(mode: string)
	local prev = state.mode
	state.mode = mode
	refs.itemsView.Visible = mode == "items"
	refs.contextView.Visible = mode == "context"
	refs.roomView.Visible = mode == "room"
	refs.moodView.Visible = mode == "mood"
	refs.drawView.Visible = mode == "draw"
	if mode == "room" then
		self:renderRoomView()
	end
	if prev ~= mode then
		local studio = registry.Studio
		if mode == "draw" and studio and type(studio.onEnter) == "function" then
			pcall(studio.mount, studio, refs.drawView)
			pcall(studio.onEnter, studio, state.drawWall)
		elseif prev == "draw" and studio and type(studio.onExit) == "function" then
			pcall(studio.onExit, studio)
		elseif mode == "draw" then
			local d = decorTools()
			if d and type(d.enterCanvas) == "function" then
				local okE, ok, reason = pcall(d.enterCanvas, d, state.drawWall)
				if okE and ok == false then
					Toast.show(reasonText(reason), "warn")
				end
				Util.call(d, "setTool", state.drawTool)
				Util.call(d, "setColor", state.drawColor)
			else
				Toast.show("Drawing tools are still loading.", "info")
			end
		elseif prev == "draw" then
			Util.call(decorTools(), "exit")
		end
	end
	local tabId = if mode == "context" then "items" else mode
	if refs.modeTabs:selected() ~= tabId then
		refs.modeTabs:select(tabId, true)
	end
end

function Palette:setCollapsed(c: boolean)
	local changed = state.collapsed ~= c
	state.collapsed = c
	refs.body.Visible = not c
	refs.collapse:setGlyph(if c then "▲" else "▼")
	self:layout()
	if changed then
		Palette.CollapsedChanged:fire(c)
	end
end

function Palette:isCollapsed(): boolean
	return state.collapsed
end

function Palette:wallCount(): number
	return wallCount()
end

-- Prints from DecorTools:patterns() when present, else data/patterns.json
-- ({ patterns = {...} }, a list, or a map by id). {} when neither exists yet.
function Palette.patternList(): { any }
	local okD, list = Util.call(decorTools(), "patterns")
	local src: any = if okD and type(list) == "table" then list else nil
	if src == nil then
		local okC, data = pcall(Config.get, "patterns")
		src = if okC and type(data) == "table" then (data.patterns or data) else nil
	end
	local out = {}
	for k, p in src or {} do
		if type(p) == "table" and (p.id or type(k) == "string") then
			table.insert(out, { id = p.id or k, name = p.name or Format.prettyId(p.id or k) })
		elseif type(p) == "string" then
			table.insert(out, { id = p, name = Format.prettyId(p) })
		end
	end
	table.sort(out, function(a, b)
		return a.id < b.id
	end)
	return out
end

function Palette.gridLabel(studs: number): string
	return if studs == 0.5 then "½" else tostring(studs)
end

function Palette:setSnap(s: string)
	if s ~= "peek" and s ~= "half" and s ~= "full" then
		return
	end
	state.snap = s
	if s == "peek" then
		self:setCollapsed(true)
	else
		if state.collapsed then
			state.collapsed = false
			refs.body.Visible = true
			refs.collapse:setGlyph("▼")
			Palette.CollapsedChanged:fire(false)
		end
		self:layout()
	end
end

function Palette:getSnap(): string
	return if state.collapsed then "peek" else state.snap
end

function Palette:getFrame(): GuiObject?
	return refs.root
end

-- Target palette size: height (bottom dock) or width (side dock), already
-- final while the resize tween is still running.
function Palette:getExtent(): number?
	return state.extent
end

local function sheetHeight(snap: string): number
	local bp = Root.breakpoint()
	local headerH = tokens().layout.paletteCollapsedHeight
	if snap == "peek" then
		return headerH
	elseif snap == "full" then
		local cam = workspace.CurrentCamera
		local h = Root.safeSize().Y
		local frac = (tokens().inventory and tokens().inventory.sheetFull) or 0.88
		return math.max(sheetHeight("half"), math.floor(h * frac) - tokens().layout.hudTopHeight)
	end
	-- half: tall enough for the inventory toolbar, tabs and two full rows of cards
	local cam = workspace.CurrentCamera
	local vh = Root.safeSize().Y
	local inv = tokens().inventory
	if inv and inv.sheet then
		return Sheet.halfHeight(vh, bp.paletteSize, headerH + 8, inv.sheet)
	end
	return bp.paletteSize
end

function Palette:layout()
	local bp = Root.breakpoint()
	local frame = refs.root
	local headerH = tokens().layout.paletteCollapsedHeight
	if bp.paletteDock == "bottom" then
		local h = if state.collapsed then headerH else sheetHeight(state.snap)
		Anim.tween(frame, "normal", { Size = UDim2.new(1, -16, 0, h) })
		frame.Position = UDim2.new(0.5, 0, 1, -8)
		frame.AnchorPoint = Vector2.new(0.5, 1)
		refs.floating.Position = UDim2.new(1, -8, 1, -(h + 16))
		-- the column grows upward from the sheet; never into the HUD
		local safe = Root.safeSize()
		Palette.fitFloating((safe.Y - (h + 16)) - (Root.hudBottom() + 8))
		state.extent = h
		Root.setBottomReserve(h + 16 + 60 + 8) -- sheet + hotbar row + gap
	else
		local w = bp.paletteSize
		-- side panel starts right under the HUD's first row (HUD narrows its
		-- second row in side-dock layouts so they never overlap)
		local inv = tokens().inventory
		local top = tokens().layout.hudTopHeight + (if inv and inv.sheet then inv.sheet.sideTop else 60)
		local size = if state.collapsed then UDim2.new(0, w, 0, headerH) else UDim2.new(0, w, 1, -(top + 8))
		Anim.tween(frame, "normal", { Size = size })
		frame.Position = UDim2.new(1, -8, 1, -8)
		frame.AnchorPoint = Vector2.new(1, 1)
		refs.floating.Position = UDim2.new(1, -(w + 16), 1, -8)
		local safe = Root.safeSize()
		Palette.fitFloating((safe.Y - 8) - (Root.hudBottom() + 8))
		state.extent = w
		Root.setBottomReserve(60 + 12) -- hotbar row along the bottom of the free area + gap
	end
	Palette.LayoutChanged:fire(bp.paletteDock, state.extent)
	if state.mode == "items" and not refs.inventoryMounted then
		self:refreshGrid()
	end
end

local function openNameEditor()
	local maxLen = limits().roomNameMaxLength or 40
	local r = room()
	Modal.open({
		title = "Name your room",
		build = function(content: Frame, close: () -> ())
			local box = Util.create("TextBox", {
				Text = (r and r.name) or "",
				PlaceholderText = "My cozy corner",
				ClearTextOnFocus = false,
				TextXAlignment = Enum.TextXAlignment.Left,
				Size = UDim2.new(1, 0, 0, 48),
				SelectionImageObject = Theme.selectionRing(),
				Parent = content,
			})
			Theme.paint(box, "BackgroundColor3", "surfaceAlt")
			Theme.text(box, "body", "ink")
			Util.corner(Theme.radius("medium")).Parent = box
			Util.padding(0, 12).Parent = box
			box:GetPropertyChangedSignal("Text"):Connect(function()
				if utf8.len(box.Text) and (utf8.len(box.Text) :: number) > maxLen then
					box.Text = Format.truncate(box.Text, maxLen + 1):sub(1, -4)
				end
			end)
			local function save()
				local name = box.Text
				if #name > maxLen then
					name = string.sub(name, 1, maxLen)
				end
				local res = remote("SetRoomName", { name = name })
				if type(res) == "table" and res.ok ~= false then
					Toast.show("Room name saved. Others see it after the filter checks it.", "good")
				end
				close()
			end
			box.FocusLost:Connect(function(enter)
				if enter then
					save()
				end
			end)
			Button.new({ text = "Save", style = "primary", parent = content, onActivated = save })
			task.defer(function()
				box:CaptureFocus()
			end)
		end,
	})
end

-- Radial menu (gamepad) -------------------------------------------------
local RADIAL = {
	{ glyph = "⟳", label = "Rotate", needs = true, fn = rotateItem },
	{ glyph = "✥", label = "Move", needs = true, fn = moveItem },
	{
		glyph = "palette",
		label = "Colour",
		needs = true,
		fn = function(uid)
			Palette:showContext(uid)
			Palette:focus()
		end,
	},
	{ glyph = "⧉", label = "Copy", needs = true, fn = duplicateItem },
	{ glyph = "trash", label = "Delete", needs = true, fn = removeItem },
	{ glyph = "↶", label = "Undo", needs = false, fn = undo },
	{ glyph = "↷", label = "Redo", needs = false, fn = redo },
	{ glyph = "rotate", label = "Turn room", needs = false, fn = rotateView },
}
local radialChoice: number? = nil
local openRadial: (number?) -> ()
local stick = Vector2.zero

local function renderRadial()
	for i, b in refs.radialItems do
		local on = i == radialChoice
		b.stroke.Thickness = if on then 4 else 1
		Theme.paint(b.button, "BackgroundColor3", if on then "accentSoft" else "surface")
	end
	local item = radialChoice and RADIAL[radialChoice]
	refs.radialLabel.Text = if item then item.label else "Choose"
end

local function buildRadial()
	local overlay = Root.layer("Overlay")
	local f = Util.create("Frame", {
		Name = "Radial",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(280, 280),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Parent = overlay,
	})
	local centre = Util.create("TextLabel", {
		Size = UDim2.fromOffset(96, 96),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Text = "Choose",
		TextWrapped = true,
		Parent = f,
	})
	Theme.paint(centre, "BackgroundColor3", "surface")
	Theme.text(centre, "label", "ink")
	Util.corner(48).Parent = centre
	refs.radialLabel = centre
	refs.radialItems = {}
	for i, item in RADIAL do
		local x, y = Radial.position(i, #RADIAL, 0.4)
		local b = Util.create("TextLabel", {
			Size = UDim2.fromOffset(60, 60),
			Position = UDim2.fromScale(x, y),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Text = item.glyph,
			Parent = f,
		})
		Theme.paint(b, "BackgroundColor3", "surface")
		Theme.text(b, "heading", "ink")
		Util.corner(30).Parent = b
		local s = Util.stroke(Theme.color("accent"), 1)
		s.Parent = b
		refs.radialItems[i] = { button = b, stroke = s }
	end
	refs.radial = f
end

local radialUid: number? = nil

local function runRadialChoice()
	local item = radialChoice and RADIAL[radialChoice]
	if not item then
		return
	end
	local uid = radialUid or state.selectedUid
	if item.needs and not uid then
		Toast.show("Select an item first.", "info")
	elseif item.needs then
		item.fn(uid)
	else
		item.fn()
	end
end

local function closeRadial()
	refs.radial.Visible = false
	ContextActionService:UnbindAction("SpruceRadialConfirm")
end

-- Toggle mode (Build.RadialRequested from Input's Y): stick picks, A acts, B or Y closes.
openRadial = function(uid: number?)
	if not Store.isBuildPhase() or Store.isSpectator() then
		return
	end
	if refs.radial.Visible then
		closeRadial()
		return
	end
	radialUid = uid or state.selectedUid
	radialChoice = nil
	stick = Vector2.zero
	refs.radial.Visible = true
	renderRadial()
	ContextActionService:BindActionAtPriority("SpruceRadialConfirm", function(_, st, input)
		if st ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Sink
		end
		closeRadial()
		if input.KeyCode == Enum.KeyCode.ButtonA then
			runRadialChoice()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonA, Enum.KeyCode.ButtonB)
end

local function radialAction(
	_: string,
	inputState: Enum.UserInputState,
	_input: InputObject
): Enum.ContextActionResult
	if not Store.isBuildPhase() or Store.isSpectator() then
		return Enum.ContextActionResult.Pass
	end
	if inputState == Enum.UserInputState.Begin then
		radialChoice = nil
		stick = Vector2.zero
		refs.radial.Visible = true
		renderRadial()
	elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
		refs.radial.Visible = false
		if inputState == Enum.UserInputState.End then
			radialUid = state.selectedUid
			runRadialChoice()
		end
	end
	return Enum.ContextActionResult.Sink
end

function Palette:focus()
	if state.collapsed then
		self:setCollapsed(false)
	end
	pcall(function()
		GuiService:Select(refs.body)
	end)
end

function Palette:refreshVisibility()
	local show = Store.isBuildPhase() and not Store.isSpectator()
	refs.root.Visible = show
	refs.floating.Visible = show and next(floatHidden) == nil
	if not show and state.mode == "draw" then
		self:setMode("items")
	end
	if show then
		refs.nameBtn.instance.Visible = Store.phaseName() ~= "Lockout"
	end
end

local function buildShell()
	local layer = Root.layer("Panels")
	local frame = Util.create("Frame", {
		Name = "Palette",
		Size = UDim2.new(1, -16, 0, 200),
		Visible = false,
		Active = true, -- taps on the palette never fall through to the room
		Parent = layer,
	})
	Theme.paint(frame, "BackgroundColor3", "background")
	Util.corner(Theme.radius("large")).Parent = frame
	local st = Util.stroke(Theme.color("stroke"), 1)
	Theme.paint(st, "Color", "stroke")
	st.Parent = frame
	Style.gradient(frame, "sheen")
	refs.root = frame

	local headerH = tokens().layout.paletteCollapsedHeight
	local header = Util.create("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -16, 0, headerH),
		Position = UDim2.fromOffset(8, 0),
		Parent = frame,
	})
	refs.collapse = IconButton.new({
		glyph = "▼",
		label = "Resize palette",
		size = 48,
		parent = header,
		onActivated = function()
			-- cycles the sheet: peek -> half -> full -> peek (side dock: open/closed)
			if Root.breakpoint().paletteDock ~= "bottom" then
				Palette:setCollapsed(not state.collapsed)
				return
			end
			local cur = Palette:getSnap()
			Palette:setSnap(if cur == "peek" then "half" elseif cur == "half" then "full" else "peek")
		end,
	})
	refs.collapse.instance.Position = UDim2.new(0, 0, 0.5, 0)
	refs.collapse.instance.AnchorPoint = Vector2.new(0, 0.5)

	-- bottom-sheet grabber: drag the header, release snaps to the nearest point
	local grab = Util.create("Frame", {
		Name = "Grabber",
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(44, 5),
		Position = UDim2.new(0.5, 0, 0, 4),
		AnchorPoint = Vector2.new(0.5, 0),
		Parent = frame,
	})
	Theme.paint(grab, "BackgroundColor3", "stroke")
	Util.corner(3).Parent = grab
	local dragIn: InputObject? = nil
	local dragY0, h0 = 0, 0
	header.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if
			(t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1)
			and Root.breakpoint().paletteDock == "bottom"
		then
			dragIn, dragY0, h0 = input, input.Position.Y, frame.AbsoluteSize.Y
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		local d = dragIn
		if d == nil then
			return
		end
		if
			input == d
			or (
				d.UserInputType == Enum.UserInputType.MouseButton1
				and input.UserInputType == Enum.UserInputType.MouseMovement
			)
		then
			local h = math.max(tokens().layout.paletteCollapsedHeight, h0 - (input.Position.Y - dragY0))
			frame.Size = UDim2.new(1, -16, 0, math.min(h, sheetHeight("full")))
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local d = dragIn
		if d == nil or not (input == d or input.UserInputType == Enum.UserInputType.MouseButton1) then
			return
		end
		dragIn = nil
		if math.abs(input.Position.Y - dragY0) < 8 then
			Palette:layout() -- a tap, not a drag
			return
		end
		local h = frame.AbsoluteSize.Y
		local best, bestD = "half", math.huge
		for _, s in { "peek", "half", "full" } do
			local dd = math.abs(sheetHeight(s) - h)
			if dd < bestD then
				best, bestD = s, dd
			end
		end
		Palette:setSnap(best)
	end)
	local tabsHolder = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -56, 1, 0),
		Position = UDim2.fromOffset(56, 0),
		Parent = header,
	})
	Util.list(Enum.FillDirection.Vertical, 0, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		tabsHolder
	refs.modeTabs = Tabs.new({
		tabs = {
			{ id = "items", label = "Items", icon = "seating" },
			{ id = "room", label = "Room", icon = "wall" },
			{ id = "mood", label = "Mood", icon = "bulb" },
			{ id = "draw", label = "Draw", icon = "brush" },
		},
		selected = "items",
		height = 48,
		parent = tabsHolder,
		onChanged = function(id)
			if state.collapsed then
				Palette:setCollapsed(false)
			end
			Palette:setMode(id)
		end,
	})

	local body = Util.create("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -16, 1, -(headerH + 8)),
		Position = UDim2.fromOffset(8, headerH),
		SelectionGroup = true,
		Parent = frame,
	})
	refs.body = body
	buildItemsView(body)
	local inv = registry.Inventory
	if inv and type(inv.mount) == "function" then
		local legacy = refs.itemsView
		local host = Util.create("Frame", {
			Name = "Inventory",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			Parent = body,
		})
		Util.list(Enum.FillDirection.Vertical, 6).Parent = host
		local ok, err = pcall(inv.mount, inv, host, frame)
		if ok then
			legacy.Visible = false
			legacy.Parent = nil
			refs.itemsView = host
			refs.inventoryMounted = true
		else
			warn("[Palette] Inventory:mount failed: " .. tostring(err))
			host:Destroy()
		end
	end
	refs.contextView = vScroll(body, "Context")
	refs.roomView = vScroll(body, "Room")
	refs.moodView = vScroll(body, "Mood")
	refs.drawView = vScroll(body, "Draw")
	buildMoodView()
	if registry.Studio and type(registry.Studio.mount) == "function" then
		local ok, err = pcall(registry.Studio.mount, registry.Studio, refs.drawView)
		if not ok then
			warn("[Palette] Studio:mount failed: " .. tostring(err))
			buildDrawView()
		end
	else
		buildDrawView()
	end

	-- floating thumb-side column
	local floating = Util.create("Frame", {
		Name = "BuildTools",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(52, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		AnchorPoint = Vector2.new(1, 1),
		Visible = false,
		Parent = layer,
	})
	Util.list(Enum.FillDirection.Vertical, 8, Enum.HorizontalAlignment.Center).Parent = floating
	local fUndo = IconButton.new({
		glyph = "undo",
		label = "Undo",
		layoutOrder = 1,
		parent = floating,
		onActivated = undo,
	})
	local fRedo = IconButton.new({
		glyph = "redo",
		label = "Redo",
		layoutOrder = 2,
		parent = floating,
		onActivated = redo,
	})
	local fTurn = IconButton.new({
		glyph = "rotate",
		label = "Turn room",
		layoutOrder = 3,
		parent = floating,
		onActivated = rotateView,
	})
	-- wave 3: grid size chip (Build:getGridSizes / setGridSize; 0.5 / 1 / 2 studs)
	refs.gridBtn = IconButton.new({
		glyph = "grid",
		label = "Grid size",
		layoutOrder = 5,
		parent = floating,
		onActivated = function()
			local b = build()
			local okS, sizes = Util.call(b, "getGridSizes")
			local okC, cur = Util.call(b, "getGridSize")
			if not okS or type(sizes) ~= "table" or #sizes == 0 then
				Toast.show(tokens().notices.unavailable, "info", 2)
				return
			end
			local i = (okC and table.find(sizes, cur)) or 0
			local nextSize = sizes[(i % #sizes) + 1]
			local _, res = Util.call(b, "setGridSize", nextSize)
			if res == false or (type(res) == "table" and res.ok == false) then
				Toast.show(reasonText(if type(res) == "table" then res.reason else "unavailable"), "warn")
				return
			end
			refs.gridBtn:setBadge(Palette.gridLabel(nextSize))
			Toast.show(`Grid: {Palette.gridLabel(nextSize)} studs`, "info", 1.5)
		end,
	})
	refs.nameBtn = IconButton.new({
		glyph = "✎",
		label = "Room name",
		layoutOrder = 4,
		parent = floating,
		onActivated = openNameEditor,
	})
	refs.floating = floating
	-- priority order: what stays visible first when the column is short
	refs.floatButtons = {
		{ button = fUndo, label = "Undo", icon = "undo", fn = undo },
		{ button = fRedo, label = "Redo", icon = "redo", fn = redo },
		{ button = refs.gridBtn, label = "Grid size", icon = "grid", fn = nil },
		{ button = fTurn, label = "Turn room", icon = "rotate", fn = rotateView },
		{ button = refs.nameBtn, label = "Room name", icon = "✎", fn = openNameEditor },
	}
	refs.floatMore = IconButton.new({
		glyph = "more",
		label = "More tools",
		layoutOrder = 99,
		parent = floating,
		onActivated = function()
			Modal.open({
				title = "Tools",
				build = function(content: Frame, close: () -> ())
					for i, e in refs.floatOverflow or {} do
						Button.new({
							text = e.label,
							icon = e.icon,
							width = UDim.new(1, 0),
							layoutOrder = i,
							parent = content,
							onActivated = function()
								close()
								if e.fn then
									e.fn()
								else
									-- the grid chip keeps its own handler: forward a tap
									e.button.button:Activate()
								end
							end,
						})
					end
				end,
			})
		end,
	})
	refs.floatMore.instance.Visible = false
end

-- Panels that span the width (the pipe kit) ask the floating tools to step aside.
function Palette:setFloatingHidden(reason: string, hidden: boolean)
	floatHidden[reason] = if hidden then true else nil
	if refs.floating then
		refs.floating.Visible = next(floatHidden) == nil and refs.root.Visible
	end
end

-- Shows as many floating tools as fit in `avail` px; the rest go into "⋯".
function Palette.fitFloating(avail: number)
	local list = refs.floatButtons
	if list == nil then
		return
	end
	local per = Theme.tap() + 8
	local fit = math.max(0, math.floor((avail + 8) / per))
	local n = #list
	local shown = if fit >= n then n else math.max(0, fit - 1)
	refs.floatOverflow = {}
	for i, e in list do
		local vis = i <= shown
		e.button.instance.Visible = vis
		if not vis then
			table.insert(refs.floatOverflow, e)
		end
	end
	refs.floatMore.instance.Visible = shown < n and fit >= 1
end

function Palette:Init(reg: any)
	registry = reg
end

function Palette:Start()
	buildShell()
	buildRadial()
	self:setMode("items")
	self:layout()
	self:refreshVisibility()

	Root.BreakpointChanged:connect(function()
		self:layout()
	end)
	Store.PhaseChanged:connect(function(info, prev)
		self:refreshVisibility()
		if info.phase ~= (prev and prev.phase) and (info.phase == "Build" or info.phase == "Practice") then
			wallLocal = {}
			floorLocal = nil
			self:showContext(nil)
			self:setCollapsed(false)
		end
	end)
	Store.RoleChanged:connect(function()
		self:refreshVisibility()
	end)
	Store.ProfileChanged:connect(function()
		if state.mode == "items" then
			self:refreshGrid()
		end
	end)
	Store.RoomChanged:connect(function()
		if state.mode == "room" then
			self:renderRoomView()
		end
	end)
	task.defer(function()
		Util.connect(build(), "SelectionChanged", function(sel: any)
			local uid = nil
			if type(sel) == "table" and sel.kind == "item" then
				uid = sel.uid
			elseif type(sel) == "number" then
				uid = sel
			end
			if type(sel) == "table" and sel.kind == "moving" then
				return -- keep the panel while the item is being dragged
			end
			self:showContext(if type(uid) == "number" then uid else nil)
		end)
		-- the HUD's height changed (strip moved into the chip row, compact
		-- tutorial): re-run the layout so floating tools and the hotbar keep
		-- clear of it
		Util.connect(registry.HUD, "RowsChanged", function()
			self:layout()
		end)
		local okG, g = Util.call(build(), "getGridSize")
		if refs.gridBtn then
			refs.gridBtn.instance.Visible = okG
			if okG and type(g) == "number" then
				refs.gridBtn:setBadge(Palette.gridLabel(g))
			end
		end
		Util.connect(build(), "ModeChanged", function(m: any)
			if type(m) == "table" and type(m.gridStuds) == "number" and refs.gridBtn then
				refs.gridBtn:setBadge(Palette.gridLabel(m.gridStuds))
			end
		end)
		local hooked = Util.connect(build(), "RadialRequested", function(uid: any)
			openRadial(if type(uid) == "number" then uid else nil)
		end)
		if not hooked then
			-- no Build/Input: hold Y ourselves
			ContextActionService:BindAction("SpruceRadial", radialAction, false, Enum.KeyCode.ButtonY)
		end
	end)

	ContextActionService:BindAction("SprucePaletteFocus", function(_, s)
		if s == Enum.UserInputState.Begin and refs.root.Visible then
			self:focus()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.ButtonSelect)
	UserInputService.InputChanged:Connect(function(input)
		if refs.radial.Visible and input.KeyCode == Enum.KeyCode.Thumbstick1 then
			stick = Vector2.new(input.Position.X, input.Position.Y)
			local idx = Radial.index(stick.X, stick.Y, #RADIAL, 0.45)
			if idx ~= radialChoice then
				radialChoice = idx
				renderRadial()
				if idx then
					Cues.play("select")
				end
			end
		end
	end)
end

return Palette
