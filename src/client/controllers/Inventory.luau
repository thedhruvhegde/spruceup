--!strict
--[[
	Inventory — the build inventory: a fast, organised, searchable view of
	~1,000 items, mounted in the palette's Items tab (a bottom sheet with
	peek / half / full snap points in portrait, a side panel in landscape).

	  [search ……………………] [Filters 2] [↕ Best match] [▦|☰]
	  [All] [Favourites] [Recent] [Collections]
	  (active filter chips ✕)
	  grid or list of cards  ·  "Show more"  ·  friendly empty states
	  hotbar 1–9 above the sheet (swipe row on touch)

	Pure logic: Shared/UI/Inventory (Index, Filters, Sort, Lists, Query,
	MatchColors). Filters: category, subcategory, style, colour family,
	owned/locked/price, surface, lights only, size, collection, fits the
	current theme. Sorts: relevance, theme fit, newest, name, size, recent.

	Cards: tap = place (Build:selectItem); ⓘ = info card; drag out of the
	sheet into the room (mouse: press and leave the sheet; touch: hold
	dragHoldSeconds, then drag) -> Build:beginDragFromInventory(itemId,
	screenPos) when Interaction provides it, else Build:selectItem (the ghost
	follows the pointer). On release the inventory hit-tests its own sheet
	and calls Build:endDragFromInventory(screenPos, overUi) explicitly, so a
	drop back onto the sheet cancels instead of placing under it. Gamepad: cards are selectable, A places; each
	card's ⓘ is its own selectable button; LB/RB cycle sources.

	Info card: spinning ViewportFrame preview (drag to spin), colour slots,
	friendly tag chips, unlock info (+ Buy with coins: BuyItemWithCoins),
	favourite (with folders), add to hotbar, "more from this collection".

	Lists: favourites persist through SetFavourite (flat); folders and the
	hotbar are session-only until the profile schema grows (interface
	request). Recents come from the profile and from local placements.

	Picker mode (Inventory:pick) powers "Replace with…" in the selection
	toolbar: same browser, tapping an item calls the callback instead.
]]
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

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
local Toggle = require(UI:WaitForChild("Toggle")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local Icon = require(UI:WaitForChild("Icon")) :: any
local SearchBox = require(UI:WaitForChild("SearchBox")) :: any
local EmptyState = require(UI:WaitForChild("EmptyState")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local InvShared = Shared:WaitForChild("UI"):WaitForChild("Inventory")
local Query = require(InvShared:WaitForChild("Query")) :: any
local Filters = require(InvShared:WaitForChild("Filters")) :: any
local Sort = require(InvShared:WaitForChild("Sort")) :: any
local Lists = require(InvShared:WaitForChild("Lists")) :: any
local Format = require(Shared:WaitForChild("UI"):WaitForChild("Format")) :: any
local Sheet = require(InvShared:WaitForChild("Sheet")) :: any

local Inventory = { Priority = 39 }

local registry: any = {}
local refs: any = {}
local cat: any = nil
local resultsMaid = Util.maid()
local state = {
	text = "",
	source = "all",
	folder = nil :: string?,
	collection = nil :: string?,
	filter = {} :: { [string]: any },
	sort = nil :: string?,
	view = "grid",
	shown = 1, -- pages shown
}
local favorites: any = Lists.newFavorites()
local scheduleLayoutSave: () -> () = function() end -- assigned below Start helpers
local hotbar: { [number]: string } = {}
local recents: { string } = {}
local picker: any = nil -- { title, filter, onPick }
local layoutFit: any = nil -- Shared/UI/Inventory/Sheet.fit for the current sheet size
local cards: { { button: GuiObject, tile: Frame, def: any } } = {} -- rendered cards (thumbnails)

local function tileSize(): number
	return if layoutFit then layoutFit.tile else Theme.tokens.inventory.gridCard
end

local function labelH(): number
	local sh = Theme.tokens.inventory.sheet
	return if sh then sh.label else 30
end

-- The result count lives in the search placeholder ("Search 1,210 items"),
-- so no separate row eats into the grid.
local function setCount(text: string)
	if refs.search then
		-- narrow (compact) toolbars keep the placeholder to one short word
		-- one short word: a count would not fit narrow side panels at 1.5x text
		local _ = text
		refs.search.box.PlaceholderText = "Search"
	end
end

local function cfg(): any
	return Theme.tokens.inventory
end

local function build(): any
	return registry.Build
end

local function catalog(): any
	if cat == nil then
		local ok, items = pcall(Config.items)
		cat = Query.new(if ok and type(items) == "table" then items else {})
	end
	return cat
end

local function ctx(): any
	local p = Store.profile or {}
	return {
		owned = p.owned,
		packs = p.packs,
		passes = p.passes,
		judgeTier = p.judgeTier,
		level = Store.wallet and Store.wallet.level or 1,
		coins = Store.wallet and Store.wallet.coins or 0,
		theme = Store.theme,
		recents = recents,
		favorites = favorites,
		hotbar = hotbar,
	}
end

local function categoryIcon(id: string?): string
	for _, c in Theme.tokens.palette.categories do
		if c.id == id then
			return c.icon
		end
	end
	return "sparkle"
end

local function categoryLabel(id: string): string
	for _, c in Theme.tokens.palette.categories do
		if c.id == id then
			return c.label
		end
	end
	return Format.prettyId(id)
end

local function tagLabel(t: string): string
	return (cfg().tagLabels or {})[t] or Format.prettyId(t)
end

-- ------------------------------------------------------------------ actions

local function rememberRecent(id: string)
	recents = Lists.pushRecent(recents, id, cfg().recentsMax or 24)
end

local function place(id: string)
	if picker then
		local p = picker
		picker = nil
		Inventory:refreshPickerBanner()
		task.spawn(p.onPick, id)
		return
	end
	local a = Filters.access(catalog().defs[id] or { id = id }, ctx())
	if a.state == "locked" then
		Cues.play("error")
		Toast.show(`{Theme.glyph("lock")} {a.text}`, "info")
		return
	end
	if a.state == "buy" then
		Inventory:openInfo(id)
		return
	end
	local ok = Util.call(build(), "selectItem", id)
	if not ok then
		Toast.show(Theme.tokens.notices.no_room, "info", 2)
		return
	end
	rememberRecent(id)
	Store.emit("tutorial", "place")
end

local function reasonText(res: any): string
	local n = Theme.tokens.notices
	local r = if type(res) == "table" then res.reason else nil
	return n[r or ""] or n.default
end

local function failed(res: any): boolean
	return res == false or (type(res) == "table" and res.ok == false)
end

local function overSheet(pos: Vector3): boolean
	local sheet = refs.sheet
	if sheet == nil or not sheet.Visible then
		return false
	end
	local p0, sz = sheet.AbsolutePosition, sheet.AbsoluteSize
	-- the hotbar row counts as UI too
	local bar = refs.hotbar
	if bar and bar.Visible then
		local b0, bs = bar.AbsolutePosition, bar.AbsoluteSize
		if pos.X >= b0.X and pos.Y >= b0.Y and pos.X <= b0.X + bs.X and pos.Y <= b0.Y + bs.Y then
			return true
		end
	end
	return pos.X >= p0.X and pos.Y >= p0.Y and pos.X <= p0.X + sz.X and pos.Y <= p0.Y + sz.Y
end

local draggingId: string? = nil
local dragInput: InputObject? = nil

local function beginDrag(id: string, pos: Vector3)
	local a = Filters.access(catalog().defs[id] or { id = id }, ctx())
	if a.state == "locked" or a.state == "buy" then
		place(id) -- explains why instead of dragging
		return
	end
	local b = build()
	local screen = Vector2.new(pos.X, pos.Y)
	if b and type(b.beginDragFromInventory) == "function" then
		local _, res = Util.call(b, "beginDragFromInventory", id, screen)
		if failed(res) then
			Toast.show(reasonText(res), "warn")
			return
		end
		draggingId = id
	else
		Util.call(b, "selectItem", id)
	end
	rememberRecent(id)
	Cues.play("select")
	Util.call(registry.Palette, "setSnap", "peek")
end

local function syncFavorite(id: string, on: boolean)
	task.spawn(function()
		local res = SafeNet.invoke("SetFavourite", { itemId = id, on = on })
		if type(res) == "table" and res.ok == false and res.reason ~= "unavailable" then
			Toast.show(Theme.tokens.notices[res.reason or ""] or Theme.tokens.notices.default, "warn")
		end
	end)
	Store.profile.favorites = Lists.flatten(favorites)
end

function Inventory:toggleFavorite(id: string, folderId: string?)
	if Lists.isFavorite(favorites, id) and folderId == nil then
		favorites = Lists.removeFavorite(favorites, id)
		syncFavorite(id, false)
		Toast.show("Removed from favourites.", "info", 1.5)
	else
		local nextFav, ok, reason = Lists.addFavorite(
			favorites,
			id,
			folderId,
			cfg().favoritesMax or Theme.tokens.palette.favoritesMax
		)
		if not ok then
			Toast.show(Theme.tokens.notices[reason or ""] or Theme.tokens.notices.default, "warn")
			return
		end
		favorites = nextFav
		syncFavorite(id, true)
		Toast.show(`{Theme.glyph("heart")} Added to favourites!`, "good", 1.5)
	end
	self:refresh()
end

function Inventory:setHotbar(slot: number, id: string?)
	hotbar = if id then Lists.hotbarSet(hotbar, slot, id) else Lists.hotbarClear(hotbar, slot)
	self:renderHotbar()
end

-- ------------------------------------------------------------------ cards

local function swatchTile(parent: Instance, def: any, size: number): Frame
	local tile = Util.create("Frame", {
		Name = "Tile",
		Size = UDim2.fromOffset(size, size),
		BorderSizePixel = 0,
		Parent = parent,
	})
	Theme.paint(tile, "BackgroundColor3", "surfaceAlt")
	Style.corner(tile, "medium")
	local colors = {}
	for _, slot in def.colorSlots or {} do
		local hex = def.defaultColors and def.defaultColors[slot]
		if hex and #colors < 3 then
			table.insert(colors, hex)
		end
	end
	local band = Util.create("Frame", {
		Name = "Colours",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -12, 0, 8),
		Position = UDim2.new(0, 6, 1, -14),
		Parent = tile,
	})
	Util.list(Enum.FillDirection.Horizontal, 2).Parent = band
	for i, hex in colors do
		local c = Util.create("Frame", {
			BorderSizePixel = 0,
			BackgroundColor3 = Theme.rgb(hex),
			Size = UDim2.new(1 / #colors, -2, 1, 0),
			LayoutOrder = i,
			Parent = band,
		})
		Util.corner(4).Parent = c
	end
	Icon.new(categoryIcon(def.category), {
		name = "CategoryIcon",
		size = math.max(16, math.floor(size * 0.42)),
		color = "inkSoft",
		position = UDim2.new(0.5, 0, 0.5, -6),
		anchor = Vector2.new(0.5, 0.5),
		parent = tile,
	})
	return tile
end

local function badgeFor(def: any): (string?, string?)
	local a = Filters.access(def, ctx())
	if a.state == "locked" then
		return `{Theme.glyph("lock")} {if a.level then `Lv {a.level}` else "Locked"}`, "inkSoft"
	elseif a.state == "buy" then
		return `{a.price}`, "warn"
	elseif (def.addedIn or 0) >= (cfg().newSince or 3) then
		return "New", "accent"
	end
	return nil
end

-- One shared drag tracker (cards only register presses), so re-rendering
-- results never piles up input connections.
local press: { id: string, input: InputObject, start: Vector3, at: number }? = nil
local justDragged = false

local function trackDrag(input: InputObject)
	local p = press
	if p == nil then
		return
	end
	local touch = p.input.UserInputType == Enum.UserInputType.Touch
	if touch and input ~= p.input then
		return
	end
	if not touch and input.UserInputType ~= Enum.UserInputType.MouseMovement then
		return
	end
	local pos = input.Position
	local moved = (Vector2.new(pos.X, pos.Y) - Vector2.new(p.start.X, p.start.Y)).Magnitude
	local sheet = refs.sheet
	local outside = false
	if sheet then
		local p0, sz = sheet.AbsolutePosition, sheet.AbsoluteSize
		outside = pos.X < p0.X or pos.Y < p0.Y or pos.X > p0.X + sz.X or pos.Y > p0.Y + sz.Y
	end
	local held = os.clock() - p.at >= (cfg().dragHoldSeconds or 0.3)
	local start = if touch then (held and moved > (cfg().dragSlopPixels or 12)) or outside else outside
	if start then
		press = nil
		justDragged = true
		dragInput = p.input
		beginDrag(p.id, pos)
	end
end

local function wireDrag(card: GuiButton, id: string)
	card.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			press = { id = id, input = input, start = input.Position, at = os.clock() }
			justDragged = false
		end
	end)
	card.Activated:Connect(function()
		if not justDragged then
			place(id)
		end
		justDragged = false
	end)
end

local function infoButton(parent: Instance, id: string, small: boolean?)
	local d = if small then 24 else 32
	local b = Util.create("TextButton", {
		Name = "Info",
		Text = "ⓘ",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(d, d),
		Position = UDim2.new(1, -2, 0, 2),
		AnchorPoint = Vector2.new(1, 0),
		ZIndex = 4,
		SelectionImageObject = Theme.selectionRing(),
		Parent = parent,
	})
	Theme.paint(b, "BackgroundColor3", "surface")
	Theme.text(b, "label", "inkSoft")
	Util.corner(d // 2).Parent = b
	Anim.bindPress(b)
	b.Activated:Connect(function()
		Inventory:openInfo(id)
	end)
	return b
end

local function card(parent: Instance, def: any, order: number)
	local list = state.view == "list"
	local c = cfg()
	local btn = Util.create("TextButton", {
		Name = "Item_" .. def.id,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order,
		Size = if list
			then UDim2.new(1, 0, 0, c.listRow)
			else UDim2.fromOffset(tileSize(), tileSize() + labelH()),
		SelectionImageObject = Theme.selectionRing(),
		Parent = parent,
	})
	resultsMaid:give(btn)
	Theme.paint(btn, "BackgroundColor3", "surface")
	Style.corner(btn, "medium")
	Style.stroke(btn, "stroke")
	Anim.bindPress(btn)
	local inner = if list then c.listRow - 12 else tileSize() - 12
	local tile = swatchTile(btn, def, inner)
	tile.Position = UDim2.fromOffset(6, 6)
	table.insert(cards, { button = btn, tile = tile, def = def })
	local name = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = def.name or Format.prettyId(def.id),
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = if list then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
		Size = if list then UDim2.new(1, -(inner + 110), 0, 24) else UDim2.new(1, -8, 0, labelH() - 2),
		Position = if list then UDim2.fromOffset(inner + 14, 8) else UDim2.new(0, 4, 1, -labelH()),
		Parent = btn,
	})
	Theme.text(name, "caption", "ink")
	if list then
		local meta = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = `{categoryLabel(def.category)}{if def.collection then " · " .. def.collection else ""}`,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.new(1, -(inner + 110), 0, 20),
			Position = UDim2.fromOffset(inner + 14, 32),
			Parent = btn,
		})
		Theme.text(meta, "caption", "inkSoft")
	end
	local badge, tone = badgeFor(def)
	if badge then
		-- grid: bottom-left of the tile (the ⓘ button owns the top-right corner)
		local b = Style.pill(btn, badge, tone :: string, 0)
		b.Position = if list then UDim2.new(1, -44, 0.5, 0) else UDim2.fromOffset(8, 6 + inner - 4)
		b.AnchorPoint = if list then Vector2.new(1, 0.5) else Vector2.new(0, 1)
		b.Size = UDim2.fromOffset(0, 20)
		b.ZIndex = 3
		local cap = b:FindFirstChildOfClass("UISizeConstraint")
		if cap and not list then
			cap.MaxSize = Vector2.new(math.max(32, inner - 8), 20)
		end
	end
	if Lists.isFavorite(favorites, def.id) then
		local heart = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = Theme.glyph("heart"),
			Size = UDim2.fromOffset(20, 20),
			Position = if list then UDim2.new(1, -40, 0, 4) else UDim2.fromOffset(8, 8),
			ZIndex = 3,
			Parent = btn,
		})
		Theme.text(heart, "caption", "bad")
	end
	-- small tiles: a smaller ⓘ so the bottom-left price pill never touches it
	infoButton(btn, def.id, not list and inner < 72)
	wireDrag(btn, def.id)
