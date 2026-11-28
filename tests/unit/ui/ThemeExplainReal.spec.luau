--!strict
-- ThemeExplain against the REAL Scoring/ThemeMatch note format (snapshot bug:
-- Results said "mood ✓" and "mood ✗ too bright" at the same time).
local ThemeExplain = require("../../../src/shared/UI/ThemeExplain")
local ThemeMatch = require("../../../src/shared/Scoring/ThemeMatch")
local Config = require("../../../src/shared/Config")
local H = require("../scoring/helpers")

local F = H.Fixtures
local cfg = H.cfg()
local cat = F.standardCatalog()
local wizard = Config.themes().wizard_study
local glyphs = { good = "✓", bad = "✗" }

local IDS = {
	"crystal_ball",
	"spell_tome_stand",
	"bookshelf_tall",
	"book_stack",
	"candle_cluster",
	"desk",
	"wool_rug",
}

local function room(): any
	local ps = {}
	for _, id in IDS do
		table.insert(ps, { itemId = id })
	end
	local w = F.wall("#5A3A8A")
	return F.room(ps, { walls = { w, w, w, w }, floor = { style = "planks", color = "#6B4A2E" } })
end

local function count(s: string, needle: string): number
	local n, i = 0, 1
	while true do
		local a, b = string.find(s, needle, i, true)
		if not a then
			return n
		end
		n += 1
		i = (b :: number) + 1
	end
end

return function(T)
	T.describe("UI.ThemeExplain x Scoring.ThemeMatch", function()
		T.it("a too-bright room says mood ✗ once, with the reason, and never mood ✓", function()
			ThemeMatch.clearCache()
			local b = ThemeMatch.compute(room(), wizard, cat, cfg, { brightness = 1, warmth = 0.7 })
			local s = ThemeExplain.summary(b, glyphs)
			T.expect(string.find(s, "mood ✗ too bright", 1, true) ~= nil).toBe(true)
			T.expect(string.find(s, "mood ✓", 1, true)).toBe(nil)
			T.expect(count(s, "mood ")).toBe(1)
			T.expect(ThemeExplain.verdictFor(b.notes, "mood")).toBe("bad")
			T.expect(ThemeExplain.noteFor(b.notes, "mood")).toBe("too bright")
		end)
		T.it("a well-lit room says mood ✓ and has no mood detail", function()
			ThemeMatch.clearCache()
			local b = ThemeMatch.compute(room(), wizard, cat, cfg, { brightness = 0.35, warmth = 0.7 })
			local s = ThemeExplain.summary(b, glyphs)
			T.expect(string.find(s, "mood ✓", 1, true) ~= nil).toBe(true)
			T.expect(string.find(s, "mood ✗", 1, true)).toBe(nil)
			T.expect(ThemeExplain.noteFor(b.notes, "mood")).toBe(nil)
		end)
		T.it("summary verdicts always agree with the scorer's notes", function()
			for _, mood in
				{
					{ brightness = 0, warmth = 0 },
					{ brightness = 1, warmth = 1 },
					{ brightness = 0.35, warmth = 0.7 },
				}
			do
				ThemeMatch.clearCache()
				local b = ThemeMatch.compute(room(), wizard, cat, cfg, mood)
				local s = ThemeExplain.summary(b, glyphs)
				for _, key in { "palette", "mood" } do
					local v = ThemeExplain.verdictFor(b.notes, key)
					local mark = if v == "good" then "✓" else "✗"
					T.expect(string.find(s, key .. " " .. mark, 1, true) ~= nil).toBe(true)
				end
			end
		end)
		T.it("every real note parses", function()
			ThemeMatch.clearCache()
			local b = ThemeMatch.compute(room(), wizard, cat, cfg, { brightness = 0, warmth = 0 })
			for _, n in b.notes do
				T.expect(ThemeExplain.parseNote(n) ~= nil).toBe(true)
			end
			local rows = ThemeExplain.rows(b)
			T.expect(rows[3].detail ~= nil).toBe(true) -- mood row explains why
		end)
		T.it("parses each ThemeMatch note shape", function()
			local p = ThemeExplain.parseNote("books ✓✓") :: any
			T.expect(p.key).toBe("tag")
			T.expect(p.tag).toBe("books")
			T.expect(p.marks).toBe(2)
			local q = ThemeExplain.parseNote("palette ✗ try more purple tones") :: any
			T.expect(q.key).toBe("palette")
			T.expect(q.verdict).toBe("bad")
			T.expect(q.detail).toBe("try more purple tones")
			local o = ThemeExplain.parseNote("off-theme robot ✗") :: any
			T.expect(o.key).toBe("offtheme")
			T.expect(o.tag).toBe("robot")
			local bn = ThemeExplain.parseNote("bonus candlelight ✓") :: any
			T.expect(bn.key).toBe("bonus")
			T.expect(ThemeExplain.parseNote("mood: too bright").detail).toBe("too bright")
			T.expect(ThemeExplain.parseNote("no glyphs here")).toBe(nil)
		end)
		T.it("off-theme tags join; extra notes become sentences", function()
			local notes =
				{ "off-theme robot ✗", "off-theme cactus ✗", "duplicates ✗ 3 extra copies don't count" }
			T.expect(ThemeExplain.noteFor(notes, "offtheme")).toBe("robot, cactus")
			local extra = ThemeExplain.extraNotes(notes)
			T.expect(#extra).toBe(1)
			T.expect(extra[1]).toBe("3 extra copies don't count.")
		end)
		T.it("podium chips: hits first, capped at 4 with a +N count, no duplicates", function()
			local b = {
				notes = {
					"glow ✓✓✓",
					"festive ✓",
					"medieval ✗",
					"bonus disco ✓✓",
					"palette ✗ try more purple tones",
					"mood ✓",
					"off-theme beach ✗",
					"off-theme office ✗",
				},
			}
			local r = ThemeExplain.chips(b, 4, glyphs)
			T.expect(#r.chips).toBe(4)
			T.expect(r.chips[1].text).toBe("Glow ✓✓✓")
			T.expect(r.chips[2].text).toBe("Disco ✓✓")
			T.expect(r.chips[3].text).toBe("Festive ✓")
			T.expect(r.chips[4].text).toBe("Mood ✓")
			T.expect(r.more).toBe(3) -- palette ✗, medieval ✗, off-theme ✗ (once)
			local all = ThemeExplain.chips(b, 99, glyphs)
			T.expect(#all.chips).toBe(7)
			T.expect(all.chips[#all.chips].text).toBe("Off-theme ✗")
		end)
		T.it("podium chips work from real ThemeMatch output and tagHits alone", function()
			ThemeMatch.clearCache()
			local b = ThemeMatch.compute(room(), wizard, cat, cfg, { brightness = 1, warmth = 0.7 })
			local r = ThemeExplain.chips(b, 4, glyphs)
			T.expect(#r.chips >= 1 and #r.chips <= 4).toBe(true)
			for _, c in r.chips do
				T.expect(string.find(c.text, "%d")).toBe(nil) -- never a number
			end
			local only = ThemeExplain.chips({ tagHits = { books = 2, rug = 0 } }, 4, glyphs)
			T.expect(only.chips[1].text).toBe("Books ✓✓")
			T.expect(only.chips[2].good).toBe(false)
		end)
	end)
end
