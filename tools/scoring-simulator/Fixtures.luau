--!strict
--[[
	Synthetic catalog / room builders shared by the scoring unit tests, the
	simulator and the theme linter. Lets scoring be exercised before (and
	independently of) the real catalog in data/items.
]]
local Types = require("../../src/shared/Types")

type ItemDef = Types.ItemDef
type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem

local Fixtures = {}

export type ItemOpts = {
	footprint: { number }?,
	height: number?,
	colors: { [string]: string }?,
	tags: { string }?,
	light: boolean?,
	lightColor: string?,
	brightness: number?,
	surfaces: { string }?,
	unlock: string?,
}

function Fixtures.item(id: string, category: string, themeTags: { [string]: number }, o: ItemOpts?): ItemDef
	local opts: ItemOpts = o or {}
	local colors = opts.colors or { main = "#A07850" }
	local slots = {}
	for k in colors do
		table.insert(slots, k)
	end
	table.sort(slots)
	local def: any = {
		id = id,
		name = id,
		family = id,
		category = category,
		footprint = opts.footprint or { 2, 2 },
		height = opts.height or 2,
		surfaces = opts.surfaces or { "floor" },
		rotations = { 0, 90, 180, 270 },
		colorSlots = slots,
		defaultColors = colors,
		materialOptions = {},
		mountPoints = {},
		tags = opts.tags or {},
		themeTags = themeTags,
		rarity = "common",
		unlock = { type = opts.unlock or "free" },
		cost = { coins = 0 },
		asset = { status = "procedural", fallback = "box" },
	}
	if opts.light then
		def.light = {
			kind = "point",
			defaultColor = opts.lightColor or "#FFB25A",
			defaultBrightness = opts.brightness or 1,
			defaultRange = 10,
			castsShadows = false,
		}
	end
	return def :: ItemDef
end

export type CatalogLike = {
	items: { [string]: ItemDef },
	get: (self: CatalogLike, id: string) -> ItemDef?,
	all: (self: CatalogLike) -> { ItemDef },
}

function Fixtures.catalog(defs: { ItemDef } | { [string]: ItemDef }): CatalogLike
	local byId: { [string]: ItemDef } = {}
	for _, d in defs :: any do
		byId[d.id] = d
	end
	local list = {}
	for _, d in byId do
		table.insert(list, d)
	end
	table.sort(list, function(a: ItemDef, b: ItemDef): boolean
		return a.id < b.id
	end)
	local cat = {} :: CatalogLike
	cat.items = byId
	cat.get = function(_self: CatalogLike, id: string): ItemDef?
		return byId[id]
	end
	cat.all = function(_self: CatalogLike): { ItemDef }
		return list
	end
	return cat
end

export type Placement = {
	itemId: string,
	x: number?,
	z: number?,
	y: number?,
	rotation: number?,
	surface: string?,
	wallIndex: number?,
	colors: { [string]: string }?,
	brightness: number?,
}

function Fixtures.room(placements: { Placement }, o: { [string]: any }?): RoomState
	local opts: { [string]: any } = o or {}
	local items: { [number]: PlacedItem } = {}
	local uid = 0
	local lights = 0
	for _, p in placements do
		uid += 1
		local placed: any = {
			uid = uid,
			itemId = p.itemId,
			surface = p.surface or "floor",
			cell = { x = p.x or 0, y = p.y or 0, z = p.z or 0 },
			rotation = p.rotation or 0,
			wallIndex = p.wallIndex,
			colors = p.colors or {},
			materials = {},
			placedAt = uid,
		}
		if p.brightness then
			placed.light = { color = "#FFB25A", brightness = p.brightness, range = 10 }
		end
		items[uid] = placed
	end
	local walls: any = opts.walls or {}
	local room: any = {
		schemaVersion = 1,
		ownerUserId = opts.owner or 1,
		templateId = opts.templateId or "square_small",
		size = opts.size or "M",
		tweaks = {},
		name = "Test Room",
		items = items,
		walls = walls,
		floor = opts.floor
			or { style = "planks", color = "#B08A63", material = { material = "wood", wood = "oak" } },
		ambient = { timeOfDay = opts.timeOfDay or 20, preset = "custom" },
		canvases = opts.canvases or {},
		pipes = {},
		nextUid = uid + 1,
		itemCount = uid,
		lightCount = lights,
		submittedAt = opts.submittedAt,
	}
	return room :: RoomState
end

function Fixtures.wall(paint: string, pattern: string?, patternColor: string?): any
	return {
		paint = paint,
		pattern = pattern or "plain",
		patternColor = patternColor or paint,
		patternScale = 1,
		wainscoting = false,
		baseboard = true,
		crownMolding = false,
	}
end