end

-- ------------------------------------------------------------------ thumbnails

-- Lazy, pooled 3D thumbnails: only cards inside (or one row beyond) the
-- results viewport get a ViewportFrame, at most `thumbnailBudget` at once.
-- Frames are recycled, and one built model per item is cached (LRU) and
-- cloned. Cards without a thumbnail show their category icon over the
-- colour stripe, never initials.
local thumbPool: { ViewportFrame } = {}
local thumbActive: { [GuiObject]: ViewportFrame } = {}
local modelCache: { [string]: Model } = {}
local modelOrder: { string } = {}
local modelFailed: { [string]: boolean } = {}
local MODEL_CACHE = 64
local thumbQueued = false

local function builder(): any
	local node = Shared:FindFirstChild("Catalog")
	return node and Util.tryRequire(node:FindFirstChild("Builder"))
end

local function modelFor(def: any): Model?
	local m = modelCache[def.id]
	if m then
		return m
	end
	if modelFailed[def.id] then
		return nil
	end
	local B = builder()
	if not B then
		return nil
	end
	local ok, built = pcall(B.build, def, nil)
	if not ok or typeof(built) ~= "Instance" then
		modelFailed[def.id] = true
		return nil
	end
	modelCache[def.id] = built :: Model
	table.insert(modelOrder, def.id)
	if #modelOrder > MODEL_CACHE then
		local old = table.remove(modelOrder, 1)
		if old and modelCache[old] then
			modelCache[old]:Destroy()
			modelCache[old] = nil
		end
	end
	return built :: Model
