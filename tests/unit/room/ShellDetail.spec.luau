--!strict
-- Wave 4: Room/ShellDetail pure specs (doors, trims, caps, exterior, ceiling
-- detail, stairs and edges, small details) on every template and LOD level.
local F = require("../placement/Fixtures")
local Geometry = require("../../../src/shared/Room/Geometry")
local ShellDetail = require("../../../src/shared/Room/ShellDetail")
local Commands = require("../../../src/shared/Room/Commands")
local Grid = require("../../../src/shared/Placement/Grid")
local Validate = require("../../../src/shared/Placement/Validate")

local roblox = (require :: any)("@lune/roblox")
local fs = (require :: any)("@lune/fs")

local REAL: { [string]: boolean } = {}
for _, item in roblox.Enum.Material:GetEnumItems() do
	REAL[item.Name] = true
end

local IDS: { string } = {}
for _, f in fs.readDir("data/templates") do
	if string.sub(f, -5) == ".json" then
		table.insert(IDS, string.sub(f, 1, -6))
	end
end
table.sort(IDS)

local function geo(id: string, size: string?): any
	local g, why = Geometry.build(F.templates[id], size or "M", nil, F.limits)
	assert(g, `{id}: {why}`)
	return g
end

local function shell(id: string, detail: string): { any }
	return ShellDetail.shell(geo(id), ShellDetail.style(F.templates[id]), F.limits, detail)
end

