--!strict
local ThemeMatch = require("../../../src/shared/Scoring/ThemeMatch")
local Config = require("../../../src/shared/Config")
local H = require("./helpers")

local F = H.Fixtures
local cfg = H.cfg()
local cat = F.standardCatalog()
local wizard = Config.themes().wizard_study
local GOOD_MOOD = { brightness = 0.35, warmth = 0.7 }

local function room(ids: { string }, o: any?): any
	local ps = {}
	for _, id in ids do
		table.insert(ps, { itemId = id })
	end
	return F.room(ps, o)
end

local BALANCED_IDS = {
	"crystal_ball",
	"spell_tome_stand",
	"bookshelf_tall",
	"book_stack",
	"candle_cluster",
	"candelabra",
	"desk",
	"wool_rug",
	"armchair",
	"globe",
}

local function balanced(): any
	local w = F.wall("#5A3A8A")
	return room(BALANCED_IDS, { walls = { w, w, w, w }, floor = { style = "planks", color = "#6B4A2E" } })
end

return function(T)
	T.describe("ThemeMatch", function()
		T.it("scores a balanced on-theme room highly with explanations", function()
			local b = ThemeMatch.compute(balanced(), wizard, cat, cfg, GOOD_MOOD)
			T.expect(b.total > 75).toBe(true)
			T.expect(b.tagCoverage <= 50 and b.paletteFit <= 20 and b.moodFit <= 20).toBe(true)
			T.expect(b.tagHits.books).toBe(3)
			T.expect(table.find(b.notes, "books ✓✓✓") ~= nil).toBe(true)
			T.expect(table.find(b.notes, "mood ✓") ~= nil).toBe(true)
		end)
		T.it("is deterministic", function()
			local a = ThemeMatch.compute(balanced(), wizard, cat, cfg, GOOD_MOOD)
			local b = ThemeMatch.compute(balanced(), wizard, cat, cfg, GOOD_MOOD)
			T.expect(a.total).toBe(b.total)
			T.expect(table.concat(a.notes, "|")).toBe(table.concat(b.notes, "|"))
		end)
		T.it("caps each tag at 3 items", function()
			local ids = {}
			for _ = 1, 4 do
				table.insert(ids, "book_stack")
				table.insert(ids, "bookshelf_tall")
			end
			local b = ThemeMatch.compute(room(ids), wizard, cat, cfg, GOOD_MOOD)
			T.expect(b.tagHits.books).toBe(3)
		end)
		T.it("marks missing required tags and mood problems", function()
			local b = ThemeMatch.compute(
				room({ "book_stack" }),
				wizard,
				cat,
				cfg,
				{ brightness = 0.95, warmth = 0.7 }
			)
			T.expect(table.find(b.notes, "arcane ✗") ~= nil).toBe(true)
			T.expect(table.find(b.notes, "mood ✗ too bright") ~= nil).toBe(true)
			local c = ThemeMatch.compute(
				room({ "book_stack" }),
				wizard,
				cat,
				cfg,
				{ brightness = 0.35, warmth = 0.1 }
			)
			T.expect(table.find(c.notes, "mood ✗ too cool") ~= nil).toBe(true)
		end)
		T.it("applies an off-theme penalty bounded by -10", function()
			local ids = { "crystal_ball", "book_stack", "candle_cluster", "desk" }
			local clean = ThemeMatch.compute(room(ids), wizard, cat, cfg, GOOD_MOOD)
			for _ = 1, 10 do
				table.insert(ids, "neon_sign")
				table.insert(ids, "chrome_lamp")
			end
			local dirty = ThemeMatch.compute(room(ids), wizard, cat, cfg, GOOD_MOOD)
			T.expect(dirty.offThemePenalty < 0).toBe(true)
			T.expect(dirty.offThemePenalty >= -10).toBe(true)
			T.expect(dirty.total < clean.total).toBe(true)
		end)
		T.it("scales coverage down below 4 categories", function()
			-- props only: crystal_ball, book_stack, spell_tome_stand
			local one = ThemeMatch.compute(
				room({ "crystal_ball", "book_stack", "spell_tome_stand" }),
				wizard,
				cat,
				cfg,
				GOOD_MOOD
			)
			local four = ThemeMatch.compute(
				room({ "crystal_ball", "book_stack", "candle_cluster", "desk", "wool_rug" }),
				wizard,
				cat,
				cfg,
				GOOD_MOOD
			)
			T.expect(one.tagCoverage < four.tagCoverage).toBe(true)
			local hasNote = false
			for _, n in one.notes do
				if string.find(n, "variety", 1, true) then
					hasNote = true
				end
			end
			T.expect(hasNote).toBe(true)
		end)
		T.it("penalises duplicates beyond the free copies", function()
			local base = { "crystal_ball", "book_stack", "candle_cluster", "desk", "wool_rug" }
			local a = ThemeMatch.compute(room(base), wizard, cat, cfg, GOOD_MOOD)
			local dup = table.clone(base)
			for _ = 1, 20 do
				table.insert(dup, "candle_cluster")
			end
			local b = ThemeMatch.compute(room(dup), wizard, cat, cfg, GOOD_MOOD)
			T.expect(b.tagCoverage < a.tagCoverage).toBe(true)
		end)
		T.it("palette fit rewards on-palette finishes", function()
			local ids = { "crystal_ball", "book_stack", "candle_cluster", "desk" }
			local purple = F.wall("#6A40A0")
			local green = F.wall("#20C040")
			local on = ThemeMatch.compute(
				room(ids, { walls = { purple, purple, purple, purple } }),
				wizard,
				cat,
				cfg,
				GOOD_MOOD
			)
			local off = ThemeMatch.compute(
				room(ids, { walls = { green, green, green, green } }),
				wizard,
				cat,
				cfg,
				GOOD_MOOD
			)
			T.expect(on.paletteFit > off.paletteFit).toBe(true)
		end)
		T.it("empty room scores low and never errors", function()
			local b = ThemeMatch.compute(room({}), wizard, cat, cfg, nil)
			T.expect(b.tagCoverage).toBe(0)
			T.expect(b.total >= 0 and b.total < 50).toBe(true)
		end)
		T.it("preview buckets values unless numeric", function()
			local b = ThemeMatch.compute(balanced(), wizard, cat, cfg, GOOD_MOOD)
			local p = ThemeMatch.preview(b, cfg, false)
			T.expect(p.moodFit == 0 or p.moodFit == 10 or p.moodFit == 20).toBe(true)
			T.expect(ThemeMatch.preview(b, cfg, true).total).toBe(b.total)
		end)
		T.it("premium variants score identically to their free base", function()
			local a = ThemeMatch.compute(
				room({ "crystal_ball", "desk", "wool_rug", "candle_cluster" }),
				wizard,
				cat,
				cfg,
				GOOD_MOOD
			)
			local b = ThemeMatch.compute(
				room({ "premium_crystal_ball", "desk", "wool_rug", "candle_cluster" }),
				wizard,
				cat,
				cfg,
				GOOD_MOOD
			)
			T.expect(H.near(a.tagCoverage, b.tagCoverage)).toBe(true)
		end)
	end)
end
