--!nocheck
--[[
	lint_shapes — lists EVERY bounds / slot problem for all catalog items and all
	procedural families at several sizes (the unit tests stop at the first one).

	  ~/.cargo/bin/lune run tools/art/lint_shapes.luau
]]
local Config = require("../../src/shared/Config")
local Shapes = require("../../src/shared/Catalog/Shapes")
local Families = require("../../src/shared/Catalog/Procedural/Families")

local TOL = 0.06
local problems = 0
local function check(def, label)
	local w, d, h = def.footprint[1], def.footprint[2], def.height
	local spec = Shapes.build(def)
	local seen = {}
	for i, p in spec.parts do
		local sx, sy, sz = p.size[1], p.size[2], p.size[3]
		local x, y, z = p.pos[1], p.pos[2], p.pos[3]
		local bad = {}
		if x - sx / 2 < -w / 2 - TOL or x + sx / 2 > w / 2 + TOL then
			table.insert(bad, `x {x - sx / 2}..{x + sx / 2} / {w}`)
		end
		if z - sz / 2 < -d / 2 - TOL or z + sz / 2 > d / 2 + TOL then
			table.insert(bad, `z {z - sz / 2}..{z + sz / 2} / {d}`)
		end
		if y - sy / 2 < -TOL or y + sy / 2 > h + TOL then
			table.insert(bad, `y {y - sy / 2}..{y + sy / 2} / {h}`)
		end
		if #bad > 0 then
			problems += 1
			print(`{label} part {i} {p.shape} ({p.slot}): {table.concat(bad, "; ")}`)
		end
		seen[p.slot] = true
	end
	for _, s in def.colorSlots do
		if not seen[s] then
			problems += 1
			print(`{label}: slot {s} has no parts`)
		end
	end
	return #spec.parts
end

local function snap(v)
	return math.max(0.5, math.round(v * 2) / 2)
end
local maxParts, maxWho = 0, ""
for key, fam in Families.families do
	for _, s in { { 1, 1, 1 }, { 0.75, 0.75, 0.8 }, { 1.3, 1.25, 1.2 }, { 1, 1, 0.85 } } do
		local w, d = snap(fam.fp[1] * s[1]), snap(fam.fp[2] * s[2])
		local h = if fam.h < 0.5 then fam.h else math.max(0.1, math.round(fam.h * s[3] * 4) / 4)
		local n = check(Families.sampleDef(key, w, d, h), `{key}@{w}x{d}x{h}`)
		if n > maxParts then
			maxParts, maxWho = n, key
		end
	end
end
local count = 0
for _, def in Config.items() do
	count += 1
	check(def, def.id)
end
print(`lint_shapes: {count} items + families checked, {problems} problems, max parts {maxParts} ({maxWho})`)
