--!strict
local Defs = require("../../../src/shared/Remotes/Definitions")

return function(T)
	T.describe("Remote definitions", function()
		T.it("every client->server remote has schema and rate limit", function()
			for name, d in Defs do
				if d.direction == "ClientToServer" then
					assert(d.schema ~= nil, name .. " missing schema")
					assert(d.rate ~= nil, name .. " missing rate limit")
				else
					assert(d.schema == nil, name .. " server->client should not have schema")
				end
			end
		end)
		T.it("PlaceItem accepts a valid payload and rejects forged fields", function()
			local s = Defs.PlaceItem.schema :: any
			local good =
				{ itemId = "sofa_round", surface = "floor", cell = { x = 4, y = 0, z = 6 }, rotation = 1 }
			T.expect((s(good, "p"))).toBe(true)
			local forged = table.clone(good) :: any
			forged.ownerUserId = 1
			T.expect((s(forged, "p"))).toBe(false)
			local frac = table.clone(good) :: any
			frac.cell = { x = 4.5, y = 0, z = 6 }
			T.expect((s(frac, "p"))).toBe(false)
		end)
		T.it("SubmitVote rejects out-of-range stars", function()
			local s = Defs.SubmitVote.schema :: any
			T.expect((s({ token = "abc123", stars = 6 }, "p"))).toBe(false)
			T.expect((s({ token = "abc123", stars = 5 }, "p"))).toBe(true)
			T.expect((s({ token = "abc123", stars = 5, dwell = 99 }, "p"))).toBe(false)
		end)
		T.it("CanvasOp caps pixels per op", function()
			local s = Defs.CanvasOp.schema :: any
			local px = {}
			for i = 1, 65 do
				px[i] = { i % 32, 0, 1 }
			end
			T.expect((s({ wallIndex = 1, op = "paint", pixels = px }, "p"))).toBe(false)
		end)
	end)
end
