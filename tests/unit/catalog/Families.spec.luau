--!strict
-- Every procedural family (wave 1 + wave 2 keys) at its reference size and at
-- scaled sizes: inside footprint x height, every contract slot covered, no
-- stray slots, sane part budgets, lighting families glow.
local Shapes = require("../../../src/shared/Catalog/Shapes")
local Procedural = require("../../../src/shared/Catalog/Procedural")

local Families = Procedural.Families
local TOL = 0.06
local MAX_PARTS = 160 -- the largest WAVE4 budget (hero, high)

local function snap(v: number): number
	return math.max(0.5, math.round(v * 2) / 2)
end

local function checkSpec(def: any, spec: any, where: string, budget: number?)
	local w, d, h = def.footprint[1], def.footprint[2], def.height
	assert(#spec.parts > 0, where .. " has no parts")
	local cap = budget or MAX_PARTS
	assert(#spec.parts <= cap, `{where} has {#spec.parts} parts (budget {cap})`)
	local seen = {}
	for i, p in spec.parts do
		local sx, sy, sz = p.size[1], p.size[2], p.size[3]
		local x, y, z = p.pos[1], p.pos[2], p.pos[3]
		local at = `{where} part {i} ({p.slot})`
		assert(sx > 0 and sy > 0 and sz > 0, at .. " non-positive size")
		assert(
			x - sx / 2 >= -w / 2 - TOL and x + sx / 2 <= w / 2 + TOL,
			at .. ` exceeds width ({x - sx / 2}..{x + sx / 2} of {w})`
		)
		assert(
			z - sz / 2 >= -d / 2 - TOL and z + sz / 2 <= d / 2 + TOL,
			at .. ` exceeds depth ({z - sz / 2}..{z + sz / 2} of {d})`
		)
		assert(
			y - sy / 2 >= -TOL and y + sy / 2 <= h + TOL,
			at .. ` exceeds height ({y - sy / 2}..{y + sy / 2} of {h})`
		)
		if p.shape == "ball" then
			assert(math.abs(sx - sy) < 1e-6 and math.abs(sy - sz) < 1e-6, at .. " ball not uniform")
		elseif p.shape == "cylinder" then
			local a = p.axis
			local d1, d2 = if a == "x" then sy else sx, if a == "z" then sy else sz
			assert(math.abs(d1 - d2) < 1e-6, at .. " cylinder diameters differ")
		end
		assert(table.find(def.colorSlots, p.slot), at .. " uses a slot outside the contract")
		seen[p.slot] = true
	end
	for _, s in def.colorSlots do
		assert(seen[s], `{where}: slot {s} has no parts`)
	end
end

return function(T)
	local describe, it, expect = T.describe, T.it, T.expect

	describe("Catalog.Procedural.Families", function()
		it("every builder has a family contract and every contract a builder", function()
			for _, key in Shapes.keys() do
				assert(Families.get(key) ~= nil, "no Families entry for builder " .. key)
			end
			for key in Families.families do
				assert(Shapes.has(key), "Families entry without builder " .. key)
			end
		end)

		it("implements every wave-2 family key", function()
			expect(#Families.WAVE2 >= 70).toBeTruthy()
			for _, key in Families.WAVE2 do
				assert(Shapes.has(key), "missing wave-2 builder " .. key)
			end
		end)

		it("implements every wave-3 family key (tools/catalog/WAVE3_FAMILIES.md)", function()
			expect(#Families.WAVE3 >= 120).toBeTruthy()
			for _, key in Families.WAVE3 do
				assert(Shapes.has(key), "missing wave-3 builder " .. key)
			end
		end)

		it(
			"every family stays in bounds, covers its slots and fits its budget at every detail level",
			function()
				for key, fam in Families.families do
					for _, s in { { 1, 1, 1 }, { 0.75, 0.75, 0.8 }, { 1.3, 1.25, 1.2 }, { 1, 1, 0.85 } } do
						local w, d = snap(fam.fp[1] * s[1]), snap(fam.fp[2] * s[2])
						local h = math.max(0.1, math.round(fam.h * s[3] * 4) / 4)
						if fam.h < 0.5 then
							h = fam.h
						end
						local def = Families.sampleDef(key, w, d, h)
						for _, detail in { "low", "med", "high" } do
							local spec = Shapes.build(def, nil, { detail = detail :: any })
							expect(spec.fallbackUsed).toBe(false)
							checkSpec(def, spec, `{key} @ {w}x{d}x{h} {detail}`, Shapes.budget(def, detail))
							for _, p in spec.parts do
								assert(p.lod and p.lod >= 1 and p.lod <= 3, key .. " part lod")
							end
						end
					end
				end
			end
		)

		it("detail levels grow: low <= med <= high, and low stays lean", function()
			for key in Families.families do
				local def = Families.sampleDef(key)
				local n = {}
				for _, detail in { "low", "med", "high" } do
					n[detail] = #Shapes.build(def, nil, { detail = detail :: any }).parts
				end
				assert(n.low <= n.med and n.med <= n.high, `{key}: {n.low}/{n.med}/{n.high}`)
			end
		end)

		it("every slot gets a material role", function()
			local mats = require("../../../src/shared/Config").get("materials")
			for key in Families.families do
				local spec = Shapes.build(Families.sampleDef(key))
				for slot, role in spec.roles :: any do
					assert(
						mats.materials[role] or (mats.roles and mats.roles[role]),
						`{key}.{slot}: unknown role {role}`
					)
				end
			end
		end)

		it("lighting families glow and anchor their light inside the box", function()
			for key, fam in Families.families do
				if fam.light then
					local def = Families.sampleDef(key)
					local spec = Shapes.build(def)
					local glow = false
					for _, p in spec.parts do
						glow = glow or p.emissive == true
					end
					assert(glow, key .. " has no emissive part")
					local a = spec.lightAnchor :: { number }
					assert(a ~= nil and a[2] >= 0 and a[2] <= def.height, key .. " light anchor")
				end
			end
		end)

		it("remaps undeclared slot names onto the item's declared slots", function()
			local def = Families.sampleDef("egg_chair")
			def.colorSlots = { "body", "pad", "foot" }
			def.defaultColors = { body = "#FF0000", pad = "#00FF00", foot = "#0000FF" }
			local spec = Shapes.build(def)
			local seen = {}
			for _, p in spec.parts do
				assert(table.find(def.colorSlots, p.slot), "unmapped slot " .. p.slot)
				seen[p.slot] = true
			end
			expect(seen.body and seen.pad and seen.foot).toBeTruthy()
		end)

		it("sample defs are deterministic", function()
			local a = Shapes.build(Families.sampleDef("holiday_tree"))
			local b = Shapes.build(Families.sampleDef("holiday_tree"))
			expect(#a.parts).toBe(#b.parts)
			for i, p in a.parts do
				expect(p.pos[1]).toBe(b.parts[i].pos[1])
				expect(p.size[2]).toBe(b.parts[i].size[2])
			end
		end)
	end)
end
