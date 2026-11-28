--!strict
local NetGate = require("../../../src/shared/NetGate")
local Defs = require("../../../src/shared/Remotes/Definitions")

return function(T)
	T.describe("NetGate", function()
		local good =
			{ itemId = "sofa_round_cozy", surface = "floor", cell = { x = 1, y = 0, z = 1 }, rotation = 0 }
		T.it("passes a valid build call in Build phase", function()
			local g = NetGate.new(Defs)
			T.expect((g:check("p", "PlaceItem", good, "Build", 0))).toBe(true)
		end)
		T.it("rejects outside allowed phase without counting an anomaly", function()
			local g = NetGate.new(Defs)
			local ok, why = g:check("p", "PlaceItem", good, "Tour", 0)
			T.expect(ok).toBe(false)
			T.expect(why).toBe("wrong_phase")
			T.expect(g.anomalies.p).toBe(nil)
		end)
		T.it("rejects server->client remote names and unknown remotes", function()
			local g = NetGate.new(Defs)
			T.expect(select(2, g:check("p", "Results", {}, "Build", 0))).toBe("wrong_direction")
			T.expect(select(2, g:check("p", "GiveCoins", {}, "Build", 0))).toBe("unknown_remote")
			T.expect(g.anomalies.p).toBe(2)
		end)
		T.it("rate limits floods", function()
			local g = NetGate.new(Defs)
			local passed = 0
			for _ = 1, 100 do
				if g:check("p", "PlaceItem", good, "Build", 0) then
					passed += 1
				end
			end
			T.expect(passed).toBe(Defs.PlaceItem.rate.capacity)
		end)
	end)
end
