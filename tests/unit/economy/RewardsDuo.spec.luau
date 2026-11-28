--!strict
local Rewards = require("../../../src/shared/Economy/Rewards")
local Config = require("../../../src/shared/Config")

return function(T)
	T.describe("Rewards (duo members)", function()
		T.it("pays every duo member the entry's placement rewards once", function()
			local econ = Config.get("economy")
			local fj = Config.get("scoring").fairJudge
			local result = {
				roundId = "r1",
				mode = "Competitive",
				entries = {
					{ ownerUserId = 1, rank = 1, members = { 1, 2, 2 } },
					{ ownerUserId = 3, rank = 2 },
				},
				voterRewards = {},
				flaggedVoters = {},
			}
			local out = Rewards.compute(result :: any, econ, fj)
			T.expect(out[1].placementCoins).toBe(econ.placementCoins[1])
			T.expect(out[2].placementCoins).toBe(econ.placementCoins[1])
			T.expect(out[2].rank).toBe(1)
			T.expect(out[3].placementCoins).toBe(econ.placementCoins[2])
			T.expect(out[2].xp).toBe(econ.xpPerRound + econ.xpPlacementBonus[1])
		end)
	end)
end
