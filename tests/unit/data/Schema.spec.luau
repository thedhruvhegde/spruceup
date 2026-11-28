--!strict
local Schema = require("../../../src/shared/Data/Schema")
local Gallery = require("../../../src/shared/Data/Gallery")

return function(T)
	T.describe("Data.Schema", function()
		T.it("creates a v1 profile with safe defaults", function()
			local p = Schema.new(1000)
			T.expect(p.version).toBe(1)
			T.expect(p.coins).toBe(0)
			T.expect(p.level).toBe(1)
			T.expect(p.settings.textScale).toBe(1)
			T.expect(p.tutorialSeen).toBe(false)
			T.expect(next(p.purchases)).toBe(nil)
		end)
		T.it("reconcile fills missing and wrong-typed fields without touching data", function()
			local p: any = {
				version = 1,
				coins = 50,
				owned = { a = true },
				settings = "oops",
				fairJudge = { rounds = 3 },
			}
			Schema.reconcile(p, 5)
			T.expect(p.coins).toBe(50)
			T.expect(p.owned.a).toBe(true)
			T.expect(p.settings.musicVolume).toBe(0.6)
			T.expect(p.fairJudge.rounds).toBe(3)
			T.expect(p.fairJudge.trust).toBe(1)
			T.expect(type(p.quests.daily.quests)).toBe("table")
			T.expect(type(p.purchases)).toBe("table")
		end)
		T.it("reconcile repairs a negative or NaN balance", function()
			local p: any = Schema.reconcile({ coins = -5 }, 0)
			T.expect(p.coins).toBe(0)
			local q: any = Schema.reconcile({ coins = 0 / 0 }, 0)
			T.expect(q.coins).toBe(0)
		end)
		T.it("declares moderation state and scoring history; old v1 data gets the defaults", function()
			T.expect(type(Schema.new(0).moderation.hidden)).toBe("table")
			T.expect(type(Schema.new(0).fairJudge.scoringHistory)).toBe("table")
			local old: any = Schema.reconcile({ version = 1, fairJudge = { rounds = 2 } }, 0)
			T.expect(type(old.moderation.hidden)).toBe("table")
			T.expect(type(old.fairJudge.scoringHistory)).toBe("table")
			local kept: any = Schema.reconcile({ version = 1, moderation = { hidden = { "room|g:ABC" } } }, 0)
			T.expect(kept.moderation.hidden[1]).toBe("room|g:ABC")
		end)
		T.it("cloneFields copies only the named fields", function()
			local p: any = Schema.new(0)
			p.gallery[1] = { id = "r1" }
			local c: any = Schema.cloneFields(p, { "quests", "coins" })
			T.expect(c.gallery).toBe(p.gallery) -- shared, not copied
			T.expect(c.quests ~= p.quests).toBe(true)
			c.quests.daily.period = 5
			T.expect(p.quests.daily.period).toBe(-1)
		end)
		T.it("sanitizeSettings clamps ranges and coerces booleans", function()
			local s = Schema.sanitizeSettings({
				textScale = 9,
				reducedMotion = "yes",
				colorblind = true,
				musicVolume = -1,
				sfxVolume = 0 / 0,
			})
			T.expect(s.textScale).toBe(1.5)
			T.expect(s.reducedMotion).toBe(false)
			T.expect(s.colorblind).toBe(true)
			T.expect(s.musicVolume).toBe(0)
			T.expect(s.sfxVolume).toBe(0.8)
		end)
		T.it("pushBounded keeps MRU order, uniqueness and the cap", function()
			local list = { "a", "b", "c" }
			Schema.pushBounded(list, "c", 3, true)
			T.expect(table.concat(list, ",")).toBe("c,a,b")
			Schema.pushBounded(list, "d", 3, true)
			T.expect(table.concat(list, ",")).toBe("d,c,a")
		end)
		T.it("pruneReceipts only drops old receipts and only when over the cap", function()
			local p = Schema.new(0)
			local day = 86400
			local now = 1000 * day
			p.purchases.old1 = now - 400 * day
			p.purchases.old2 = now - 300 * day
			p.purchases.new1 = now - 1 * day
			p.purchases.new2 = now
			Schema.pruneReceipts(p, now, { maxReceipts = 10, receiptKeepDays = 120 })
			T.expect(p.purchases.old1 ~= nil).toBe(true) -- under cap: nothing pruned
			Schema.pruneReceipts(p, now, { maxReceipts = 1, receiptKeepDays = 120 })
			T.expect(p.purchases.old1).toBe(nil)
			T.expect(p.purchases.old2).toBe(nil)
			T.expect(p.purchases.new1 ~= nil).toBe(true) -- young receipts are never pruned
			T.expect(p.purchases.new2 ~= nil).toBe(true)
		end)
	end)

	T.describe("Data.Gallery", function()
		local slots = { free = 2, expandedPass = 5, max = 6 }
		T.it("caps slots by pass and packs", function()
			local p = Schema.new(0)
			T.expect(Gallery.slotCap(p, false, slots)).toBe(2)
			T.expect(Gallery.slotCap(p, true, slots)).toBe(5)
			p.extraGallerySlots = 5
			T.expect(Gallery.slotCap(p, true, slots)).toBe(6)
		end)
		T.it("appends, overwrites, refuses when full or too large, deletes", function()
			local p = Schema.new(0)
			local a = Gallery.save(p, { name = "A", encoded = "xx" }, nil, 2, 10, 1)
			T.expect(a and a.id).toBe("r1")
			Gallery.save(p, { name = "B", encoded = "yy" }, nil, 2, 10, 2)
			local _, full = Gallery.save(p, { name = "C", encoded = "zz" }, nil, 2, 10, 3)
			T.expect(full).toBe("gallery_full")
			local o = Gallery.save(p, { name = "A2", encoded = "qq" }, "r1", 2, 10, 4)
			T.expect(o and o.name).toBe("A2")
			local _, big = Gallery.save(p, { name = "D", encoded = string.rep("x", 11) }, "r1", 2, 10, 5)
			T.expect(big).toBe("room_too_large")
			local _, noSlot = Gallery.save(p, { name = "E", encoded = "e" }, "r9", 2, 10, 5)
			T.expect(noSlot).toBe("no_slot")
			T.expect(Gallery.delete(p, "r1") ~= nil).toBe(true)
			T.expect(#p.gallery).toBe(1)
			local c = Gallery.save(p, { name = "C", encoded = "zz" }, nil, 2, 10, 6)
			T.expect(c and c.id).toBe("r3") -- ids never reused
		end)
		T.it("stripCanvases removes drawings, and fails closed on a bad room", function()
			local serde = require("@lune/serde")
			local codec = {
				encode = function(room: any): string
					return serde.encode("json", room)
				end,
				decode = function(str: string): any
					return serde.decode("json", str)
				end,
			}
			local enc = codec.encode({ name = "x", canvases = { { wallIndex = 1, pixels = { { 3, 10 } } } } })
			local out = Gallery.stripCanvases(enc, codec)
			T.expect(out ~= nil).toBe(true)
			T.expect(#codec.decode(out :: string).canvases).toBe(0)
			T.expect(Gallery.stripCanvases("not json", codec)).toBe(nil)
		end)
		T.it("makes and normalises share codes", function()
			local alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
			local i = 0
			local code = Gallery.makeCode(function(lo, hi)
				i += 1
				return ((i - 1) % (hi - lo + 1)) + lo
			end, alphabet, 7)
			T.expect(code).toBe("ABCDEFG")
			T.expect(Gallery.normalizeCode("abc-defg", alphabet, 7)).toBe("ABCDEFG")
			T.expect(Gallery.normalizeCode("ABCDEF0", alphabet, 7)).toBe(nil) -- 0 not in alphabet
			T.expect(Gallery.normalizeCode("ABC", alphabet, 7)).toBe(nil)
		end)
	end)
end
