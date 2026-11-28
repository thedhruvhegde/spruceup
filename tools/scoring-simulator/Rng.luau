--!strict
-- Deterministic Park-Miller PRNG (exact in doubles) + helpers for the simulator.
export type Rng = {
	state: number,
	next: (self: Rng) -> number, -- [0, 1)
	int: (self: Rng, lo: number, hi: number) -> number,
	normal: (self: Rng, mu: number, sd: number) -> number,
	pick: <T>(self: Rng, list: { T }) -> T,
	shuffle: <T>(self: Rng, list: { T }) -> (),
}

local Rng = {}

local M = 2147483647
local A = 48271

local function nextU(self: Rng): number
	self.state = (self.state * A) % M
	return (self.state - 1) / (M - 1)
end

function Rng.new(seed: number): Rng
	local s = math.floor(math.abs(seed)) % M
	if s == 0 then
		s = 1
	end
	local r = {} :: Rng
	r.state = s
	r.next = nextU
	r.int = function(self: Rng, lo: number, hi: number): number
		return lo + math.floor(nextU(self) * (hi - lo + 1)) % (hi - lo + 1)
	end
	r.normal = function(self: Rng, mu: number, sd: number): number
		local u1 = math.max(nextU(self), 1e-12)
		local u2 = nextU(self)
		return mu + sd * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
	end
	r.pick = function<T>(self: Rng, list: { T }): T
		return list[self:int(1, #list)]
	end
	r.shuffle = function<T>(self: Rng, list: { T })
		for i = #list, 2, -1 do
			local j = self:int(1, i)
			list[i], list[j] = list[j], list[i]
		end
	end
	-- warm up
	for _ = 1, 3 do
		nextU(r)
	end
	return r
end

return Rng
