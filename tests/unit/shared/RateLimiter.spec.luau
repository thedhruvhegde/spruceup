--!strict
local RateLimiter = require("../../../src/shared/RateLimiter")

return function(T)
	T.describe("RateLimiter", function()
		T.it("allows a burst then blocks, then refills", function()
			local rl = RateLimiter.new({ capacity = 3, refillPerSecond = 1 })
			for _ = 1, 3 do
				T.expect(rl:allow("p1", 0)).toBe(true)
			end
			T.expect(rl:allow("p1", 0)).toBe(false)
			T.expect(rl:allow("p1", 1.01)).toBe(true)
			T.expect(rl:allow("p1", 1.02)).toBe(false)
		end)
		T.it("isolates keys", function()
			local rl = RateLimiter.new({ capacity = 1, refillPerSecond = 0 })
			T.expect(rl:allow("a", 0)).toBe(true)
			T.expect(rl:allow("b", 0)).toBe(true)
			T.expect(rl:allow("a", 100)).toBe(false)
		end)
		T.it("ignores clock going backwards", function()
			local rl = RateLimiter.new({ capacity = 1, refillPerSecond = 1 })
			T.expect(rl:allow("a", 10)).toBe(true)
			T.expect(rl:allow("a", 5)).toBe(false)
		end)
	end)
end