end

local function acquire(): ViewportFrame
	local vp = table.remove(thumbPool)
	if vp then
		return vp
	end
	local f = Instance.new("ViewportFrame")
	f.Name = "Thumb"
	f.BackgroundTransparency = 1
	f.Size = UDim2.fromScale(1, 1)
	f.ZIndex = 2
	f.Ambient = Color3.fromRGB(205, 200, 192)
	f.LightColor = Color3.fromRGB(255, 244, 230)
	f.LightDirection = Vector3.new(-1, -1.5, -0.6)
	local cam = Instance.new("Camera")
	cam.FieldOfView = 35
	cam.Parent = f
	f.CurrentCamera = cam
	return f
end

local function release(btn: GuiObject)
	local vp = thumbActive[btn]
	if vp == nil then
		return
	end
	thumbActive[btn] = nil
	for _, ch in vp:GetChildren() do
		if not ch:IsA("Camera") then
			ch:Destroy()
		end
	end
	vp.Parent = nil
	table.insert(thumbPool, vp)
end

local function attach(entry: any): boolean
	local model = modelFor(entry.def)
	if model == nil then
		return false
	end
	local vp = acquire()
	local clone = model:Clone()
	clone.Parent = vp
	local _, ext = clone:GetBoundingBox()
	local radius = math.max(ext.X, ext.Y, ext.Z) * 0.5 + 0.25
	local cam = vp.CurrentCamera :: Camera
	local dist = radius / math.tan(math.rad(cam.FieldOfView / 2)) * 1.1
	local centre = Vector3.new(0, ext.Y / 2, 0)
	local dir = (CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(math.rad(-20), 0, 0)):VectorToWorldSpace(
		Vector3.new(0, 0, 1)
	)
	cam.CFrame = CFrame.lookAt(centre + dir * dist, centre)
	vp.Parent = entry.tile
	-- the category icon hides under a real thumbnail
	local icon = entry.tile:FindFirstChild("CategoryIcon")
	if icon and icon:IsA("GuiObject") then
		icon.Visible = false
	end
	thumbActive[entry.button] = vp
	return true
end

function Inventory:releaseThumbs()
	for btn in table.clone(thumbActive) do
		release(btn)
	end
end

function Inventory:updateThumbs()
	if thumbQueued then
		return
	end
	thumbQueued = true
	task.defer(function()
		thumbQueued = false
		local results = refs.results
		if results == nil or not results.Visible then
			return
		end
		local p0, sz = results.AbsolutePosition, results.AbsoluteSize
		local margin = tileSize()
		local budget = Theme.tokens.palette.thumbnailBudget or 24
		local visible: { any } = {}
		for _, e in cards do
			local b = e.button
			if b.Parent then
				local bp, bs = b.AbsolutePosition, b.AbsoluteSize
				local inside = bp.Y + bs.Y >= p0.Y - margin and bp.Y <= p0.Y + sz.Y + margin
				if inside then
					table.insert(visible, e)
				elseif thumbActive[b] then
					release(b)
				end
			elseif thumbActive[b] then
				release(b)
			end
		end
		local active = 0
		for _ in thumbActive do
			active += 1
		end
		for _, e in visible do
			if active >= budget then
				break
			end
			if thumbActive[e.button] == nil and not modelFailed[e.def.id] then
				if attach(e) then
					active += 1
				end
			end
		end
	end)
end

-- ------------------------------------------------------------------ results

local function querySource(): any
	return {
		text = state.text,
		source = state.source,
		folder = state.folder,
		collection = state.collection,
		filter = if picker and picker.filter
			then (function()
				local f = table.clone(state.filter)
				for k, v in picker.filter do
					f[k] = v
				end
				return f
			end)()
			else state.filter,
		sort = state.sort,
		page = 1,
		pageSize = (cfg().pageSize or 48) * state.shown,
	}
end

local function renderChips()
	local row = refs.chips
	for _, ch in row:GetChildren() do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
	local chips = Filters.chips(state.filter)
	local inCollection = state.source == "collection" and state.collection ~= nil
	row.Visible = #chips > 0 or inCollection
	if inCollection then
		Button.new({
			text = "‹ All collections",
			role = "caption",
			height = 36,
			layoutOrder = -1,
			parent = row,
			onActivated = function()
				state.collection = nil
				Inventory:refresh()
			end,
		})
	end
	for i, chip in chips do
		local label = chip.label
		if chip.key == "category" then
			label = categoryLabel(chip.value)
		end
		local b = Button.new({
			text = `{label}  ✕`,
			role = "caption",
			height = 36,
			layoutOrder = i,
			parent = row,
			onActivated = function()
				state.filter[chip.key] = nil
				state.shown = 1
				Inventory:refresh()
			end,
		})
		b:setSelected(true)
	end
	local n = #chips
	refs.filterBtn:setText(if n > 0 then `Filters {n}` else "Filters")
end

local function renderCollections(scroller: Instance)
	local list = Query.collections(catalog())
	if #list == 0 then
		EmptyState.new("collections", { parent = scroller, layoutOrder = 1 })
		return
	end
	for i, c in list do
		local b = Button.new({
			text = `{c.name}  ·  {c.count}`,
			icon = "folder",
			role = "caption",
			width = UDim.new(1, 0),
			layoutOrder = i,
			parent = scroller,
			onActivated = function()
				state.collection = c.name
				state.shown = 1
				Inventory:refresh()
			end,
		})
		resultsMaid:give(b.instance)
	end
end

