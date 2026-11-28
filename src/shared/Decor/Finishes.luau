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

-- ------------------------------------------------------------ wave 2 finishes
--[[
	WallFinish2 = WallFinish (pattern may be any finishes.wall2.patterns entry) plus
	  accent: true?                  the room's accent wall (one per room)
	  treatment: "split" | "ombre"?  nil = solid paint
	  secondColor: hex?              split: upper colour; ombre: top colour
	  splitHeight: number?           split line as a fraction of wall height
	  stencil: stampId?              stamp silhouette repeated in patternColor
	  stencilSpacing: int?           gap between repeats, in stencil pixels
	  stencilScale: number?          stencil pixel size multiplier
	FloorFinish2 = FloorFinish plus
	  pattern: finishes.floor2.patterns entry ("none" = nil), patternColor, patternScale
	  border: { color, width (studs), inset (studs) }?   inlay border along the walls
	A patch uses the same fields; "" clears `stencil`, border.enabled = false clears it.
]]

local function finiteOr(n: any, default: number, range: { number }): number
	if not finite(n) then
		return default
	end
	return math.clamp(n, range[1], range[2])
end

function Finishes.mergeWall(current: any, patch: any, _cfg: any): any
	local out = deepCopy(current or {})
	if type(patch) == "table" then
		for k, val in patch do
			if val == "" then
				out[k] = nil
			else
				out[k] = deepCopy(val)
			end
		end
	end
	return out
end

function Finishes.validateWall2(f: any, cfg: any, stamps: { [string]: any }?): (any?, string?)
	if type(f) ~= "table" then
		return nil, "bad_finish"
	end
	local w2 = cfg.wall2
	local paint, pc = Color.normalize(f.paint), Color.normalize(f.patternColor)
	if not paint or not pc then
		return nil, "bad_color"
	end
	if type(f.pattern) ~= "string" or not table.find(w2.patterns, f.pattern) then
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
	local out: any = {
		paint = paint,
		pattern = f.pattern,
		patternColor = pc,
		patternScale = f.patternScale,
		wainscoting = f.wainscoting,
		baseboard = f.baseboard,
		crownMolding = f.crownMolding,
	}
	if f.wainscotColor ~= nil then
		out.wainscotColor = Color.normalize(f.wainscotColor)
		if not out.wainscotColor then
			return nil, "bad_color"
		end
	end
	if f.accent ~= nil and type(f.accent) ~= "boolean" then
		return nil, "bad_flags"
	end
	if f.accent then
		out.accent = true
	end
	local treatment = f.treatment
	if treatment ~= nil and (type(treatment) ~= "string" or not table.find(w2.treatments, treatment)) then
		return nil, "bad_treatment"
	end
	if treatment ~= nil and treatment ~= "solid" then
		out.treatment = treatment
		local second = if f.secondColor ~= nil then Color.normalize(f.secondColor) else pc
		if not second then
			return nil, "bad_color"
		end
		out.secondColor = second
		if treatment == "split" then
			out.splitHeight = finiteOr(f.splitHeight, w2.defaultSplitHeight, w2.splitHeight)
		end
	end
	if f.stencil ~= nil then
		if type(f.stencil) ~= "string" or (stamps ~= nil and stamps[f.stencil] == nil) then
			return nil, "no_stamp"
		end
		out.stencil = f.stencil
		local sp = finiteOr(f.stencilSpacing, w2.defaultStencilSpacing, w2.stencilSpacing)
		out.stencilSpacing = math.floor(sp + 0.5)
		out.stencilScale = finiteOr(f.stencilScale, 1, w2.stencilScale)
	end
	return out, nil
end

function Finishes.defaultBorder(cfg: any): any
	return deepCopy(cfg.floor2.defaultBorder)
end

function Finishes.mergeFloor(current: any, patch: any, cfg: any): any
	local out = deepCopy(current or Finishes.defaultFloor(cfg))
	if type(patch) == "table" then
		for k, val in patch do
			if k == "border" and type(val) == "table" then
				local b = deepCopy(out.border or Finishes.defaultBorder(cfg))
				b.enabled = true
				for k2, v2 in val do
					b[k2] = v2
				end
				out.border = b
			else
				out[k] = deepCopy(val)
			end
		end
	end
	return out
end

function Finishes.validateFloor2(f: any, cfg: any): (any?, string?)
	local base, reason = Finishes.validateFloor(f, cfg)
	if not base then
		return nil, reason
	end
	local f2 = cfg.floor2
	local out: any = base
	local pattern = f.pattern
	if pattern ~= nil and (type(pattern) ~= "string" or not table.find(f2.patterns, pattern)) then
		return nil, "bad_pattern"
	end
	if pattern ~= nil and pattern ~= "none" then
		out.pattern = pattern
		local pc = if f.patternColor ~= nil
			then Color.normalize(f.patternColor)
			else Color.lerp(base.color, "#000000", 0.25)
		if not pc then
			return nil, "bad_color"
		end
		out.patternColor = pc
		out.patternScale = finiteOr(f.patternScale, 1, { 0.5, 2 })
	end
	local b = f.border
	if b ~= nil then
		if type(b) ~= "table" then
			return nil, "bad_border"
		end
		if b.enabled ~= false then
			local color = Color.normalize(b.color)
			if not color then
				return nil, "bad_color"
			end
			out.border = {
				color = color,
				width = finiteOr(b.width, f2.defaultBorder.width, f2.borderWidth),
				inset = finiteOr(b.inset, f2.defaultBorder.inset, f2.borderInset),
			}
		end
	end
	return out, nil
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
