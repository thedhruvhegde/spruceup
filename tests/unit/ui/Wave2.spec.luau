--!strict
-- Wave 2 UI helpers: toolbar layout, angle dial, perk gating, standings,
-- stamp search and round variants.
local Toolbar = require("../../../src/shared/UI/Toolbar")
local AngleDial = require("../../../src/shared/UI/AngleDial")
local Perks = require("../../../src/shared/UI/Perks")
local Standings = require("../../../src/shared/UI/Standings")
local StampSearch = require("../../../src/shared/UI/StampSearch")
local Variants = require("../../../src/shared/UI/Variants")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ui = serde.decode("json", fs.readFile("data/ui.json"))
local economy = serde.decode("json", fs.readFile("data/economy.json"))
local cats = ui.studio.stampCategories

local function row(userId: number, total: number, extra: any?): any
	local r: any = { userId = userId, name = "B" .. userId, total = total, rounds = {}, wins = 0 }
	for k, v in extra or {} do
		r[k] = v
	end
	return r
end

return function(T)
	T.describe("UI.Toolbar", function()
		T.it("keeps the preferred size when everything fits on one line", function()
			local f = Toolbar.fit(400, 6, 48, 44, 6)
			T.expect(f.size).toBe(48)
			T.expect(f.lines).toBe(1)
			T.expect(f.length).toBe(6 * 48 + 5 * 6)
		end)
		T.it("shrinks before wrapping, never under the tap target", function()
			local f = Toolbar.fit(294, 6, 48, 44, 6)
			T.expect(f.lines).toBe(1)
			T.expect(f.size).toBe(44)
		end)
		T.it("wraps at the minimum size when shrinking is not enough", function()
			local f = Toolbar.fit(150, 6, 48, 44, 6)
			T.expect(f.size).toBe(44)
			T.expect(f.perLine).toBe(3)
			T.expect(f.lines).toBe(2)
		end)
		T.it("zero buttons is an empty bar", function()
			local f = Toolbar.fit(300, 0, 48, 44, 6)
			T.expect(f.lines).toBe(0)
			T.expect(f.length).toBe(0)
		end)
		T.it("portrait camera bar is a left column ending above the palette", function()
			local scr = { w = 360, h = 640, dock = "bottom", paletteSize = 217, top = 110 }
			local r = Toolbar.cameraBar(ui.toolbar, scr, 6, false)
			T.expect(r.direction).toBe("vertical")
			T.expect(r.x).toBe(ui.toolbar.margin)
			T.expect(r.y + r.h <= 640 - 217).toBe(true)
			T.expect(r.y >= 110).toBe(true)
			T.expect(r.size >= ui.minTapTarget).toBe(true)
		end)
		T.it("landscape camera bar is a bottom row left of the side palette", function()
			local scr = { w = 640, h = 360, dock = "side", paletteSize = 268, top = 56 }
			local r = Toolbar.cameraBar(ui.toolbar, scr, 6, false)
			T.expect(r.direction).toBe("horizontal")
			T.expect(r.x + r.w <= 640 - 268).toBe(true)
			T.expect(r.y + r.h).toBe(360 - ui.toolbar.margin)
		end)
		T.it("collapsed camera bar is one button", function()
			local scr = { w = 360, h = 640, dock = "bottom", paletteSize = 64, top = 110 }
			local r = Toolbar.cameraBar(ui.toolbar, scr, 6, true)
			T.expect(r.h).toBe(ui.toolbar.button)
			T.expect(r.w).toBe(ui.toolbar.button)
		end)
		T.it("a strip above the dock respects both gutters", function()
			local scr = { w = 360, h = 640, dock = "bottom", paletteSize = 217, top = 110 }
			local r = Toolbar.aboveDock(ui.toolbar, scr, 56, 60, 60)
			T.expect(r.x).toBe(60 + ui.toolbar.margin)
			T.expect(r.x + r.w <= 360 - 60).toBe(true)
			T.expect(r.y + r.h <= 640 - 217).toBe(true)
		end)
		T.it("landscape strip never overlaps the undo/redo column or the side panel", function()
			local scr = { w = 844, h = 390, dock = "side", paletteSize = 320, top = 72 }
			local gutter = ui.toolbar.button + ui.toolbar.margin
			local r = Toolbar.aboveDock(ui.toolbar, scr, 72, gutter, gutter)
			local columnLeft = 844 - (320 + 16) - 52 -- Palette: floating column x in side dock
			T.expect(r.x + r.w <= columnLeft).toBe(true)
			T.expect(r.x >= gutter).toBe(true)
			T.expect(r.y + r.h <= 390).toBe(true)
		end)
		T.it("cycle wraps both ways and recovers from unknown ids", function()
			local ids = { "orbit", "corner", "top" }
			T.expect(Toolbar.cycle(ids, "top", 1)).toBe("orbit")
			T.expect(Toolbar.cycle(ids, "orbit", -1)).toBe("top")
			T.expect(Toolbar.cycle(ids, "nope", 1)).toBe("orbit")
			T.expect(Toolbar.cycle({}, "x", 1)).toBe(nil)
		end)
	end)

	T.describe("UI.AngleDial", function()
		T.it("snaps to 15° steps and wraps 360 to 0", function()
			T.expect(AngleDial.snap(7, 15)).toBe(0)
			T.expect(AngleDial.snap(8, 15)).toBe(15)
			T.expect(AngleDial.snap(353, 15)).toBe(0)
			T.expect(AngleDial.snap(-20, 15)).toBe(345)
			T.expect(AngleDial.snap(97, 15)).toBe(90)
		end)
		T.it("normalizes to integers in 0..359", function()
			T.expect(AngleDial.normalize(720)).toBe(0)
			T.expect(AngleDial.normalize(-1)).toBe(359)
			T.expect(AngleDial.normalize(44.6)).toBe(45)
			T.expect(AngleDial.normalize(0 / 0)).toBe(0)
		end)
		T.it("steps snap first, then move one notch with wrap", function()
			T.expect(AngleDial.step(355, 1, 15)).toBe(15)
			T.expect(AngleDial.step(350, 1, 15)).toBe(0)
			T.expect(AngleDial.step(0, -1, 15)).toBe(345)
			T.expect(AngleDial.step(31, 1, 15)).toBe(45)
		end)
		T.it("pointer angles are clockwise from 12 o'clock in screen space", function()
			T.expect(AngleDial.fromPointer(0, -10)).toBe(0)
			T.expect(AngleDial.fromPointer(10, 0)).toBe(90)
			T.expect(AngleDial.fromPointer(0, 10)).toBe(180)
			T.expect(AngleDial.fromPointer(-10, 0)).toBe(270)
			T.expect(AngleDial.fromPointer(1, 1, 5)).toBe(nil)
		end)
		T.it("knob positions and ticks", function()
			local k = AngleDial.knob(90, 0.4)
			T.expect(math.abs(k[1] - 0.9) < 1e-9).toBe(true)
			T.expect(math.abs(k[2] - 0.5) < 1e-9).toBe(true)
			T.expect(#AngleDial.ticks(15)).toBe(24)
			T.expect(AngleDial.label(375)).toBe("15°")
		end)
		T.it("nudge clamps to the fine range and reports changes", function()
			local p, changed = AngleDial.nudge({ 3, 0 }, 1, 0, 3)
			T.expect(p[1]).toBe(3)
			T.expect(changed).toBe(false)
			local q, c2 = AngleDial.nudge(nil, -1, 2, 3)
			T.expect(q[1]).toBe(-1)
			T.expect(q[2]).toBe(2)
			T.expect(c2).toBe(true)
		end)
		T.it("scale snaps, clamps and labels cleanly", function()
			local s = ui.selection
			T.expect(AngleDial.clampScale(1.12, s.scaleMin, s.scaleMax, s.scaleStep)).toBe(1.1)
			T.expect(AngleDial.clampScale(2, s.scaleMin, s.scaleMax, s.scaleStep)).toBe(1.25)
			T.expect(AngleDial.scaleStep(1.2, 1, s.scaleMin, s.scaleMax, s.scaleStep)).toBe(1.25)
			T.expect(AngleDial.scaleStep(0.75, -1, s.scaleMin, s.scaleMax, s.scaleStep)).toBe(0.75)
			T.expect(AngleDial.scaleLabel(1.1)).toBe("110%")
		end)
	end)

	T.describe("UI.Perks", function()
		local perks = economy.perks
		T.it("reads unlock levels from data/economy.json", function()
			T.expect(Perks.level(perks, "free_rotate")).toBe(perks.free_rotate.level)
			T.expect(Perks.level(perks, "nope")).toBe(nil)
		end)
		T.it("locks below the level and unlocks at it", function()
			local need = perks.resize.level
			T.expect(Perks.unlocked(perks, "resize", need - 1)).toBe(false)
			T.expect(Perks.unlocked(perks, "resize", need)).toBe(true)
			T.expect(Perks.unlocked(perks, "resize", 1, { resize = true })).toBe(true)
		end)
		T.it("gives a friendly unlock message", function()
			local need = perks.mural_canvas.level
			local g = Perks.gate(perks, "mural_canvas", 1, nil, ui.perkLabels)
			T.expect(g.locked).toBe(true)
			T.expect(g.text).toBe(`Unlocks at level {need}`)
			T.expect(g.short).toBe(`Lv {need}`)
			T.expect(g.label).toBe(ui.perkLabels.mural_canvas)
		end)
		T.it("cheers when one level away and is silent once unlocked", function()
			local need = perks.free_rotate.level
			local g = Perks.gate(perks, "free_rotate", need - 1)
			T.expect(string.find(g.text, "one more level", 1, true) ~= nil).toBe(true)
			T.expect(g.levelsToGo).toBe(1)
			local open = Perks.gate(perks, "free_rotate", need)
			T.expect(open.locked).toBe(false)
			T.expect(open.text).toBe("")
		end)
		T.it("unknown perks stay locked as 'coming soon'", function()
			local g = Perks.gate(perks, "jetpack", 99)
			T.expect(g.locked).toBe(true)
			T.expect(g.text).toBe("Coming soon!")
		end)
		T.it("finds the next unlock", function()
			local nxt = Perks.nextUnlock({ a = { level = 8 }, b = { level = 3 }, c = { level = 1 } }, 2)
			T.expect(nxt and nxt.id).toBe("b")
			T.expect(Perks.nextUnlock({ a = { level = 1 } }, 5)).toBe(nil)
		end)
	end)

	T.describe("UI.Standings", function()
		T.it("sorts by total, then wins, then best round, then last rank, then id", function()
			local rows = {
				row(5, 10),
				row(4, 20),
				row(3, 20, { wins = 1 }),
				row(2, 10, { rounds = { 9, 1 } }),
				row(1, 10, { rounds = { 5, 5 } }),
			}
			local s = Standings.sort(rows)
			T.expect(s[1].userId).toBe(3)
			T.expect(s[2].userId).toBe(4)
			T.expect(s[3].userId).toBe(2)
			T.expect(s[4].userId).toBe(1)
			T.expect(s[5].userId).toBe(5)
		end)
		T.it("uses competition ranking for visible ties", function()
			local r = Standings.ranked({ row(1, 30), row(2, 20), row(3, 20), row(4, 5) })
			T.expect(r[1].rank).toBe(1)
			T.expect(r[2].rank).toBe(2)
			T.expect(r[3].rank).toBe(2)
			T.expect(r[4].rank).toBe(4)
			T.expect(r[2].tied).toBe(true)
			T.expect(r[1].tied).toBe(false)
		end)
		T.it("matches Round/Series payloads: points and best placing", function()
			local n = Standings.normalize({
				seriesId = "s1",
				round = 2,
				of = 3,
				final = false,
				standings = {
					{ userId = 1, points = 18, wins = 1, best = 1, roundsPlayed = 2, rank = 1 },
					{ userId = 2, points = 18, wins = 1, best = 2, roundsPlayed = 2, rank = 2 },
				},
			})
			local r = Standings.ranked(n)
			T.expect(r[1].userId).toBe(1)
			T.expect(r[1].total).toBe(18)
			T.expect(r[2].bestRank).toBe(2)
		end)
		T.it("does not mutate the input", function()
			local rows = { row(2, 1), row(1, 9) }
			Standings.sort(rows)
			T.expect(rows[1].userId).toBe(2)
		end)
		T.it("normalizes loose payloads", function()
			local n = Standings.normalize({
				rows = {
					{ ownerUserId = 7, points = 12, roomName = "Cosy" },
					{ userId = 8, rounds = { 3, 4 } },
					{ name = "no id" },
				},
			})
			T.expect(#n).toBe(2)
			T.expect(n[1].total).toBe(12)
			T.expect(n[1].name).toBe("Cosy")
			T.expect(n[2].total).toBe(7)
			T.expect(#Standings.normalize("junk")).toBe(0)
		end)
		T.it("tracks movement and arrows", function()
			local before = Standings.ranked({ row(1, 10), row(2, 5) })
			local after = Standings.ranked({ row(1, 10), row(2, 15), row(3, 1) })
			local m = Standings.movement(before, after)
			T.expect(m[2]).toBe(1)
			T.expect(m[1]).toBe(-1)
			T.expect(m[3]).toBe(nil)
			T.expect(Standings.arrow(2)).toBe("▲2")
			T.expect(Standings.arrow(-1)).toBe("▼1")
			T.expect(Standings.arrow(0)).toBe("•")
			T.expect(Standings.arrow(nil)).toBe("new")
		end)
		T.it("arranges the final podium and finds a player", function()
			local r = Standings.ranked({ row(1, 30), row(2, 20) })
			local p = Standings.podium(r, ui.rounds.podiumOrder)
			T.expect(#p).toBe(2)
			T.expect(p[1].place).toBe(2)
			T.expect(p[2].row.userId).toBe(1)
			local me = Standings.find(r, 2)
			T.expect(me and me.rank).toBe(2)
		end)
	end)

	T.describe("UI.StampSearch", function()
		local stamps = {
			{ id = "heart", name = "Heart" },
			{ id = "heart_big", name = "Big Heart" },
			{ id = "cat_face", name = "Cat Face" },
			{ id = "sun", name = "Sun" },
			{ id = "sunflower", name = "Sunflower", tags = { "garden" } },
			{ id = "rocket", name = "Rocket" },
			{ id = "pumpkin", name = "Pumpkin", category = "seasonal" },
			{ id = "blob", name = "Blob" },
		}
		T.it("normalizes queries", function()
			T.expect(StampSearch.normalize("  Big_HEART!! ")).toBe("big heart")
			T.expect(StampSearch.normalize(nil)).toBe("")
		end)
		T.it("ranks exact > prefix > word prefix > substring", function()
			local r = StampSearch.search(stamps, "sun", nil, cats)
			T.expect(r[1].id).toBe("sun")
			T.expect(r[2].id).toBe("sunflower")
			local h = StampSearch.search(stamps, "heart", nil, cats)
			T.expect(h[1].id).toBe("heart")
			T.expect(h[2].id).toBe("heart_big")
		end)
		T.it("every query word must match; tags count", function()
			T.expect(#StampSearch.search(stamps, "big heart", nil, cats)).toBe(1)
			T.expect(#StampSearch.search(stamps, "cat rocket", nil, cats)).toBe(0)
			local g = StampSearch.search(stamps, "garden", nil, cats)
			T.expect(g[1].id).toBe("sunflower")
		end)
		T.it("empty query lists the category alphabetically", function()
			local all = StampSearch.search(stamps, "", "all", cats)
			T.expect(#all).toBe(#stamps)
			T.expect(all[1].name).toBe("Big Heart")
			local animals = StampSearch.search(stamps, "", "animals", cats)
			T.expect(#animals).toBe(1)
			T.expect(animals[1].id).toBe("cat_face")
		end)
		T.it("categorizes by explicit category, then keywords, else other", function()
			T.expect(StampSearch.categoryOf(stamps[7], cats)).toBe("seasonal")
			T.expect(StampSearch.categoryOf(stamps[6], cats)).toBe("space")
			T.expect(StampSearch.categoryOf(stamps[8], cats)).toBe("other")
			T.expect(StampSearch.categoryOf({ id = "x", category = "bogus" }, cats)).toBe("other")
			local c = StampSearch.counts(stamps, cats)
			T.expect(c.all).toBe(#stamps)
			T.expect(c.other).toBe(1)
		end)
		T.it("every real stamp file gets a category other than a crash", function()
			for _, name in fs.readDir("data/stamps") do
				if string.sub(name, -5) == ".json" then
					local s = serde.decode("json", fs.readFile("data/stamps/" .. name))
					T.expect(type(StampSearch.categoryOf(s, cats))).toBe("string")
				end
			end
		end)
		T.it("downsamples a stamp into a centred preview", function()
			local s = { id = "t", rows = { "RR..", "RR..", "....", "...." }, key = { R = 3 } }
			local p = StampSearch.preview(s, 2)
			T.expect(p[1][1]).toBe(3)
			T.expect(p[2][2]).toBe(0)
			local wide = StampSearch.preview({ id = "w", rows = { "RRRR" }, key = { R = 1 } }, 4)
			T.expect(wide[1][1]).toBe(0)
			local midRow = 0
			for y = 1, 4 do
				if wide[y][1] == 1 then
					midRow = y
				end
			end
			T.expect(midRow >= 2 and midRow <= 3).toBe(true)
			T.expect(#StampSearch.preview({ id = "e" }, 3)).toBe(3)
		end)
	end)

	T.describe("UI.Variants", function()
		T.it("every Types.RoundVariant has presentation data", function()
			for _, id in { "classic", "speed", "twist", "duo", "remix", "secret", "tournament" } do
				local info = Variants.info(ui.variants, id)
				T.expect(info.id).toBe(id)
				T.expect(#info.rules > 0).toBe(true)
			end
		end)
		T.it("unknown variants fall back to classic", function()
			T.expect(Variants.info(ui.variants, "laser_tag").id).toBe("classic")
			T.expect(Variants.info(nil, nil).id).toBe("classic")
		end)
		T.it("rules lead with the real build time", function()
			local r = Variants.rules(Variants.info(ui.variants, "speed"), 90)
			T.expect(r[1]).toBe("Build time: 90 s.")
			T.expect(Variants.formatSeconds(240)).toBe("4 min")
			T.expect(Variants.formatSeconds(150)).toBe("2 min 30 s")
		end)
		T.it("series labels", function()
			T.expect(Variants.seriesLabel(2, 3)).toBe("Round 2 of 3")
			T.expect(Variants.seriesLabel(3, 3)).toBe("Final round (3 of 3)")
			T.expect(Variants.seriesLabel(nil, 3)).toBe("")
			T.expect(Variants.isSeries("tournament")).toBe(true)
		end)
		T.it("tallies votes with ties to the lower index", function()
			local t = Variants.tally({ a = 2, b = 1, c = 2, d = 1, e = 9 }, 3)
			T.expect(t.counts[1]).toBe(2)
			T.expect(t.counts[2]).toBe(2)
			T.expect(t.leader).toBe(1)
			T.expect(Variants.tally({}, 2).leader).toBe(nil)
		end)
		T.it("partner line", function()
			T.expect(Variants.partnerLine("Sam")).toBe("Building with Sam")
			T.expect(Variants.partnerLine(nil)).toBe("Finding you a partner…")
		end)
		T.it("host settings snap to allowed options", function()
			local s = Variants.hostSanitize(
				{ buildSeconds = 200, variant = "duo", themeId = "zzz" },
				ui.host,
				{ cozy_cabin = true }
			)
			T.expect(s.buildSeconds).toBe(240)
			T.expect(s.variant).toBe("duo")
			T.expect(s.themeId).toBe(nil)
			local bad = Variants.hostSanitize({ variant = "hack", buildSeconds = 0 / 0 }, ui.host)
			T.expect(bad.variant).toBe(nil)
			T.expect(bad.buildSeconds).toBe(nil)
		end)
	end)
end
