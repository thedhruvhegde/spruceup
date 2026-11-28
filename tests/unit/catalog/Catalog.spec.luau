--!strict
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")
local Lists = require("../../../src/shared/Catalog/Lists")

return function(T)
	local describe, it, expect = T.describe, T.it, T.expect
	local items = Config.items()
	local catalog = Catalog.new(items)

	describe("Catalog", function()
		it("indexes every item and keeps the hand-authored ids", function()
			local n = 0
			for _ in items do
				n += 1
			end
			expect(catalog:count()).toBe(n)
			expect(n >= 120).toBeTruthy()
			for _, id in { "sofa_round_cozy", "sofa_round_cozy_velvet", "candle_cluster" } do
				expect(catalog:get(id) ~= nil).toBeTruthy()
			end
			expect(catalog:get("does_not_exist")).toBe(nil)
		end)

		it("all() is sorted by id and is a copy", function()
			local list = catalog:all()
			for i = 2, #list do
				assert(list[i - 1].id < list[i].id, "not sorted at " .. i)
			end
			table.remove(list, 1)
			expect(#catalog:all()).toBe(#list + 1)
		end)

		it("covers all 12 categories", function()
			for _, cat in Catalog.CATEGORIES do
				local list = catalog:byCategory(cat)
				assert(#list >= 5, cat .. " has only " .. #list)
				for _, def in list do
					expect(def.category).toBe(cat)
				end
			end
			expect(#catalog:byCategory("nope")).toBe(0)
		end)

		it("search matches name, tag and category case-insensitively", function()
			local byName = catalog:search("PUFFY")
			expect(byName[1].id).toBe("sofa_round_cozy")
			local byTag = catalog:search("candlelight")
			assert(#byTag >= 5, "expected candlelight items")
			local found = false
			for _, d in byTag do
				if d.id == "candle_cluster" then
					found = true
				end
			end
			expect(found).toBeTruthy()
			local byCat = catalog:search("wall decor")
			assert(#byCat >= 5, "category search")
			expect(#catalog:search("zzzqqq")).toBe(0)
			expect(#catalog:search("  ")).toBe(catalog:count())
		end)

		it("multi-word search requires every word", function()
			for _, d in catalog:search("gothic candle") do
				local hay = string.lower(d.name .. " " .. table.concat(d.tags, " "))
				for t in d.themeTags do
					hay ..= " " .. t
				end
				assert(string.find(hay, "gothic", 1, true) and string.find(hay, "candle", 1, true), d.id)
			end
		end)

		it("ranks name hits above tag hits", function()
			local res = catalog:search("lamp")
			assert(string.find(string.lower(res[1].name), "lamp", 1, true), res[1].name)
		end)

		it("isFreeOrEarnable", function()
			expect(Catalog.isFreeOrEarnable(catalog:get("sofa_round_cozy") :: any)).toBeTruthy()
			expect(Catalog.isFreeOrEarnable(catalog:get("sofa_round_cozy_velvet") :: any)).toBeFalsy()
			expect(Catalog.isFreeOrEarnable({ unlock = { type = "coins", coins = 5 } } :: any)).toBeTruthy()
			expect(Catalog.isFreeOrEarnable({ unlock = { type = "level", level = 5 } } :: any)).toBeTruthy()
			expect(Catalog.isFreeOrEarnable({ unlock = { type = "gamepass", passKey = "x" } } :: any)).toBeFalsy()
		end)

		it("premium variants mirror their base (pay never wins)", function()
			local variants = 0
			for _, def in catalog:all() do
				local base = def.variantOf and catalog:get(def.variantOf)
				if base then
					variants += 1
					expect(Catalog.isFreeOrEarnable(base)).toBeTruthy()
					for tag, w in def.themeTags do
						expect(base.themeTags[tag]).toBe(w)
					end
					for tag in base.themeTags do
						expect(def.themeTags[tag] ~= nil).toBeTruthy()
					end
				end
			end
			assert(variants >= 15, "expected >= 15 premium variants, got " .. variants)
		end)

		it("every themeTag is carried by >= 2 strictly free items", function()
			local free: { [string]: number } = {}
			for _, def in catalog:all() do
				if Catalog.isFree(def) then
					for t in def.themeTags do
						free[t] = (free[t] or 0) + 1
					end
				end
			end
			for _, def in catalog:all() do
				for t in def.themeTags do
					assert((free[t] or 0) >= 2, "tag " .. t .. " lacks free carriers")
				end
			end
		end)

		it("every light type exists with a light def", function()
			local fams = {}
			for _, def in catalog:byCategory("lighting") do
				if def.light then
					fams[def.family] = true
				end
			end
			for _, f in
				{
					"ceiling_lamp",
					"floor_lamp",
					"table_lamp",
					"sconce",
					"light_strip",
					"candle",
					"neon_sign",
					"string_lights",
				}
			do
				assert(fams[f], "missing light family " .. f)
			end
		end)
	end)

	describe("Catalog.Lists", function()
		it("pushRecent de-dupes, orders and caps without mutating", function()
			local a = { "x", "y", "z" }
			local b = Lists.pushRecent(a, "z", 3)
			expect(table.concat(b, ",")).toBe("z,x,y")
			expect(table.concat(a, ",")).toBe("x,y,z")
			local c = Lists.pushRecent(b, "w", 3)
			expect(table.concat(c, ",")).toBe("w,z,x")
		end)

		it("toggleFavorite adds, removes and respects the cap", function()
			local l, on = Lists.toggleFavorite({}, "a", 2)
			expect(on).toBeTruthy()
			l = Lists.toggleFavorite(l, "b", 2)
			local full, added = Lists.toggleFavorite(l, "c", 2)
			expect(added).toBeFalsy()
			expect(#full).toBe(2)
			local removed, still = Lists.toggleFavorite(full, "a", 2)
			expect(still).toBeFalsy()
			expect(table.concat(removed, ",")).toBe("b")
			expect(Lists.contains(full, "a")).toBeTruthy()
		end)

		it("sanitize drops unknown and duplicate ids", function()
			local out = Lists.sanitize(
				{ "sofa_round_cozy", "ghost", "sofa_round_cozy", "candle_cluster" },
				function(id)
					return catalog:get(id) ~= nil
				end,
				10
			)
			expect(table.concat(out, ",")).toBe("sofa_round_cozy,candle_cluster")
		end)
	end)
end