local function named(specs: { any }, prefix: string): { any }
	local out = {}
	for _, s in specs do
		if string.sub(s.name, 1, #prefix) == prefix then
			table.insert(out, s)
		end
	end
	return out
end

-- position of a spec in a wall's frame (studs): along, up, inward
local function inWall(g: any, s: any): (number, number, number)
	local w = g.walls[s.wallIndex]
	local u = F.limits.gridUnitStuds
	local dx, dz = s.pos.x - w.a.x * u, s.pos.z - w.a.z * u
	return dx * w.dir.x + dz * w.dir.z, s.pos.y, dx * w.normal.x + dz * w.normal.z
end

return function(T)
	T.describe("Room.ShellDetail", function()
		T.it(
			"every template builds at low / med / high; counts grow with the level and stay in budget",
			function()
				local lines = {}
				for _, id in IDS do
					local n = {}
					for i, d in { "low", "med", "high" } do
						local specs = shell(id, d)
						n[i] = #specs
					end
					local small = ShellDetail.small(
						geo(id),
						ShellDetail.style(F.templates[id]),
						F.room(id),
						F.catalog,
						F.limits,
						"high"
					)
					assert(n[1] <= n[2] and n[2] <= n[3], `{id}: counts {n[1]} {n[2]} {n[3]}`)
					assert(n[1] >= 10, `{id}: low detail too thin ({n[1]})`)
					assert(
						n[1] <= 220 and n[2] <= 500 and n[3] <= 900,
						`{id}: over budget {n[1]}/{n[2]}/{n[3]}`
					)
					table.insert(
						lines,
						string.format(
							"%-17s low %3d  med %3d  high %3d  (+%d small)",
							id,
							n[1],
							n[2],
							n[3],
							#small
						)
					)
				end
				print("    [shell detail] parts per template (M size):")
				for _, l in lines do
					print("      " .. l)
				end
			end
		)

		T.it("uses only real Enum.Material names, finite positions and orthonormal axes", function()
			for _, name in ShellDetail.MATERIALS do
				assert(REAL[name], "not an Enum.Material: " .. name)
			end
			for _, id in IDS do
				local all = shell(id, "high")
				for _, s in
					ShellDetail.small(
						geo(id),
						ShellDetail.style(F.templates[id]),
						F.room(id),
						F.catalog,
						F.limits,
						"high"
					)
				do
					table.insert(all, s)
				end
				for _, s in all do
					assert(REAL[s.material], `{id}: {s.name} material {s.material}`)
					assert(
						table.find(ShellDetail.MATERIALS, s.material),
						`{id}: {s.material} missing from MATERIALS`
					)
					assert(string.match(s.color, "^#%x%x%x%x%x%x$"), `{id}: colour {s.color}`)
					for _, c in { s.pos.x, s.pos.y, s.pos.z, s.size.x, s.size.y, s.size.z } do
						assert(c == c and math.abs(c) < 1e4, `{id}: {s.name} non-finite`)
					end
					local x, y = s.xAxis, s.yAxis
					local lx = math.sqrt(x.x ^ 2 + x.y ^ 2 + x.z ^ 2)
					local ly = math.sqrt(y.x ^ 2 + y.y ^ 2 + y.z ^ 2)
					local dot = x.x * y.x + x.y * y.y + x.z * y.z
					assert(
						math.abs(lx - 1) < 1e-6 and math.abs(ly - 1) < 1e-6 and math.abs(dot) < 1e-6,
						`{id}: {s.name} axes`
					)
					assert(s.lod >= 1 and s.lod <= 3, `{id}: lod`)
				end
			end
		end)

		T.it(
			"doors: a leaf in the opening inside the wall, casing on the room side, styled per template",
			function()
				local t = F.limits.wallThicknessStuds
				local u = F.limits.gridUnitStuds
				for _, id in IDS do
					local g = geo(id)
					local specs = shell(id, "high")
					local leaves = named(specs, "WallDoor")
					local style = ShellDetail.style(F.templates[id])
					local halfWall = g.halfWall ~= nil
					if style.door == "none" or halfWall then
						local real = 0
						for _, s in leaves do
							if s.name == "WallDoor" then
								real += 1
							end
						end
						T.expect(real).toBe(0)
					else
						assert(#leaves > 0, id .. " has no door leaf")
						for _, w in g.walls do
							for _, o in w.openings do
								if o.kind == "door" then
									for _, s in leaves do
										if s.wallIndex == w.index and s.name == "WallDoor" then
											local a, _, z = inWall(g, s)
											assert(
												a > o.offset * u - 0.01
													and a < (o.offset + o.width) * u + 0.01,
												`{id}: leaf off the opening`
											)
											assert(z < 0 and z > -t, `{id}: leaf not inside the wall ({z})`)
										end
									end
								end
							end
						end
					end
					assert(#named(specs, "WallCasing") >= 2, id .. " casing")
				end
				-- per-style features
				T.expect(#named(shell("castle_hall", "med"), "WallDoorStrap") > 0).toBe(true)
				T.expect(#named(shell("greenhouse", "low"), "WallDoorGlass")).toBe(1)
				T.expect(#named(shell("beach_hut", "med"), "WallDoorSlat")).toBe(9)
				T.expect(#named(shell("beach_hut", "low"), "WallDoorSlat")).toBe(0)
				local hatch = named(shell("spaceship_cabin", "low"), "WallDoor")
				T.expect(hatch[1].material).toBe("DiamondPlate")
				T.expect(#named(shell("square_small", "high"), "WallDoorHinge")).toBe(3)
				T.expect(#named(shell("square_small", "med"), "WallDoorHinge")).toBe(0)
			end
		)

		T.it("wall caps cover every wall top; the exterior sits outside the wall", function()
			local t = F.limits.wallThicknessStuds
			for _, id in IDS do
				local g = geo(id)
				local specs = shell(id, "med")
				local capped: { [number]: boolean } = {}
				for _, s in named(specs, "WallCap") do
					capped[s.wallIndex] = true
				end
				for _, w in g.walls do
					assert(capped[w.index], `{id}: wall {w.index} has no cap`)
				end
				for _, s in named(specs, "WallExterior") do
					local _, _, z = inWall(g, s)
					assert(z < -t, `{id}: exterior inside the wall`)
				end
			end
			-- materials follow the template's exterior
			T.expect(named(shell("castle_hall", "low"), "WallExterior")[1].material).toBe("Cobblestone")
			T.expect(named(shell("spaceship_cabin", "low"), "WallExterior")[1].material).toBe("Metal")
			T.expect(#named(shell("greenhouse", "med"), "WallMullion") > 4).toBe(true)
		end)

		T.it("exterior cladding leaves every opening clear", function()
			local u = F.limits.gridUnitStuds
			for _, id in IDS do
				local g = geo(id)
				for _, s in named(shell(id, "high"), "WallExterior") do
					local w = g.walls[s.wallIndex]
					local a, y = inWall(g, s)
					for _, o in w.openings do
						local insideX = math.abs(a - (o.offset + o.width / 2) * u)
							< (o.width * u - s.size.x) / 2 - 0.01
						local insideY = y > o.sill * u + 0.01 and y < (o.sill + o.height) * u - 0.01
						assert(not (insideX and insideY), `{id}: cladding over an opening on wall {w.index}`)
					end
				end
			end
		end)

		T.it(
			"ceiling detail: castle coffers, attic rafters, dome ribs, beams below the ceiling, none open-air",
			function()
				local u = F.limits.gridUnitStuds
				local castle = named(shell("castle_hall", "med"), "Ceiling")
				T.expect(#castle > 40).toBe(true)
				T.expect(#named(shell("attic_slanted", "low"), "Ceiling") >= 3).toBe(true)
				T.expect(#named(shell("round_tower", "med"), "Ceiling") > 0).toBe(true)
				T.expect(#named(shell("round_tower", "low"), "Ceiling")).toBe(0) -- dome ribs are med+
				T.expect(#named(shell("rooftop_terrace", "high"), "Ceiling")).toBe(0)
				T.expect(#named(shell("square_small", "high"), "Ceiling")).toBe(0)
				for _, id in
					{
						"castle_hall",
						"attic_slanted",
						"basement_den",
						"spaceship_cabin",
						"greenhouse",
						"beach_hut",
						"loft_mezzanine",
					}
				do
					local g = geo(id)
					for _, s in named(shell(id, "high"), "Ceiling") do
						local h = Geometry.ceilingHeightAt(g, s.pos.x / u, s.pos.z / u) * u
						assert(s.pos.y < h + 0.05, `{id}: beam above the ceiling ({s.pos.y} > {h})`)
						assert(s.pos.y > h - 2, `{id}: beam far below the ceiling`)
					end
				end
			end
		)

		T.it("stairs get nosing per step, raised levels get edging", function()
			local g = geo("split_level")
			local st = g.stairs[1]
			local steps = math.ceil((st.to - st.from) * F.limits.gridUnitStuds)
			T.expect(#named(shell("split_level", "med"), "StairNosing")).toBe(steps)
			T.expect(#named(shell("split_level", "low"), "StairNosing")).toBe(0)
			T.expect(#named(shell("split_level", "low"), "LevelEdge") >= 1).toBe(true)
			T.expect(#named(shell("library_tower", "med"), "LevelFascia") >= 4).toBe(true)
			T.expect(#named(shell("split_level", "high"), "StairRunner")).toBe(steps)
		end)

		T.it(
			"small details: switch beside the door, outlets, a radiator under a window; off at density 0",
			function()
				local id = "square_small"
				local g = geo(id)
				local style = ShellDetail.style(F.templates[id])
				local small = ShellDetail.small(g, style, F.room(id), F.catalog, F.limits, "med")
				local switch = named(small, "WallSwitch")
				T.expect(#switch).toBe(1)
				T.expect(switch[1].wallIndex).toBe(1) -- the door wall
				T.expect(#named(small, "WallOutlet") >= 3).toBe(true)
				T.expect(#named(small, "WallRadiator") >= 1).toBe(true)
				local off = table.clone(F.limits)
				off.shellDetail = { density = 0 }
				T.expect(#ShellDetail.small(g, style, F.room(id), F.catalog, off, "high")).toBe(0)
				T.expect(
					#named(
							ShellDetail.small(
								geo("spaceship_cabin"),
								ShellDetail.style(F.templates.spaceship_cabin),
								F.room("spaceship_cabin"),
								F.catalog,
								F.limits,
								"med"
							),
							"WallVent"
						) >= 1
				).toBe(true)
			end
		)

		T.it("small details yield to wall items, floor items and the door zone", function()
			local id = "square_small"
			local g = geo(id)
			local style = ShellDetail.style(F.templates[id])
			local u = F.limits.gridUnitStuds
			local room = F.room(id)
			local before = ShellDetail.small(g, style, room, F.catalog, F.limits, "med")
			local sw = named(before, "WallSwitch")[1]
			local a = inWall(g, sw)
			-- hang a frame over the switch: it moves to the other side of the door (or goes)
			local deps = { catalog = F.catalog, template = F.templates[id], limits = F.limits }
			local ok = Commands.place(
				F.req("frame", 0, 0, {
					surface = "wall",
					wallIndex = 1,
					cell = { x = math.floor(a / u) - 1, y = math.floor(sw.pos.y / u) - 2, z = 0 },
				}),
				deps
			).apply(room)
			T.expect(ok).toBe(true)
			local after = ShellDetail.small(g, style, room, F.catalog, F.limits, "med")
			for _, s in named(after, "WallSwitch") do
				local a2 = inWall(g, s)
				T.expect(math.abs(a2 - a) > 1).toBe(true)
			end
			-- no small detail ever lands on a wall item, an opening, or the door zone
			for _, s in after do
				if s.wallIndex then
					local w = g.walls[s.wallIndex]
					local along, y = inWall(g, s)
					for _, o in w.openings do
						local inX = along > o.offset * u and along < (o.offset + o.width) * u
						local inY = y > o.sill * u and y < (o.sill + o.height) * u
						assert(not (inX and inY), "detail on an opening")
					end
				end
			end
			-- a crate under the window removes / moves the radiator
			local rad = named(after, "WallRadiator")[1]
			local cell = { x = math.floor(rad.pos.x / u) - 2, z = math.floor(rad.pos.z / u) - 2 }
			local placed = Commands.place(F.req("crate", cell.x, cell.z), deps).apply(room)
			if placed then
				local again = ShellDetail.small(g, style, room, F.catalog, F.limits, "med")
				for _, s in named(again, "WallRadiator") do
					local sh = Validate.shapeOf(room.items[room.nextUid - 1], F.items.crate, F.limits)
					local rx, rz = s.pos.x / u, s.pos.z / u
					assert(
						not Grid.shapesOverlap(
							sh,
							{ cx = rx, cz = rz, ax = 1, az = 0, hw = s.size.x / 2 / u, hd = 0.2 }
						),
						"radiator in a crate"
					)
				end
			end
			for _, s in named(after, "WallRadiator") do
				for _, z in Validate.doorZones(g, F.limits) do
					local sh = { cx = s.pos.x / u, cz = s.pos.z / u, ax = 1, az = 0, hw = 0.1, hd = 0.1 }
					T.expect(Grid.shapesOverlap(sh, z)).toBe(false)
				end
			end
		end)

		T.it("ceiling roses: one at med, two at high, none at low; levels parse", function()
			T.expect(#ShellDetail.ceilingRose(2, "low")).toBe(0)
			T.expect(#ShellDetail.ceilingRose(2, "med")).toBe(1)
			T.expect(#ShellDetail.ceilingRose(2, "high")).toBe(2)
			T.expect(ShellDetail.ceilingRose(2, "med")[1].shape).toBe("cylinder")
			T.expect(ShellDetail.levelOf("medium")).toBe(2)
			T.expect(ShellDetail.levelOf(nil)).toBe(2)
			T.expect(ShellDetail.style({ shell = { door = "hatch", bogus = "x" } }).door).toBe("hatch")
			T.expect((ShellDetail.style({}) :: any).bogus).toBe(nil)
		end)

		T.it("the Room Renderer passes the static Roblox API scan", function()
			local StaticApi = require("../../stubs/StaticApi")
			local findings = StaticApi.scan("src/shared/Room")
			for _, f in StaticApi.scan("src/server/services") do
				if string.find(f.file, "Room.luau", 1, true) then
					table.insert(findings, f)
				end
			end
			for _, f in findings do
				print(`    {f.file}:{f.line} {f.kind} {f.msg}`)
			end
			T.expect(#findings).toBe(0)
		end)
	end)
end
