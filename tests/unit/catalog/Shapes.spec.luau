--!strict
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")
local Shapes = require("../../../src/shared/Catalog/Shapes")
local MaterialMap = require("../../../src/shared/Catalog/MaterialMap")
local Procedural = require("../../../src/shared/Catalog/Procedural")

local TOL = 0.06 -- studs; covers 0.05 minimum part thickness rounding

return function(T)
	local describe, it, expect = T.describe, T.it, T.expect
	local catalog = Catalog.new(Config.items())

	describe("Catalog.Shapes", function()
		it("every item's fallback key has a procedural builder", function()
			for _, def in catalog:all() do
				assert(Shapes.has(def.asset.fallback), def.id .. ": no builder " .. def.asset.fallback)
			end
		end)

		it("every wave-1 builder key is used by at least one item", function()
			-- wave-2 keys are exempt: Content adds their items in parallel
			-- (tests/unit/catalog/Families.spec.luau covers them with sample defs)
			local used = {}
			for _, def in catalog:all() do
				used[def.asset.fallback] = true
			end
			local wave2 = {}
			for _, key in Procedural.Families.WAVE2 do
				wave2[key] = true
			end
			for _, key in Shapes.keys() do
				assert(key == "box" or wave2[key] or used[key], "unused builder " .. key)
			end
		end)

		it("unknown keys fall back to a box in the first slot", function()
			local def = table.clone(catalog:get("sofa_round_cozy") :: any)
			def.asset = { status = "procedural", fallback = "no_such_builder" }
			local spec = Shapes.build(def)
			expect(spec.fallbackUsed).toBeTruthy()
			expect(spec.parts[1].slot).toBe("frame")
		end)

		it("every part stays inside footprint x height", function()
			for _, def in catalog:all() do
				local w, d, h = def.footprint[1], def.footprint[2], def.height
				local spec = Shapes.build(def)
				assert(#spec.parts > 0, def.id .. " has no parts")
				for i, p in spec.parts do
					local sx, sy, sz = p.size[1], p.size[2], p.size[3]
					local x, y, z = p.pos[1], p.pos[2], p.pos[3]
					local where = `{def.id} part {i} ({p.slot})`
					assert(sx > 0 and sy > 0 and sz > 0, where .. " has non-positive size")
					assert(
						x - sx / 2 >= -w / 2 - TOL and x + sx / 2 <= w / 2 + TOL,
						where .. " exceeds width"
					)
					assert(
						z - sz / 2 >= -d / 2 - TOL and z + sz / 2 <= d / 2 + TOL,
						where .. " exceeds depth"
					)
					assert(
						y - sy / 2 >= -TOL and y + sy / 2 <= h + TOL,
						where .. ` exceeds height ({y - sy / 2}..{y + sy / 2} of {h})`
					)
					if p.shape == "ball" then
						assert(
							math.abs(sx - sy) < 1e-6 and math.abs(sy - sz) < 1e-6,
							where .. " ball not uniform"
						)
					elseif p.shape == "cylinder" then
						local a = p.axis
						local d1, d2 = if a == "x" then sy else sx, if a == "z" then sy else sz
						assert(math.abs(d1 - d2) < 1e-6, where .. " cylinder diameters differ")
					end
				end
			end
		end)

		it("every colour slot has at least one part and no part uses an unknown slot", function()
			for _, def in catalog:all() do
				local spec = Shapes.build(def)
				local seen = {}
				for _, p in spec.parts do
					assert(
						table.find(def.colorSlots, p.slot),
						`{def.id}: part slot {p.slot} not in colorSlots`
					)
					seen[p.slot] = true
				end
				for _, s in def.colorSlots do
					assert(seen[s], `{def.id}: slot {s} has no parts`)
				end
			end
		end)

		it("mount offsets lie inside the item bounds", function()
			for _, def in catalog:all() do
				local w, d, h = def.footprint[1], def.footprint[2], def.height
				for _, mp in def.mountPoints do
					local o = mp.offset
					assert(math.abs(o[1]) <= w / 2 + TOL, def.id .. "." .. mp.name .. " x")
					assert(o[2] >= -TOL and o[2] <= h + TOL, def.id .. "." .. mp.name .. " y")
					assert(math.abs(o[3]) <= d / 2 + TOL, def.id .. "." .. mp.name .. " z")
					if mp.maxFootprint then
						assert(
							mp.maxFootprint[1] <= w and mp.maxFootprint[2] <= d,
							def.id .. "." .. mp.name .. " maxFootprint"
						)
					end
				end
			end
		end)

		it("mountable small items fit some host's mount point", function()
			local hosts = {}
			for _, def in catalog:all() do
				for _, mp in def.mountPoints do
					table.insert(hosts, mp)
				end
			end
			for _, def in catalog:all() do
				if table.find(def.surfaces, "mount") then
					local ok = false
					for _, mp in hosts do
						for _, t in def.tags do
							if table.find(mp.accepts, t) then
								local mf = mp.maxFootprint
								if mf == nil or (def.footprint[1] <= mf[1] and def.footprint[2] <= mf[2]) then
									ok = true
								end
							end
						end
					end
					assert(ok, def.id .. " is mountable but no mount point accepts it")
				end
			end
		end)

		it("lighting items glow: an emissive part and a light anchor in bounds", function()
			for _, def in catalog:byCategory("lighting") do
				local spec = Shapes.build(def)
				local glow = false
				for _, p in spec.parts do
					if p.emissive then
						glow = true
					end
				end
				assert(glow, def.id .. " has no emissive part")
				local a = spec.lightAnchor
				assert(a ~= nil, def.id .. " has no light anchor")
				local la = a :: { number }
				assert(la[2] >= 0 and la[2] <= def.height, def.id .. " light anchor y")
			end
		end)

		it("is deterministic", function()
			local def = catalog:get("bookshelf_cozy") :: any
			local a, b = Shapes.build(def), Shapes.build(def)
			expect(#a.parts).toBe(#b.parts)
			for i, p in a.parts do
				expect(p.pos[2]).toBe(b.parts[i].pos[2])
			end
		end)
	end)

	describe("Catalog.MaterialMap", function()
		local cfg = Config.get("materials")
		it("maps every MaterialKey to an Enum.Material name", function()
			for _, key in
				{
					"wood",
					"metal",
					"glass",
					"fabric",
					"stone",
					"brick",
					"plaster",
					"tile",
					"marble",
					"leather",
					"plastic",
					"neon",
				}
			do
				local r = MaterialMap.resolve(cfg, { material = key :: any })
				assert(type(r.enum) == "string" and #r.enum > 0, key)
			end
		end)
		it("resolves wood types to variants and default colours", function()
			for _, wood in { "oak", "walnut", "pine", "ebony", "birch", "painted" } do
				local r = MaterialMap.resolve(cfg, { material = "wood", wood = wood :: any })
				assert(r.variant ~= nil and string.find(r.variant, "SpruceUp_", 1, true), wood)
				assert(r.defaultColor and string.match(r.defaultColor, "^#%x%x%x%x%x%x$"), wood)
			end
			local painted = MaterialMap.resolve(cfg, { material = "wood", wood = "painted" })
			expect(painted.enum).toBe("SmoothPlastic")
			local plain = MaterialMap.resolve(cfg, { material = "wood" })
			expect(plain.wood).toBe("oak")
		end)
		it("falls back on unknown keys", function()
			local r = MaterialMap.resolve(cfg, { material = "lava" :: any })
			expect(r.enum).toBe("SmoothPlastic")
		end)
		it("every item material option is known", function()
			for _, def in catalog:all() do
				for slot, opts in def.materialOptions do
					for _, m in opts do
						assert(cfg.materials[m], def.id .. "." .. slot .. " " .. m)
					end
				end
			end
		end)
		it("slotDefault picks the first material option or the default", function()
			local def = catalog:get("candle_cluster") :: any
			expect(MaterialMap.slotDefault(cfg, def, "holder").material).toBe("metal")
			expect(MaterialMap.slotDefault(cfg, def, "wax").material).toBe("plastic")
		end)
	end)
end
