--!strict
-- Shared fixtures for the wave-2 Decor specs (not a spec itself).
local Canvas = require("../../../src/shared/Decor/Canvas")
local Finishes = require("../../../src/shared/Decor/Finishes")
local Walls = require("../../../src/shared/Decor/Walls")
local Config = require("../../../src/shared/Config")

local F = {}

Config.setSource(nil)
F.decor = Config.get("decor")
F.limits = Config.get("limits")
F.stamps = Canvas.loadStamps(Config.stamps(), F.decor.canvas.stampMaxSize, F.limits.canvasPaletteSize)

F.LAMP = {
	id = "lamp",
	light = {
		kind = "point",
		defaultColor = "#FFB25A",
		defaultBrightness = 1.2,
		defaultRange = 10,
		castsShadows = false,
	},
}

function F.room(templateId: string?): any
	return {
		ownerUserId = 1,
		templateId = templateId or "long_rect",
		size = "L",
		tweaks = {},
		items = {
			[1] = { uid = 1, itemId = "lamp", surface = "floor" },
			[2] = { uid = 2, itemId = "sofa", surface = "floor" },
			[3] = { uid = 3, itemId = "lamp", surface = "floor" },
		},
		walls = {},
		floor = Finishes.defaultFloor(F.decor.finishes),
		ambient = { timeOfDay = 14, preset = "custom" },
		canvases = {},
		pipes = {},
		nextUid = 10,
		itemCount = 3,
		lightCount = 2,
	}
end

function F.ctx(room: any, perks: { [string]: boolean }?): any
	return {
		decor = F.decor,
		limits = F.limits,
		stamps = F.stamps,
		catalog = { lamp = F.LAMP, sofa = { id = "sofa" } },
		geometry = Walls.resolve(room, nil, Config.templates(), F.limits),
		perks = perks or {},
	}
end

-- Seeded LCG in [0, n).
function F.rng(seed: number): (n: number) -> number
	local s = seed
	return function(n: number): number
		s = (s * 1103515245 + 12345) % 2147483648
		return (s // 65536) % n
	end
end

function F.canvasOf(room: any, wallIndex: number): any
	for _, c in room.canvases do
		if c.wallIndex == wallIndex then
			return c
		end
	end
	return nil
end

function F.gridOf(room: any, wallIndex: number): Canvas.Grid?
	local c = F.canvasOf(room, wallIndex)
	if c == nil then
		return nil
	end
	local n = Canvas.sizeOf(c, F.decor.canvas.sizes, F.limits.canvasSize)
	return Canvas.decode(c.pixels, n, F.limits.canvasPaletteSize)
end

-- deep equality for plain data
function F.equal(a: any, b: any): boolean
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not F.equal(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

function F.deepCopy(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local o = {}
	for k, v in t do
		o[k] = F.deepCopy(v)
	end
	return o
end

return F
