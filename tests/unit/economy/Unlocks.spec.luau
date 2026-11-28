--!strict
local Unlocks = require("../../../src/shared/Economy/Unlocks")
local Schema = require("../../../src/shared/Data/Schema")

local function item(id: string, unlock: any): any
	return { id = id, unlock = unlock }
end

return function(T)
	T.describe("Economy.Unlocks", function()
		local p: any = Schema.new(0)
		p.level = 5
		p.fairJudge.tier = 1
		p.packs.velvet_lounge = true
		T.it("free items are always usable", function()
			T.expect((Unlocks.canUse(p, item("a", { type = "free" }), {}))).toBe(true)
		end)
		T.it("coin items need to be bought", function()
			local def = item("b", { type = "coins", coins = 100 })
			local ok, why = Unlocks.canUse(p, def, {})
			T.expect(ok).toBe(false)
			T.expect(why).toBe("needs_coins")
			local q: any = Schema.deepCopy(p)
			q.owned.b = true
			T.expect((Unlocks.canUse(q, def, {}))).toBe(true)
		end)
		T.it("level items unlock at the level", function()
			T.expect((Unlocks.canUse(p, item("c", { type = "level", level = 5 }), {}))).toBe(true)
			T.expect(select(2, Unlocks.canUse(p, item("c", { type = "level", level = 6 }), {})))
				.toBe("needs_level")
		end)
		T.it("game pass items need the pass", function()
			local def = item("d", { type = "gamepass", passKey = "vip" })
			T.expect(select(2, Unlocks.canUse(p, def, {}))).toBe("needs_pass")
			T.expect(select(2, Unlocks.canUse(p, def, nil))).toBe("needs_pass")
			T.expect((Unlocks.canUse(p, def, { vip = true }))).toBe(true)
		end)
		T.it("pack items need the pack", function()
			T.expect((Unlocks.canUse(p, item("e", { type = "product_pack", packKey = "velvet_lounge" }), {})))
				.toBe(true)
			T.expect(
				select(2, Unlocks.canUse(p, item("e", { type = "product_pack", packKey = "other" }), {}))
			)
				.toBe("needs_pack")
		end)
		T.it("event items only via grant; judge tier items via tier", function()
			T.expect(select(2, Unlocks.canUse(p, item("f", { type = "event", eventId = "x" }), {})))
				.toBe("event_only")
			T.expect((Unlocks.canUse(p, item("g", { type = "judge_tier", tier = 1 }), {}))).toBe(true)
			T.expect(select(2, Unlocks.canUse(p, item("g", { type = "judge_tier", tier = 2 }), {})))
				.toBe("needs_judge_tier")
		end)
		T.it("unknown rules are denied", function()
			T.expect(select(2, Unlocks.canUse(p, item("h", { type = "bogus" }), {}))).toBe("unknown_rule")
		end)
		T.it("coinPrice only for unowned coin items with a sane price", function()
			T.expect((Unlocks.coinPrice(p, item("b", { type = "coins", coins = 100 })))).toBe(100)
			T.expect(select(2, Unlocks.coinPrice(p, item("a", { type = "free" })))).toBe("not_for_coins")
			T.expect(select(2, Unlocks.coinPrice(p, item("x", { type = "coins", coins = -1 }))))
				.toBe("bad_price")
			local q: any = Schema.deepCopy(p)
			q.owned.b = true
			T.expect(select(2, Unlocks.coinPrice(q, item("b", { type = "coins", coins = 100 }))))
				.toBe("already_owned")
		end)
	end)
	T.describe("Economy.Unlocks.canUseMaterial", function()
		local serde = require("@lune/serde")
		local fs = require("@lune/fs")
		local materials = serde.decode("json", fs.readFile("data/materials.json"))
		local p: any = Schema.new(0)
		T.it("allows every declared material and wood when no unlocks are declared", function()
			for key in materials.materials do
				T.expect((Unlocks.canUseMaterial(p, { material = key }, materials, {}))).toBe(true)
			end
			for key in materials.woods do
				T.expect((Unlocks.canUseMaterial(p, { material = "wood", wood = key }, materials, {})))
					.toBe(true)
			end
		end)
		T.it("refuses unknown materials/woods and wood finishes on non-wood", function()
			T.expect(select(2, Unlocks.canUseMaterial(p, { material = "lava" }, materials, {})))
				.toBe("unknown_material")
			T.expect(
				select(2, Unlocks.canUseMaterial(p, { material = "wood", wood = "balsa" }, materials, {}))
			)
				.toBe("unknown_wood")
			T.expect(
				select(2, Unlocks.canUseMaterial(p, { material = "metal", wood = "oak" }, materials, {}))
			)
				.toBe("wood_needs_wood")
			T.expect(select(2, Unlocks.canUseMaterial(p, nil :: any, materials, {}))).toBe("bad_choice")
		end)
		T.it("honours an unlock rule on an entry, and explicit grants", function()
			local m = serde.decode("json", serde.encode("json", materials))
			m.woods.ebony.unlock = { type = "level", level = 10 }
			m.materials.marble.unlock = { type = "gamepass", passKey = "vip" }
			T.expect(select(2, Unlocks.canUseMaterial(p, { material = "wood", wood = "ebony" }, m, {})))
				.toBe("needs_level")
			T.expect((Unlocks.canUseMaterial(p, { material = "marble" }, m, { vip = true }))).toBe(true)
			local q: any = Schema.deepCopy(p)
			q.owned["wood:ebony"] = true
			T.expect((Unlocks.canUseMaterial(q, { material = "wood", wood = "ebony" }, m, {}))).toBe(true)
		end)
		T.it("with no materials config, everything is allowed", function()
			T.expect((Unlocks.canUseMaterial(p, { material = "anything" }, nil, {}))).toBe(true)
		end)
	end)
end