function Inventory:refresh()
	scheduleLayoutSave()
	if refs.results == nil then
		return
	end
	-- recycle thumbnails BEFORE the cards (their parents) are destroyed
	Inventory:releaseThumbs()
	cards = {}
	resultsMaid:clean()
	renderChips()
	local scroller = refs.results
	local grid = refs.grid
	local listLayout = refs.listLayout
	local c = cfg()
	local _ = c
	grid.CellSize = UDim2.fromOffset(tileSize(), tileSize() + labelH())
	local useGrid = state.view == "grid"
	grid.Parent = if useGrid then scroller else nil
	listLayout.Parent = if useGrid then nil else scroller
	refs.viewBtn:setGlyph(if useGrid then "☰" else "▦")
	if state.source == "collection" and state.collection == nil then
		grid.Parent = nil
		listLayout.Parent = scroller
		renderCollections(scroller)
		setCount("Search collections")
		return
	end
	local q = querySource()
	local res = Query.run(catalog(), q, ctx())
	refs.sortBtn:setText(Sort.LABELS[res.sort] or "Sort")
	local title = if state.source == "collection" and state.collection
		then `{state.collection} · {res.total}`
		else `{res.total} {if res.total == 1 then "item" else "items"}`
	setCount(if state.text ~= "" then "Search items" else `Search {title}`)
	if res.total == 0 then
		grid.Parent = nil
		listLayout.Parent = scroller
		local kind = if state.text ~= ""
			then "search"
			elseif state.source == "favorites" then "favorites"
			elseif state.source == "recents" then "recents"
			else "search"
		local holder = EmptyState.new(kind, {
			parent = scroller,
			layoutOrder = 1,
			action = if Filters.activeCount(state.filter) > 0
				then {
					text = "Clear filters",
					onActivated = function()
						state.filter = {}
						Inventory:refresh()
					end,
				}
				else nil,
		})
		resultsMaid:give(holder)
		if state.text ~= "" then
			local s = Query.suggest(catalog(), state.text, 3)
			if #s > 0 then
				local row = Util.create("Frame", {
					BackgroundTransparency = 1,
					Size = UDim2.new(1, 0, 0, 44),
					LayoutOrder = 2,
					Parent = scroller,
				})
				resultsMaid:give(row)
				Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Center).Parent = row
				for i, word in s do
					Button.new({
						text = `Try “{word}”`,
						role = "caption",
						height = 40,
						layoutOrder = i,
						parent = row,
						onActivated = function()
							refs.search:set(word)
						end,
					})
				end
			end
		end
		return
	end
	for i, e in res.entries do
		card(scroller, e.def, i)
	end
	Inventory:updateThumbs()
	if res.total > #res.entries then
		local more = Button.new({
			text = `Show more ({res.total - #res.entries})`,
			role = "caption",
			height = 44,
			width = UDim.new(1, 0),
			layoutOrder = #res.entries + 1,
			parent = scroller,
			onActivated = function()
				state.shown += 1
				Inventory:refresh()
			end,
		})
		resultsMaid:give(more.instance)
	end
end

-- ------------------------------------------------------------------ filters / sort modals

local function chipRow(parent: Instance, order: number, values: { any }, current: any, onPick: (any) -> ())
	local s = Util.create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 48),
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
	local btns = {}
	for i, v in values do
		btns[i] = Button.new({
			text = v.label,
			icon = v.icon,
			role = "caption",
			height = 44,
			layoutOrder = i,
			parent = s,
			onActivated = function()
				local on = current ~= v.value
				current = if on then v.value else nil
				for k, b in btns do
					b:setSelected(on and k == i)
				end
				onPick(current)
			end,
		})
		btns[i]:setSelected(v.value == current)
	end
	return s
end

local function facetValues(
	counts: { [string]: number },
	label: (string) -> string,
	icon: ((string) -> string?)?
): { any }
	local out = {}
	for v, n in counts do
		table.insert(out, { value = v, label = `{label(v)} {n}`, icon = icon and icon(v), n = n })
	end
	table.sort(out, function(a, b)
		return a.label < b.label
	end)
	return out
end

function Inventory:openFilters()
	local c = ctx()
	local base = Query.run(catalog(), {
		text = state.text,
		source = state.source,
		folder = state.folder,
		collection = state.collection,
		pageSize = 100000,
	}, c)
	local defs = {}
	for _, e in base.entries do
		table.insert(defs, e.def)
	end
	local facets = Filters.facets(defs, c)
	local f = state.filter
	local function set(key: string)
		return function(v: any)
			f[key] = v
			state.shown = 1
			Inventory:refresh()
		end
	end
	Modal.open({
		title = "Filters",
		width = 520,
		build = function(content: Frame)
			local order = 0
			local function section(title: string, values: { any }, key: string)
				if #values == 0 then
					return
				end
				order += 1
				Style.label(content, title, "label", "ink", order)
				order += 1
				chipRow(content, order, values, f[key], set(key))
			end
			section("Category", facetValues(facets.category, categoryLabel, categoryIcon), "category")
			section("Type", facetValues(facets.subcategory, Format.prettyId), "subcategory")
			section("Style", facetValues(facets.style, Format.prettyId), "style")
			local colors = {}
			for _, cf in cfg().colorFamilies do
				local n = facets.color[cf.id]
				if n then
					table.insert(
						colors,
						{ value = cf.id, label = `{Format.prettyId(cf.id)} {n}`, icon = "●" }
					)
				end
			end
			section("Colour", colors, "color")
			local access = {}
			for _, k in { "available", "owned", "free", "buy", "locked" } do
				local n = if k == "available" then nil else facets.access[k]
				if k == "available" or n then
					table.insert(access, {
						value = k,
						label = (cfg().accessLabels or {})[k] or k,
					})
				end
			end
			section("Unlock", access, "access")
			section(
				"Goes on",
				facetValues(facets.surface, function(v)
					return (cfg().surfaceLabels or {})[v] or Format.prettyId(v)
				end),
				"surface"
			)
			section(
				"Size",
				facetValues(facets.size, function(v)
					return (cfg().sizeLabels or {})[v] or v
				end),
				"size"
			)
			section(
				"Collection",
				facetValues(facets.collection, function(v)
					return v
				end),
				"collection"
			)
			order += 1
			Toggle.new({
				label = "Lights only",
				value = f.lightsOnly == true,
				layoutOrder = order,
				parent = content,
				onChanged = function(v)
					set("lightsOnly")(if v then true else nil)
				end,
			})
			if Store.theme then
				order += 1
				Toggle.new({
					label = `Fits “{Store.theme.title or "the theme"}”`,
					value = f.fitsTheme == true,
					layoutOrder = order,
					parent = content,
					onChanged = function(v)
						set("fitsTheme")(if v then true else nil)
					end,
				})
			end
			order += 1
			Button.new({
				text = "Clear all",
				style = "ghost",
				role = "caption",
				height = 44,
				layoutOrder = order,
				parent = content,
				onActivated = function()
					state.filter = {}
					f = state.filter
					Inventory:refresh()
				end,
			})
		end,
		actions = { { text = "Show items" } },
	})
end

-- Compact sheets (landscape side panel): lists, sort and view in one menu.
function Inventory:openMore()
	Modal.open({
		title = "⋯ Show",
		build = function(content: Frame, close: () -> ())
			local sources = {
				{ "all", "All", "sparkle" },
				{ "favorites", "Favourites", Theme.glyph("heart") },
				{ "recents", "Recent", "clock" },
				{ "collection", "Collections", "folder" },
			}
			for i, s in sources do
				local b = Button.new({
					text = s[2],
					icon = s[3],
					width = UDim.new(1, 0),
					layoutOrder = i,
					parent = content,
					onActivated = function()
						close()
						refs.sources:select(s[1])
					end,
				})
				b:setSelected(state.source == s[1])
			end
			Button.new({
				text = `Sort: {Sort.LABELS[state.sort or "name"] or "A–Z"}`,
				icon = "↕",
				style = "ghost",
				width = UDim.new(1, 0),
				layoutOrder = 10,
				parent = content,
				onActivated = function()
					close()
					Inventory:openSort()
				end,
			})
			Button.new({
				text = if state.view == "grid" then "Show as a list" else "Show as a grid",
				icon = if state.view == "grid" then "☰" else "▦",
				style = "ghost",
				width = UDim.new(1, 0),
				layoutOrder = 11,
				parent = content,
				onActivated = function()
					close()
					state.view = if state.view == "grid" then "list" else "grid"
					Inventory:refresh()
				end,
			})
		end,
	})
