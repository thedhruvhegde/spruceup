--!strict
-- Wave 4: data/materials.json names only real Enum.Material items (checked
-- against Lune's Roblox reflection database), material roles resolve to
-- textured defaults, and MaterialVariants are planned only for uploaded maps.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Config = require("../../../src/shared/Config")
local MaterialMap = require("../../../src/shared/Catalog/MaterialMap")

local function isMaterial(name: string): boolean
	local ok, v = pcall(function()
		return (roblox.Enum.Material :: any)[name]
	end)
	return ok and v ~= nil
end

return function(T)
	local describe, it, expect = T.describe, T.it, T.expect
	local cfg = Config.get("materials")

	describe("data/materials.json (wave 4)", function()
		it("every enum name is a real Enum.Material", function()
			for key, m in cfg.materials do
				assert(isMaterial(m.enum), "materials." .. key .. ": " .. m.enum)
			end
			for key, w in cfg.woods do
				assert(isMaterial(w.baseMaterial), "woods." .. key .. ": " .. w.baseMaterial)
			end
			for key, r in cfg.roles do
				assert(isMaterial(r.enum), "roles." .. key .. ": " .. r.enum)
				assert(cfg.materials[r.base], "roles." .. key .. " base " .. r.base)
			end
			for key, g in cfg.glass do
				assert(isMaterial(g.enum), "glass." .. key .. ": " .. g.enum)
			end
			for key, p in cfg.pbr do
				assert(isMaterial(p.baseMaterial), "pbr." .. key .. ": " .. p.baseMaterial)
			end
			expect(isMaterial("NotAMaterial")).toBe(false)
		end)

		it("ships 16 PBR sets with colour, normal and roughness maps on disk, all un-uploaded", function()
			local n = 0
			for key, p in cfg.pbr do
				n += 1
				for _, kind in { "color", "normal", "roughness" } do
					assert(fs.isFile(p.files[kind]), key .. " missing " .. kind)
				end
				expect(p.assetIds.color).toBe(0)
			end
			expect(n >= 16).toBeTruthy()
			for _, id in
				{
					"oak",
					"walnut",
					"pine",
					"ebony",
					"birch",
					"painted",
					"linen",
					"velvet",
					"knit",
					"leather",
					"marble",
					"terrazzo",
					"brick",
					"plaster",
					"tile",
					"carpet",
				}
			do
				assert(cfg.pbr[id], "missing pbr set " .. id)
			end
		end)

		it("plans no MaterialVariants until a colour map is uploaded", function()
			expect(#MaterialMap.variantPlan(cfg)).toBe(0)
			local c = table.clone(cfg)
			c.pbr = table.clone(cfg.pbr)
			c.pbr.linen = table.clone(cfg.pbr.linen)
			c.pbr.linen.assetIds = { color = 77, normal = 78, roughness = 0 }
			local plan = MaterialMap.variantPlan(c)
			expect(#plan).toBe(1)
			expect(plan[1].colorMap).toBe("rbxassetid://77")
			expect(plan[1].roughnessMap).toBe(nil)
			expect(MaterialMap.resolve(c, { material = "fabric" }).variant).toBe(c.pbr.linen.variant)
		end)

		it("material roles refine the content default and respect its options", function()
			local def: any = {
				materialOptions = {
					field = { "fabric" },
					legs = { "wood", "metal" },
					frame = { "fabric", "wood" },
					a = { "plastic", "wood" },
				},
			}
			local c1, e1 = MaterialMap.roleChoice(cfg, def, "field", "carpet")
			expect(c1.material).toBe("fabric")
			expect(e1).toBe("Carpet")
			local c2 = MaterialMap.roleChoice(cfg, def, "legs", "wood")
			expect(c2.material).toBe("wood")
			local c3, e3 = MaterialMap.roleChoice(cfg, def, "frame", "wood")
			expect(c3.material).toBe("fabric") -- Content's first option wins
			expect(e3).toBe(nil)
			local c4 = MaterialMap.roleChoice(cfg, def, "a", "wood")
			expect(c4.material).toBe("wood") -- a plain-plastic default is upgraded
			local c5, e5 = MaterialMap.roleChoice(cfg, def, "nothing", "planks")
			expect(c5.material).toBe("wood")
			expect(e5).toBe("WoodPlanks")
		end)
	end)
end
