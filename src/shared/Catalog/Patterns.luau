--!strict
--[[
	Patterns — pure resolution of a SlotPattern (PlacedItem.patterns[slot])
	against data/patterns.json. The Roblox Builder turns the plan into Texture
	instances or a tint (no Roblox APIs here; unit-tested under Lune).

	  Patterns.get(cfg, id) -> entry?
	  Patterns.plan(cfg, sp, baseHex) -> Plan?

	Plan
	  mode "texture": the print was uploaded (assetId > 0). Builder puts one
	    Texture named "SlotPattern" on each visible face (Top, Front, Back,
	    Left, Right) with this texture id, StudsPerTileU/V = studsPerTile and
	    Color3 = color (white for the full-colour "rainbow" print).
	  mode "tint": assetId is 0 (not uploaded yet). The cheap fallback: the part
	    is recoloured to `color`, the slot colour blended toward the print colour
	    by coverage * fallbackStrength (about 10-35%), so a striped sofa reads as
	    "a bit lighter / pinker", and the Pattern / PatternColor / PatternScale
	    attributes are set so a later upload or a client upgrade can redraw it.
	    Players see a one-colour tint shift, never a broken texture.
]]

local Types = require("../Types")

export type Entry = {
	id: string,
	name: string,
	file: string,
	assetId: number,
	studsPerTile: number,
	tintable: boolean,
	defaultColor: string,
	coverage: number,
}

export type Config = {
	fallbackStrength: number?,
	scale: { number }?,
	patterns: { Entry },
}

export type Plan = {
	mode: "texture" | "tint",
	id: string,
	texture: string?,
	studsPerTile: number,
	color: string,
	scale: number,
}

local Patterns = {}

local function hexRgb(h: string): (number, number, number)
	local r = tonumber(string.sub(h, 2, 3), 16) or 216
	local g = tonumber(string.sub(h, 4, 5), 16) or 216
	local b = tonumber(string.sub(h, 6, 7), 16) or 216
	return r, g, b
end

function Patterns.mix(a: string, b: string, t: number): string
	local ar, ag, ab = hexRgb(a)
	local br, bg, bb = hexRgb(b)
	local function m(x: number, y: number): number
		return math.clamp(math.round(x + (y - x) * t), 0, 255)
	end
	return string.format("#%02X%02X%02X", m(ar, br), m(ag, bg), m(ab, bb))
end

function Patterns.get(cfg: Config, id: string): Entry?
	for _, e in cfg.patterns do
		if e.id == id then
			return e
		end
	end
	return nil
end

function Patterns.plan(cfg: Config, sp: Types.SlotPattern?, baseHex: string): Plan?
	if sp == nil or sp.id == "none" then
		return nil
	end
	local e = Patterns.get(cfg, sp.id)
	if e == nil then
		return nil
	end
	local lim = cfg.scale or { 0.5, 2 }
	local scale = math.clamp(tonumber(sp.scale) or 1, lim[1], lim[2])
	local printHex = if type(sp.color) == "string" and string.match(sp.color, "^#%x%x%x%x%x%x$")
		then sp.color
		else e.defaultColor
	if e.assetId and e.assetId > 0 then
		return {
			mode = "texture",
			id = e.id,
			texture = "rbxassetid://" .. tostring(e.assetId),
			studsPerTile = e.studsPerTile * scale,
			color = if e.tintable then printHex else "#FFFFFF",
			scale = scale,
		}
	end
	local strength = cfg.fallbackStrength or 0.6
	-- the rainbow print has no single colour: shift toward a pastel mid tone
	local target = if e.tintable then printHex else "#F2B8D8"
	return {
		mode = "tint",
		id = e.id,
		studsPerTile = e.studsPerTile * scale,
		color = Patterns.mix(baseHex, target, math.clamp(e.coverage * strength, 0.08, 0.35)),
		scale = scale,
	}
end

return Patterns
