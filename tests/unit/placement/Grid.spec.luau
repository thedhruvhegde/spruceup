--!strict
local Grid = require("../../../src/shared/Placement/Grid")

return function(T)
	T.describe("Placement.Grid", function()
		T.it("converts studs and grid units", function()
			T.expect(Grid.toGrid(3, 0.5)).toBe(6)
			T.expect(Grid.toStuds(7, 0.5)).toBe(3.5)
			T.expect(Grid.toGridCeil(1.25, 0.5)).toBe(3)
		end)
		T.it("swaps footprints on odd rotations", function()
			local w, d = Grid.footprint({ 6, 3 }, 0, 0.5)
			T.expect(w).toBe(12)
			T.expect(d).toBe(6)
			w, d = Grid.footprint({ 6, 3 }, 1, 0.5)
			T.expect(w).toBe(6)
			T.expect(d).toBe(12)
			w, d = Grid.footprint({ 6, 3 }, 2, 0.5)
			T.expect(w).toBe(12)
			w, d = Grid.footprint({ 6, 3 }, 3, 0.5)
			T.expect(d).toBe(12)
		end)
		T.it("maps rotation to facing (0 = -Z, then counter-clockwise from above)", function()
			local x, z = Grid.forward(0)
			T.expect(x).toBe(0)
			T.expect(z).toBe(-1)
			x, z = Grid.forward(1)
			T.expect(x).toBe(-1)
			x, z = Grid.right(0)
			T.expect(x).toBe(1)
			T.expect(z).toBe(0)
		end)
		T.it("places clearance zones on the rotated front", function()
			local fp = { x = 10, z = 10, w = 4, d = 2 }
			local r0 = Grid.clearanceRects(fp, 0, { 1, 0, 0, 0 }, 0.5)[1]
			T.expect(r0.z).toBe(8)
			T.expect(r0.w).toBe(4)
			local r1 = Grid.clearanceRects(fp, 1, { 1, 0, 0, 0 }, 0.5)[1]
			T.expect(r1.x).toBe(8)
			T.expect(r1.d).toBe(2)
			local r3 = Grid.clearanceRects(fp, 3, { 0, 0, 0, 1 }, 0.5)[1] -- right of r=3 is +Z
			T.expect(r3.z).toBe(12)
		end)
		T.it("round-trips cell keys including negatives", function()
			for _, c in { { 0, 0 }, { -5, 7 }, { 399, -399 } } do
				local x, z = Grid.unkey(Grid.key(c[1], c[2]))
				T.expect(x).toBe(c[1])
				T.expect(z).toBe(c[2])
			end
		end)
		T.it("rasterizes footprints and merges rectangles", function()
			T.expect(#Grid.rectCells({ x = 0, z = 0, w = 3, d = 2 })).toBe(6)
			local set = {}
			for _, k in Grid.rectCells({ x = 0, z = 0, w = 5, d = 5 }) do
				set[k] = true
			end
			local rects = Grid.mergeRects(set)
			T.expect(#rects).toBe(1)
			T.expect(rects[1].w * rects[1].d).toBe(25)
		end)
	end)
end
