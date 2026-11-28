--!strict
--[[
	Rng — injectable integer RNG for the Round domain (pure).

	An Rng is a plain function `(min, max) -> integer in [min, max]`, the same
	shape as `math.random(min, max)` and `Random:NextInteger(min, max)`, so the
	server can pass `function(a, b) return rnd:NextInteger(a, b) end` while tests
	pass `Rng.seeded(42)`.

	Rng.seeded(seed)          -> Rng   deterministic Park–Miller (minimal standard)
	Rng.shuffle(list, rng)    -> list  in-place Fisher–Yates, returns list
	Rng.token(rng, length)    -> string of [A-Za-z0-9], every char drawn fresh
]]

export type Rng = (min: number, max: number) -> number

local Rng = {}

local MOD = 2147483647 -- 2^31 - 1
local MUL = 48271 -- state * MUL stays below 2^53, so doubles are exact

function Rng.seeded(seed: number): Rng
	local state = math.floor(math.abs(seed)) % MOD
	if state == 0 then
		state = 1
	end
	return function(min: number, max: number): number
		state = (state * MUL) % MOD
		local span = max - min + 1
		if span <= 1 then
			return min
		end
		return min + math.floor((state - 1) / (MOD - 1) * span)
	end
end

function Rng.shuffle<T>(list: { T }, rng: Rng): { T }
	for i = #list, 2, -1 do
		local j = rng(1, i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

function Rng.token(rng: Rng, length: number): string
	local chars = table.create(length)
	for i = 1, length do
		local k = rng(1, #ALPHABET)
		chars[i] = string.sub(ALPHABET, k, k)
	end
	return table.concat(chars)
end

return Rng
