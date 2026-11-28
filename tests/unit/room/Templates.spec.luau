--!strict
-- Wave 2: geometry tests for EVERY template in data/templates (one `it` per
-- template), plus the new ceiling / level / wall features.
local F = require("../placement/Fixtures")
local Geometry = require("../../../src/shared/Room/Geometry")
local Grid = require("../../../src/shared/Placement/Grid")
local Validate = require("../../../src/shared/Placement/Validate")
local State = require("../../../src/shared/Room/State")

local WAVE1 = { "square_small", "long_rect", "l_shape", "loft_mezzanine", "attic_slanted", "round_tower" }
local WAVE2 = {
	"studio_apartment",
	"greenhouse",
	"treehouse",
	"spaceship_cabin",
	"castle_hall",
	"basement_den",
	"beach_hut",
	"rooftop_terrace",
	"split_level",
	"hex_gazebo",
	"library_tower",
	"cozy_nook",
}

local function build(id: string, size: string?, tweaks: any?): any
	local geo, why = Geometry.build(F.templates[id], size or "M", tweaks, F.limits)
	assert(geo ~= nil, `{id}: {why}`)
	return geo
end

-- First cell of a level where a crate (2x2 studs = 4x4 grid) fits.
local function crateSpot(geo: any, level: number): (number?, number?)
	local room = State.new(1, geo.templateId, geo.size, F.templates[geo.templateId])
	local b = geo.bounds
	for x = b.minX, b.maxX - 4 do
		for z = b.minZ, b.maxZ - 4 do
			local ok = Validate.place(
				room,
				F.req("crate", x, z, { cell = { x = x, y = level, z = z } }),
				F.catalog,
				F.templates[geo.templateId],
				F.limits,
				{ geometry = geo }
			)
			if ok then
				return x, z
			end
		end
	end
	return nil, nil
end

