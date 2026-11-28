--!strict
-- Shared fixtures for room & placement specs: a tiny fake catalog (the real
-- Catalog is built by another agent), templates and limits from data/.
local Config = require("../../../src/shared/Config")
local State = require("../../../src/shared/Room/State")

local F = {}

local function item(id: string, o: { [string]: any }): any
	local d: { [string]: any } = {
		id = id,
		name = id,
		family = id,
		category = "props",
		footprint = { 1, 1 },
		height = 1,
		surfaces = { "floor" },
		rotations = { 0, 90, 180, 270 },
		colorSlots = { "body" },
		defaultColors = { body = "#AAAAAA" },
		materialOptions = { body = { "wood", "metal" } },
		mountPoints = {},
		tags = {},
		themeTags = { cozy = 1 },
		rarity = "common",
		unlock = { type = "free" },
		cost = { coins = 0 },
		asset = { status = "procedural", fallback = "box" },
	}
	for k, v in o do
		d[k] = v
	end
	return d
end

F.items = {
	sofa = item("sofa", {
		category = "seating",
		footprint = { 6, 3 },
		height = 3,
		clearance = { 1.5, 0, 0, 0 },
		colorSlots = { "frame", "cushion" },
		defaultColors = { frame = "#C98B5A", cushion = "#E9D3B4" },
		materialOptions = { frame = { "wood", "fabric" }, cushion = { "fabric" } },
		mountPoints = {
			{ name = "seat_left", offset = { -1.5, 1.6, 0 }, accepts = { "pillow" } },
			{ name = "seat_right", offset = { 1.5, 1.6, 0 }, accepts = { "pillow" } },
		},
		tags = { "seat" },
	}),
	pillow = item(
		"pillow",
		{ surfaces = { "mount" }, footprint = { 1, 1 }, height = 0.5, tags = { "pillow" } }
	),
	crate = item("crate", { footprint = { 2, 2 }, height = 2 }),
	tall = item("tall", { footprint = { 2, 2 }, height = 11 }),
	rug = item("rug", { category = "rugs", footprint = { 4, 3 }, height = 0.5, tags = { "rug" } }),
	lamp = item("lamp", {
		category = "lighting",
		surfaces = { "floor", "mount" },
		footprint = { 1, 1 },
		height = 2,
		tags = { "lamp_small" },
		light = {
			kind = "point",
			defaultColor = "#FFCC88",
			defaultBrightness = 1,
			defaultRange = 10,
			castsShadows = false,
		},
	}),
	desk = item("desk", {
		category = "tables",
		footprint = { 4, 2 },
		height = 3,
		mountPoints = {
			{
				name = "top",
				offset = { 0, 3, 0 },
				accepts = { "lamp_small", "book" },
				maxFootprint = { 1, 1 },
			},
			{ name = "top_right", offset = { 1.5, 3, 0 }, accepts = { "book" }, maxFootprint = { 2, 1 } },
		},
	}),
	book = item("book", { surfaces = { "mount" }, footprint = { 1, 0.5 }, height = 1, tags = { "book" } }),
	tome = item("tome", { surfaces = { "mount" }, footprint = { 2, 2 }, height = 1, tags = { "book" } }),
	frame = item(
		"frame",
		{ category = "wall_decor", surfaces = { "wall" }, footprint = { 2, 0.5 }, height = 2 }
	),
	chandelier = item("chandelier", {
		category = "lighting",
		surfaces = { "ceiling" },
		footprint = { 2, 2 },
		height = 2,
		light = {
			kind = "point",
			defaultColor = "#FFEEDD",
			defaultBrightness = 2,
			defaultRange = 16,
			castsShadows = true,
		},
	}),
	bench = item("bench", { footprint = { 4, 1 }, height = 1.5, rotations = { 0, 180 } }),
	stand = item("stand", {
		surfaces = { "floor", "mount" },
		footprint = { 1, 1 },
		height = 1,
		tags = { "book" },
		mountPoints = { { name = "top", offset = { 0, 1, 0 }, accepts = { "book" } } },
	}),
	premium = item("premium", { unlock = { type = "gamepass", passKey = "vip" } }),
}

F.catalog = {
	get = function(_self: any, id: string): any
		return F.items[id]
	end,
}

F.limits = Config.get("limits")
F.templates = Config.templates()

function F.room(templateId: string?, size: string?): any
	local id = templateId or "square_small"
	return State.new(1, id, size or "M", F.templates[id])
end

function F.req(itemId: string, x: number, z: number, o: { [string]: any }?): any
	local r: { [string]: any } =
		{ itemId = itemId, surface = "floor", cell = { x = x, y = 0, z = z }, rotation = 0 }
	if o then
		for k, v in o do
			r[k] = v
		end
	end
	return r
end

return F
