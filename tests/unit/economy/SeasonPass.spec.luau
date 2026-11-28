--!strict
local serde = require("@lune/serde")
local fs = require("@lune/fs")
local SeasonPass = require("../../../src/shared/Economy/SeasonPass")
local Judge = require("../../../src/shared/Economy/Judge")
local Schema = require("../../../src/shared/Data/Schema")

local econ = serde.decode("json", fs.readFile("data/economy.json"))
local sp = econ.seasonPass

return function(T)
	T.describe("Economy.SeasonPass", function()
		T.it("tiers unlock with XP; free claims for all, paid needs the pass", function()
			local s = Schema.new(0).seasonPass
			SeasonPass.addXp(s, sp, sp.xpPerTier * 2 + 5)
			T.expect(SeasonPass.tier(s, sp)).toBe(2)
			T.expect(#SeasonPass.claimable(s, sp, false)).toBe(2)
			T.expect(#SeasonPass.claimable(s, sp, true)).toBe(4)
			local r = SeasonPass.claim(s, sp, 1, "free", false)
			T.expect(r and r.coins).toBe(sp.tiers[1].free.coins)
			T.expect(select(2, SeasonPass.claim(s, sp, 1, "free", false))).toBe("already_claimed")
			T.expect(select(2, SeasonPass.claim(s, sp, 1, "paid", false))).toBe("needs_pass")
			T.expect(SeasonPass.claim(s, sp, 1, "paid", true) ~= nil).toBe(true)
			T.expect(select(2, SeasonPass.claim(s, sp, 3, "free", false))).toBe("not_reached")
			T.expect(select(2, SeasonPass.claim(s, sp, 99, "free", false))).toBe("unknown_tier")
		end)
		T.it("caps at the last tier and resets on a new season", function()
			local s = Schema.new(0).seasonPass
			SeasonPass.addXp(s, sp, 1e7)
			T.expect(SeasonPass.tier(s, sp)).toBe(#sp.tiers)
			local next = table.clone(sp)
			next.seasonId = "s2"
			T.expect(SeasonPass.tier(s, next)).toBe(0)
			SeasonPass.sync(s, next)
			T.expect(s.xp).toBe(0)
		end)
		T.it("ignores negative XP", function()
			local s = Schema.new(0).seasonPass
			SeasonPass.addXp(s, sp, -100)
			T.expect(s.xp).toBe(0)
		end)
	end)

	T.describe("Economy.Judge", function()
		local scoring = serde.decode("json", fs.readFile("data/scoring.json"))
		local cfg = { tiers = scoring.fairJudge.tiers, patternHistory = econ.fairJudge.patternHistory }
		local tiers = scoring.fairJudge.tiers
		T.it("economy.json no longer duplicates the tier table", function()
			T.expect(econ.fairJudge.tiers).toBe(nil)
		end)
		T.it("reaches tiers by consistent quality, not volume", function()
			local stats = Schema.new(0).fairJudge
			for _ = 1, 60 do
				T.expect(Judge.record(stats, 1.0, {}, cfg)).toBe(nil)
			end
			T.expect(stats.tier).toBe(0) -- many rounds but a low multiplier
			local stats2 = Schema.new(0).fairJudge
			local got = nil
			for _ = 1, tiers[2].minRounds do
				got = Judge.record(stats2, tiers[2].minAvgMultiplier, { trust = 1.1 }, cfg) or got
			end
			T.expect(stats2.tier).toBe(1)
			T.expect(got and got.id).toBe(tiers[2].id)
			T.expect(got and got.reward).toBe(tiers[2].reward)
			T.expect(stats2.trust).toBe(1.1)
		end)
		T.it("flagged rounds count as x1 and tiers never drop", function()
			local stats = Schema.new(0).fairJudge
			stats.tier = 2
			Judge.record(stats, 2.0, { flagged = true }, cfg)
			T.expect(stats.multiplierSum).toBe(1)
			T.expect(stats.flags).toBe(1)
			T.expect(stats.tier).toBe(2)
		end)
		T.it("keeps a bounded, sanitised vote-pattern history", function()
			local stats = Schema.new(0).fairJudge
			for i = 1, 15 do
				Judge.record(stats, 1, { pattern = { 5, 9, -2, i % 5 } }, cfg)
			end
			T.expect(#stats.patterns).toBe(cfg.patternHistory)
			T.expect(stats.patterns[1][2]).toBe(5)
			T.expect(stats.patterns[1][3]).toBe(0)
		end)
		T.it("scoring history: Scoring's shape, bounded to historyRounds, one entry per round", function()
			local max = scoring.peer.collusion.historyRounds
			local stats = Schema.new(0).fairJudge
			for i = 1, max + 3 do
				T.expect(Judge.pushScoringHistory(stats, {
					roundId = "r" .. i,
					ratings = { ["101"] = 5, ["102"] = 9, [103] = 1.4 },
					consensus = { ["101"] = 1, ["102"] = 2 },
				}, max)).toBe(true)
			end
			T.expect(#stats.scoringHistory).toBe(max)
			T.expect(stats.scoringHistory[1].roundId).toBe("r4") -- oldest dropped
			local last = stats.scoringHistory[max]
			T.expect(last.ratings["102"]).toBe(5) -- clamped
			T.expect(last.ratings["103"]).toBe(1) -- numeric key stringified, rounded
			T.expect(last.consensus["101"]).toBe(1)
			T.expect(Judge.pushScoringHistory(stats, { roundId = "r11", ratings = { ["1"] = 3 } }, max))
				.toBe(false)
			T.expect(Judge.pushScoringHistory(stats, { roundId = "x", ratings = {} }, max)).toBe(false)
			T.expect(Judge.pushScoringHistory(stats, { ratings = { ["1"] = 3 } }, max)).toBe(false)
			T.expect(Judge.pushScoringHistory(stats, { roundId = "y", ratings = { ["1"] = 0 / 0 } }, max))
				.toBe(false)
		end)
		T.it("scoring history survives a JSON round-trip (DataStore-safe)", function()
			local stats = Schema.new(0).fairJudge
			Judge.pushScoringHistory(
				stats,
				{ roundId = "r1", ratings = { ["7"] = 4 }, consensus = { ["7"] = 0.5 } },
				8
			)
			local back = serde.decode("json", serde.encode("json", stats))
			T.expect(back.scoringHistory[1].ratings["7"]).toBe(4)
		end)
	end)
end
