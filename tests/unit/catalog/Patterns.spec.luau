--!strict
-- Wave 3: slot prints (data/patterns.json + Catalog/Patterns), glass looks
-- (data/materials.json "glass" + MaterialMap) and soft glow flags (Shapes).
local fs = require("@lune/fs")
local Config = require("../../../src/shared/Config")
local Patterns = require("../../../src/shared/Catalog/Patterns")
local MaterialMap = require("../../../src/shared/Catalog/MaterialMap")
local Shapes = require("../../../src/shared/Catalog/Shapes")
local Procedural = require("../../../src/shared/Catalog/Procedural")

local REQUIRED = {
	"stripes",
	"pinstripe",
	"plaid",
	"gingham",
	"polka",
	"floral",
	"damask",
	"chevron",
	"herringbone",
	"houndstooth",
	"star",
	"heart",
	"check",
	"wave",
	"leaf",
	"geometric",
	"terrazzo",
	"leopard",
	"camo",
	"argyle",
	"scales",
	"cloud",
	"rainbow",
	"grid",
}
local GLASS = { "clear", "frosted", "tinted", "stained", "rippled", "mirror", "smoked", "rainbow" }

return function(T)
	local describe, it, expect = T.describe, T.it, T.expect
	local cfg = Config.get("patterns")

	describe("Catalog.Patterns", function()
		it("lists every required print once, with a PNG on disk", function()
			expect(#cfg.patterns >= 24).toBeTruthy()
			local seen = {}
			for _, e in cfg.patterns do
				assert(not seen[e.id], "duplicate pattern " .. e.id)
				seen[e.id] = true
				assert(fs.isFile(e.file), e.id .. ": missing " .. e.file)
				assert(e.studsPerTile > 0, e.id .. " studsPerTile")
				assert(e.coverage > 0 and e.coverage <= 1, e.id .. " coverage")
				assert(string.match(e.defaultColor, "^#%x%x%x%x%x%x$"), e.id .. " defaultColor")
				expect(e.assetId).toBe(0) -- a human uploads; nothing is uploaded by agents
			end
			for _, id in REQUIRED do
				assert(seen[id], "missing print " .. id)
			end
		end)

		it("falls back to a bounded tint shift while assetId is 0", function()
			local plan =
				Patterns.plan(cfg, { id = "stripes", color = "#FFFFFF", scale = 1 }, "#000000") :: any
			expect(plan.mode).toBe("tint")
			local r = tonumber(string.sub(plan.color, 2, 3), 16) :: number
			assert(r > 0 and r <= math.round(255 * 0.35), "tint shift out of range " .. plan.color)
		end)

		it("plans Textures once a print has an assetId, clamping scale", function()
			local c = table.clone(cfg)
			c.patterns = { table.clone(Patterns.get(cfg, "plaid") :: any) }
			c.patterns[1].assetId = 123
			local plan = Patterns.plan(c, { id = "plaid", color = "#ABCDEF", scale = 9 }, "#101010") :: any
			expect(plan.mode).toBe("texture")
			expect(plan.texture).toBe("rbxassetid://123")
			expect(plan.color).toBe("#ABCDEF")
			expect(plan.scale).toBe(2)
		end)

		it("rainbow is not tinted; unknown or 'none' prints give no plan", function()
			local c = table.clone(cfg)
			c.patterns = { table.clone(Patterns.get(cfg, "rainbow") :: any) }
			c.patterns[1].assetId = 5
			expect(
				(Patterns.plan(c, { id = "rainbow", color = "#000000", scale = 1 }, "#FFFFFF") :: any).color
			).toBe("#FFFFFF")
			expect(Patterns.plan(cfg, { id = "nope", color = "#000000", scale = 1 }, "#FFFFFF")).toBe(nil)
			expect(Patterns.plan(cfg, { id = "none", color = "#000000", scale = 1 }, "#FFFFFF")).toBe(nil)
		end)
	end)

	describe("Catalog.MaterialMap glass", function()
		local mcfg = Config.get("materials")
		it("has a look for every GlassType", function()
			for _, g in GLASS do
				local r = MaterialMap.resolve(mcfg, { material = "glass", glass = g :: any })
				expect(r.glass).toBe(g)
				assert(r.transparency >= 0 and r.transparency < 1, g)
				assert(MaterialMap.glassLook(mcfg, g) ~= nil, g)
			end
		end)
		it("defaults to clear glass and keeps the slot colour unless the look fixes it", function()
			local r = MaterialMap.resolve(mcfg, { material = "glass" })
			expect(r.glass).toBe("clear")
			expect(MaterialMap.glassColor(r, "#123456")).toBe("#123456")
			local m = MaterialMap.resolve(mcfg, { material = "glass", glass = "mirror" })
			expect(m.transparency).toBe(0)
			expect(MaterialMap.glassColor(m, "#123456")).toBe(m.color)
			local st = MaterialMap.resolve(mcfg, { material = "glass", glass = "stained" })
			assert(MaterialMap.glassColor(st, "#806040") ~= "#806040", "stained glass saturates")
		end)
	end)

	describe("Catalog.Shapes soft glow", function()
		it("flags big emissive faces soft and keeps small bulbs neon", function()
			local panel = Shapes.build(Procedural.Families.sampleDef("led_panel"))
			local lamp = Shapes.build(Procedural.Families.sampleDef("table_lamp"))
			local soft = false
			for _, p in panel.parts do
				soft = soft or p.softGlow == true
			end
			expect(soft).toBe(true)
			for _, p in lamp.parts do
				if p.emissive then
					expect(p.softGlow).toBe(nil)
				end
			end
		end)
	end)
end
