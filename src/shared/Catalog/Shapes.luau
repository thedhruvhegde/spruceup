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
	detail: string?, -- wave 4: the detail level this spec was built at
	roles: { [string]: string }?, -- wave 4: slot -> material role (data/materials.json "roles")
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
local function remapSlots(parts: { PartSpec }, declared: { string }): { [string]: string }
	if #declared == 0 then
		return {}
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
	return map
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

export type Opts = { detail: ("low" | "med" | "high")? }

-- Part budgets per class and detail level (docs/WAVE4.md)
Shapes.BUDGET = {
	hero = { low = 40, med = 90, high = 160 },
	standard = { low = 30, med = 70, high = 120 },
	small = { low = 12, med = 30, high = 60 },
}

local function volume(p: PartSpec): number
	return p.size[1] * p.size[2] * p.size[3]
end

-- Safety net: if a spec is over its budget, keep each slot's biggest part and
-- the biggest glowing part, then the biggest remaining parts until it fits.
local function trim(parts: { PartSpec }, budget: number): { PartSpec }
	if #parts <= budget then
		return parts
	end
	local keep: { [PartSpec]: boolean } = {}
	local bestBySlot: { [string]: PartSpec } = {}
	local bestGlow: PartSpec? = nil
	for _, p in parts do
		local b = bestBySlot[p.slot]
		if b == nil or volume(p) > volume(b) then
			bestBySlot[p.slot] = p
		end
		if p.emissive and (bestGlow == nil or volume(p) > volume(bestGlow :: PartSpec)) then
			bestGlow = p
		end
	end
	local n = 0
	for _, p in bestBySlot do
		keep[p] = true
		n += 1
	end
	if bestGlow and not keep[bestGlow :: PartSpec] then
		keep[bestGlow :: PartSpec] = true
		n += 1
	end
	local order = table.clone(parts)
	table.sort(order, function(a: PartSpec, b: PartSpec): boolean
		local la, lb = a.lod or 1, b.lod or 1
		if la ~= lb then
			return la < lb
		end
		return volume(a) > volume(b)
	end)
	for _, p in order do
		if n >= budget then
			break
		end
		if not keep[p] then
			keep[p] = true
			n += 1
		end
	end
	local out = {}
	for _, p in parts do
		if keep[p] then
			table.insert(out, p)
		end
	end
	return out
end

function Shapes.budget(def: Types.ItemDef, detail: string?): number
	local key = def.asset.fallback
	local cls = Procedural.Families.budgetClass(key, def.footprint[1], def.footprint[2], def.height)
	local b = Shapes.BUDGET[cls]
	return (b :: any)[detail or "high"] or b.high
end

-- Material role per declared slot (Families.materialRole of the builder slot
-- that feeds it), e.g. legs -> wood, cushion -> fabric, field -> carpet.
local function rolesFor(key: string, declared: { string }, map: { [string]: string }): { [string]: string }
	local roles: { [string]: string } = {}
	for builderSlot, declaredSlot in map do
		if roles[declaredSlot] == nil then
			roles[declaredSlot] = Procedural.Families.materialRole(key, builderSlot)
		end
	end
	for _, slot in declared do
		if roles[slot] == nil then
			roles[slot] = Procedural.Families.materialRole(key, slot)
		end
	end
	return roles
end

-- Shapes.build(def, placed?, opts?) -> Spec. opts.detail = "low" | "med" | "high"
-- (default "high"). Every part carries `lod`: the lowest level that emits it.
function Shapes.build(def: Types.ItemDef, _placed: any?, opts: Opts?): Spec
	local detail = (opts and opts.detail) or "high"
	local key = def.asset.fallback
	local fn = Procedural.builders[key]
	local used = false
	if fn == nil then
		fn = Procedural.builders.box
		used = true
	end
	local preRoles: { [string]: string } = {}
	local fam = Procedural.Families.get(key)
	if fam then
		for _, sr in fam.slots do
			preRoles[sr[1]] = Procedural.Families.materialRole(key, sr[1])
		end
	end
	local k = Procedural.Kit.new(def.footprint[1], def.footprint[2], def.height, detail :: any, preRoles)
	fn(k)
	local map: { [string]: string } = {}
	if used then
		local first = def.colorSlots[1] or "main"
		for _, p in k.parts do
			p.slot = first
		end
	else
		map = remapSlots(k.parts, def.colorSlots)
	end
	markSoftGlow(k.parts)
	local parts = trim(k.parts, Shapes.budget(def, detail))
	return {
		key = if used then "box" else key,
		fallbackUsed = used,
		parts = parts,
		lightAnchor = k.lightAnchor or (if def.light then { 0, def.height / 2, 0 } else nil),
		detail = detail,
		roles = rolesFor(if used then "box" else key, def.colorSlots, map),
	}
end

return Shapes
