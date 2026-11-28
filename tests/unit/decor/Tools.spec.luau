--!strict
local Tools = require("../../../src/shared/Decor/Tools")
local Canvas = require("../../../src/shared/Decor/Canvas")
local F = require("./Wave2Fixtures")

local function set(points: { { number } }): { [string]: boolean }
	local s: { [string]: boolean } = {}
	for _, p in points do
		s[`{p[1]},{p[2]}`] = true
	end
	return s
end

local function count(points: { { number } }): number
	local n = 0
	for _ in set(points) do
		n += 1
	end
	return n
end

return function(T)
	T.describe("Decor.Tools (wave 2)", function()
		T.it("brush footprints: 1, 2 and 3 in round and square", function()
			T.expect(#Tools.brush(5, 5, 1, "round")).toBe(1)
			T.expect(#Tools.brush(5, 5, 2, "round")).toBe(4)
			T.expect(#Tools.brush(5, 5, 2, "square")).toBe(4)
			T.expect(#Tools.brush(5, 5, 3, "square")).toBe(9)
			local round = set(Tools.brush(5, 5, 3, "round"))
			T.expect(count(Tools.brush(5, 5, 3, "round"))).toBe(5)
			T.expect(round["4,4"]).toBe(nil)
			T.expect(round["5,4"]).toBe(true)
			-- out-of-range sizes clamp
			T.expect(#Tools.brush(0, 0, 9, "square")).toBe(9)
			T.expect(#Tools.brush(0, 0, 0, "square")).toBe(1)
		end)

		T.it("Bresenham lines are gap-free and hit both endpoints", function()
			local rand = F.rng(7)
			for _ = 1, 200 do
				local x0, y0, x1, y1 = rand(64), rand(64), rand(64), rand(64)
				local pts = Tools.line(x0, y0, x1, y1)
				T.expect(pts[1][1]).toBe(x0)
				T.expect(pts[1][2]).toBe(y0)
				T.expect(pts[#pts][1]).toBe(x1)
				T.expect(pts[#pts][2]).toBe(y1)
				T.expect(#pts).toBe(math.max(math.abs(x1 - x0), math.abs(y1 - y0)) + 1)
				for i = 2, #pts do
					local dx, dy = math.abs(pts[i][1] - pts[i - 1][1]), math.abs(pts[i][2] - pts[i - 1][2])
					assert(dx <= 1 and dy <= 1 and dx + dy > 0, "gap in line")
				end
			end
		end)

		T.it("rectangles: outline perimeter and filled area", function()
			T.expect(#Tools.rect(2, 3, 6, 5, true)).toBe(5 * 3)
			T.expect(#Tools.rect(6, 5, 2, 3, false)).toBe(5 * 3 - 3) -- only the 3-wide middle is hollow
			T.expect(#Tools.rect(1, 1, 1, 1, false)).toBe(1)
			T.expect(#Tools.rect(0, 0, 9, 9, false)).toBe(36)
		end)

		T.it("ellipses stay in their box, are symmetric, outline is a subset of fill", function()
			local rand = F.rng(11)
			for _ = 1, 60 do
				local x0, y0 = rand(30), rand(30)
				local x1, y1 = x0 + rand(30), y0 + rand(30)
				local filled = Tools.ellipse(x0, y0, x1, y1, true)
				local outline = Tools.ellipse(x0, y0, x1, y1, false)
				local fs = set(filled)
				for _, p in filled do
					assert(p[1] >= x0 and p[1] <= x1 and p[2] >= y0 and p[2] <= y1, "outside box")
					-- mirror symmetry about the box centre
					assert(fs[`{x0 + x1 - p[1]},{p[2]}`] and fs[`{p[1]},{y0 + y1 - p[2]}`], "asymmetric")
				end
				for _, p in outline do
					assert(fs[`{p[1]},{p[2]}`], "outline not in fill")
				end
				assert(#outline <= #filled and #outline > 0, "outline size")
			end
			-- the extreme midpoints of the box are always painted
			local s = set(Tools.ellipse(0, 0, 10, 6, false))
			assert(s["0,3"] and s["10,3"] and s["5,0"] and s["5,6"], "touches box edges")
		end)

		T.it("spray is seeded: same seed same pixels, inside the disc, density respected", function()
			local a = Tools.spray(10, 10, 3, 0.3, 42)
			local b = Tools.spray(10, 10, 3, 0.3, 42)
			local c = Tools.spray(10, 10, 3, 0.3, 43)
			T.expect(F.equal(a, b)).toBe(true)
			T.expect(F.equal(a, c)).toBe(false)
			T.expect(count(a)).toBe(#a) -- distinct
			for _, p in a do
				local dx, dy = p[1] - 10, p[2] - 10
				assert(dx * dx + dy * dy <= 12, "outside disc")
			end
			assert(#Tools.spray(10, 10, 3, 1, 1) > #a, "denser spray paints more")
			T.expect(#Tools.spray(10, 10, 0, 0.5, 1)).toBe(1)
		end)

		T.it("symmetry: horizontal, vertical and quad mirror on any canvas size", function()
			for _, n in { 32, 64 } do
				local p = { { 2, 5 } }
				T.expect(count(Tools.symmetry(p, "none", n))).toBe(1)
				local h = set(Tools.symmetry(p, "horizontal", n))
				assert(h[`{n - 3},5`], "horizontal mirror")
				local v = set(Tools.symmetry(p, "vertical", n))
				assert(v[`2,{n - 6}`], "vertical mirror")
				local q = Tools.symmetry(p, "quad", n)
				T.expect(count(q)).toBe(4)
				assert(set(q)[`{n - 3},{n - 6}`], "quad diagonal")
			end
			-- points on the axis don't duplicate
			T.expect(#Tools.symmetry({ { 15, 0 } }, "horizontal", 31)).toBe(1)
		end)

		T.it("clip drops out-of-bounds points and dedupes", function()
			local pts = Tools.clip({ { -1, 0 }, { 0, 0 }, { 0, 0 }, { 32, 3 }, { 31, 31 } }, 32)
			T.expect(#pts).toBe(2)
		end)

		T.it("flood region and eyedropper", function()
			local g = Canvas.new(32)
			for _, p in Tools.rect(4, 4, 12, 12, false) do
				g.px[p[2] * 32 + p[1] + 1] = 3
			end
			T.expect(#Tools.floodRegion(g, 8, 8)).toBe(7 * 7)
			T.expect(#Tools.floodRegion(g, 0, 0)).toBe(32 * 32 - 81)
			T.expect(#Tools.floodRegion(g, 4, 4)).toBe(32)
			T.expect(Tools.eyedropper(g, 4, 4)).toBe(3)
			T.expect(Tools.eyedropper(g, 0, 0)).toBe(0)
			T.expect(Tools.eyedropper(g, 40, 0)).toBe(nil)
			T.expect(#Tools.floodRegion(g, -1, 0)).toBe(0)
		end)

		T.it("property: fills never leak outside their 4-connected region", function()
			local rand = F.rng(99)
			for trial = 1, 40 do
				local n = if trial % 2 == 0 then 64 else 32
				local g = Canvas.new(n)
				for i = 1, n * n do
					g.px[i] = if rand(3) == 0 then 1 + rand(3) else 0
				end
				local x, y = rand(n), rand(n)
				local region = set(Tools.floodRegion(g, x, y))
				local before = Canvas.clone(g)
				local target = Canvas.get(g, x, y)
				local newIndex = (target % 16) + 1
				local ok, _, changed = Canvas.fill(g, x, y, newIndex, { paletteSize = 16 })
				assert(ok, "fill ok")
				T.expect(changed).toBe(#Tools.floodRegion(before, x, y))
				for py = 0, n - 1 do
					for px = 0, n - 1 do
						local was, now = Canvas.get(before, px, py), Canvas.get(g, px, py)
						if region[`{px},{py}`] then
							assert(now == newIndex, "region pixel not filled")
						else
							assert(now == was, `fill leaked to {px},{py}`)
						end
					end
				end
			end
		end)

		T.it("changes skips no-op pixels; toRuns paints exactly the same as the pixels", function()
			local g = Canvas.new(32)
			g.px[1] = 5
			local ch = Tools.changes(g, { { 0, 0 }, { 1, 0 }, { 40, 0 } }, 5)
			T.expect(#ch).toBe(1)
			local rand = F.rng(3)
			for _ = 1, 30 do
				local pixels = {}
				for _ = 1, 1 + rand(200) do
					table.insert(pixels, { rand(32), rand(32), rand(17) })
				end
				local a, b = Canvas.new(32), Canvas.new(32)
				assert(Canvas.paint(a, pixels, { paletteSize = 16 }))
				local runs = Tools.toRuns(pixels)
				assert(Canvas.applyRuns(b, runs, { paletteSize = 16 }))
				assert(F.equal(a.px, b.px), "runs differ from pixels")
				assert(#runs <= #pixels, "runs never longer")
			end
		end)

		T.it("stamp widens strokes by the brush and dedupes", function()
			local pts = Tools.stamp(Tools.line(0, 0, 4, 0), 3, "square")
			T.expect(count(pts)).toBe(#pts)
			T.expect(#pts).toBe(7 * 3)
		end)
	end)
end
