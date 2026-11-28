--!strict
--[[
	Shapes — pure geometry spec for an ItemDef (no Roblox APIs; unit-tested under Lune).

	  Shapes.build(def) -> Spec { parts: {PartSpec}, lightAnchor: {x,y,z}?, key, fallbackUsed }
	  Shapes.has(key) -> boolean
	  Shapes.keys() -> {string}

	The Roblox Builder instantiates a Spec 1:1. Geometry is derived from the
	def's footprint and height, so every family scales with its data and stays
	inside the footprint x height box (see tests/unit/catalog/Shapes.spec.luau).
]]

local Types = require("../Types")
local Procedural = require("./Procedural")

export type PartSpec = Procedural.PartSpec
export type Spec = {
	key: string,
	fallbackUsed: boolean, -- true when def.asset.fallback had no builder
	parts: { PartSpec },
	lightAnchor: { number }?,
}

local Shapes = {}

-- Emissive parts with a face bigger than this (studs²) are flagged softGlow: a
-- big flat Neon area blows out to white in Roblox, so the Builder lights them
-- as a bright matte surface instead (small bulbs, flames and tubes stay Neon).
Shapes.SOFT_GLOW_AREA = 1.2

local function markSoftGlow(parts: { PartSpec })
	for _, p in parts do
		if p.emissive and p.material ~= "neon" then
			local a, b, c = p.size[1], p.size[2], p.size[3]
			local big = math.max(a * b, b * c, a * c)
			if big > Shapes.SOFT_GLOW_AREA then
				p.softGlow = true
			end
		end
	end
end

-- Parts whose slot the item does not declare (data drift between Content and
-- Art) take the declared slots no builder part uses yet, in order of first
-- appearance, then the first declared slot. Declared slots are never renamed.
local function remapSlots(parts: { PartSpec }, declared: { string })
	if #declared == 0 then
		return
	end
	local isDeclared, usedDeclared = {}, {}
	for _, s in declared do
		isDeclared[s] = true
	end
	for _, p in parts do
		if isDeclared[p.slot] then
			usedDeclared[p.slot] = true
		end
	end
	local free = {}
	for _, s in declared do
		if not usedDeclared[s] then
			table.insert(free, s)
		end
	end
	local map: { [string]: string } = {}
	for _, p in parts do
		if not isDeclared[p.slot] then
			local m = map[p.slot]
			if m == nil then
				m = table.remove(free, 1) or declared[1]
				map[p.slot] = m
			end
			p.slot = m
		end
	end
end

function Shapes.has(key: string): boolean
	return Procedural.builders[key] ~= nil
end

function Shapes.keys(): { string }
	local out = {}
	for k in Procedural.builders do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

function Shapes.build(def: Types.ItemDef): Spec
	local key = def.asset.fallback
	local fn = Procedural.builders[key]
	local used = false
	if fn == nil then
		fn = Procedural.builders.box
		used = true
	end
	local k = Procedural.Kit.new(def.footprint[1], def.footprint[2], def.height)
	fn(k)
	if used then
		local first = def.colorSlots[1] or "main"
		for _, p in k.parts do
			p.slot = first
		end
	else
		remapSlots(k.parts, def.colorSlots)
	end
	markSoftGlow(k.parts)
	return {
		key = if used then "box" else key,
		fallbackUsed = used,
		parts = k.parts,
		lightAnchor = k.lightAnchor or (if def.light then { 0, def.height / 2, 0 } else nil),
	}
end

return Shapes
