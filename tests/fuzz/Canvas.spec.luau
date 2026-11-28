--!strict
--[[
	Fuzz: Decor/Canvas ops (sizes 32 and 64).
	  K1  any sequence of paint / erase / fill / stamp / applyRuns / clear
	      (valid and malformed inputs, mirror on/off) keeps every pixel an
	      integer in 0..paletteSize and the grid at size*size
	  K2  a rejected op leaves the grid unchanged; maxPixels is honoured
	  K3  encode -> decode and pack -> unpack round-trip; runTotal = size*size
	  K4  unpack never accepts more than maxPixels and never crashes on junk
]]
local Gen = require("./Gen")
local Config = require("../../src/shared/Config")
local Canvas = require("../../src/shared/Decor/Canvas")

type Rng = Gen.Rng

local limits = Config.get("limits")
local decor = Config.get("decor")
local PAL = limits.canvasPaletteSize
local stamps = Canvas.loadStamps(Config.stamps(), decor.canvas.stampMaxSize or 16, PAL)
local stampList = {}
for _, s in stamps do
	table.insert(stampList, s)
end
table.sort(stampList, function(a, b)
	return a.id < b.id
end)

local function junkValue(r: Rng): any
	return r.pick({ -1, PAL + 1, 0 / 0, math.huge, 1.5, "3", true, {}, 2 ^ 53 })
end

local function randomPixels(r: Rng, size: number, n: number): any
	local t = {}
	for i = 1, n do
		t[i] = { r.int(0, size - 1), r.int(0, size - 1), r.int(0, PAL) }
	end
	if r.chance(0.15) then
		local i = r.int(1, math.max(1, n))
		if t[i] then
			t[i][r.int(1, 3)] = junkValue(r)
		end
	end
	if r.chance(0.05) then
		t.extra = { 1, 1, 1 } -- hash key (QA #21)
	end
	if r.chance(0.05) then
		t[n + 3] = { 0, 0, 1 } -- hole
	end
	return t
end

local function same(a: any, b: any): boolean
	if a.size ~= b.size or #a.px ~= #b.px then
		return false
	end
	for i = 1, #a.px do
		if a.px[i] ~= b.px[i] then
			return false
		end
	end
	return true
end

local function wellFormed(g: any): (boolean, string?)
	if #g.px ~= g.size * g.size then
		return false, `grid has {#g.px} pixels`
	end
	for i, v in g.px do
		if type(v) ~= "number" or v % 1 ~= 0 or v < 0 or v > PAL then
			return false, `pixel {i} = {tostring(v)}`
		end
	end
	return true, nil
end

return function(T: any)
	T.describe("fuzz: Decor/Canvas", function()
		T.it("K1-K3: random op sequences keep the grid well-formed; rejects change nothing", function()
			local fail = Gen.forAll("canvas", Gen.n(150), function(r, _)
				local size = r.pick({ 32, 64 })
				local g = Canvas.new(size)
				local opts = { mirror = r.chance(0.3), maxPixels = r.pick({ 64, 256 }), paletteSize = PAL }
				for step = 1, 40 do
					local before = Canvas.clone(g)
					local roll = r.next()
					local ok, why
					if roll < 0.35 then
						local n = r.int(0, opts.maxPixels + 10)
						local px = randomPixels(r, size, n)
						ok, why = Canvas.paint(g, px, opts)
						if ok and n > opts.maxPixels then
							return false, `paint accepted {n} > maxPixels {opts.maxPixels}`
						end
					elseif roll < 0.45 then
						ok, why = Canvas.erase(g, { { r.int(-2, size + 1), r.int(-2, size + 1) } }, opts)
					elseif roll < 0.6 then
						ok, why = Canvas.fill(
							g,
							r.int(-1, size),
							r.int(-1, size),
							if r.chance(0.9) then r.int(0, PAL) else junkValue(r),
							opts
						)
					elseif roll < 0.72 and #stampList > 0 then
						ok, why =
							Canvas.stamp(g, r.pick(stampList), r.int(-8, size + 8), r.int(-8, size + 8), opts)
					elseif roll < 0.92 then
						local runs = {}
						for i = 1, r.int(0, 6) do
							runs[i] = {
								r.int(-1, size),
								r.int(-1, size),
								r.int(0, size + 2),
								if r.chance(0.9) then r.int(0, PAL) else junkValue(r),
							}
						end
						ok, why = Canvas.applyRuns(g, runs, opts)
					else
						Canvas.clear(g)
						ok = true
					end
					if not ok and not same(before, g) then
						return false, `rejected op ({tostring(why)}) changed the grid at step {step}`
					end
					local good, msg = wellFormed(g)
					if not good then
						return false, `step {step}: {msg}`
					end
				end
				local rle = Canvas.encode(g)
				if Canvas.runTotal(rle) ~= size * size then
					return false, "runTotal mismatch"
				end
				local back = Canvas.decode(rle, size, PAL)
				if back == nil or not same(back, g) then
					return false, "encode/decode round-trip failed"
				end
				local packed = Canvas.pack(rle)
				local un = Canvas.unpack(packed, size * size)
				local back2 = un and Canvas.decode(un, size, PAL)
				if back2 == nil or not same(back2, g) then
					return false, "pack/unpack round-trip failed"
				end
				return true
			end)
			T.expect(fail).toBe(nil)
		end)

		T.it("K4: unpack/decode of junk never crashes and respects maxPixels", function()
			local fail = Gen.forAll("canvas-unpack", Gen.n(1500), function(r, _)
				local s = Gen.randomBytes(r, r.int(0, 300))
				if r.chance(0.5) then
					local chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
					local t = {}
					for i = 1, r.int(0, 2100) do
						local j = r.int(1, #chars)
						t[i] = string.sub(chars, j, j)
					end
					s = table.concat(t)
				end
				local max = r.pick({ 1024, 4096 })
				local rle = Canvas.unpack(s, max)
				if rle then
					if Canvas.runTotal(rle) > max then
						return false, "unpack exceeded maxPixels"
					end
					local size = if max == 1024 then 32 else 64
					Canvas.decode(rle, size, PAL) -- must not throw
				end
				Canvas.decode({ { r.int(-1, 20), r.int(-5, 5000) }, junkValue(r) }, 32, PAL)
				return true
			end)
			T.expect(fail).toBe(nil)
		end)
	end)
end