end

function Inventory:openSort()
	Modal.open({
		title = "↕ Sort by",
		build = function(content: Frame, close: () -> ())
			for i, mode in Sort.MODES do
				if mode ~= "theme" or Store.theme then
					local b = Button.new({
						text = Sort.LABELS[mode],
						role = "label",
						width = UDim.new(1, 0),
						layoutOrder = i,
						parent = content,
						onActivated = function()
							state.sort = mode
							close()
							Inventory:refresh()
						end,
					})
					b:setSelected(state.sort == mode)
				end
			end
		end,
	})
end

-- ------------------------------------------------------------------ info card

local function preview(parent: Instance, def: any, size: number)
	local vp = Util.create("ViewportFrame", {
		Name = "Preview",
		Size = UDim2.new(1, 0, 0, size),
		LayoutOrder = 1,
		Ambient = Color3.fromRGB(200, 196, 190),
		LightColor = Color3.fromRGB(255, 244, 230),
		LightDirection = Vector3.new(-1, -1.5, -0.6),
		Parent = parent,
	})
	Theme.paint(vp, "BackgroundColor3", "surfaceAlt")
	Style.corner(vp, "large")
	local hint = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "↔ drag to spin",
		Size = UDim2.new(1, 0, 0, 20),
		Position = UDim2.new(0, 0, 1, -22),
		ZIndex = 2,
		Parent = vp,
	})
	Theme.text(hint, "caption", "inkSoft")
	local node = Shared:FindFirstChild("Catalog")
	local Builder = node and Util.tryRequire(node:FindFirstChild("Builder"))
	if not Builder then
		swatchTile(vp, def, size - 30).Position = UDim2.fromOffset(15, 0)
		return vp, function() end
	end
	local okB, model = pcall(Builder.build, def, nil, { detail = "high" }) -- info-card preview: full detail
	if not okB or typeof(model) ~= "Instance" then
		swatchTile(vp, def, size - 30)
		return vp, function() end
	end
	local world = Instance.new("WorldModel")
	world.Parent = vp
	model.Parent = world
	local cam = Instance.new("Camera")
	cam.FieldOfView = 40
	cam.Parent = vp
	vp.CurrentCamera = cam
	local _, ext = (model :: Model):GetBoundingBox()
	local radius = math.max(ext.X, ext.Y, ext.Z) * 0.5 + 0.5
	local dist = radius / math.tan(math.rad(cam.FieldOfView / 2)) * 1.15
	local centre = Vector3.new(0, ext.Y / 2, 0)
	local yaw, pitch = math.rad(30), math.rad(-18)
	local spin = true
	local function aim()
		local rot = CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
		cam.CFrame = CFrame.lookAt(centre + rot:VectorToWorldSpace(Vector3.new(0, 0, dist)), centre)
	end
	aim()
	local conn = RunService.RenderStepped:Connect(function(dt)
		if spin and not Theme.reducedMotion() then
			yaw += dt * (cfg().spinSpeed or 0.6)
			aim()
		end
	end)
	local dragging: InputObject? = nil
	local last: Vector3? = nil
	vp.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging, last, spin = input, input.Position, false
		end
	end)
	local moveConn = UserInputService.InputChanged:Connect(function(input)
		if dragging == nil or last == nil then
			return
		end
		if input == dragging or input.UserInputType == Enum.UserInputType.MouseMovement then
			local d = input.Position - last
			last = input.Position
			yaw -= d.X * 0.01
			pitch = math.clamp(pitch - d.Y * 0.01, math.rad(-60), math.rad(20))
			aim()
		end
	end)
	local endConn = UserInputService.InputEnded:Connect(function(input)
		if input == dragging or input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = nil
		end
	end)
	return vp, function()
		conn:Disconnect()
		moveConn:Disconnect()
		endConn:Disconnect()
	end
end

local function chips(parent: Instance, order: number, list: { string }, tone: string)
	if #list == 0 then
		return
	end
	local f = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order,
		Parent = parent,
	})
	local l = Util.list(Enum.FillDirection.Horizontal, 6)
	pcall(function()
		(l :: any).Wraps = true
	end)
	l.Parent = f
	for i, t in list do
		local p = Style.pill(f, t, tone, i)
		Theme.text(p, "caption", "ink")
	end
end

local function buy(id: string, close: () -> ())
	task.spawn(function()
		local res = SafeNet.invoke("BuyItemWithCoins", { itemId = id })
		if type(res) == "table" and res.ok then
			Store.profile.owned = Store.profile.owned or {}
			Store.profile.owned[id] = true
			Cues.play("reward")
			Fx.play("unlock", nil, { itemId = id })
			Toast.show("Unlocked! It's yours to keep.", "good")
			close()
			Inventory:refresh()
			place(id)
		else
			local n = Theme.tokens.notices
			Toast.show(
				n[(type(res) == "table" and res.reason) or ""] or "You can't buy that right now.",
				"warn"
			)
		end
	end)
end

