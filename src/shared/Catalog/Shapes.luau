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
	end
	return {
		key = if used then "box" else key,
		fallbackUsed = used,
		parts = k.parts,
		lightAnchor = k.lightAnchor or (if def.light then { 0, def.height / 2, 0 } else nil),
	}
end

return Shapes
