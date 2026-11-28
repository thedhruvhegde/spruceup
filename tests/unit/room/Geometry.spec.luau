--!strict
local F = require("../placement/Fixtures")
local Geometry = require("../../../src/shared/Room/Geometry")
local Grid = require("../../../src/shared/Placement/Grid")

return function(T)
	T.describe("Room.Geometry", function()
		T.it("builds all six templates in S, M and L", function()
			local ids =
				{ "square_small", "long_rect", "l_shape", "loft_mezzanine", "attic_slanted", "round_tower" }
			for _, id in ids do
				local t = F.templates[id]
				assert(t ~= nil, "missing template " .. id)
				local prevArea = 0
				for _, size in { "S", "M", "L" } do
					local geo, why = Geometry.build(t, size, nil, F.limits)
					assert(geo ~= nil, `{id}/{size}: {why}`)
					assert(#geo.walls == #t.floorPolygon, id .. " wall count")
					assert(geo.area > prevArea, id .. " area grows with size")
					prevArea = geo.area
					local doors, windows = 0, 0
					for _, w in geo.walls do
						assert(w.length >= F.limits.minWallGrid, id .. " short wall")
						assert(
							math.abs(w.normal.x * w.dir.x + w.normal.z * w.dir.z) < 1e-9,
							"normal perpendicular"
						)
						-- inward normal points at the polygon interior
						local mid = Geometry.wallPoint(w, w.length / 2)
						local probe = { x = mid.x + w.normal.x * 0.5, z = mid.z + w.normal.z * 0.5 }
						assert(
							Grid.pointInPolygon(probe.x, probe.z, geo.polygon, false),
							`{id} wall {w.index} normal`
						)
						for _, o in w.openings do
							if o.kind == "door" then
								doors += 1
							else
								windows += 1
							end
						end
					end
					assert(doors == 1, `{id}/{size} doors={doors}`)
					assert(windows >= 1, `{id}/{size} windows`)
					assert(geo.cellCount > 0 and geo.cellCount <= geo.area + 1e-9, id .. " cells")
				end
			end
		end)

		T.it("exposes ceiling types: slanted attic, mezzanine loft, dome tower", function()
			local attic = Geometry.build(F.templates.attic_slanted, "M") :: any
			T.expect(attic.ceiling).toBe("slanted")
			T.expect(Geometry.ceilingHeightAt(attic, 10, 0)).toBe(12)
			T.expect(Geometry.ceilingHeightAt(attic, 10, 36)).toBe(36)
			T.expect(Geometry.ceilingHeightAt(attic, 10, 18)).toBe(24)
			T.expect(attic.walls[2].height).toBe(12)
			T.expect(attic.walls[2].heightEnd).toBe(36)
			local loft = Geometry.build(F.templates.loft_mezzanine, "M") :: any
			T.expect(loft.mezzanine.height).toBe(20)
			T.expect(Geometry.cellInMezzanine(loft, 5, 30)).toBe(true)
			T.expect(Geometry.cellInMezzanine(loft, 5, 10)).toBe(false)
			T.expect(Geometry.cellInStairs(loft, 41, 10)).toBe(true)
			T.expect(#Geometry.mezzanineRects(loft) >= 1).toBe(true)
			local tower = Geometry.build(F.templates.round_tower, "M") :: any
			T.expect(tower.ceiling).toBe("dome")
			T.expect(#tower.walls).toBe(12)
			T.expect(tower.walls[2].axisAligned).toBe(false)
		end)

		T.it("rasterizes the L-shape without the cut-out corner", function()
			local geo = Geometry.build(F.templates.l_shape, "M") :: any
			T.expect(geo.cellCount).toBe(48 * 48 - 24 * 24)
			T.expect(Geometry.cellInside(geo, 30, 30)).toBe(false)
			T.expect(Geometry.cellInside(geo, 23, 47)).toBe(true)
			local covered = 0
			for _, r in Geometry.floorRects(geo) do
				covered += r.w * r.d
			end
			T.expect(covered).toBe(geo.cellCount)
		end)

		T.it("scales openings by size but keeps their dimensions", function()
			local s = Geometry.build(F.templates.square_small, "S") :: any
			local door = s.walls[1].openings[1]
			T.expect(door.width).toBe(8)
			T.expect(door.height).toBe(16)
			T.expect(door.offset).toBe(12) -- centre 20 * 0.8 = 16
		end)
	end)

	T.describe("Room.Geometry tweaks", function()
		local sq = F.templates.square_small
		local function v(tweaks: any): (boolean, string?)
			return Geometry.validateTweaks(sq, "M", tweaks, F.limits)
		end
		T.it("moves walls within limits and keeps openings in place", function()
			local geo = Geometry.build(sq, "M", { wallLengthDeltas = { [4] = 8 } }, F.limits) :: any
			T.expect(geo.polygon[1].x).toBe(-8)
			T.expect(geo.walls[1].length).toBe(48)
			-- door on wall 1 stays at world x 16..24 => offset 24 from the moved start
			T.expect(geo.walls[1].openings[1].offset).toBe(24)
			T.expect((v({ wallLengthDeltas = { [2] = -8 } }))).toBe(true)
		end)
		T.it("rejects out-of-limit tweaks", function()
			T.expect(select(2, v({ wallLengthDeltas = { [2] = 9 } }))).toBe("wall_limit")
			T.expect(select(2, v({ wallLengthDeltas = { [7] = 2 } }))).toBe("bad_wall")
			T.expect(select(2, v({ ceilingHeight = 40 }))).toBe("ceiling_limit")
			T.expect((v({ ceilingHeight = 30 }))).toBe(true)
			T.expect(select(2, v({ doorOffset = 36 }))).toBe("opening_off_wall")
			T.expect((v({ doorOffset = 2 }))).toBe(true)
		end)
		T.it("validates replacement windows", function()
			local function win(wall: number, off: number): any
				return { kind = "window", wallIndex = wall, offset = off, width = 8, height = 8, sill = 8 }
			end
			T.expect((v({ windows = { win(2, 4), win(3, 4), win(4, 4) } }))).toBe(true)
			T.expect(select(2, v({ windows = { win(2, 2), win(2, 12), win(3, 4), win(4, 4) } })))
				.toBe("too_many_windows")
			T.expect(select(2, v({ windows = { win(1, 14) } }))).toBe("opening_overlap") -- door at 16..24
			T.expect(select(2, v({ windows = { win(2, 34) } }))).toBe("opening_off_wall")
			local tooTall = win(2, 4)
			tooTall.sill = 18
			T.expect(select(2, v({ windows = { tooTall } }))).toBe("opening_off_wall")
		end)
		T.it("keeps walls of the round tower fixed but allows other tweaks", function()
			local t = F.templates.round_tower
			T.expect(select(2, Geometry.validateTweaks(t, "M", { wallLengthDeltas = { [1] = 2 } }, F.limits)))
				.toBe("wall_limit")
			T.expect((Geometry.validateTweaks(t, "M", { ceilingHeight = 36 }, F.limits))).toBe(true)
		end)
		T.it("moves the mezzanine with its walls and protects headroom", function()
			local t = F.templates.loft_mezzanine
			local geo = Geometry.build(t, "M", { wallLengthDeltas = { [3] = 6 } }, F.limits) :: any
			T.expect(geo.mezzanine.polygon[3].z).toBe(46)
			T.expect(
				select(2, Geometry.validateTweaks(t, "M", { wallLengthDeltas = { [2] = -6 } }, F.limits))
			)
				.toBe("stairs_outside")
			-- the attic's slant needs the high side above the low side
			T.expect(
				(Geometry.validateTweaks(F.templates.attic_slanted, "M", { ceilingHeight = 30 }, F.limits))
			)
				.toBe(true)
		end)
		T.it("memoises builds by tweak contents", function()
			local a = Geometry.cached(sq, "M", { ceilingHeight = 28 }, F.limits)
			local b = Geometry.cached(sq, "M", { ceilingHeight = 28 }, F.limits)
			T.expect(a).toBe(b)
			local c = Geometry.cached(sq, "M", { ceilingHeight = 30 }, F.limits)
			T.expect(a == c).toBe(false)
		end)
	end)
end