function Inventory:openInfo(id: string)
	local def = catalog().defs[id]
	if def == nil then
		return
	end
	local cleanup: () -> () = function() end
	Modal.open({
		title = def.name or Format.prettyId(id),
		width = if Root.safeSize().Y < 500 then 720 else 460,
		onClose = function()
			cleanup()
		end,
		build = function(content: Frame, close: () -> ())
			-- short (landscape) screens: preview beside the details, so every
			-- line stays reachable without scrolling past a big picture
			local twoCol = Root.safeSize().Y < 500
			local details: Instance = content
			local previewHost: Instance = content
			if twoCol then
				local cols = Util.create("Frame", {
					Name = "Columns",
					BackgroundTransparency = 1,
					Size = UDim2.fromScale(1, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = 1,
					Parent = content,
				})
				Util.list(
					Enum.FillDirection.Horizontal,
					Theme.space("m"),
					Enum.HorizontalAlignment.Left,
					Enum.VerticalAlignment.Top
				).Parent =
					cols
				previewHost = Util.create("Frame", {
					Name = "PreviewCol",
					BackgroundTransparency = 1,
					Size = UDim2.new(0.42, -6, 0, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = 1,
					Parent = cols,
				})
				Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = previewHost
				details = Util.create("Frame", {
					Name = "DetailsCol",
					BackgroundTransparency = 1,
					Size = UDim2.new(0.58, -6, 0, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					LayoutOrder = 2,
					Parent = cols,
				})
				Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = details
			end
			local _, stop = preview(previewHost, def, if twoCol then 180 else 200)
			cleanup = stop
			local a = Filters.access(def, ctx())
			local meta = categoryLabel(def.category)
			if def.subcategory then
				meta ..= ` · {Format.prettyId(def.subcategory)}`
			end
			meta ..= ` · {(cfg().sizeLabels or {})[Filters.sizeBucket(def)] or ""}`
			Style.label(details, meta, "caption", "inkSoft", 2)
			-- colour slots
			local slots = {}
			for _, s in def.colorSlots or {} do
				table.insert(slots, `● {Format.prettyId(s)}`)
			end
			chips(details, 3, slots, "surfaceAlt")
			-- friendly tags
			local tags = {}
			for _, s in def.styles or {} do
				table.insert(tags, Format.prettyId(s))
			end
			local tt = {}
			for t, w in def.themeTags or {} do
				table.insert(tt, { t = t, w = w })
			end
			table.sort(tt, function(x, y)
				return x.w > y.w
			end)
			for i, x in tt do
				if i > 5 then
					break
				end
				table.insert(tags, tagLabel(x.t))
			end
			for _, t in def.tags or {} do
				table.insert(tags, tagLabel(t))
			end
			-- styles and theme tags overlap ("Fantasy" twice): dedupe, cap at 6 + "+N"
			local shown, more = Format.uniqueCapped(tags, 6)
			if more > 0 then
				table.insert(shown, `+{more}`)
			end
			chips(details, 4, shown, "secondarySoft")
			if Store.theme then
				local fit = Filters.themeFit(def, Store.theme)
				Style.label(
					content,
					if fit >= 0.5
						then `Great for “{Store.theme.title}”`
						elseif fit >= Filters.FIT_THRESHOLD then `✓ Fits “{Store.theme.title}”`
						else "Not much of a match for this theme",
					"caption",
					if fit >= Filters.FIT_THRESHOLD then "good" else "inkSoft",
					5
				)
			end
			-- unlock
			local row = Util.create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, Theme.tap()),
				LayoutOrder = 6,
				Parent = details,
			})
			Util.list(
				Enum.FillDirection.Horizontal,
				6,
				Enum.HorizontalAlignment.Left,
				Enum.VerticalAlignment.Center
			).Parent =
				row
			if a.state == "buy" then
				local afford = (Store.wallet and Store.wallet.coins or 0) >= (a.price or 0)
				local b = Button.new({
					text = `Buy for {a.price} coins`,
					icon = "coin",
					style = "primary",
					layoutOrder = 1,
					parent = row,
					onActivated = function()
						if afford then
							buy(id, close)
						else
							Toast.show("Not enough coins yet: rounds and quests earn more!", "info")
						end
					end,
				})
				b:setEnabled(afford)
			elseif a.state == "locked" then
				Style.label(row, `{Theme.glyph("lock")} {a.text}`, "label", "inkSoft", 1, {
					Size = UDim2.fromScale(1, 1),
					AutomaticSize = Enum.AutomaticSize.None,
				})
			else
				Button.new({
					text = if picker then "Choose" else "Place",
					icon = "plus",
					style = "primary",
					layoutOrder = 1,
					parent = row,
					onActivated = function()
						close()
						place(id)
					end,
				})
			end
			local fav = Lists.isFavorite(favorites, id)
			IconButton.new({
				glyph = if fav then Theme.glyph("heart") else "♡",
				label = if fav then "Unfavourite" else "Favourite",
				layoutOrder = 2,
				parent = row,
				onActivated = function()
					if not fav and #favorites.folders > 1 then
						close()
						Inventory:chooseFolder(id)
					else
						Inventory:toggleFavorite(id)
						close()
					end
				end,
			})
			IconButton.new({
				glyph = "hotbar",
				label = "Add to hotbar",
				layoutOrder = 3,
				parent = row,
				onActivated = function()
					local slot = Lists.hotbarSlotOf(hotbar, id) or Lists.hotbarFirstFree(hotbar) or 9
					Inventory:setHotbar(slot, id)
					Toast.show(`Added to hotbar slot {slot}.`, "good", 1.5)
				end,
			})
			-- more from this collection
			local sameCollection = Query.collection(catalog(), def.collection, id)
			if #sameCollection > 0 then
				Style.label(details, `More from {def.collection}`, "label", "ink", 7)
				local strip = Util.create("ScrollingFrame", {
					BackgroundTransparency = 1,
					BorderSizePixel = 0,
					Size = UDim2.new(1, 0, 0, 96),
					CanvasSize = UDim2.new(),
					AutomaticCanvasSize = Enum.AutomaticSize.X,
					ScrollingDirection = Enum.ScrollingDirection.X,
					ScrollBarThickness = 0,
					LayoutOrder = 8,
					SelectionGroup = true,
					Parent = details,
				})
				Util.list(Enum.FillDirection.Horizontal, 6).Parent = strip
				for i, d in sameCollection do
					local b = Util.create("TextButton", {
						Text = "",
						AutoButtonColor = false,
						Size = UDim2.fromOffset(80, 92),
						LayoutOrder = i,
						SelectionImageObject = Theme.selectionRing(),
						Parent = strip,
					})
					Theme.paint(b, "BackgroundColor3", "surface")
					Style.corner(b, "medium")
					swatchTile(b, d, 64).Position = UDim2.fromOffset(8, 4)
					local n = Util.create("TextLabel", {
						BackgroundTransparency = 1,
						Text = d.name,
						TextTruncate = Enum.TextTruncate.AtEnd,
						Size = UDim2.new(1, -4, 0, 20),
						Position = UDim2.new(0, 2, 1, -22),
						Parent = b,
					})
					Theme.text(n, "caption", "ink")
					Anim.bindPress(b)
					b.Activated:Connect(function()
						close()
						Inventory:openInfo(d.id)
					end)
				end
			end
		end,
	})
end

function Inventory:chooseFolder(id: string)
	Modal.open({
		title = "Save to…",
		build = function(content: Frame, close: () -> ())
			for i, f in favorites.folders do
				Button.new({
					text = `{f.name} ({#f.items})`,
					icon = "folder",
					width = UDim.new(1, 0),
					layoutOrder = i,
					parent = content,
					onActivated = function()
						close()
						Inventory:toggleFavorite(id, f.id)
					end,
				})
			end
		end,
	})
end

function Inventory:newFolder()
	Modal.open({
		title = "New folder",
		build = function(content: Frame, close: () -> ())
			local box = SearchBox.new({ placeholder = "Folder name", parent = content, layoutOrder = 1 })
			Button.new({
				text = "Create",
				style = "primary",
				layoutOrder = 2,
				parent = content,
				onActivated = function()
					local nextFav, fid, reason =
						Lists.createFolder(favorites, box:get(), cfg().maxFolders or 8)
					if fid == nil then
						Toast.show(Theme.tokens.notices[reason or ""] or "Pick a different name.", "warn")
						return
					end
					favorites = nextFav
					state.folder = fid
					close()
					Inventory:renderFolders()
					Inventory:refresh()
				end,
			})
		end,
	})
end

function Inventory:renderFolders()
	local row = refs.folders
	if row == nil then
		return
	end
	for _, ch in row:GetChildren() do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
	row.Visible = state.source == "favorites"
	if not row.Visible then
		return
	end
	local all = Button.new({
		text = "All",
		role = "caption",
		height = 36,
		layoutOrder = 0,
		parent = row,
		onActivated = function()
			state.folder = nil
			Inventory:renderFolders()
			Inventory:refresh()
		end,
	})
	all:setSelected(state.folder == nil)
	for i, f in favorites.folders do
		local b = Button.new({
			text = `{f.name}`,
			role = "caption",
			height = 36,
			layoutOrder = i,
			parent = row,
			onActivated = function()
				state.folder = f.id
				Inventory:renderFolders()
				Inventory:refresh()
			end,
		})
		b:setSelected(state.folder == f.id)
	end
	Button.new({
		text = "New folder",
		icon = "＋",
		role = "caption",
		height = 36,
		layoutOrder = 99,
		parent = row,
		onActivated = function()
			Inventory:newFolder()
		end,
	})
end

-- ------------------------------------------------------------------ hotbar

function Inventory:renderHotbar()
	scheduleLayoutSave()
	local bar = refs.hotbar
	if bar == nil then
		return
	end
	for i = 1, Lists.HOTBAR do
		local slot = refs.hotSlots[i]
		local id = hotbar[i]
		local def = id and catalog().defs[id]
		for _, ch in slot.tile:GetChildren() do
			if ch:IsA("GuiObject") then
				ch:Destroy()
			end
		end
		if def then
			swatchTile(slot.tile, def, 40).Position = UDim2.fromOffset(2, 2)
		end
		slot.key.Text = tostring(i)
		slot.button.Visible = def ~= nil or i == (Lists.hotbarFirstFree(hotbar) or 0)
	end
	bar.Visible = Store.isBuildPhase()
		and not Store.isSpectator()
		and refs.sheet ~= nil
		and refs.sheet.Visible
		and not refs.hotbarNoRoom
		and not Root.toastCovering -- a notice is borrowing this row for a moment
end

local function useHotbar(i: number): boolean
	local id = hotbar[i]
	if id == nil then
		return false
	end
	place(id)
	Anim.pop(refs.hotSlots[i].button)
	return true
end

