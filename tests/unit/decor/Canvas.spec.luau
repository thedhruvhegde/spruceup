--!strict
local Canvas = require("../../../src/shared/Decor/Canvas")
local Config = require("../../../src/shared/Config")

local SIZE = 32
local PAL = 16

local function opts(mirror: boolean?): Canvas.PaintOpts
	return { mirror = mirror, maxPixels = 64, paletteSize = PAL }
end

local function sameGrid(a: Canvas.Grid, b: Canvas.Grid): boolean
	for i = 1, SIZE * SIZE do
		if a.px[i] ~= b.px[i] then
			return false
		end
	end
	return true
end

local function randomGrid(seed: number): Canvas.Grid
	local g = Canvas.new(SIZE)
	local s = seed
	for i = 1, SIZE * SIZE do
		s = (s * 1103515245 + 12345) % 2147483648
		-- clumpy content: keep previous value 70% of the time
		if i > 1 and (s // 7) % 10 < 7 then
			g.px[i] = g.px[i - 1]
		else
			g.px[i] = (s // 65536) % (PAL + 1)
		end
	end
	return g
end

return function(T)
	T.describe("Decor.Canvas", function()
		T.it("RLE round-trips random and empty canvases", function()
			for seed = 1, 20 do
				local g = randomGrid(seed)
				local rle = Canvas.encode(g)
				local back = assert(Canvas.decode(rle, SIZE, PAL))
				assert(sameGrid(g, back), "decode(encode(g)) ~= g for seed " .. seed)
				local unpacked = assert(Canvas.unpack(Canvas.pack(rle), 1024))
				assert(sameGrid(g, assert(Canvas.decode(unpacked, SIZE, PAL))), "pack round trip")
			end
			local empty = Canvas.encode(Canvas.new(SIZE))
			T.expect(#empty).toBe(1)
			T.expect(empty[1][2]).toBe(1024)
		end)

		T.it("worst case RLE is 1024 runs and packs to 2 KB", function()
			local g = Canvas.new(SIZE)
			for i = 1, SIZE * SIZE do
				g.px[i] = i % 2 + 1
			end
			local rle = Canvas.encode(g)
			T.expect(#rle).toBe(1024)
			T.expect(#Canvas.pack(rle)).toBe(2048)
			-- the plain empty canvas packs to a few bytes (1024 = 16 runs of 64)
			T.expect(#Canvas.pack(Canvas.encode(Canvas.new(SIZE)))).toBe(32)
		end)

		T.it("decode rejects malformed RLE", function()
			T.expect((Canvas.decode({ { 1, 1000 } }, SIZE, PAL))).toBe(nil)
			T.expect((Canvas.decode({ { 17, 1024 } }, SIZE, PAL))).toBe(nil)
			T.expect((Canvas.decode({ { 1, 0 }, { 1, 1024 } }, SIZE, PAL))).toBe(nil)
			T.expect((Canvas.decode({ { 1, 2000 } }, SIZE, PAL))).toBe(nil)
			T.expect((Canvas.decode({ { 1.5, 1024 } }, SIZE, PAL))).toBe(nil)
			T.expect((Canvas.decode("nope", SIZE, PAL))).toBe(nil)
			T.expect(Canvas.unpack("A", 1024)).toBe(nil)
			T.expect(Canvas.unpack("A*", 1024)).toBe(nil)
			T.expect(Canvas.unpack(string.rep("B_", 17), 1024)).toBe(nil) -- 17*64 > 1024 px
			T.expect(Canvas.unpack(string.rep("AA", 2000), 1024)).toBe(nil) -- too long
		end)

		T.it("paint is atomic and capped", function()
			local g = Canvas.new(SIZE)
			local ok = Canvas.paint(g, { { 1, 1, 3 }, { 40, 1, 3 } }, opts())
			T.expect(ok).toBe(false)
			T.expect(Canvas.count(g)).toBe(0)
			local many = {}
			for i = 1, 65 do
				many[i] = { i % 32, i // 32, 1 }
			end
			T.expect((Canvas.paint(g, many, opts()))).toBe(false)
			T.expect((Canvas.paint(g, { { 0, 0, 17 } }, opts()))).toBe(false)
			local sneaky: any = { { 0, 0, 1 } }
			for i = 1, 500 do
				sneaky["k" .. i] = { i % 32, 1, 1 }
			end
			T.expect((Canvas.paint(g, sneaky, opts()))).toBe(false)
			T.expect(Canvas.count(g)).toBe(0)
			T.expect((Canvas.paint(g, { { 2, 3, 5 } }, opts()))).toBe(true)
			T.expect(Canvas.get(g, 2, 3)).toBe(5)
			T.expect((Canvas.erase(g, { { 2, 3 } }, opts()))).toBe(true)
			T.expect(Canvas.isEmpty(g)).toBe(true)
		end)

		T.it("mirror paints the horizontally symmetric pixel", function()
			local g = Canvas.new(SIZE)
			Canvas.paint(g, { { 3, 7, 4 } }, opts(true))
			T.expect(Canvas.get(g, 3, 7)).toBe(4)
			T.expect(Canvas.get(g, 28, 7)).toBe(4)
			T.expect(Canvas.count(g)).toBe(2)
			-- a random mirrored drawing is symmetric
			local h = Canvas.new(SIZE)
			for i = 1, 40 do
				Canvas.paint(h, { { (i * 7) % 32, (i * 13) % 32, i % 16 + 1 } }, opts(true))
			end
			for y = 0, 31 do
				for x = 0, 31 do
					assert(Canvas.get(h, x, y) == Canvas.get(h, 31 - x, y), "asymmetric at " .. x .. "," .. y)
				end
			end
		end)

		T.it("flood fill is 4-connected and bounded by other colours", function()
			local g = Canvas.new(SIZE)
			-- a closed box of colour 1 from (5,5) to (10,10)
			local wall = {}
			for i = 5, 10 do
				table.insert(wall, { i, 5, 1 })
				table.insert(wall, { i, 10, 1 })
				table.insert(wall, { 5, i, 1 })
				table.insert(wall, { 10, i, 1 })
			end
			assert(Canvas.paint(g, wall, opts()))
			assert(Canvas.fill(g, 7, 7, 3, opts()))
			T.expect(Canvas.get(g, 7, 7)).toBe(3)
			T.expect(Canvas.get(g, 9, 9)).toBe(3)
			T.expect(Canvas.get(g, 4, 4)).toBe(0)
			T.expect(Canvas.get(g, 11, 7)).toBe(0)
			T.expect(Canvas.count(g)).toBe(20 + 16)
			-- diagonal gap does not leak (4-connected): open a diagonal-only hole
			local d = Canvas.new(SIZE)
			assert(Canvas.paint(d, { { 1, 0, 2 }, { 0, 1, 2 } }, opts()))
			assert(Canvas.fill(d, 0, 0, 5, opts()))
			T.expect(Canvas.get(d, 0, 0)).toBe(5)
			T.expect(Canvas.get(d, 1, 1)).toBe(0)
			-- filling the background fills everything else
			assert(Canvas.fill(d, 31, 31, 6, opts()))
			T.expect(Canvas.count(d)).toBe(1024)
			-- same-colour fill is a no-op
			assert(Canvas.fill(d, 31, 31, 6, opts()))
			T.expect((Canvas.fill(d, 32, 0, 1, opts()))).toBe(false)
		end)

		T.it("mirrored fill fills both halves", function()
			local g = Canvas.new(SIZE)
			local line = {}
			for y = 0, 31 do
				table.insert(line, { 15, y, 1 })
			end
			assert(Canvas.paint(g, line, opts(true))) -- divider at x=15 and x=16
			assert(Canvas.fill(g, 0, 0, 4, opts(true)))
			T.expect(Canvas.get(g, 0, 0)).toBe(4)
			T.expect(Canvas.get(g, 31, 0)).toBe(4)
		end)

		T.it("all stamps load, fit, and there are at least 10", function()
			Config.setSource(nil)
			local stamps, errors = Canvas.loadStamps(Config.stamps(), 32, PAL)
			T.expect(#errors).toBe(0)
			local n = 0
			for id, s in stamps do
				n += 1
				assert(s.w <= 32 and s.h <= 32, id .. " too big")
				local g = Canvas.new(SIZE)
				assert(Canvas.stamp(g, s, 16, 16, opts()))
				T.expect(Canvas.count(g)).toBe(#s.cells)
				-- clipped at a corner, still ok
				-- (diagonal art may have nothing in that quadrant: "no_pixels" is fine)
				local c = Canvas.new(SIZE)
				local okC, why = Canvas.stamp(c, s, 0, 0, opts())
				assert(okC or why == "no_pixels", id .. ": " .. tostring(why))
				assert(Canvas.count(c) < #s.cells, id .. " should clip")
			end
			assert(n >= 10, "need 10+ stamps, got " .. n)
			assert(stamps.heart and stamps.star and stamps.cat_face, "core stamps missing")
		end)

		T.it("parseStamp rejects bad stamps", function()
			T.expect((Canvas.parseStamp({ id = "x", key = { A = 1 }, rows = { "AA", "A" } }, 32, PAL)))
				.toBe(nil)
			T.expect((Canvas.parseStamp({ id = "x", key = { A = 99 }, rows = { "A" } }, 32, PAL))).toBe(nil)
			T.expect((Canvas.parseStamp({ id = "x", key = {}, rows = { "B" } }, 32, PAL))).toBe(nil)
			T.expect(
				(Canvas.parseStamp({ id = "x", key = { A = 1 }, rows = { string.rep("A", 33) } }, 32, PAL))
			)
				.toBe(nil)
		end)

		T.it("toRuns and toRects cover exactly the painted pixels, without overlap", function()
			for seed = 1, 15 do
				local g = randomGrid(seed * 31)
				for _, rects in { Canvas.toRuns(g), Canvas.toRects(g) } do
					local cover: { number } = table.create(1024, 0)
					for _, r in rects do
						assert(r.index ~= 0, "transparent rect")
						for y = r.y, r.y + r.h - 1 do
							for x = r.x, r.x + r.w - 1 do
								local k = y * 32 + x + 1
								assert(cover[k] == 0, "overlap")
								cover[k] = r.index
							end
						end
					end
					for i = 1, 1024 do
						assert(cover[i] == g.px[i], "mismatch at " .. i)
					end
				end
				assert(#Canvas.toRects(g) <= #Canvas.toRuns(g), "Canvas:213")
			end
			-- a filled square is one rect
			local sq = Canvas.new(SIZE)
			for y = 4, 11 do
				local row = {}
				for x = 4, 11 do
					table.insert(row, { x, y, 7 })
				end
				Canvas.paint(sq, row, opts())
			end
			T.expect(#Canvas.toRects(sq)).toBe(1)
			T.expect(#Canvas.toRuns(sq)).toBe(8)
		end)

		T.it("averageColor ignores transparent pixels", function()
			local g = Canvas.new(SIZE)
			T.expect(Canvas.averageColor(g, { "#FF0000" })).toBe(nil)
			Canvas.paint(g, { { 0, 0, 1 }, { 1, 0, 2 } }, opts())
			T.expect(Canvas.averageColor(g, { "#FF0000", "#0000FF" })).toBe("#800080")
		end)
	end)
end
