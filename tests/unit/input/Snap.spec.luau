--!strict
local Snap = require("../../../src/shared/Input/Snap")
local Config = require("../../../src/shared/Config")

return function(T)
	local cfg = Config.get("input").snap
	-- square room 0..40 x 0..40 (grid units); normals point into the room
	local WALLS = {
		{
			index = 1,
			a = { x = 0, z = 0 },
			b = { x = 40, z = 0 },
			normal = { x = 0, z = 1 },
			axisAligned = true,
		},
		{
			index = 2,
			a = { x = 40, z = 0 },
			b = { x = 40, z = 40 },
			normal = { x = -1, z = 0 },
			axisAligned = true,
		},
		{
			index = 3,
			a = { x = 40, z = 40 },
			b = { x = 0, z = 40 },
			normal = { x = 0, z = -1 },
			axisAligned = true,
		},
		{
			index = 4,
			a = { x = 0, z = 40 },
			b = { x = 0, z = 0 },
			normal = { x = 1, z = 0 },
			axisAligned = true,
		},
	}
	local function rect(x: number, z: number, w: number, d: number): any
		return { x = x, z = z, w = w, d = d }
	end
	local function solve(o: any): any
		local input = {
			centre = o.centre,
			w = o.w or 4,
			d = o.d or 2,
			rotation = o.rotation or 0,
			footprint = o.footprint or { o.w or 4, o.d or 2 },
			allowed = o.allowed,
			autoFace = o.autoFace,
			walls = o.walls or WALLS,
			neighbours = o.neighbours or {},
			surfaces = o.surfaces or {},
			enabled = o.enabled,
			step = o.step or 1,
		}
		return Snap.solve(input, cfg)
	end

	T.describe("Input.Snap", function()
		T.describe("grid", function()
			T.it("grid sizes map 0.5/1/2 studs to 1/2/4 grid units", function()
				T.expect(Snap.gridStep(0.5, 0.5)).toBe(1)
				T.expect(Snap.gridStep(1, 0.5)).toBe(2)
				T.expect(Snap.gridStep(2, 0.5)).toBe(4)
			end)
			T.it("quantize rounds to the nearest step", function()
				T.expect(Snap.quantize(5.4, 1)).toBe(5)
				T.expect(Snap.quantize(5, 2)).toBe(6)
				T.expect(Snap.quantize(4.9, 4)).toBe(4)
				T.expect(Snap.quantize(-1.6, 1)).toBe(-2)
			end)
			T.it("with snapping off only the grid applies", function()
				local r = solve({ centre = { x = 1.2, z = 20.3 }, enabled = false })
				T.expect(r.cell.x).toBe(-1)
				T.expect(r.cell.z).toBe(19)
				T.expect(r.kinds.wall).toBe(nil)
			end)
			T.it("a 2-stud grid lands on multiples of 4", function()
				local r = solve({ centre = { x = 21, z = 21 }, step = 4, enabled = false })
				T.expect(r.cell.x % 4).toBe(0)
				T.expect(r.cell.z % 4).toBe(0)
			end)
			T.it("results are always whole cells", function()
				for i = 1, 40 do
					local r = solve({ centre = { x = i * 0.73, z = 40 - i * 0.61 }, w = 3, d = 5 })
					T.expect(r.cell.x % 1).toBe(0)
					T.expect(r.cell.z % 1).toBe(0)
				end
			end)
		end)

		T.describe("wall hug", function()
			T.it("rotationFacing picks the rotation whose front matches the normal", function()
				T.expect(Snap.rotationFacing(0, -1)).toBe(0)
				T.expect(Snap.rotationFacing(-1, 0)).toBe(1)
				T.expect(Snap.rotationFacing(0, 1)).toBe(2)
				T.expect(Snap.rotationFacing(1, 0)).toBe(3)
			end)
			T.it("rotationFacing respects allowed rotations", function()
				T.expect(Snap.rotationFacing(1, 0, { 0, 180 })).toBe(nil)
				T.expect(Snap.rotationFacing(0, 1, { 0, 180 })).toBe(2)
			end)
			T.it("hugs the north wall and faces into the room", function()
				local r = solve({ centre = { x = 20, z = 2.2 } })
				T.expect(r.kinds.wall).toBe(true)
				T.expect(r.wallIndex).toBe(1)
				T.expect(r.cell.z).toBe(0)
				T.expect(r.rotation).toBe(2) -- front +Z, away from the wall
			end)
			T.it("hugs the south wall with the back edge on the wall line", function()
				local r = solve({ centre = { x = 20, z = 38 } })
				T.expect(r.wallIndex).toBe(3)
				T.expect(r.rotation).toBe(0)
				T.expect(r.cell.z + r.d).toBe(40)
			end)
			T.it("hugging an east/west wall swaps the footprint", function()
				local r = solve({ centre = { x = 38.5, z = 20 }, w = 4, d = 2 })
				T.expect(r.wallIndex).toBe(2)
				T.expect(r.rotation).toBe(1)
				T.expect(r.w).toBe(2)
				T.expect(r.d).toBe(4)
				T.expect(r.cell.x + r.w).toBe(40)
			end)
			T.it("west wall: min corner on the wall line", function()
				local r = solve({ centre = { x = 1.5, z = 20 } })
				T.expect(r.wallIndex).toBe(4)
				T.expect(r.cell.x).toBe(0)
				T.expect(r.rotation).toBe(3)
			end)
			T.it("too far from any wall: no hug", function()
				local r = solve({ centre = { x = 20, z = 20 } })
				T.expect(r.kinds.wall).toBe(nil)
				T.expect(r.wallIndex).toBe(nil)
			end)
			T.it("autoFace off keeps the user's rotation", function()
				local r = solve({ centre = { x = 20, z = 2 }, autoFace = false, rotation = 0 })
				T.expect(r.kinds.wall).toBe(true)
				T.expect(r.rotation).toBe(0)
			end)
			T.it("the along-wall position stays inside the wall span", function()
				local r = solve({ centre = { x = 39.5, z = 1.5 } })
				T.expect(r.cell.x + r.w <= 40).toBe(true)
			end)
			T.it("diagonal walls are ignored", function()
				local diag = {
					{
						index = 9,
						a = { x = 0, z = 0 },
						b = { x = 10, z = 10 },
						normal = { x = 0.7071, z = -0.7071 },
						axisAligned = false,
					},
				}
				T.expect(Snap.wallHug(rect(4, 4, 2, 2), 0, diag, cfg, nil, { 2, 2 }, true)).toBe(nil)
			end)
			T.it("a wall shorter than the item is not a hug target", function()
				local short =
					{ { index = 5, a = { x = 10, z = 0 }, b = { x = 12, z = 0 }, normal = { x = 0, z = 1 } } }
				T.expect(Snap.wallHug(rect(9, 1, 4, 2), 0, short, cfg, nil, { 4, 2 }, true)).toBe(nil)
			end)
		end)

		T.describe("align guides", function()
			T.it("aligns left edges within the threshold and emits an edge guide", function()
				local dx, dz, g = Snap.align(rect(10.3, 20, 4, 2), { rect(10, 10, 6, 3) }, cfg)
				T.expect(math.abs(dx + 0.3) < 1e-9).toBe(true)
				T.expect(dz).toBe(0)
				T.expect(#g).toBe(1)
				T.expect(g[1].axis).toBe("x")
				T.expect(g[1].value).toBe(10)
				T.expect(g[1].kind).toBe("edge")
			end)
			T.it("aligns centres to centres", function()
				-- neighbour centre x = 13; my centre 12.6 -> lo 10.6 -> 11
				local dx, _, g = Snap.align(rect(10.6, 20, 4, 2), { rect(11, 5, 4, 2) }, cfg)
				T.expect(math.abs(10.6 + dx - 11) < 1e-9).toBe(true)
				T.expect(#g >= 1).toBe(true)
			end)
			T.it("snaps my left edge to a neighbour's right edge", function()
				local dx = Snap.align(rect(16.4, 20, 4, 2), { rect(10, 10, 6, 3) }, cfg)
				T.expect(math.abs(16.4 + dx - 16) < 1e-9).toBe(true)
			end)
			T.it("ignores neighbours beyond the threshold", function()
				local dx, dz, g = Snap.align(rect(30, 30, 2, 2), { rect(10, 10, 2, 2) }, cfg)
				T.expect(dx).toBe(0)
				T.expect(dz).toBe(0)
				T.expect(#g).toBe(0)
			end)
			T.it("never produces half cells (odd vs even centres)", function()
				local dx, _, g = Snap.align(rect(10.2, 20, 3, 2), { rect(10, 5, 4, 2) }, cfg)
				T.expect((10.2 + dx) % 1).toBe(0)
				T.expect(#g >= 1).toBe(true)
			end)
			T.it("locked axes are not aligned", function()
				local dx, dz, g = Snap.align(rect(10.5, 10.5, 2, 2), { rect(10, 10, 2, 2) }, cfg, true, true)
				T.expect(dx).toBe(0)
				T.expect(dz).toBe(0)
				T.expect(#g).toBe(0)
			end)
			T.it("the guide spans both rects", function()
				local _, _, g = Snap.align(rect(10.5, 30, 4, 2), { rect(10, 10, 6, 3) }, cfg)
				T.expect(g[1].from).toBe(10)
				T.expect(g[1].to).toBe(32)
			end)
			T.it("solve aligns along the wall after a wall hug", function()
				local r = solve({ centre = { x = 12.7, z = 1.5 }, neighbours = { rect(11, 10, 4, 4) } })
				T.expect(r.kinds.wall).toBe(true)
				T.expect(r.kinds.align).toBe(true)
				T.expect(r.cell.x).toBe(11)
				T.expect(r.cell.z).toBe(0)
			end)
		end)

		T.describe("centre on surfaces", function()
			T.it("centres a small item on a rug under it", function()
				local c = Snap.centreOn(rect(11, 11, 2, 2), { rect(8, 8, 8, 8) }, cfg) :: any
				T.expect(c ~= nil).toBe(true)
				T.expect(c.x).toBe(11)
				T.expect(c.z).toBe(11)
				local c2 = Snap.centreOn(rect(10.5, 12, 2, 2), { rect(8, 8, 8, 8) }, cfg) :: any
				T.expect(c2.x).toBe(11)
			end)
			T.it("does not centre when too far from the centre", function()
				T.expect(Snap.centreOn(rect(8, 8, 2, 2), { rect(8, 8, 8, 8) }, cfg)).toBe(nil)
			end)
			T.it("does not centre on a surface smaller than the item", function()
				T.expect(Snap.centreOn(rect(10, 10, 6, 6), { rect(10, 10, 4, 4) }, cfg)).toBe(nil)
			end)
			T.it("does not centre when parity makes it impossible", function()
				T.expect(Snap.centreOn(rect(11, 11, 3, 2), { rect(8, 8, 8, 8) }, cfg)).toBe(nil)
			end)
			T.it("solve prefers centring over aligning", function()
				local r = solve({
					centre = { x = 12.4, z = 12.3 },
					w = 2,
					d = 2,
					surfaces = { rect(8, 8, 8, 8) },
					neighbours = { rect(13, 30, 2, 2) },
				})
				T.expect(r.kinds.centre).toBe(true)
				T.expect(r.cell.x).toBe(11)
				T.expect(r.kinds.align).toBe(nil)
			end)
		end)

		T.describe("scoring and mounts", function()
			T.it("a close wall beats a distant centre, weights decide ties", function()
				local wall = { kind = "wall", dist = 0.5, x = 0, z = 0 }
				local centre = { kind = "centre", dist = 1.9, x = 0, z = 0 }
				T.expect((Snap.best({ centre, wall }, cfg) :: any).kind).toBe("wall")
				local farWall = { kind = "wall", dist = 3, x = 0, z = 0 }
				local nearCentre = { kind = "centre", dist = 0, x = 0, z = 0 }
				T.expect((Snap.best({ farWall, nearCentre }, cfg) :: any).kind).toBe("centre")
			end)
			T.it("score decreases with distance", function()
				T.expect(
					Snap.score({ kind = "align", dist = 0, x = 0, z = 0 }, cfg)
						> Snap.score({ kind = "align", dist = 1, x = 0, z = 0 }, cfg)
				).toBe(true)
			end)
			T.it("best of nothing is nil", function()
				T.expect(Snap.best({}, cfg)).toBe(nil)
			end)
			T.it("mountTarget picks the nearest free point in range", function()
				local mounts = {
					{ parentUid = 1, name = "a", pos = { x = 0, y = 2, z = 0 }, free = true },
					{ parentUid = 1, name = "b", pos = { x = 1, y = 2, z = 0 }, free = false },
					{ parentUid = 2, name = "c", pos = { x = 2, y = 2, z = 0 }, free = true },
				}
				local m = Snap.mountTarget({ x = 1.2, y = 2, z = 0 }, mounts, cfg) :: any
				T.expect(m.name).toBe("c")
				T.expect(Snap.mountTarget({ x = 50, y = 0, z = 0 }, mounts, cfg)).toBe(nil)
			end)
		end)

		T.describe("readouts", function()
			T.it("reports gaps to all four walls in an empty room", function()
				local r = Snap.readouts(rect(10, 12, 4, 2), WALLS, {}, cfg)
				local by: { [string]: number } = {}
				for _, x in r do
					by[x.dir] = x.dist
				end
				T.expect(by["-x"]).toBe(10)
				T.expect(by["+x"]).toBe(26)
				T.expect(by["-z"]).toBe(12)
				T.expect(by["+z"]).toBe(26)
			end)
			T.it("a neighbour in between is reported instead of the wall", function()
				local r = Snap.readouts(rect(10, 12, 4, 2), WALLS, { rect(20, 11, 2, 4) }, cfg)
				for _, x in r do
					if x.dir == "+x" then
						T.expect(x.dist).toBe(6)
						T.expect(x.target).toBe("item")
						T.expect(x.to.x).toBe(20)
					end
				end
			end)
			T.it("neighbours not in the item's lane are ignored", function()
				local r = Snap.readouts(rect(10, 12, 4, 2), WALLS, { rect(20, 30, 2, 2) }, cfg)
				for _, x in r do
					if x.dir == "+x" then
						T.expect(x.target).toBe("wall")
					end
				end
			end)
			T.it("solve includes readouts for the final spot", function()
				local r = solve({ centre = { x = 20, z = 2 } })
				local found = false
				for _, x in r.readouts do
					if x.dir == "-z" then
						found = true
						T.expect(x.dist).toBe(0)
					end
				end
				T.expect(found).toBe(true)
			end)
		end)
	end)
end
