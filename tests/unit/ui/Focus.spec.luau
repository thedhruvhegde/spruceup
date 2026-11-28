--!strict
local Focus = require("../../../src/shared/UI/Focus")
local Radial = require("../../../src/shared/UI/Radial")

return function(T)
	T.describe("UI.Focus", function()
		local grid = {
			{ id = "a", x = 0, y = 0, w = 50, h = 50 },
			{ id = "b", x = 60, y = 0, w = 50, h = 50 },
			{ id = "c", x = 0, y = 60, w = 50, h = 50 },
			{ id = "d", x = 60, y = 60, w = 50, h = 50 },
		}
		T.it("orders in reading order", function()
			local o = Focus.order({ grid[4], grid[2], grid[3], grid[1] })
			T.expect(table.concat(o, "")).toBe("abcd")
		end)
		T.it("finds directional neighbours", function()
			local n = Focus.neighbours(grid)
			T.expect(n.a.right).toBe("b")
			T.expect(n.a.down).toBe("c")
			T.expect(n.a.up).toBe(nil)
			T.expect(n.a.left).toBe(nil)
			T.expect(n.d.up).toBe("b")
			T.expect(n.d.left).toBe("c")
		end)
		T.it("prefers straight lines over diagonals", function()
			local rects = {
				{ id = "src", x = 0, y = 0, w = 10, h = 10 },
				{ id = "diag", x = 30, y = 30, w = 10, h = 10 },
				{ id = "far", x = 60, y = 0, w = 10, h = 10 },
			}
			T.expect(Focus.neighbours(rects).src.right).toBe("far")
		end)
		T.it("grid neighbours stop at edges", function()
			local n = Focus.gridNeighbours(7, 3, 4)
			T.expect(n.up).toBe("1")
			T.expect(n.down).toBe("7")
			T.expect(n.left).toBe(nil)
			T.expect(n.right).toBe("5")
			local last = Focus.gridNeighbours(7, 3, 6)
			T.expect(last.down).toBe(nil)
			T.expect(last.right).toBe(nil)
		end)
	end)
	T.describe("UI.Radial", function()
		T.it("maps stick directions to sectors clockwise from up", function()
			T.expect(Radial.index(0, 1, 4, 0.3)).toBe(1)
			T.expect(Radial.index(1, 0, 4, 0.3)).toBe(2)
			T.expect(Radial.index(0, -1, 4, 0.3)).toBe(3)
			T.expect(Radial.index(-1, 0, 4, 0.3)).toBe(4)
			T.expect(Radial.index(-0.2, 0.95, 4, 0.3)).toBe(1)
			T.expect(Radial.index(0.1, 0.1, 4, 0.3)).toBe(nil)
			T.expect(Radial.index(0, 1, 0, 0.3)).toBe(nil)
		end)
		T.it("positions items around the centre", function()
			local x, y = Radial.position(1, 6, 0.4)
			T.expect(math.abs(x - 0.5) < 1e-9).toBe(true)
			T.expect(math.abs(y - 0.1) < 1e-9).toBe(true)
		end)
	end)
end
