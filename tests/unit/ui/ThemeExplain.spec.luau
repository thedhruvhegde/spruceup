--!strict
local ThemeExplain = require("../../../src/shared/UI/ThemeExplain")

local glyphs = { good = "✓", bad = "✗" }

local breakdown = {
	total = 62,
	tagCoverage = 40,
	paletteFit = 15,
	moodFit = 4,
	offThemePenalty = 0,
	tagHits = { books = 2, candlelight = 1, rug = 0 },
	notes = { "mood: too bright", "palette: nice warm tones" },
}

return function(T)
	T.describe("UI.ThemeExplain", function()
		T.it("levels values without exposing numbers", function()
			T.expect(ThemeExplain.level(45, 50)).toBe("great")
			T.expect(ThemeExplain.level(30, 50)).toBe("good")
			T.expect(ThemeExplain.level(16, 50)).toBe("some")
			T.expect(ThemeExplain.level(2, 50)).toBe("low")
			T.expect(ThemeExplain.level(5, 0)).toBe("low")
		end)
		T.it("builds category rows with glyphs and pips", function()
			local rows = ThemeExplain.rows(breakdown)
			T.expect(#rows).toBe(4)
			T.expect(rows[1].key).toBe("items")
			T.expect(rows[1].level).toBe("great")
			T.expect(rows[1].pips).toBe(3)
			T.expect(rows[3].key).toBe("mood")
			T.expect(rows[3].glyph).toBe("bad")
			T.expect(rows[3].detail).toBe("too bright")
			T.expect(rows[4].level).toBe("great")
			T.expect(rows[4].pips).toBe(4)
		end)
		T.it("penalised off-theme rows are flagged", function()
			local rows =
				ThemeExplain.rows({ tagCoverage = 0, paletteFit = 0, moodFit = 0, offThemePenalty = -8 })
			T.expect(rows[4].level).toBe("low")
			T.expect(rows[4].glyph).toBe("bad")
		end)
		T.it("tag rows are sorted by checks then name", function()
			local t = ThemeExplain.tagRows(breakdown.tagHits, glyphs)
			T.expect(t[1].text).toBe("books ✓✓")
			T.expect(t[2].text).toBe("candlelight ✓")
			T.expect(t[3].text).toBe("rug ✗")
			T.expect(#ThemeExplain.tagRows(nil, glyphs)).toBe(0)
		end)
		T.it("summarises like the brief's example", function()
			T.expect(ThemeExplain.summary(breakdown, glyphs))
				.toBe("books ✓✓, candlelight ✓, rug ✗, palette ✓, mood ✗ too bright")
		end)
		T.it("handles an empty breakdown", function()
			T.expect(ThemeExplain.summary({}, glyphs)).toBe("palette ✗, mood ✗")
			T.expect(#ThemeExplain.rows({})).toBe(4)
		end)
		T.it("orders the craft checklist", function()
			local list = ThemeExplain.craftChecklist({
				checks = { variety = true, floorTreated = false, focalPoint = true, zExtra = true },
			})
			T.expect(list[1].key).toBe("floorTreated")
			T.expect(list[1].ok).toBe(false)
			T.expect(list[2].key).toBe("focalPoint")
			T.expect(list[3].key).toBe("variety")
			T.expect(list[4].key).toBe("zExtra")
			T.expect(#ThemeExplain.craftChecklist(nil)).toBe(0)
		end)
		T.it("suggests a tip for the weakest category", function()
			T.expect(ThemeExplain.nextTip(breakdown))
				.toBe("Adjust your lights to match the mood. (too bright)")
			T.expect(
				ThemeExplain.nextTip({ tagCoverage = 50, paletteFit = 20, moodFit = 20, offThemePenalty = 0 })
			)
				.toBe("Looking great! Add a few finishing touches.")
		end)
	end)
end
