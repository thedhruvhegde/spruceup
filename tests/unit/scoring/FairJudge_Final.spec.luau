--!strict
local FairJudge = require("../../../src/shared/Scoring/FairJudge")
local Final = require("../../../src/shared/Scoring/Final")
local H = require("./helpers")

local cfg = H.cfg()

local function stats(o: any): any
	return {
		votes = o.votes or 8,
		eligible = o.eligible or 8,
		dwellOk = o.dwellOk or 8,
		starCounts = o.starCounts or { 1, 2, 2, 2, 1 },
		rho = o.rho,
		flagged = o.flagged or false,
	}
end

local function entry(id: number, peer: number, tm: number, craft: number, at: number): any
	return {
		ownerUserId = id,
		roomName = "r",
		rank = 0,
		finalScore = 0,
		peerScore = peer,
		voteCount = 5,
		themeMatch = { total = tm },
		craft = { total = craft },
		submittedAt = at,
	}
end

return function(T)
	T.describe("FairJudge", function()
		T.it("gives exactly 1.0 with no eligible votes", function()
			T.expect(
				FairJudge.compute(
					stats({ votes = 0, eligible = 0, dwellOk = 0, starCounts = { 0, 0, 0, 0, 0 } }),
					cfg
				)
			).toBe(1)
		end)
		T.it("reaches the 2.0 cap for an ideal judge and never exceeds it", function()
			local m = FairJudge.compute(stats({ rho = 0.9, starCounts = { 2, 2, 2, 1, 1 } }), cfg)
			T.expect(m <= cfg.fairJudge.maxMultiplier).toBe(true)
			T.expect(m > 1.9).toBe(true)
		end)
		T.it("does not reward matching the crowd beyond the target", function()
			local a = FairJudge.compute(stats({ rho = cfg.fairJudge.agreementTarget }), cfg)
			local b = FairJudge.compute(stats({ rho = 1.0 }), cfg)
			T.expect(H.near(a, b)).toBe(true)
		end)
		T.it("penalises short dwell, flat scales and collusion flags", function()
			local good = FairJudge.compute(stats({ rho = 0.6 }), cfg)
			T.expect(FairJudge.compute(stats({ rho = 0.6, dwellOk = 2 }), cfg) < good).toBe(true)
			T.expect(FairJudge.compute(stats({ rho = 0.6, starCounts = { 0, 0, 0, 0, 8 } }), cfg) < good)
				.toBe(true)
			T.expect(FairJudge.compute(stats({ rho = 0.6, flagged = true }), cfg) < good).toBe(true)
		end)
		T.it("explains how to improve", function()
			local tips =
				FairJudge.explain(stats({ rho = 0.1, dwellOk = 2, starCounts = { 0, 0, 0, 0, 8 } }), cfg)
			T.expect(#tips >= 3).toBe(true)
			local happy = FairJudge.explain(stats({ rho = 0.8 }), cfg)
			T.expect(#happy).toBe(1)
		end)
		T.it("maps lifetime stats to tiers from scoring.json", function()
			T.expect((FairJudge.tier(0, 0, cfg))).toBe(1)
			local i, t = FairJudge.tier(50, 1.9, cfg)
			T.expect(i).toBe(#cfg.fairJudge.tiers)
			T.expect(t.reward ~= nil).toBe(true)
		end)
		T.it("reward scales base XP and coins by the multiplier", function()
			local m, xp, coins = FairJudge.reward(stats({ rho = 0.8 }), cfg)
			T.expect(xp).toBe(math.floor(cfg.fairJudge.baseJudgeXp * m + 0.5))
			T.expect(coins >= cfg.fairJudge.baseJudgeCoins).toBe(true)
		end)
	end)
	T.describe("Final", function()
		T.it("weights peer 60 / theme 25 / craft 15", function()
			T.expect(H.near(Final.score(100, 0, 0, cfg), 60)).toBe(true)
			T.expect(H.near(Final.score(0, 100, 0, cfg), 25)).toBe(true)
			T.expect(H.near(Final.score(0, 0, 100, cfg), 15)).toBe(true)
		end)
		T.it("ranks and breaks ties by theme match, craft, then earlier submission", function()
			-- all equal final scores (60*p + 25*t + 15*c)
			local a = entry(1, 50, 40, 60, 10) -- 30 + 10 + 9 = 49
			local b = entry(2, 50, 52, 40, 10) -- 30 + 13 + 6 = 49
			local c = entry(3, 50, 52, 40, 5) -- same as b, earlier
			local d = entry(4, 90, 90, 90, 99)
			local out = Final.rank({ a, b, c, d }, cfg)
			T.expect(out[1].ownerUserId).toBe(4)
			T.expect(out[2].ownerUserId).toBe(3)
			T.expect(out[3].ownerUserId).toBe(2)
			T.expect(out[4].ownerUserId).toBe(1)
			T.expect(out[4].rank).toBe(4)
		end)
	end)
end
