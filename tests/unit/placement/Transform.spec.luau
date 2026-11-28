--!strict
-- Wave 2 placement: oriented shapes (free angle, fine nudge, scale), the
-- conservative rasterisation, exact off-grid collision and 3D overlap.
local F = require("./Fixtures")
local Grid = require("../../../src/shared/Placement/Grid")
local Validate = require("../../../src/shared/Placement/Validate")
local Commands = require("../../../src/shared/Room/Commands")

return function(T)
	local function deps(templateId: string?): any
		return { catalog = F.catalog, template = F.templates[templateId or "square_small"], limits = F.limits }
	end
	local function place(room: any, req: any, templateId: string?): (boolean, string?, number?)
		return Commands.place(req, deps(templateId)).apply(room)
	end
	local function fine(room: any, req: any, templateId: string?): (boolean, string?, number?)
		return Commands.fineTransform(req, deps(templateId)).apply(room)
	end
	local function check(room: any, req: any, templateId: string?): (boolean, string?)
		return Validate.place(room, req, F.catalog, F.templates[templateId or "square_small"], F.limits)
	end
	local function keyset(list: { number }): { [number]: boolean }
		local s = {}
		for _, k in list do
			s[k] = true
		end
		return s
	end

	T.describe("Placement.Grid shapes", function()
		T.it("an on-grid shape rasterises to exactly its footprint rect, every rotation", function()
			for r = 0, 3 do
				local sh = Grid.itemShape(5, 7, { 6, 3 }, r, 0.5)
				local cells, box = Grid.shapeCells(sh)
				local rect = Grid.footprintRect(5, 7, { 6, 3 }, r, 0.5)
				T.expect(#cells).toBe(rect.w * rect.d)
				T.expect(box.x).toBe(rect.x)
				T.expect(box.z).toBe(rect.z)
				local want = keyset(Grid.rectCells(rect))
				for _, k in cells do
					T.expect(want[k]).toBe(true)
				end
			end
		end)
		T.it("a 45-degree shape covers a conservative superset of its true area", function()
			local sh = Grid.itemShape(10, 10, { 2, 2 }, 0, 0.5, 45) -- 4x4 grid square turned 45
			local cells = Grid.shapeCells(sh)
			-- true area 16; the diamond's half-diagonal is 2*sqrt2 ~ 2.83 -> touches 6x6 bbox cells
			T.expect(#cells > 16).toBe(true)
			T.expect(#cells <= 36).toBe(true)
			-- the four bbox corner cells are not touched by the diamond
			local s = keyset(cells)
			T.expect(s[Grid.key(9, 9)]).toBe(nil)
			T.expect(s[Grid.key(12, 12)]).toBe(true)
		end)
		T.it("SAT: touching edges never overlap; rotated corners do", function()
			local a = Grid.rectShape({ x = 0, z = 0, w = 4, d = 4 })
			local b = Grid.rectShape({ x = 4, z = 0, w = 4, d = 4 })
			T.expect(Grid.shapesOverlap(a, b)).toBe(false)
			local c = Grid.itemShape(4, 0, { 2, 2 }, 0, 0.5, 30)
			T.expect(Grid.shapesOverlap(a, c)).toBe(true)
			local far = Grid.itemShape(20, 20, { 2, 2 }, 0, 0.5, 30)
			T.expect(Grid.shapesOverlap(a, far)).toBe(false)
		end)
		T.it("yaw follows the quarter-turn convention (front of r=1 is -X)", function()
			local sh = Grid.itemShape(0, 0, { 2, 2 }, 1, 0.5)
			local front = Grid.clearanceShapes(sh, { 1, 0, 0, 0 }, 0.5)[1]
			T.expect(front.cx < sh.cx).toBe(true)
			T.expect(math.abs(front.cz - sh.cz) < 1e-9).toBe(true)
			local a90 = Grid.itemShape(0, 0, { 2, 2 }, 0, 0.5, 90)
			local f90 = Grid.clearanceShapes(a90, { 1, 0, 0, 0 }, 0.5)[1]
			T.expect(math.abs(f90.cx - front.cx) < 1e-9).toBe(true)
		end)
		T.it(
			"angle = 90 is exactly rotation = 1 (CFrame.Angles(0, rad(angle), 0), CCW from above)",
			function()
				for _, fp in { { 2, 2 }, { 6, 3 } } do
					local byAngle = Grid.itemShape(4, 4, fp, 0, 0.5, 90)
					local byQuarter = Grid.itemShape(4, 4, fp, 1, 0.5)
					-- same orientation; same footprint cells when the footprint is square
					T.expect(byAngle.ax).toBe(byQuarter.ax)
					T.expect(byAngle.az).toBe(byQuarter.az)
					-- yaw +90 maps local +X to world -Z (CFrame.Angles(0, pi/2, 0).RightVector)
					T.expect(byAngle.ax).toBe(0)
					T.expect(byAngle.az).toBe(-1)
				end
				local sq0 = Grid.shapeCells(Grid.itemShape(4, 4, { 2, 2 }, 0, 0.5, 90))
				local sq1 = Grid.shapeCells(Grid.itemShape(4, 4, { 2, 2 }, 1, 0.5))
				T.expect(#sq0).toBe(#sq1)
				-- and a non-square item turned by angle covers the same cells as rotation 1 at the same centre
				local a = Grid.itemShape(4, 4, { 6, 3 }, 1, 0.5, 90) -- rotation 1 grid snap, angle 90 = no-op
				local b = Grid.itemShape(4, 4, { 6, 3 }, 1, 0.5)
				T.expect(a.cx).toBe(b.cx)
				T.expect(a.hw).toBe(b.hw)
				-- Commands.fineTransform stores angle 90 on a rotation-1 item as nil (on the grid)
				local room = F.room()
				place(room, F.req("crate", 10, 10, { rotation = 1 }))
				T.expect((fine(room, { uid = 1, angle = 90 }))).toBe(true)
				T.expect(room.items[1].angle).toBe(nil)
			end
		)
		T.it("fine nudges move the centre by 1/8 grid steps and scale grows the extents", function()
			local sh = Grid.itemShape(0, 0, { 2, 2 }, 0, 0.5, nil, { 3, -2 }, 1.25)
			T.expect(sh.cx).toBe(2 + 3 / 8)
			T.expect(sh.cz).toBe(2 - 2 / 8)
			T.expect(sh.hw).toBe(2.5)
		end)
	end)

	T.describe("Placement.Validate transforms", function()
		T.it("checkTransform rejects malformed angle / fine / scale", function()
			local crate = F.items.crate
			local base = F.req("crate", 10, 10)
			local function why(extra: any): string?
				local p = table.clone(base)
				for k, v in extra do
					p[k] = v
				end
				return select(2, Validate.checkTransform(crate, p, F.limits))
			end
			T.expect(why({ angle = 360 })).toBe("bad_angle")
			T.expect(why({ angle = 12.5 })).toBe("bad_angle")
			T.expect(why({ fine = { 4, 0 } })).toBe("bad_fine")
			T.expect(why({ fine = { 1 } })).toBe("bad_fine")
			T.expect(why({ scale = 1.3 })).toBe("bad_scale")
			T.expect(why({ angle = 45, fine = { -3, 3 }, scale = 0.75 })).toBe(nil)
			-- a bench only turns 0/180: no free angle; wall items never take one
			T.expect(
				select(
					2,
					Validate.checkTransform(F.items.bench, F.req("bench", 1, 1, { angle = 30 }), F.limits)
				)
			).toBe("bad_rotation")
		end)
		T.it("off-grid items collide exactly, not by their shared raster cells", function()
			local room = F.room()
			T.expect((place(room, F.req("crate", 10, 10)))).toBe(true)
			T.expect((fine(room, { uid = 1, fine = { 3, 0 } }))).toBe(true) -- x 10.375..14.375
			T.expect((place(room, F.req("crate", 15, 10)))).toBe(true)
			-- both now cover part of cell column 14, with a 0.25 gap between them
			T.expect((fine(room, { uid = 2, fine = { -3, 0 } }))).toBe(true)
			local mv = { uid = 2, surface = "floor", cell = { x = 14, y = 0, z = 10 }, rotation = 0 }
			T.expect(select(2, Commands.move(mv, deps()).apply(room))).toBe("overlap")
			-- a 45-degree turn of crate 2 reaches back to x = 17 - 2.83 + -0.375 < 14.375
			T.expect(select(2, fine(room, { uid = 2, angle = 45 }))).toBe("overlap")
			T.expect((fine(room, { uid = 2, angle = 45, fine = { 3, 0 } }))).toBe(true)
		end)
		T.it("rotating near a wall can push a corner out of the room", function()
			local room = F.room()
			T.expect((place(room, F.req("crate", 0, 10)))).toBe(true)
			T.expect(select(2, fine(room, { uid = 1, angle = 30 }))).toBe("out_of_bounds")
			T.expect(select(2, fine(room, { uid = 1, fine = { -1, 0 } }))).toBe("out_of_bounds")
			T.expect((fine(room, { uid = 1, fine = { 3, 0 } }))).toBe(true)
		end)
		T.it("scale grows the footprint and height (too_tall, overlap)", function()
			local room = F.room()
			-- tall: 11 studs = 22 grid in a 24-grid room; 1.25x = 27.5
			T.expect((place(room, F.req("tall", 10, 10)))).toBe(true)
			T.expect(select(2, fine(room, { uid = 1, scale = 1.25 }))).toBe("too_tall")
			T.expect((fine(room, { uid = 1, scale = 1.05 }))).toBe(true)
			T.expect((place(room, F.req("crate", 20, 10)))).toBe(true)
			T.expect((place(room, F.req("crate", 24, 10)))).toBe(true) -- touching
			T.expect(select(2, fine(room, { uid = 3, scale = 1.25 }))).toBe("overlap")
			T.expect((fine(room, { uid = 3, scale = 0.75 }))).toBe(true)
		end)
		T.it("on-grid values normalise to nil; scale rounds to 0.01", function()
			local room = F.room()
			place(room, F.req("crate", 10, 10, { rotation = 1 }))
			T.expect((fine(room, { uid = 1, angle = 90, fine = { dx = 0, dz = 0 }, scale = 1.004 })))
				.toBe(true)
			local it = room.items[1]
			T.expect(it.angle).toBe(nil)
			T.expect(it.fine).toBe(nil)
			T.expect(it.scale).toBe(nil)
			T.expect((fine(room, { uid = 1, angle = 91, fine = { dx = 2, dz = -1 }, scale = 0.876 })))
				.toBe(true)
			T.expect(it.angle).toBe(91)
			T.expect(it.fine[1]).toBe(2)
			T.expect(it.fine[2]).toBe(-1)
			T.expect(it.scale).toBe(0.88)
			T.expect(select(2, fine(room, { uid = 1 }))).toBe("empty_op")
			T.expect(select(2, fine(room, { uid = 99, angle = 3 }))).toBe("unknown_uid")
		end)
		T.it("moving or rotating an angled item carries its angle; walls drop it", function()
			local room = F.room()
			place(room, F.req("crate", 10, 10))
			fine(room, { uid = 1, angle = 20, fine = { 1, 1 } })
			local mv = { uid = 1, surface = "floor", cell = { x = 20, y = 0, z = 20 }, rotation = 1 }
			T.expect((Commands.move(mv, deps()).apply(room))).toBe(true)
			T.expect(room.items[1].angle).toBe(110)
			T.expect(room.items[1].fine[1]).toBe(1)
			local a, f, s =
				Validate.carryTransform({ rotation = 0, angle = 20, fine = { 1, 1 }, scale = 1.1 }, "wall", 0)
			T.expect(a).toBe(nil)
			T.expect(f[2]).toBe(1)
			T.expect(s).toBe(1.1)
			T.expect((Validate.carryTransform({ rotation = 0, angle = 270 }, "floor", 3))).toBe(180)
		end)
		T.it("wall items take fine nudges along / up and scale about the bottom centre", function()
			local room = F.room()
			local req =
				F.req("frame", 0, 0, { surface = "wall", wallIndex = 2, cell = { x = 0, y = 4, z = 0 } })
			T.expect((place(room, req))).toBe(true)
			T.expect(select(2, fine(room, { uid = 1, fine = { -1, 0 } }))).toBe("out_of_bounds")
			T.expect((fine(room, { uid = 1, fine = { 2, 3 } }))).toBe(true)
			local span = Validate.wallSpanOf(room.items[1], F.items.frame, F.limits)
			T.expect(span.x0).toBe(0.25)
			T.expect(span.y0).toBe(4 + 3 / 8)
			T.expect(select(2, fine(room, { uid = 1, angle = 10 }))).toBe("bad_rotation")
			-- scaled 1.25 about its centre: 4 grid wide -> 5, so x0 = 2 + 0.25 - 2.5 < 0
			T.expect((fine(room, { uid = 1, fine = { 0, 0 }, scale = 1.25 }))).toBe(false)
		end)
		T.it("mount fit honours the child's scale", function()
			local room = F.room()
			place(room, F.req("desk", 10, 10))
			local lamp = {
				itemId = "lamp",
				surface = "mount",
				cell = { x = 0, y = 0, z = 0 },
				rotation = 0,
				parentUid = 1,
				mountPoint = "top",
			}
			T.expect((place(room, lamp))).toBe(true)
			T.expect(select(2, fine(room, { uid = 2, scale = 1.2 }))).toBe("mount_too_big")
			T.expect((fine(room, { uid = 2, scale = 0.8 }))).toBe(true)
		end)
	end)

	T.describe("Placement.Validate 3D overlap", function()
		local function wallReq(x: number, y: number, wall: number?): any
			return F.req(
				"frame",
				0,
				0,
				{ surface = "wall", wallIndex = wall or 1, cell = { x = x, y = y, z = 0 } }
			)
		end
		T.it("a wall item low behind a tall floor item overlaps; above it is fine", function()
			local room = F.room()
			-- wall 2 is x = 40 (along = z). Crate 2 studs tall (4 grid) against it; frame protrudes 1 grid
			T.expect((place(room, F.req("crate", 36, 10)))).toBe(true)
			T.expect(select(2, check(room, wallReq(10, 2, 2)))).toBe("overlap")
			T.expect((check(room, wallReq(10, 4, 2)))).toBe(true)
			T.expect((check(room, wallReq(14, 2, 2)))).toBe(true) -- beside it
		end)
		T.it("a floor item pushed under a low wall item overlaps (both directions)", function()
			local room = F.room()
			T.expect((place(room, wallReq(20, 1, 2)))).toBe(true)
			T.expect(select(2, check(room, F.req("crate", 36, 19)))).toBe("overlap")
			T.expect((check(room, F.req("crate", 35, 19)))).toBe(true) -- clear of the 1-grid protrusion
			T.expect((check(room, F.req("rug", 32, 18)))).toBe(true) -- rugs are flat
		end)
		T.it("wall items on adjacent walls collide in the corner", function()
			local room = F.room()
			-- wall 1 runs (0,0)->(40,0); wall 2 runs (40,0)->(40,40)
			T.expect((place(room, wallReq(36, 4, 1)))).toBe(true)
			T.expect(select(2, check(room, wallReq(0, 4, 2)))).toBe("overlap")
			T.expect((check(room, wallReq(2, 4, 2)))).toBe(true)
			T.expect((check(room, wallReq(0, 9, 2)))).toBe(true)
		end)
		T.it("hanging ceiling items collide with tall floor items under them", function()
			local room = F.room()
			-- square room ceiling 24; chandelier 2 studs = 4 grid hangs to 20; tall item top 22
			T.expect((place(room, F.req("chandelier", 10, 10, { surface = "ceiling" })))).toBe(true)
			T.expect(select(2, check(room, F.req("tall", 11, 11)))).toBe("overlap")
			T.expect((check(room, F.req("crate", 11, 11)))).toBe(true)
			T.expect((check(room, F.req("tall", 14, 10)))).toBe(true)
			local room2 = F.room()
			place(room2, F.req("tall", 10, 10))
			T.expect(select(2, check(room2, F.req("chandelier", 11, 11, { surface = "ceiling" }))))
				.toBe("overlap")
		end)
		T.it("wall items stay clear of the mezzanine slab", function()
			local room = F.room("loft_mezzanine")
			-- loft: mezzanine z 24..40 at height 20 (slab 19..20); wall 2 is x = 48, z 0..40
			local function wr(x: number, y: number): any
				return F.req(
					"frame",
					0,
					0,
					{ surface = "wall", wallIndex = 2, cell = { x = x, y = y, z = 0 } }
				)
			end
			T.expect(select(2, check(room, wr(28, 17), "loft_mezzanine"))).toBe("overlap")
			T.expect((check(room, wr(28, 21), "loft_mezzanine"))).toBe(true)
			T.expect((check(room, wr(0, 17), "loft_mezzanine"))).toBe(true) -- stairs start at z = 4
			T.expect(select(2, check(room, wr(6, 2), "loft_mezzanine"))).toBe("overlap") -- the stairs block
		end)
	end)
end