return function(T)
	T.describe("Room templates (wave 2)", function()
		T.it("ships at least 16 templates including the wave-1 six", function()
			local fs = (require :: any)("@lune/fs")
			local n = 0
			for _, f in fs.readDir("data/templates") do
				if string.sub(f, -5) == ".json" then
					n += 1
				end
			end
			T.expect(n >= 16).toBe(true)
			for _, id in WAVE1 do
				T.expect(F.templates[id] ~= nil).toBe(true)
			end
			for _, id in WAVE2 do
				T.expect(F.templates[id] ~= nil).toBe(true)
			end
		end)

		-- the files in data/templates (other specs may inject fixtures into the shared table)
		local fs = (require :: any)("@lune/fs")
		local ids: { string } = {}
		for _, f in fs.readDir("data/templates") do
			if string.sub(f, -5) == ".json" then
				table.insert(ids, string.sub(f, 1, -6))
			end
		end
		table.sort(ids)
		for _, id in ids do
			T.it(`{id}: builds S/M/L with sane walls, openings, ceiling and usable levels`, function()
				local t = F.templates[id]
				local prevArea = 0
				for _, size in { "S", "M", "L" } do
					local geo = build(id, size)
					T.expect(#geo.walls).toBe(#t.floorPolygon)
					assert(geo.area > prevArea, `{id} area grows with size`)
					prevArea = geo.area
					local doors = 0
					for _, w in geo.walls do
						assert(w.length >= F.limits.minWallGrid, `{id}/{size} short wall {w.index}`)
						local mid = Geometry.wallPoint(w, w.length / 2)
						local probe = { x = mid.x + w.normal.x * 0.5, z = mid.z + w.normal.z * 0.5 }
						assert(
							Grid.pointInPolygon(probe.x, probe.z, geo.polygon, false),
							`{id} wall {w.index} normal`
						)
						-- recorded end heights are the wall heights
						assert(math.abs(w.height - Geometry.wallHeightAt(geo, w, 0)) < 1e-9, "height at a")
						assert(
							math.abs(w.heightEnd - Geometry.wallHeightAt(geo, w, w.length)) < 1e-9,
							"height at b"
						)
						for _, o in w.openings do
							if o.kind == "door" then
								doors += 1
							end
							assert(o.offset >= 0 and o.offset + o.width <= w.length, `{id} opening on wall`)
							local top = math.min(
								Geometry.wallHeightAt(geo, w, o.offset),
								Geometry.wallHeightAt(geo, w, o.offset + o.width)
							)
							assert(o.sill + o.height <= top + 1e-9, `{id} opening under the wall top`)
						end
					end
					T.expect(doors).toBe(1)
					-- ceiling is never below the walls it rests on and is concave
					-- (min over a rect at a corner: sample a few rects)
					local b = geo.bounds
					for _, w in geo.walls do
						local p = Geometry.wallPoint(w, w.length / 2)
						assert(
							Geometry.ceilingHeightAt(geo, p.x, p.z)
								>= Geometry.wallHeightAt(geo, w, w.length / 2) - 1e-9,
							`{id} ceiling meets wall {w.index}`
						)
					end
					for i = 0, 4 do
						local x0 = b.minX + (b.maxX - b.minX) * i / 6
						local z0 = b.minZ + (b.maxZ - b.minZ) * (4 - i) / 6
						local x1, z1 = x0 + (b.maxX - b.minX) / 3, z0 + (b.maxZ - b.minZ) / 3
						local corners = math.min(
							Geometry.ceilingHeightAt(geo, x0, z0),
							Geometry.ceilingHeightAt(geo, x1, z0),
							Geometry.ceilingHeightAt(geo, x0, z1),
							Geometry.ceilingHeightAt(geo, x1, z1)
						)
						for sx = 0, 4 do
							for sz = 0, 4 do
								local h = Geometry.ceilingHeightAt(
									geo,
									x0 + (x1 - x0) * sx / 4,
									z0 + (z1 - z0) * sz / 4
								)
								assert(h >= corners - 1e-9, `{id} ceiling not concave`)
							end
						end
					end
					-- every level has room for a crate
					for _, lvl in geo.levels do
						local x = crateSpot(geo, lvl.height)
						assert(x ~= nil, `{id}/{size}: nothing fits on level {lvl.height} ({lvl.kind})`)
					end
					-- tweak extremes stay valid for ceiling height
					local tl = t.tweakLimits
					for _, h in tl.ceilingHeight do
						local ok, why = Geometry.validateTweaks(t, size, { ceilingHeight = h }, F.limits)
						assert(ok, `{id}/{size} ceiling {h}: {why}`)
					end
				end
				-- every movable wall accepts both extremes of its delta range (M)
				local geo = build(id, "M")
				local tl = t.tweakLimits
				for _, w in geo.walls do
					if w.axisAligned and (tl.wallLengthDelta[1] ~= 0 or tl.wallLengthDelta[2] ~= 0) then
						for _, d in tl.wallLengthDelta do
							local ok, why = Geometry.validateTweaks(
								t,
								"M",
								{ wallLengthDeltas = { [w.index] = d } },
								F.limits
							)
							-- an inward move may squeeze an opening off a neighbouring wall; it must
							-- never make a wall too short or break the polygon
							local allowed = {
								opening_off_wall = true,
								opening_overlap = true,
								stairs_outside = true,
								platform_outside = true,
								mezzanine_outside = true,
							}
							assert(ok or (d < 0 and allowed[why :: string]), `{id} wall {w.index} {d}: {why}`)
						end
					end
				end
			end)
		end

		T.it("vaulted ceilings rise to the ridge (barrel castle, gable greenhouse/beach hut)", function()
			local castle = build("castle_hall")
			T.expect(castle.vault.shape).toBe("barrel")
			T.expect(Geometry.ceilingHeightAt(castle, 10, 0)).toBe(32)
			T.expect(Geometry.ceilingHeightAt(castle, 10, 18)).toBe(46)
			-- end walls (gable ends) follow the vault, long walls stay at the spring line
			T.expect(Geometry.wallHeightAt(castle, castle.walls[2], 18)).toBe(46)
			T.expect(Geometry.wallCurved(castle, castle.walls[2])).toBe(true)
			T.expect(Geometry.wallCurved(castle, castle.walls[1])).toBe(false)
			local gh = build("greenhouse")
			T.expect(gh.vault.shape).toBe("gable")
			T.expect(Geometry.ceilingHeightAt(gh, 5, 16)).toBe(30)
			T.expect(Geometry.ceilingHeightAt(gh, 5, 8)).toBe(25)
			local hut = build("beach_hut")
			T.expect(hut.vault.axis).toBe("z")
			T.expect(Geometry.ceilingHeightAt(hut, 20, 5)).toBe(30)
		end)

		T.it("dome ceilings meet every wall at the spring line and peak at the centre", function()
			for _, id in { "treehouse", "hex_gazebo", "library_tower" } do
				local geo = build(id)
				T.expect(geo.dome ~= nil).toBe(true)
				for _, v in geo.polygon do
					assert(math.abs(Geometry.ceilingHeightAt(geo, v.x, v.z) - geo.ceilingHeight) < 1e-6, id)
				end
				local apex = Geometry.ceilingHeightAt(geo, geo.dome.cx, geo.dome.cz)
				T.expect(apex).toBe(geo.ceilingHeight + geo.dome.rise)
				for _, w in geo.walls do
					T.expect(w.height).toBe(if geo.halfWall then geo.halfWall else geo.ceilingHeight)
				end
			end
		end)

		T.it("rooftop terrace is open air with half walls; gazebo has half walls under a roof", function()
			local roof = build("rooftop_terrace")
			T.expect(roof.openAir).toBe(true)
			T.expect(roof.walls[1].height).toBe(6)
			T.expect(roof.walls[4].openings[1].height).toBe(6) -- door = gap through the half wall
			local room = F.room("rooftop_terrace")
			local function ok(req: any): (boolean, string?)
				return Validate.place(room, req, F.catalog, F.templates.rooftop_terrace, F.limits)
			end
			T.expect(select(2, ok(F.req("chandelier", 10, 10, { surface = "ceiling" })))).toBe("no_ceiling")
			T.expect((ok(F.req("tall", 10, 10)))).toBe(true) -- sky is the limit (ceilingHeight 60)
			T.expect(
				select(
					2,
					ok(
						F.req(
							"frame",
							4,
							4,
							{ surface = "wall", wallIndex = 1, cell = { x = 4, y = 6, z = 0 } }
						)
					)
				)
			).toBe("out_of_bounds")
			T.expect(
				(
					ok(
						F.req(
							"frame",
							4,
							0,
							{ surface = "wall", wallIndex = 1, cell = { x = 4, y = 2, z = 0 } }
						)
					)
				)
			)
				.toBe(true)
			local gaz = build("hex_gazebo")
			T.expect(gaz.openAir).toBe(false)
			T.expect(gaz.halfWall).toBe(6)
		end)

		T.it("greenhouse has glass walls that take no wall items", function()
			local geo = build("greenhouse")
			T.expect(geo.walls[1].glass).toBe(false)
			T.expect(geo.walls[2].glass).toBe(true)
			T.expect(geo.glassCeiling).toBe(true)
			local room = F.room("greenhouse")
			local function why(wall: number): string?
				local _, r = Validate.place(
					room,
					F.req(
						"frame",
						0,
						0,
						{ surface = "wall", wallIndex = wall, cell = { x = 30, y = 4, z = 0 } }
					),
					F.catalog,
					F.templates.greenhouse,
					F.limits
				)
				return r
			end
			T.expect(why(3)).toBe("glass_wall")
			T.expect(why(1)).toBe(nil)
		end)

		T.it("split level: platform level, stairs, and the ground under the platform", function()
			local geo = build("split_level")
			T.expect(#geo.platforms).toBe(1)
			T.expect(#geo.levels).toBe(2)
			T.expect(Geometry.cellOnLevel(geo, 6, 10, 30)).toBe(true)
			T.expect(Geometry.cellOnLevel(geo, 0, 10, 30)).toBe(false)
			T.expect(Geometry.cellInStairs(geo, 26, 18)).toBe(true)
			T.expect(Geometry.cellOnLevel(geo, 0, 26, 18)).toBe(false)
			T.expect(Geometry.supportHeightAt(geo, 10, 30)).toBe(6)
			T.expect(geo.stairs[1].to).toBe(6)
			local room = F.room("split_level")
			local t = F.templates.split_level
			local function place(x: number, y: number, z: number): (boolean, string?)
				return Validate.place(
					room,
					F.req("crate", x, z, { cell = { x = x, y = y, z = z } }),
					F.catalog,
					t,
					F.limits
				)
			end
			T.expect((place(10, 6, 30))).toBe(true)
			T.expect(select(2, place(10, 0, 30))).toBe("out_of_bounds")
			T.expect(select(2, place(10, 3, 30))).toBe("bad_level")
			T.expect(select(2, place(25, 0, 17))).toBe("out_of_bounds") -- on the stairs
			-- a wall item low on a wall beside the platform hits the platform block
			local _, low = Validate.place(
				room,
				F.req("frame", 0, 0, { surface = "wall", wallIndex = 3, cell = { x = 30, y = 2, z = 0 } }),
				F.catalog,
				t,
				F.limits
			)
			T.expect(low).toBe("overlap")
			T.expect(
				(
					Validate.place(
						room,
						F.req(
							"frame",
							0,
							0,
							{ surface = "wall", wallIndex = 3, cell = { x = 30, y = 8, z = 0 } }
						),
						F.catalog,
						t,
						F.limits
					)
				)
			).toBe(true)
		end)

		T.it("library tower: mezzanine ring with stairs arriving at its inner edge", function()
			local geo = build("library_tower")
			local m = geo.mezzanine
			T.expect(m.height).toBe(22)
			T.expect(Geometry.cellInMezzanine(geo, 2, 24)).toBe(true) -- west side of the ring
			T.expect(Geometry.cellInMezzanine(geo, 24, 24)).toBe(false) -- the well in the middle
			T.expect(Geometry.cellInStairs(geo, 22, 15)).toBe(true)
			T.expect(geo.stairs[1].ascend).toBe("-z")
			T.expect(Geometry.cellOnLevel(geo, 22, 40, 24)).toBe(true)
			T.expect(Geometry.cellOnLevel(geo, 0, 24, 30)).toBe(true)
		end)

		T.it("chamfered and irregular polygons have fixed diagonal walls", function()
			local ship = build("spaceship_cabin")
			local diag = 0
			for _, w in ship.walls do
				if not w.axisAligned then
					diag += 1
				end
			end
			T.expect(diag).toBe(4)
			T.expect(
				select(
					2,
					Geometry.validateTweaks(
						F.templates.spaceship_cabin,
						"M",
						{ wallLengthDeltas = { [2] = 2 } },
						F.limits
					)
				)
			).toBe("wall_fixed")
			-- moving an axis-aligned wall slides the chamfer corners along their diagonals
			local moved = build("spaceship_cabin", "M", { wallLengthDeltas = { [1] = 2 } })
			T.expect(moved.polygon[1].x).toBe(10) -- on the diagonal x + z = 8
			T.expect(moved.polygon[1].z).toBe(-2)
			local tree = build("treehouse")
			T.expect(#tree.walls).toBe(10)
			T.expect(
				Validate.place(
					F.room("treehouse"),
					F.req("crate", 0, 0),
					F.catalog,
					F.templates.treehouse,
					F.limits
				)
			).toBe(false)
		end)

		T.it("basement den has a low ceiling with high windows; cozy nook slants", function()
			local den = build("basement_den")
			T.expect(den.ceilingHeight).toBe(18)
			local room = F.room("basement_den")
			T.expect(
				select(
					2,
					Validate.place(room, F.req("tall", 10, 10), F.catalog, F.templates.basement_den, F.limits)
				)
			).toBe("too_tall")
			for _, o in den.walls[1].openings do
				T.expect(o.sill >= 12).toBe(true)
			end
			local nook = build("cozy_nook")
			T.expect(Geometry.ceilingHeightAt(nook, 5, 0)).toBe(14)
			T.expect(Geometry.ceilingHeightAt(nook, 5, 24)).toBe(24)
		end)

		T.it("structure solids list platforms, the mezzanine slab and every flight", function()
			local solids = Geometry.structureSolids(build("split_level"))
			T.expect(#solids).toBe(2)
			local loft = Geometry.structureSolids(build("loft_mezzanine"))
			T.expect(#loft).toBe(2)
			T.expect(loft[1].y1).toBe(20)
		end)

		T.it("rejects broken feature data", function()
			local bad = table.clone(F.templates.hex_gazebo) :: any
			bad.halfWall = 100
			T.expect(select(2, Geometry.build(bad, "M", nil, F.limits))).toBe("bad_template")
			local bad2 = table.clone(F.templates.castle_hall) :: any
			bad2.vault = { axis = "y", rise = 4 }
			T.expect(select(2, Geometry.build(bad2, "M", nil, F.limits))).toBe("bad_template")
			local bad3 = table.clone(F.templates.split_level) :: any
			bad3.platforms = { { polygon = { { 0, 0 }, { 80, 0 }, { 80, 10 }, { 0, 10 } }, height = 4 } }
			T.expect(select(2, Geometry.build(bad3, "M", nil, F.limits))).toBe("platform_outside")
		end)
	end)
end