local function buildHotbar()
	local bar = Util.create("ScrollingFrame", {
		Name = "Hotbar",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(9 * 50, 52),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		AnchorPoint = Vector2.new(0.5, 1),
		Visible = false,
		SelectionGroup = true,
		Parent = Root.layer("Panels"),
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		4,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		bar
	refs.hotbar = bar
	refs.hotSlots = {}
	for i = 1, Lists.HOTBAR do
		local b = Util.create("TextButton", {
			Name = "Slot" .. i,
			Text = "",
			AutoButtonColor = false,
			Size = UDim2.fromOffset(46, 46),
			LayoutOrder = i,
			SelectionImageObject = Theme.selectionRing(),
			Parent = bar,
		})
		Theme.paint(b, "BackgroundColor3", "surface")
		b.BackgroundTransparency = 0.1
		Style.corner(b, "medium")
		Style.stroke(b, "stroke")
		local tile =
			Util.create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = b })
		local key = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = tostring(i),
			Size = UDim2.fromOffset(14, 14),
			Position = UDim2.fromOffset(3, 1),
			ZIndex = 3,
			Parent = b,
		})
		Theme.text(key, "caption", "inkSoft")
		Anim.bindPress(b)
		local downAt = 0
		b.MouseButton1Down:Connect(function()
			downAt = os.clock()
		end)
		b.Activated:Connect(function()
			if hotbar[i] and os.clock() - downAt > 0.6 then
				Inventory:setHotbar(i, nil) -- long-press clears
				Toast.show(`Cleared hotbar slot {i}.`, "info", 1.5)
			elseif not useHotbar(i) then
				Toast.show("Open an item's ⓘ card and tap to pin it here.", "info", 2)
			end
		end)
		refs.hotSlots[i] = { button = b, tile = tile, key = key }
	end
end

-- Hotbar geometry comes from the palette's TARGET size (Palette:getExtent),
-- in safe-area coordinates, never from a mid-tween AbsolutePosition.
--   portrait: a row centred just above the sheet, between the camera bar
--             (left) and the floating tool column (right)
--   landscape: a row at the bottom of the free area, between the camera
--             bar and the floating column beside the side panel
local function placeHotbar()
	local bar = refs.hotbar
	if bar == nil then
		return
	end
	local safe = Root.safeSize()
	local okX, extent = Util.call(registry.Palette, "getExtent")
	local bp = Root.breakpoint()
	local ext = if okX and type(extent) == "number" then extent else bp.paletteSize
	local tb = Theme.tokens.toolbar
	local gutter = tb.button + tb.margin * 2 -- camera bar / floating column lanes
	local slotsW = 9 * 50
	if bp.paletteDock == "bottom" then
		local w = math.min(slotsW, safe.X - gutter * 2)
		bar.AnchorPoint = Vector2.new(0.5, 1)
		bar.Size = UDim2.fromOffset(w, 52)
		bar.Position = UDim2.fromOffset(safe.X / 2, safe.Y - 8 - ext - 8)
		-- no room between the HUD and a tall sheet: hide rather than overlap
		refs.hotbarNoRoom = (safe.Y - 8 - ext - 8 - 52) < Root.hudBottom() + 4
	else
		refs.hotbarNoRoom = false
		local left = gutter
		local right = safe.X - 8 - ext - 8 - gutter
		local w = math.max(0, math.min(slotsW, right - left))
		bar.AnchorPoint = Vector2.new(0.5, 1)
		bar.Size = UDim2.fromOffset(w, 52)
		bar.Position = UDim2.fromOffset(left + (right - left) / 2, safe.Y - 8)
	end
end

-- ------------------------------------------------------------------ mount

-- Builds the inventory into `view` (the palette's Items area). `sheet` is the
-- palette frame (for drag-out detection and the hotbar position).
function Inventory:mount(view: Instance, sheet: GuiObject?)
	refs.sheet = sheet
	local top = Util.create("Frame", {
		Name = "Toolbar",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, Theme.tap()),
		LayoutOrder = 1,
		Parent = view,
	})
	refs.search = SearchBox.new({
		placeholder = "Search items",
		parent = top,
		onChanged = function(t)
			state.text = t
			state.shown = 1
			if t ~= "" and state.source == "collection" and state.collection == nil then
				state.source = "all"
				refs.sources:select("all", true)
			end
			Inventory:refresh()
		end,
	})
	refs.search.instance.Size = UDim2.new(1, -(3 * 52), 1, 0)
	-- the toolbar always shows three icons (filters + sort + view, or filters + ⋯)
	local tools = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(0, 3 * 52, 1, 0),
		Position = UDim2.fromScale(1, 0),
		AnchorPoint = Vector2.new(1, 0),
		Parent = top,
	})
	refs.tools = tools
	Util.list(Enum.FillDirection.Horizontal, 4, Enum.HorizontalAlignment.Right, Enum.VerticalAlignment.Center).Parent =
		tools
	refs.filterIcon = IconButton.new({
		glyph = "settings",
		label = "Filters",
		layoutOrder = 1,
		parent = tools,
		onActivated = function()
			Inventory:openFilters()
		end,
	})
	refs.sortIcon = IconButton.new({
		glyph = "↕",
		label = "Sort",
		layoutOrder = 2,
		parent = tools,
		onActivated = function()
			Inventory:openSort()
		end,
	})
	refs.moreIcon = IconButton.new({
		glyph = "⋯",
		label = "More: lists, sort and view",
		layoutOrder = 4,
		parent = tools,
		onActivated = function()
			Inventory:openMore()
		end,
	})
	refs.moreIcon.instance.Visible = false
	refs.viewBtn = IconButton.new({
		glyph = "☰",
		label = "Grid or list",
		layoutOrder = 3,
		parent = tools,
		onActivated = function()
			state.view = if state.view == "grid" then "list" else "grid"
			Inventory:refresh()
		end,
	})
	-- hidden labelled proxies so filter count / sort label read as words too
	refs.filterBtn = {
		setText = function(_: any, t: string)
			refs.filterIcon:setBadge(string.match(t, "%d+"))
		end,
	}
	refs.sortBtn = {
		setText = function(_: any, _t: string) end,
	}

	refs.sources = Tabs.new({
		tabs = {
			{ id = "all", label = "All", icon = "sparkle" },
			{ id = "favorites", label = "Favourites", icon = Theme.glyph("heart") },
			{ id = "recents", label = "Recent", icon = "clock" },
			{ id = "collection", label = "Collections", icon = "folder" },
		},
		selected = "all",
		height = 44,
		layoutOrder = 2,
		parent = view,
		onChanged = function(id)
			state.source = id
			state.collection = nil
			state.folder = nil
			state.shown = 1
			Inventory:renderFolders()
			Inventory:refresh()
		end,
	})
	local folders = Util.create("ScrollingFrame", {
		Name = "Folders",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 40),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = 3,
		Visible = false,
		Parent = view,
	})
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		folders
	refs.folders = folders
	local chipsRow = Util.create("ScrollingFrame", {
		Name = "Chips",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 40),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = 4,
		Visible = false,
		Parent = view,
	})
	Util.list(Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		chipsRow
	refs.chips = chipsRow
	local results = Util.create("ScrollingFrame", {
		Name = "Results",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -(Theme.tap() + 44 + 22 + 30)),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		LayoutOrder = 6,
		SelectionGroup = true,
		Parent = view,
	})
	results.ScrollBarImageColor3 = Theme.color("stroke")
	Util.padding(4, 2, 12, 2).Parent = results
	refs.results = results
	refs.grid = Util.create("UIGridLayout", {
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	refs.listLayout = Util.list(Enum.FillDirection.Vertical, 6)
	-- results fill whatever height the folders/chips rows leave
	-- Sheet.fit keeps two full rows of cards visible: on short sheets the
	-- source tabs fold into the "⋯" menu (compact) and tiles shrink to fit.
	local function fit()
		local sz = if view:IsA("GuiObject") then (view :: GuiObject).AbsoluteSize else Vector2.new(360, 300)
		if sz.Y <= 0 then
			return
		end
		local extra = 0
		for _, ch in { folders, chipsRow, refs.pickerBanner } do
			if ch and ch.Visible then
				extra += ch.AbsoluteSize.Y + 6
			end
		end
		local sh = cfg().sheet
		local nextFit = if sh then Sheet.fit(sz.X - 4, sz.Y, sh, extra) else nil
		local compact = nextFit ~= nil and nextFit.compact
		refs.sources.instance.Visible = not compact
		refs.sortIcon.instance.Visible = not compact
		refs.viewBtn.instance.Visible = not compact
		refs.moreIcon.instance.Visible = compact
		-- compact toolbar shows two icons: give the search the room back
		local icons = if compact then 2 else 3
		refs.search.instance.Size = UDim2.new(1, -(icons * 52), 1, 0)
		refs.tools.Size = UDim2.new(0, icons * 52, 1, 0)
		refs.compact = compact
		local used = 0
		for _, ch in view:GetChildren() do
			if ch:IsA("GuiObject") and ch ~= results and ch.Visible then
				used += ch.AbsoluteSize.Y + 6
			end
		end
		results.Size = UDim2.new(1, 0, 1, -used)
		local changed = layoutFit == nil or nextFit == nil or nextFit.tile ~= layoutFit.tile
		layoutFit = nextFit
		if changed then
			Inventory:refresh()
		else
			Inventory:updateThumbs()
		end
	end
	results:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		Inventory:updateThumbs()
	end)
	folders:GetPropertyChangedSignal("Visible"):Connect(fit)
	chipsRow:GetPropertyChangedSignal("Visible"):Connect(fit)
	if view:IsA("GuiObject") then
		view:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	end
	task.defer(fit)

	buildHotbar()
	if sheet then
		sheet:GetPropertyChangedSignal("AbsolutePosition"):Connect(placeHotbar)
		sheet:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeHotbar)
		sheet:GetPropertyChangedSignal("Visible"):Connect(function()
			Inventory:renderHotbar()
		end)
	end
	refs.pickerBanner = Util.create("TextButton", {
		Name = "PickerBanner",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.new(1, 0, 0, 36),
		LayoutOrder = 0,
		Visible = false,
		SelectionImageObject = Theme.selectionRing(),
		Parent = view,
	})
	Theme.paint(refs.pickerBanner, "BackgroundColor3", "accentSoft")
	Theme.text(refs.pickerBanner, "caption", "ink")
	Style.corner(refs.pickerBanner, "pill")
	refs.pickerBanner.Activated:Connect(function()
		picker = nil
		Inventory:refreshPickerBanner()
	end)
	task.defer(function()
		placeHotbar()
		self:renderHotbar()
		self:refresh()
	end)