-- A small synthetic catalog that covers every launch-theme vocabulary tag.
function Fixtures.standardCatalog(): CatalogLike
	local I = Fixtures.item
	local defs: { ItemDef } = {
		I("cozy_sofa", "seating", { cozy = 1, soft = 0.8, rustic = 0.3 }, {
			footprint = { 6, 3 },
			height = 3,
			colors = { frame = "#8A5A3A", cushion = "#C9A27A" },
			tags = { "seat", "focal_candidate" },
		}),
		I(
			"armchair",
			"seating",
			{ cozy = 0.8, soft = 0.6, vintage = 0.4 },
			{ colors = { main = "#9A6040" }, tags = { "seat" } }
		),
		I("candle_cluster", "lighting", { candlelight = 1, cozy = 0.5, arcane = 0.3 }, {
			footprint = { 1, 1 },
			height = 1,
			colors = { wax = "#F3E6C8", holder = "#8A6A3A" },
			light = true,
		}),
		I(
			"candelabra",
			"lighting",
			{ candlelight = 0.9, gothic = 0.6, gold = 0.3 },
			{ colors = { main = "#B08D3A" }, light = true }
		),
		I("bookshelf_tall", "storage", { books = 1, study = 0.6, wood = 0.5 }, {
			footprint = { 4, 1.5 },
			height = 7,
			colors = { wood = "#6B4A2E", books = "#7A3E5A" },
		}),
		I(
			"book_stack",
			"props",
			{ books = 0.8, study = 0.4 },
			{ footprint = { 1, 1 }, height = 1, colors = { main = "#6A3E7A" } }
		),
		I(
			"crystal_ball",
			"props",
			{ arcane = 1, crystal = 0.8 },
			{ footprint = { 1, 1 }, height = 1, colors = { main = "#7E5ABF" } }
		),
		I(
			"spell_tome_stand",
			"props",
			{ arcane = 0.9, books = 0.5, candlelight = 0.2 },
			{ colors = { main = "#5A3A8A" } }
		),
		I("globe", "props", { globe = 1, study = 0.5, vintage = 0.3 }, { colors = { main = "#3A6A9A" } }),
		I(
			"wool_rug",
			"rugs",
			{ rug = 1, soft = 0.6, cozy = 0.5 },
			{ footprint = { 6, 4 }, height = 0.5, colors = { main = "#A0502E" } }
		),
		I(
			"oak_table",
			"tables",
			{ wood = 1, rustic = 0.7 },
			{ footprint = { 4, 3 }, height = 3, colors = { main = "#8A6038" }, tags = { "table" } }
		),
		I(
			"desk",
			"tables",
			{ study = 1, office = 0.6, wood = 0.4 },
			{ footprint = { 4, 2 }, height = 3, colors = { main = "#5A3E2A" }, tags = { "desk" } }
		),
		I(
			"fern",
			"plants",
			{ plants = 1, nature = 0.8 },
			{ colors = { leaves = "#3E8A3A", pot = "#A0603A" } }
		),
		I(
			"flower_vase",
			"plants",
			{ floral = 1, plants = 0.5, spring = 0.4, garden = 0.4 },
			{ colors = { main = "#D06A9A" } }
		),
		I("neon_sign", "lighting", { neon = 1, retro = 0.4, eighties = 0.6 }, {
			surfaces = { "wall" },
			colors = { main = "#FF2AD0" },
			light = true,
			lightColor = "#FF40E0",
		}),
		I(
			"chrome_lamp",
			"lighting",
			{ chrome = 1, modern = 0.8, minimal = 0.4 },
			{ colors = { main = "#C8CCD2" }, light = true, lightColor = "#DDEEFF" }
		),
		I(
			"server_rack",
			"storage",
			{ tech = 1, scifi = 0.6, metal = 0.6 },
			{ footprint = { 2, 2 }, height = 6, colors = { main = "#40485A" } }
		),
		I(
			"space_window",
			"wall_decor",
			{ space = 1, scifi = 0.8 },
			{ surfaces = { "wall" }, colors = { main = "#1A2A5A" } }
		),
		I(
			"toy_chest",
			"storage",
			{ toys = 1, kids = 0.8, colorful = 0.6 },
			{ colors = { main = "#E04040", lid = "#40A0E0" } }
		),
		I(
			"plush_bear",
			"props",
			{ plush = 1, toys = 0.6, kids = 0.6, soft = 0.4 },
			{ footprint = { 1, 1 }, colors = { main = "#C08A5A" } }
		),
		I("bed_soft", "beds", { sleep = 1, soft = 0.8, cozy = 0.6 }, {
			footprint = { 5, 7 },
			height = 2.5,
			colors = { frame = "#7A5A3A", sheets = "#D8C8B0" },
			tags = { "bed", "focal_candidate" },
		}),
		I(
			"skull_shelf",
			"wall_decor",
			{ bones = 1, spooky = 0.8, gothic = 0.4 },
			{ surfaces = { "wall" }, colors = { main = "#D8D0C0" } }
		),
		I(
			"gothic_mirror",
			"wall_decor",
			{ mirror = 1, gothic = 0.8, spooky = 0.4 },
			{ surfaces = { "wall" }, colors = { main = "#3A2A3A" } }
		),
		I(
			"grandfather_clock",
			"storage",
			{ clock = 1, vintage = 0.6, dark_wood = 0.6 },
			{ footprint = { 2, 1.5 }, height = 7, colors = { main = "#4A2A1A" } }
		),
		I(
			"velvet_throne",
			"seating",
			{ luxury = 1, velvet = 1, gold = 0.6 },
			{ colors = { main = "#7A1A4A", trim = "#C8A040" }, tags = { "seat", "focal_candidate" } }
		),
		I("gold_statue", "props", { gold = 1, luxury = 0.8, art = 0.5 }, { colors = { main = "#D4AF37" } }),
		I(
			"painting",
			"wall_decor",
			{ art = 1, vintage = 0.3 },
			{ surfaces = { "wall" }, colors = { main = "#6A8AB0" } }
		),
		I(
			"record_player",
			"props",
			{ music = 1, retro = 0.8, seventies = 0.6, vintage = 0.5 },
			{ colors = { main = "#8A5A2A" } }
		),
		I(
			"pipe_shelf",
			"structure",
			{ pipes = 1, industrial = 1, metal = 0.6 },
			{ surfaces = { "wall" }, colors = { main = "#5A5A60" } }
		),
		I(
			"stone_altar",
			"tables",
			{ stone = 1, arcane = 0.4, gothic = 0.3 },
			{ colors = { main = "#8A8A8A" }, tags = { "table" } }
		),
		I(
			"bath_tub",
			"kitchen_bath",
			{ bath = 1, zen = 0.4, luxury = 0.3 },
			{ footprint = { 5, 3 }, colors = { main = "#F0F0F0" } }
		),
		I("bonsai", "plants", { zen = 1, japanese = 1, plants = 0.6 }, { colors = { main = "#4A7A3A" } }),
		I(
			"beach_chair",
			"seating",
			{ beach = 1, ocean = 0.6, sports = 0.3 },
			{ colors = { main = "#40B0D0" }, tags = { "seat" } }
		),
		I("aquarium", "props", { ocean = 1, underwater = 1 }, { colors = { main = "#2A8AB0" } }),
		I(
			"bakery_oven",
			"kitchen_bath",
			{ bakery = 1, kitchen = 0.8, pastry = 0.6 },
			{ colors = { main = "#B05A3A" } }
		),
		I(
			"cake_stand",
			"props",
			{ pastry = 1, bakery = 0.6 },
			{ footprint = { 1, 1 }, colors = { main = "#F0B0C0" } }
		),
		I(
			"kitchen_counter",
			"kitchen_bath",
			{ kitchen = 1, modern = 0.3 },
			{ footprint = { 4, 2 }, height = 3, colors = { main = "#E0D8C8" } }
		),
		I(
			"villain_monitor",
			"props",
			{ villain = 1, tech = 0.6, office = 0.5 },
			{ colors = { main = "#3A1A4A" } }
		),
		I(
			"office_chair",
			"seating",
			{ office = 1, modern = 0.4 },
			{ colors = { main = "#30303A" }, tags = { "seat" } }
		),
		I(
			"snow_globe",
			"props",
			{ winter = 1, holiday = 0.6, festive = 0.4 },
			{ footprint = { 1, 1 }, colors = { main = "#D0E8F8" } }
		),
		I(
			"gift_pile",
			"props",
			{ holiday = 1, festive = 1, toys = 0.3 },
			{ colors = { main = "#D03030", ribbon = "#30A040" } }
		),
		I(
			"pumpkin",
			"props",
			{ autumn = 1, halloween = 0.8, rustic = 0.3 },
			{ colors = { main = "#E07020" } }
		),
		I(
			"jack_o_lantern",
			"lighting",
			{ halloween = 1, spooky = 0.6, festive = 0.5 },
			{ colors = { main = "#E06010" }, light = true }
		),
		I(
			"garden_bench",
			"seating",
			{ garden = 1, spring = 0.6, nature = 0.4 },
			{ colors = { main = "#6A8A4A" }, tags = { "seat" } }
		),
		I("dumbbell_rack", "props", { sports = 1, metal = 0.5 }, { colors = { main = "#40404A" } }),
		I(
			"vintage_radio",
			"props",
			{ vintage = 1, retro = 0.6, music = 0.4 },
			{ footprint = { 1, 1 }, colors = { main = "#8A4A2A" } }
		),
		I(
			"dark_wood_cabinet",
			"storage",
			{ dark_wood = 1, luxury = 0.3, gothic = 0.3 },
			{ colors = { main = "#3A2416" } }
		),
		I(
			"ceiling_lamp",
			"lighting",
			{ modern = 0.3 },
			{ surfaces = { "ceiling" }, colors = { main = "#E8E0D0" }, light = true, brightness = 2 }
		),
		I(
			"velvet_curtains",
			"textiles",
			{ velvet = 0.8, luxury = 0.5 },
			{ surfaces = { "wall" }, colors = { main = "#7A1A3A" } }
		),
		I(
			"quilt_throw",
			"textiles",
			{ soft = 1, cozy = 0.7, plush = 0.4 },
			{ footprint = { 1, 1 }, colors = { main = "#B06040" } }
		),
		I(
			"premium_crystal_ball",
			"props",
			{ arcane = 1, crystal = 0.8 },
			{ footprint = { 1, 1 }, colors = { main = "#9A5ADF" }, unlock = "product_pack" }
		),
	}
	return Fixtures.catalog(defs)
end

return Fixtures
