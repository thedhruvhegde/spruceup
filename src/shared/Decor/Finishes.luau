--!strict
--[[
	Decor/Finishes — pure wall/floor/ambient finish helpers (brief §8 walls & floors,
	swatch palette). `cfg` is data/decor.json `finishes`.

	  Finishes.defaultWall(cfg) / defaultFloor(cfg) / defaultAmbient(cfg)  fresh copies
	  Finishes.wallFor(room, wallIndex, cfg) -> WallFinish        (stored or default)
	  Finishes.validateWall(f) -> (WallFinish?, reason?)          normalised copy
	  Finishes.validateFloor(f, cfg) -> (FloorFinish?, reason?)   material coerced to the style's allowed set
	  Finishes.validateAmbient(a, limits) -> (AmbientSettings?, reason?)
	  Finishes.pushRecent(list, hex, cap) -> { hex }              most recent first, deduped, capped
	  Finishes.palettes(cfg) -> { {id, name, colors} }
	  Finishes.isTreated(f, default) -> boolean                   differs from the default
]]

local Color = require("./Color")

local Finishes = {}

local PATTERNS: { [string]: boolean } =
	{ plain = true, stripes = true, damask = true, geometric = true, floral = true, checker = true }
local STYLES: { [string]: boolean } =
	{ planks = true, herringbone = true, tiles = true, carpet = true, concrete = true, stone = true }
local MATERIALS: { [string]: boolean } = {
	wood = true,
	metal = true,
	glass = true,
	fabric = true,
	stone = true,
	brick = true,
	plaster = true,
	tile = true,
	marble = true,
	leather = true,
	plastic = true,
	neon = true,
}
local WOODS: { [string]: boolean } =
	{ oak = true, walnut = true, pine = true, ebony = true, birch = true, painted = true }
local PRESETS: { [string]: boolean } =
	{ cozy = true, bright = true, moody = true, neon = true, candlelit = true, custom = true }

local function deepCopy(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, val in t do
		out[k] = deepCopy(val)
	end
	return out
end

function Finishes.defaultWall(cfg: any): any
	return deepCopy(cfg.defaults.wall)
end
function Finishes.defaultFloor(cfg: any): any
	return deepCopy(cfg.defaults.floor)
end
function Finishes.defaultAmbient(cfg: any): any
	return deepCopy(cfg.defaults.ambient)
end

function Finishes.wallFor(room: any, wallIndex: number, cfg: any): any
	local w = room.walls and room.walls[wallIndex]
	return if w then w else Finishes.defaultWall(cfg)
end

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

function Finishes.validateWall(f: any): (any?, string?)
	if type(f) ~= "table" then
		return nil, "bad_finish"
	end
	local paint, pc = Color.normalize(f.paint), Color.normalize(f.patternColor)
	if not paint or not pc then
		return nil, "bad_color"
	end
	if not PATTERNS[f.pattern] then
		return nil, "bad_pattern"
	end
	if not finite(f.patternScale) or f.patternScale < 0.5 or f.patternScale > 2 then
		return nil, "bad_scale"
	end
	if
		type(f.wainscoting) ~= "boolean"
		or type(f.baseboard) ~= "boolean"
		or type(f.crownMolding) ~= "boolean"
	then
		return nil, "bad_flags"
	end
	local wc: string? = nil
	if f.wainscotColor ~= nil then
		wc = Color.normalize(f.wainscotColor)
		if not wc then
			return nil, "bad_color"
		end
	end
	return {
		paint = paint,
		pattern = f.pattern,
		patternColor = pc,
		patternScale = f.patternScale,
		wainscoting = f.wainscoting,
		wainscotColor = wc,
		baseboard = f.baseboard,
		crownMolding = f.crownMolding,
	},
		nil
end

function Finishes.validateFloor(f: any, cfg: any): (any?, string?)
	if type(f) ~= "table" or not STYLES[f.style] then
		return nil, "bad_style"
	end
	local color = Color.normalize(f.color)
	if not color then
		return nil, "bad_color"
	end
	local m = f.material
	if type(m) ~= "table" or not MATERIALS[m.material] then
		return nil, "bad_material"
	end
	if m.wood ~= nil and not WOODS[m.wood] then
		return nil, "bad_material"
	end
	local allowed: { string } = (cfg.floorMaterials and cfg.floorMaterials[f.style]) or {}
	local material = m.material
	if #allowed > 0 and not table.find(allowed, material) then
		material = allowed[1]
	end
	local wood: string? = nil
	if material == "wood" then
		wood = m.wood or "oak"
	end
	return { style = f.style, color = color, material = { material = material, wood = wood } }, nil
end

function Finishes.validateAmbient(a: any, limits: any): (any?, string?)
	if type(a) ~= "table" or not finite(a.timeOfDay) then
		return nil, "bad_time"
	end
	if not PRESETS[a.preset] then
		return nil, "bad_preset"
	end
	local r = limits.ambientTime
	return { timeOfDay = math.clamp(a.timeOfDay, r[1], r[2]), preset = a.preset }, nil
end

function Finishes.pushRecent(list: { string }, hex: string, cap: number): { string }
	local norm = Color.normalize(hex)
	if not norm then
		return table.clone(list)
	end
	local out: { string } = { norm }
	for _, h in list do
		if #out >= cap then
			break
		end
		if Color.normalize(h) ~= norm then
			table.insert(out, h)
		end
	end
	return out
end

function Finishes.palettes(cfg: any): { any }
	return deepCopy(cfg.palettes or {})
end

function Finishes.isTreated(f: any, default: any): boolean
	if f == nil then
		return false
	end
	for k, val in f do
		local d = default[k]
		if type(val) == "table" and type(d) == "table" then
			for k2, v2 in val do
				if d[k2] ~= v2 then
					return true
				end
			end
		elseif d ~= val then
			return true
		end
	end
	return false
end

return Finishes
