--!strict
--[[
	tests/fuzz/Gen.luau — seeded generators for the property-based fuzz suite.
	FUZZ_ITER (env) multiplies every spec's iteration count (default 1);
	FUZZ_SEED overrides the base seed. Failures print the seed and iteration so
	they can be replayed exactly.
]]
local process = require("@lune/process")

local Gen = {}

Gen.ITER = math.max(1, tonumber(process.env.FUZZ_ITER or "") or 1)
Gen.SEED = tonumber(process.env.FUZZ_SEED or "") or 20261128

export type Rng = {
	next: () -> number,
	int: (a: number, b: number) -> number,
	pick: <T>(t: { T }) -> T,
	chance: (p: number) -> boolean,
	shuffle: <T>(t: { T }) -> { T },
	seed: number,
}

function Gen.rng(seed: number): Rng
	local state = (math.floor(seed) * 2654435761 + 1) % 4294967296
	local r = { seed = seed } :: any
	function r.next(): number
		-- xorshift32 (exact in doubles)
		local x = state
		x = bit32.bxor(x, bit32.lshift(x, 13))
		x = bit32.bxor(x, bit32.rshift(x, 17))
		x = bit32.bxor(x, bit32.lshift(x, 5))
		if x == 0 then
			x = 1
		end
		state = x
		return x / 4294967296
	end
	function r.int(a: number, b: number): number
		return a + math.floor(r.next() * (b - a + 1))
	end
	function r.pick(t: { any }): any
		return t[r.int(1, #t)]
	end
	function r.chance(p: number): boolean
		return r.next() < p
	end
	function r.shuffle(t: { any }): { any }
		local c = table.clone(t)
		for i = #c, 2, -1 do
			local j = r.int(1, i)
			c[i], c[j] = c[j], c[i]
		end
		return c
	end
	return r :: Rng
end

-- iterations for a spec: base * FUZZ_ITER
function Gen.n(base: number): number
	return base * Gen.ITER
end

function Gen.randomBytes(r: Rng, n: number): string
	local t = table.create(n)
	for i = 1, n do
		t[i] = string.char(r.int(0, 255))
	end
	return table.concat(t)
end

function Gen.hex(r: Rng): string
	return string.format("#%06X", r.int(0, 0xFFFFFF))
end

-- Runs `body(r, i)` for n iterations with per-iteration seeds; returns the
-- first failure message (with replay info) or nil.
function Gen.forAll(label: string, n: number, body: (Rng, number) -> (boolean, string?)): string?
	for i = 1, n do
		local seed = Gen.SEED + i * 7919
		local r = Gen.rng(seed)
		local ok, res, msg = pcall(body, r, i)
		if not ok then
			return `{label}: iteration {i} (FUZZ_SEED={Gen.SEED}) threw: {tostring(res)}`
		end
		if res == false then
			return `{label}: iteration {i} (FUZZ_SEED={Gen.SEED}): {tostring(msg)}`
		end
	end
	return nil
end

return Gen