end

function Inventory:refreshPickerBanner()
	local b = refs.pickerBanner
	if b == nil then
		return
	end
	b.Visible = picker ~= nil
	b.Text = if picker then `{picker.title}  ·  tap to cancel ✕` else ""
	self:refresh()
end

-- Browse in picker mode: the next tapped item goes to onPick instead of Build.
function Inventory:pick(title: string, filter: { [string]: any }?, onPick: (string) -> ())
	picker = { title = title, filter = filter, onPick = onPick }
	Util.call(registry.Palette, "setMode", "items")
	Util.call(registry.Palette, "setSnap", "half")
	self:refreshPickerBanner()
end

function Inventory:cancelPick()
	picker = nil
	self:refreshPickerBanner()
end

function Inventory:catalog(): any
	return catalog()
end

function Inventory:Init(reg: any)
	registry = reg
end

-- Debounced save of hotbar + favourite folders (SaveInventoryLayout).
local lastLayoutKey: string? = nil
local saveScheduled = false
local layoutLoaded = false
scheduleLayoutSave = function()
	if not layoutLoaded or saveScheduled then
		return
	end
	saveScheduled = true
	task.delay(2, function()
		saveScheduled = false
		local layout = Lists.toLayout(favorites, hotbar)
		local key = Lists.layoutKey(layout)
		if key ~= lastLayoutKey then
			local res = SafeNet.invoke("SaveInventoryLayout", layout)
			if type(res) == "table" and res.ok then
				lastLayoutKey = key
			end
		end
	end)
end

function Inventory:Start()
	Store.ProfileChanged:connect(function(p)
		if type(p) == "table" and not layoutLoaded and (p.hotbar ~= nil or p.favoriteFolders ~= nil) then
			local fav, bar = Lists.fromLayout({ hotbar = p.hotbar, folders = p.favoriteFolders })
			if fav then
				favorites = fav
			end
			if next(bar) ~= nil then
				hotbar = bar
			end
			layoutLoaded = true
			lastLayoutKey = Lists.layoutKey(Lists.toLayout(favorites, hotbar))
			self:renderHotbar()
		end
		if type(p) == "table" and type(p.favorites) == "table" then
			-- keep folders; add anything the server knows that we don't
			for _, id in p.favorites do
				if not Lists.isFavorite(favorites, id) then
					favorites = Lists.addFavorite(favorites, id, nil, 10000)
				end
			end
		end
		if type(p) == "table" and type(p.recents) == "table" and #recents == 0 then
			recents = table.clone(p.recents)
		end
		self:refresh()
	end)
	Store.WalletChanged:connect(function()
		self:refresh()
	end)
	Store.Briefing:connect(function()
		self:refresh()
	end)
	Store.PhaseChanged:connect(function()
		picker = nil
		self:renderHotbar()
	end)
	Store.RoleChanged:connect(function()
		self:renderHotbar()
	end)
	Root.BreakpointChanged:connect(placeHotbar)
	Root.ToastCoveringChanged:connect(function()
		Inventory:renderHotbar()
	end)
	task.defer(function()
		Util.connect(registry.Palette, "LayoutChanged", function()
			placeHotbar()
			Inventory:renderHotbar()
		end)
	end)
	UserInputService.InputChanged:Connect(trackDrag)
	UserInputService.InputEnded:Connect(function(input)
		local p = press
		if p and (input == p.input or input.UserInputType == Enum.UserInputType.MouseButton1) then
			press = nil
		end
		local d = dragInput
		if draggingId and (input == d or input.UserInputType == Enum.UserInputType.MouseButton1) then
			draggingId, dragInput = nil, nil
			local pos = input.Position
			local overUi = overSheet(pos)
			local b = build()
			local okD, dragging = Util.call(b, "isDraggingFromInventory")
			if not okD or dragging ~= false then
				local _, res = Util.call(b, "endDragFromInventory", Vector2.new(pos.X, pos.Y), overUi)
				if failed(res) then
					Toast.show(reasonText(res), "warn")
				elseif not overUi then
					Fx.play("place", nil, { source = "inventory" })
				end
			end
			if overUi then
				Util.call(registry.Palette, "setSnap", "half")
			end
		end
	end)
	task.defer(function()
		Util.connect(build(), "SelectionChanged", function(sel: any)
			-- the selection toolbar takes the hotbar's spot
			if refs.hotbar then
				local active = type(sel) == "table" and (sel.kind == "item" or sel.uids ~= nil)
				refs.hotbar.Visible = not active
					and Store.isBuildPhase()
					and refs.sheet
					and refs.sheet.Visible
			end
		end)
	end)
	-- Keys 1–9: use the hotbar slot; empty slots pass through. Camera modes
	-- moved to Shift+1..6 (and V cycles), so plain digits are the hotbar's.
	local keys = {
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.Four,
		Enum.KeyCode.Five,
		Enum.KeyCode.Six,
		Enum.KeyCode.Seven,
		Enum.KeyCode.Eight,
		Enum.KeyCode.Nine,
	}
	ContextActionService:BindActionAtPriority("SpruceHotbar", function(_, st, input)
		if
			st ~= Enum.UserInputState.Begin
			or not Store.isBuildPhase()
			or UserInputService:GetFocusedTextBox()
			-- Shift+1..6 are camera modes (Input controller)
			or UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
		then
			return Enum.ContextActionResult.Pass
		end
		local slot = Lists.keyToSlot(input.KeyCode.Name)
		if slot and useHotbar(slot) then
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.ContextActionPriority.High.Value, table.unpack(keys))
end

return Inventory
