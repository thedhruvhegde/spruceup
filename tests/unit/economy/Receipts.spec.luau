--!strict
local Receipts = require("../../../src/shared/Economy/Receipts")
local Schema = require("../../../src/shared/Data/Schema")

local cfg = { maxReceipts = 1000, receiptKeepDays = 120, gallerySlotsMax = 10 }

return function(T)
	T.describe("Economy.Receipts", function()
		local pack =
			{ key = "p", productId = 5, kind = "item_pack", packKey = "velvet_lounge", items = { "sofa_x" } }
		T.it("grants a pack once; replays of the same PurchaseId grant nothing", function()
			local p = Schema.new(0)
			T.expect((Receipts.apply(p, "pid-1", pack, 1, cfg))).toBe("granted")
			T.expect(p.packs.velvet_lounge).toBe(true)
			T.expect(p.owned.sofa_x).toBe(true)
			p.packs.velvet_lounge = nil -- prove the replay doesn't re-run the grant
			for _ = 1, 5 do
				T.expect((Receipts.apply(p, "pid-1", pack, 2, cfg))).toBe("duplicate")
			end
			T.expect(p.packs.velvet_lounge).toBe(nil)
		end)
		T.it("two different purchases of a repeatable product both grant", function()
			local p = Schema.new(0)
			local slots = { key = "s", productId = 6, kind = "gallery_slots", slots = 4 }
			Receipts.apply(p, "a", slots, 1, cfg)
			Receipts.apply(p, "b", slots, 1, cfg)
			T.expect(p.extraGallerySlots).toBe(8)
			Receipts.apply(p, "c", slots, 1, cfg)
			T.expect(p.extraGallerySlots).toBe(10) -- capped
		end)
		T.it("template packs unlock templates", function()
			local p = Schema.new(0)
			Receipts.apply(
				p,
				"t",
				{ key = "t", productId = 7, kind = "template_pack", templates = { "round_tower" } },
				1,
				cfg
			)
			T.expect(p.templates.round_tower).toBe(true)
		end)
		T.it("unknown, disabled or malformed products are not processed and not recorded", function()
			local p = Schema.new(0)
			T.expect((Receipts.apply(p, "x", nil, 1, cfg))).toBe("invalid")
			T.expect(
				(
					Receipts.apply(
						p,
						"y",
						{ key = "z", productId = 0, kind = "item_pack", packKey = "k" },
						1,
						cfg
					)
				)
			).toBe("invalid")
			T.expect((Receipts.apply(p, "z", { key = "z", productId = 9, kind = "lootbox" }, 1, cfg)))
				.toBe("invalid")
			T.expect((Receipts.apply(p, "", pack, 1, cfg))).toBe("invalid")
			T.expect(next(p.purchases)).toBe(nil)
		end)
	end)
end
