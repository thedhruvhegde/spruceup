--!strict
local serde = require("@lune/serde")
local fs = require("@lune/fs")
local Rewards = require("../../../src/shared/Economy/Rewards")
local Levels = require("../../../src/shared/Economy/Levels")

local econ = serde.decode("json", fs.readFile("data/economy.json"))
local fj = serde.decode("json", fs.readFile("data/scoring.json")).fairJudge

local function entry(userId: number, rank: number): any
	return {
		ownerUserId = userId,
		rank = rank,
		finalScore = 50,
		themeMatch = { total = 50 },
		craft = { total = 50 },
	}
end

local function result(mode: string): any
	return {
		roundId = "r1",
		themeId = "t",
		templateId = "x",
		mode = mode,
		entries = { entry(1, 1), entry(2, 2), entry(3, 7) },
		voterRewards = {
			{ userId = 1, fairJudgeMultiplier = 2, judgeXp = 999, coins = 999 },
			{ userId = 9, fairJudgeMultiplier = 1.5, judgeXp = 0, coins = 0 },
			{ userId = 3, fairJudgeMultiplier = 0 / 0, judgeXp = 0, coins = 0 },
			{ userId = 4, fairJudgeMultiplier = 2, judgeXp = 0, coins = 0 },
		},
		flaggedVoters = { 4 },
	}
end

return function(T)
	T.describe("Economy.Rewards", function()
		T.it("pays placement + participation + XP to builders", function()
			local g = Rewards.compute(result("Competitive"), econ, fj)
			T.expect(g[2].coins).toBe(econ.participationCoins + econ.placementCoins[2])
			T.expect(g[2].xp).toBe(econ.xpPerRound + econ.xpPlacementBonus[2])
			T.expect(g[2].key).toBe("round:r1")
		end)
		T.it("ranks past the placement table get participation only", function()
			local g = Rewards.compute(result("Competitive"), econ, fj)
			T.expect(g[3].placementCoins).toBe(0)
			T.expect(g[3].xp >= econ.xpPerRound).toBe(true)
		end)
		T.it("judge rewards are base x Fair Judge multiplier (Scoring's amounts ignored)", function()
			local g = Rewards.compute(result("Competitive"), econ, fj)
			T.expect(g[1].judgeCoins).toBe(math.floor(fj.baseJudgeCoins * 2 + 0.5))
			T.expect(g[1].judgeXp).toBe(fj.baseJudgeXp * 2)
			T.expect(g[1].coins).toBe(econ.participationCoins + econ.placementCoins[1] + g[1].judgeCoins)
			-- spectator voter: judge reward only
			T.expect(g[9].built).toBe(false)
			T.expect(g[9].coins).toBe(math.floor(fj.baseJudgeCoins * 1.5 + 0.5))
		end)
		T.it("clamps bad multipliers and gives flagged voters the base only", function()
			local g = Rewards.compute(result("Competitive"), econ, fj)
			T.expect(g[3].multiplier).toBe(1)
			T.expect(g[4].multiplier).toBe(1)
			T.expect(g[4].judgeCoins).toBe(fj.baseJudgeCoins)
		end)
		T.it("practice and freeplay rounds pay nothing", function()
			T.expect(next(Rewards.compute(result("Practice"), econ, fj))).toBe(nil)
			T.expect(next(Rewards.compute(result("Freeplay"), econ, fj))).toBe(nil)
		end)
		T.it("respects the per-round caps", function()
			local capped = table.clone(econ)
			capped.maxRoundCoins = 10
			capped.maxRoundXp = 5
			local g = Rewards.compute(result("Competitive"), capped, fj)
			T.expect(g[1].coins).toBe(10)
			T.expect(g[1].xp).toBe(5)
		end)
	end)

	T.describe("Economy.Levels", function()
		local curve = { base = 100, growth = 1.15, maxLevel = 5 }
		T.it("follows the curve", function()
			T.expect(Levels.xpForLevel(1, curve)).toBe(100)
			T.expect(Levels.xpForLevel(2, curve)).toBe(115)
			T.expect(Levels.totalXpFor(3, curve)).toBe(215)
		end)
		T.it("maps total XP to level and progress", function()
			local l, into, need = Levels.fromXp(0, curve)
			T.expect(l).toBe(1)
			T.expect(into).toBe(0)
			T.expect(need).toBe(100)
			l, into, need = Levels.fromXp(220, curve)
			T.expect(l).toBe(3)
			T.expect(into).toBe(5)
			T.expect(need).toBe(132)
		end)
		T.it("stops at maxLevel and ignores negative XP", function()
			local l, _, need = Levels.fromXp(1e9, curve)
			T.expect(l).toBe(5)
			T.expect(need).toBe(0)
			T.expect((Levels.fromXp(-50, curve))).toBe(1)
		end)
	end)
end
