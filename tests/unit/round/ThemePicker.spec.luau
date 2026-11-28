--!strict
local ThemePicker = require("../../../src/shared/Round/ThemePicker")
local Rng = require("../../../src/shared/Round/Rng")

local function theme(id: string, difficulty: number, template: string, availability: any?): any
	return {
		id = id,
		title = id,
		blurb = "",
		family = "cozy",
		requiredTags = {},
		bonusTags = {},
		offThemeTags = {},
		palette = { hueRanges = {}, saturation = { 0, 1 } },
		mood = { brightness = { 0, 1 }, warmth = { 0, 1 } },
		difficulty = difficulty,
		template = template,
		availability = availability,
	}
end

-- 15 themes: difficulties 1..5 three times each, 3 templates.
local function library(): { [string]: any }
	local out = {}
	local templates = { "square_small", "long_rect", "attic" }
	for i = 1, 15 do
		local id = "t" .. i
		out[id] = theme(id, (i - 1) % 5 + 1, templates[(i - 1) % 3 + 1])
	end
	return out
end

return function(T: any)
	T.describe("Round.ThemePicker", function()
		T.it("respects availability windows (inclusive, ISO dates or timestamps)", function()
			local t = theme("x", 1, "a", { startsAt = "2026-12-01", endsAt = "2026-12-31T23:59:59Z" })
			T.expect(ThemePicker.isAvailable(t, "2026-11-30")).toBe(false)
			T.expect(ThemePicker.isAvailable(t, "2026-12-01")).toBe(true)
			T.expect(ThemePicker.isAvailable(t, "2026-12-31")).toBe(true)
			T.expect(ThemePicker.isAvailable(t, "2027-01-01")).toBe(false)
			T.expect(ThemePicker.isAvailable(theme("y", 1, "a"), "2000-01-01")).toBe(true)
			local themes = library()
			themes.xmas = theme("xmas", 2, "a", { startsAt = "2026-12-20", endsAt = "2026-12-26" })
			for seed = 1, 50 do
				for _, c in
					ThemePicker.pick(themes, { today = "2026-11-28", count = 3, rng = Rng.seeded(seed) })
				do
					assert(c.id ~= "xmas", "out-of-season theme offered")
				end
			end
		end)

		T.it("offers distinct themes spread across difficulties, easiest first", function()
			for seed = 1, 100 do
				local picks =
					ThemePicker.pick(library(), { today = "2026-11-28", count = 3, rng = Rng.seeded(seed) })
				T.expect(#picks).toBe(3)
				local ids, diffs = {}, {}
				for i, p in picks do
					assert(not ids[p.id], "duplicate theme")
					ids[p.id] = true
					assert(not diffs[p.difficulty], "difficulty repeated while others were available")
					diffs[p.difficulty] = true
					if i > 1 then
						assert(picks[i - 1].difficulty <= p.difficulty, "not sorted by difficulty")
					end
				end
			end
		end)

		T.it("avoids recently played themes and the last template", function()
			local themes = library()
			local recent = { "t1", "t2", "t3", "t4", "t5", "t6" }
			for seed = 1, 100 do
				local picks = ThemePicker.pick(themes, {
					today = "2026-11-28",
					count = 3,
					rng = Rng.seeded(seed),
					recent = recent,
					recentWindow = 6,
					lastTemplate = "attic",
				})
				for _, p in picks do
					assert(table.find(recent, p.id) == nil, "recent theme repeated: " .. p.id)
					assert(p.template ~= "attic", "last template repeated while alternatives existed")
				end
			end
		end)

		T.it("re-admits the oldest recent themes when too few remain", function()
			local themes = {
				a = theme("a", 1, "x"),
				b = theme("b", 2, "x"),
				c = theme("c", 3, "x"),
				d = theme("d", 4, "x"),
			}
			local picks = ThemePicker.pick(themes, {
				today = "2026-11-28",
				count = 3,
				rng = Rng.seeded(1),
				recent = { "a", "b", "c" },
				recentWindow = 6,
			})
			T.expect(#picks).toBe(3)
			local got: { [string]: boolean } = {}
			for _, p in picks do
				got[p.id] = true
			end
			assert(got.d and got.a and got.b, "expected d plus the two oldest recent themes")
			T.expect(#ThemePicker.pick({}, { today = "2026-11-28", count = 3, rng = Rng.seeded(1) })).toBe(0)
		end)

		T.it("is fair: over many rounds every theme is offered about equally often", function()
			local themes = library()
			local offered: { [string]: number } = {}
			local rng = Rng.seeded(12345)
			local recent: { string } = {}
			local lastTemplate: string? = nil
			local rounds = 3000
			for _ = 1, rounds do
				local picks = ThemePicker.pick(themes, {
					today = "2026-11-28",
					count = 3,
					rng = rng,
					recent = recent,
					recentWindow = 6,
					lastTemplate = lastTemplate,
				})
				for _, p in picks do
					offered[p.id] = (offered[p.id] or 0) + 1
				end
				local winner = picks[rng(1, #picks)]
				table.insert(recent, winner.id)
				if #recent > 6 then
					table.remove(recent, 1)
				end
				lastTemplate = winner.template
			end
			local mean = rounds * 3 / 15
			for id in themes do
				local c = offered[id] or 0
				assert(math.abs(c - mean) < mean * 0.3, `{id} offered {c} times, mean {mean}`)
			end
		end)

		T.it("tally: last vote wins, invalid votes rejected", function()
			local ballot = {}
			T.expect(ThemePicker.vote(ballot, "p1", 1, 3)).toBe(true)
			T.expect(ThemePicker.vote(ballot, "p1", 3, 3)).toBe(true)
			T.expect(ThemePicker.vote(ballot, "p2", 3, 3)).toBe(true)
			T.expect(ThemePicker.vote(ballot, "p3", 2, 3)).toBe(true)
			T.expect(ThemePicker.vote(ballot, "p3", 4, 3)).toBe(false)
			T.expect(ThemePicker.vote(ballot, "p3", 1.5, 3)).toBe(false)
			local winner, counts = ThemePicker.tally(ballot, 3, Rng.seeded(1))
			T.expect(winner).toBe(3)
			T.expect(counts[1]).toBe(0)
			T.expect(counts[2]).toBe(1)
			T.expect(counts[3]).toBe(2)
		end)

		T.it("tally: ties and empty ballots are broken randomly", function()
			local wins: { [number]: number } = {}
			local rng = Rng.seeded(99)
			for _ = 1, 600 do
				local w = ThemePicker.tally({ a = 1, b = 2 }, 3, rng)
				wins[w] = (wins[w] or 0) + 1
			end
			T.expect(wins[3]).toBe(nil)
			assert((wins[1] or 0) > 220 and (wins[2] or 0) > 220, "tie should split ~50/50")
			local empty: { [number]: number } = {}
			for _ = 1, 600 do
				local w = ThemePicker.tally({}, 3, rng)
				empty[w] = (empty[w] or 0) + 1
			end
			for i = 1, 3 do
				assert((empty[i] or 0) > 140, "empty ballot should pick uniformly")
			end
		end)

		T.it("maps difficulty to room size and falls back to a known template", function()
			local cfg: any = { sizeByDifficulty = { ["1"] = "S", ["5"] = "L" }, defaultSize = "M" }
			T.expect(ThemePicker.sizeFor(1, cfg)).toBe("S")
			T.expect(ThemePicker.sizeFor(3, cfg)).toBe("M")
			T.expect(ThemePicker.sizeFor(5, cfg)).toBe("L")
			local t = theme("q", 1, "tower")
			T.expect(ThemePicker.templateFor(t, { tower = {} }, "square_small")).toBe("tower")
			T.expect(ThemePicker.templateFor(t, {}, "square_small")).toBe("square_small")
		end)
	end)
end
