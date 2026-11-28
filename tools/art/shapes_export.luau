--!nocheck
--[[
	shapes_export — dumps the Catalog/Shapes part spec of every item (and of
	every builder key at its reference size) to JSON for the Blender preview
	renderer (tools/art/render_shapes.py).

	  ~/.cargo/bin/lune run tools/art/shapes_export.luau [out.json]

	Default output: art/out/shapes.json (gitignored).
]]
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")

local Config = require("../../src/shared/Config")
local Shapes = require("../../src/shared/Catalog/Shapes")
local Families = require("../../src/shared/Catalog/Procedural/Families")

local function firstMats(def)
	local m = {}
	for slot, opts in def.materialOptions or {} do
		m[slot] = opts[1]
	end
	return m
end

local function rolesOf(fam)
	local r = {}
	for _, s in fam.slots do
		r[s[1]] = s[2]
	end
	return r
end

local out = process.args[1] or "art/out/shapes.json"
local items = {}
local ids = {}
for id in Config.items() do
	table.insert(ids, id)
end
table.sort(ids)
for _, id in ids do
	local def = Config.items()[id]
	local spec = Shapes.build(def)
	table.insert(items, {
		id = def.id,
		name = def.name,
		category = def.category,
		family = def.family,
		key = spec.key,
		fallbackUsed = spec.fallbackUsed,
		footprint = def.footprint,
		height = def.height,
		surfaces = def.surfaces,
		colorSlots = def.colorSlots,
		colors = def.defaultColors,
		mats = firstMats(def),
		light = def.light ~= nil,
		lightColor = def.light and def.light.defaultColor or nil,
		parts = spec.parts,
		lightAnchor = spec.lightAnchor,
	})
end

-- every builder key at its reference size with reference colours
local refs = {}
for _, key in Shapes.keys() do
	local fam = Families.get(key)
	if fam then
		local def = Families.sampleDef(key)
		local spec = Shapes.build(def)
		table.insert(refs, {
			id = "ref_" .. key,
			name = key,
			category = fam.cat,
			key = key,
			footprint = def.footprint,
			height = def.height,
			surfaces = def.surfaces,
			colorSlots = def.colorSlots,
			colors = def.defaultColors,
			roles = rolesOf(fam),
			light = def.light ~= nil,
			lightColor = def.light and def.light.defaultColor or nil,
			parts = spec.parts,
			lightAnchor = spec.lightAnchor,
		})
	end
end

fs.writeDir(string.match(out, "^(.*)/[^/]+$") or ".")
fs.writeFile(out, serde.encode("json", { items = items, refs = refs }, false))
print(`shapes_export: {#items} items, {#refs} reference families -> {out}`)
