--!strict
local serde = require("@lune/serde")
local fs = require("@lune/fs")
local Quests = require("../../../src/shared/Economy/Quests")
local Schema = require("../../../src/shared/Data/Schema")

local defs = serde.decode("json", fs.readFile("data/quests.json"))
local cfg = { seed = defs.seed, dayOffsetSeconds = 0, dailyCount = 3, weeklyCount = 3 }
local DAY = 86400

local function ids(list: { any }): string
	local out = {}
	for _, q in list do
		table.insert(out, q.id)
	end
	return table.concat(out, ",")
end

return function(T)
	T.describe("Economy.Quests data", function()
		T.it("has enough quests with unique ids and positive targets/rewards", function()
			T.expect(#defs.daily >= 15).toBe(true)
			T.expect(#defs.weekly >= 8).toBe(true)
			local seen = {}
			local events = {}
			for _, e in defs.events do
				events[e] = true
			end
			for _, list in { defs.daily, defs.weekly } do
				for _, q in list do
					T.expect(seen[q.id]).toBe(nil)
					seen[q.id] = true
					T.expect(q.target >= 1).toBe(true)
					T.expect(q.reward.coins > 0).toBe(true) -- never punishing: no negative rewards
					T.expect(events[q.event]).toBe(true)
				end
			end
		end)
	end)

	T.describe("Economy.Quests", function()
		T.it("selection is deterministic per seed and period", function()
			local a = ids(Quests.select(defs.daily, 20000, 7, 3))
			local b = ids(Quests.select(defs.daily, 20000, 7, 3))
			T.expect(a).toBe(b)
			local c = ids(Quests.select(defs.daily, 20001, 7, 3))
			local d = ids(Quests.select(defs.daily, 20000, 8, 3))
			T.expect(a ~= c or a ~= d).toBe(true)
		end)
		T.it("picks distinct quests, preferring distinct events", function()
			for day = 20000, 20060 do
				local picked = Quests.select(defs.daily, day, defs.seed, 3)
				T.expect(#picked).toBe(3)
				local ev = {}
				for _, q in picked do
					T.expect(ev[q.event]).toBe(nil)
					ev[q.event] = true
				end
			end
		end)
		T.it("spreads selections across the pool over a month", function()
			local seen = {}
			local n = 0
			for day = 20000, 20030 do
				for _, q in Quests.select(defs.daily, day, defs.seed, 3) do
					if not seen[q.id] then
						seen[q.id] = true
						n += 1
					end
				end
			end
			T.expect(n >= 12).toBe(true)
		end)
		T.it("weeks start on Monday", function()
			-- 2026-11-30 is a Monday, 2026-11-29 a Sunday
			local mon = Quests.day(1795996800) -- 2026-11-30T00:00Z
			T.expect(Quests.week(mon) ~= Quests.week(mon - 1)).toBe(true)
			T.expect(Quests.week(mon)).toBe(Quests.week(mon + 6))
		end)
		T.it("refreshes on a new day, progresses and completes once", function()
			local p = Schema.new(0)
			local now = 20000 * DAY + 100
			T.expect(Quests.refresh(p.quests, defs, now, cfg)).toBe(true)
			T.expect(Quests.refresh(p.quests, defs, now + 50, cfg)).toBe(false)
			local q = p.quests.daily.quests[1]
			local def = Quests.find(defs, "daily", q.id)
			assert(def, "def")
			local done = Quests.progress(p.quests, defs, def.event, def.target)
			local found = false
			for _, c in done do
				if c.id == q.id then
					found = true
					T.expect(c.key).toBe(`quest:d:{p.quests.daily.period}:{q.id}`)
				end
			end
			T.expect(found).toBe(true)
			T.expect(q.done).toBe(true)
			for _, c in Quests.progress(p.quests, defs, def.event, 5) do
				T.expect(c.id ~= q.id).toBe(true) -- doesn't complete twice
			end
			T.expect(Quests.refresh(p.quests, defs, now + DAY, cfg)).toBe(true)
			T.expect(p.quests.daily.quests[1].progress).toBe(0)
		end)
		T.it("ignores non-positive or NaN progress", function()
			local p = Schema.new(0)
			Quests.refresh(p.quests, defs, 20000 * DAY, cfg)
			T.expect(#Quests.progress(p.quests, defs, "round_played", -3)).toBe(0)
			T.expect(#Quests.progress(p.quests, defs, "round_played", 0 / 0)).toBe(0)
		end)
	end)

	T.describe("Economy.Quests streak", function()
		local scfg = { graceDays = 1, rewards = { 10, 15, 20 } }
		T.it("counts consecutive days and cycles rewards", function()
			local s = Schema.new(0).streak
			T.expect((Quests.touchStreak(s, 100, scfg))).toBe(10)
			T.expect((Quests.touchStreak(s, 100, scfg))).toBe(0) -- same day: nothing
			T.expect((Quests.touchStreak(s, 101, scfg))).toBe(15)
			T.expect((Quests.touchStreak(s, 102, scfg))).toBe(20)
			T.expect((Quests.touchStreak(s, 103, scfg))).toBe(10)
			T.expect(s.count).toBe(4)
		end)
		T.it("forgives one missed day (grace)", function()
			local s = { lastDay = 100, count = 3, best = 3 }
			Quests.touchStreak(s, 102, scfg)
			T.expect(s.count).toBe(4)
		end)
		T.it("restarts gently after a longer break and keeps the best", function()
			local s = { lastDay = 100, count = 5, best = 5 }
			local coins = Quests.touchStreak(s, 110, scfg)
			T.expect(s.count).toBe(1)
			T.expect(s.best).toBe(5)
			T.expect(coins).toBe(10) -- still rewarded
		end)
		T.it("does nothing when the clock goes backwards", function()
			local s = { lastDay = 100, count = 5, best = 5 }
			T.expect((Quests.touchStreak(s, 99, scfg))).toBe(0)
			T.expect(s.count).toBe(5)
		end)
	end)
end
