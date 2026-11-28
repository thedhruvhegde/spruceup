--!strict
-- Wave 4: richer surfaces (floors, walls, trim, wallpaper motifs, lamp dressing),
-- LOD part budgets, and every Enum.Material name checked against the Roblox
-- reflection database (the same @lune/roblox source tests/stubs/StaticApi uses).
local roblox = require("@lune/roblox")
local fs = require("@lune/fs")
local Detail = require("../../../src/shared/Decor/Detail")
local LightDress = require("../../../src/shared/Decor/LightDress")
local WallSpec = require("../../../src/shared/Decor/WallSpec")
local Walls = require("../../../src/shared/Decor/Walls")
local Finishes = require("../../../src/shared/Decor/Finishes")
local Config = require("../../../src/shared/Config")
local F = require("./Wave2Fixtures")

local rc = F.decor.render
local DETAILS = { "low", "med", "high" }
local STYLES = { "planks", "herringbone", "tiles", "carpet", "concrete", "stone" }

local function materialExists(name: string): boolean
	local ok, item = pcall(function()
		return (roblox.Enum :: any).Material[name]
	end)
	return ok and item ~= nil
end

local function floorFinish(style: string, material: string?): any
	local f = Finishes.defaultFloor(F.decor.finishes)
	f.style = style
	if material then
		f.material = { material = material }
	end
	return assert(Finishes.validateFloor(f, F.decor.finishes))
end

-- every template polygon at its smallest and largest size, in studs
local function polygons(): { { any } }
	local out = {}
	for id, t in Config.templates() do
		local sizes = {}
		for k in t.sizes do
			table.insert(sizes, k)
		end
		table.sort(sizes, function(a: string, b: string): boolean
			return t.sizes[a] < t.sizes[b]
		end)
		for _, size in { sizes[1], sizes[#sizes] } do
			local room = F.room(id)
			room.size = size
			local geo = assert(Walls.resolve(room, nil, Config.templates(), F.limits))
			local poly = {}
			for _, v in geo.polygon do
				table.insert(poly, { v[1] * F.limits.gridUnitStuds, v[2] * F.limits.gridUnitStuds })
			end
			table.insert(out, { `{id}/{size}`, poly })
		end
	end
	return out
end

return function(T)
	T.describe("Decor surfaces (wave 4)", function()
		T.it("Detail maps low/med/high (and Visuals 'medium') and filters by lod", function()
			T.expect(Detail.level("low")).toBe(1)
			T.expect(Detail.level("medium")).toBe(2)
			T.expect(Detail.level(nil)).toBe(2)
			T.expect(Detail.level("high")).toBe(3)
			local parts = { { lod = 1 }, { lod = 2 }, { lod = 3 }, {} }
			T.expect(#Detail.filter(parts, "low")).toBe(2)
			T.expect(#Detail.filter(parts, "med")).toBe(3)
			T.expect(#Detail.filter(parts, "high")).toBe(4)
			T.expect(Detail.budget({ low = 1, med = 2, high = 3 }, "medium")).toBe(2)
		end)

		T.it("floor detail stays within the LOD part budget on every template and style", function()
			local checked = 0
			for _, entry in polygons() do
				local poly = entry[2]
				for _, style in STYLES do
					local prev = -1
					for _, d in DETAILS do
						local plan = WallSpec.floorDetail(floorFinish(style), poly, rc, d)
						local cap = Detail.budget(rc.lod.floorParts, d)
						assert(#plan.parts <= cap, `{entry[1]} {style} [{d}]: {#plan.parts} > {cap}`)
						if d == "low" then
							T.expect(#plan.parts).toBe(0)
						end
						assert(#plan.parts >= prev, `{entry[1]} {style}: less detail at {d}`)
						prev = #plan.parts
						for _, p in plan.parts do
							assert(p.sx > 0 and p.sz > 0, "empty floor part")
							assert(
								Walls.pointInPolygon(poly, p.cx, p.cz),
								`{entry[1]} {style}: part outside the room`
							)
						end
						checked += 1
					end
				end
			end
			print(`    [surfaces] {checked} floor plans checked`)
		end)

		T.it("planks: staggered seams and per-board tone; herringbone: real 2:1 blocks", function()
			local poly = { { 0, 0 }, { 20, 0 }, { 20, 12 }, { 0, 12 } }
			local planks = WallSpec.floorDetail(floorFinish("planks"), poly, rc, "high")
			assert(#planks.parts > 20, "too few boards")
			local tones: { [string]: boolean } = {}
			local seamsByRow: { [string]: { number } } = {}
			for _, p in planks.parts do
				T.expect(p.material).toBe("Wood")
				tones[p.color] = true
				local row = string.format("%.2f", p.cz)
				seamsByRow[row] = seamsByRow[row] or {}
				table.insert(seamsByRow[row], p.cx - p.sx / 2)
			end
			local nTones = 0
			for _ in tones do
				nTones += 1
			end
			assert(nTones >= 6, "boards are all one tone")
			-- the first seam of neighbouring rows must not line up
			local rows = {}
			for k, list in seamsByRow do
				table.sort(list)
				table.insert(rows, { tonumber(k) :: number, list[2] or list[1] })
			end
			table.sort(rows, function(a: any, b: any): boolean
				return a[1] < b[1]
			end)
			local aligned = 0
			for i = 2, #rows do
				if math.abs(rows[i][2] - rows[i - 1][2]) < 0.05 then
					aligned += 1
				end
			end
			assert(aligned < #rows / 3, "seams are not staggered")
			T.expect(planks.baseMaterial).toBe("WoodPlanks")
			local hb = WallSpec.floorDetail(floorFinish("herringbone"), poly, rc, "high")
			local h, v = 0, 0
			for _, p in hb.parts do
				if p.sx > p.sz * 1.5 then
					h += 1
				elseif p.sz > p.sx * 1.5 then
					v += 1
				end
			end
			assert(h > 5 and v > 5 and math.abs(h - v) <= math.max(h, v) * 0.3, `herringbone H {h} / V {v}`)
		end)

		T.it("tiles show grout, carpet gets a border, concrete gets panel joints", function()
			local poly = { { 0, 0 }, { 16, 0 }, { 16, 10 }, { 0, 10 } }
			local tiles = WallSpec.floorDetail(floorFinish("tiles", "tile"), poly, rc, "med")
			assert(#tiles.parts > 10, "no tiles")
			for _, p in tiles.parts do
				T.expect(p.material).toBe("CeramicTiles")
				assert(p.sx < rc.tileSize * 2 and p.sx <= (rc.tileSize * 2 - rc.groutWidth), "tiles touch")
			end
			T.expect(tiles.baseColor ~= floorFinish("tiles").color).toBe(true) -- grout colour
			local stone = WallSpec.floorDetail(floorFinish("stone", "stone"), poly, rc, "med")
			T.expect(stone.parts[1].material).toBe("Slate")
			local carpet = WallSpec.floorDetail(floorFinish("carpet"), poly, rc, "med")
			T.expect(carpet.baseMaterial).toBe("Carpet")
			T.expect(#carpet.parts).toBe(4)
			local concrete = WallSpec.floorDetail(floorFinish("concrete"), poly, rc, "med")
			T.expect(concrete.baseMaterial).toBe("Concrete")
			assert(#concrete.parts >= 4, "no panel joints")
			for _, p in concrete.parts do
				assert(math.min(p.sx, p.sz) <= rc.lod.jointStuds + 1e-6, "joints are thin")
			end
		end)

		T.it("walls: Plaster paint, real Brick for brick-print, Wood with seams for wood-panel", function()
			local wall = Finishes.defaultWall(F.decor.finishes)
			T.expect(WallSpec.wallMaterial(wall)).toBe("Plaster")
			local panel = { along = 0, bottom = 0, w = 10, h = 6 }
			wall.pattern = "brick_print"
			local brick = WallSpec.wall(wall, 10, 6, panel, rc, nil, "high")
			T.expect(brick.material).toBe("Brick")
			T.expect(#brick.shapes).toBe(0) -- the Brick texture is the brickwork
			wall.pattern = "wood_panel"
			local wood = WallSpec.wall(wall, 10, 6, panel, rc, nil, "high")
			T.expect(wood.material).toBe("Wood")
			assert(#wood.shapes >= 4, "no board seams")
		end)

		T.it("damask and floral get real motifs that grow with detail, within budget", function()
			for _, kind in { "floral", "damask" } do
				local wall = Finishes.defaultWall(F.decor.finishes)
				wall.pattern = kind
				local counts = {}
				for _, d in DETAILS do
					local shapes = WallSpec.pattern(
						kind,
						3,
						3,
						3,
						{ base = "#FFFFFF", pattern = "#AA3355", second = "#FFDD66" },
						1000,
						1,
						d
					)
					table.insert(counts, #shapes)
					local big =
						WallSpec.wall(wall, 60, 30, { along = 0, bottom = 0, w = 60, h = 30 }, rc, nil, d)
					assert(#big.shapes <= rc.wallPatternBudget, `{kind} [{d}] over budget`)
				end
				assert(counts[1] < counts[2] and counts[2] < counts[3], `{kind} motifs do not gain detail`)
				assert(counts[3] >= 6, kind .. " high motif too simple")
			end
		end)

		T.it("baseboard and crown are stepped profiles of 1 / 2 / 3 parts", function()
			for _, kind in { "baseboard", "crown" } do
				for i, d in DETAILS do
					local steps = WallSpec.trimProfile(kind, rc, d)
					T.expect(#steps).toBe(i)
					for _, st in steps do
						assert(st.y1 > st.y0 and st.depth > 0, kind .. " empty step")
					end
				end
			end
			local crown = WallSpec.trimProfile("crown", rc, "high")
			assert(crown[1].depth > crown[2].depth and crown[2].depth > crown[3].depth, "crown steps back")
			local base = WallSpec.trimProfile("baseboard", rc, "med")
			T.expect(base[2].y0).toBe(base[1].y1) -- the cap sits on the board
		end)

		T.it("wainscoting: raised panels with rails and stiles, bounded on long walls", function()
			local H = rc.wainscotHeight
			local low = WallSpec.wainscot(8, H, rc, "low")
			T.expect(#low).toBe(2)
			local roles: { [string]: number } = {}
			local high = WallSpec.wainscot(8, H, rc, "high")
			for _, p in high do
				roles[p.role] = (roles[p.role] or 0) + 1
				assert(
					p.x0 >= -1e-6 and p.x1 <= 8 + 1e-6 and p.y0 >= -1e-6 and p.y1 <= H + 1e-6,
					"outside panel"
				)
			end
			T.expect(roles.rail).toBe(2)
			assert(
				(roles.stile or 0) >= 3 and (roles.raised_panel or 0) == (roles.stile or 0) - 1,
				"stiles / panels"
			)
			for _, d in DETAILS do
				for _, W in { 1, 12, 80 } do
					local parts = WallSpec.wainscot(W, H, rc, d)
					local cap = Detail.budget(rc.lod.wainscotParts, d)
					assert(#parts <= cap, `wainscot {W} [{d}]: {#parts} > {cap}`)
				end
			end
		end)

		T.it("every template wall stays within the per-wall part bound at every LOD", function()
			local finish = Finishes.defaultWall(F.decor.finishes)
			finish.wainscoting, finish.baseboard, finish.crownMolding = true, true, true
			local gu = F.limits.gridUnitStuds
			local worst = { low = 0, med = 0, high = 0 }
			for id, t in Config.templates() do
				for size in t.sizes do
					local room = F.room(id)
					room.size = size
					local geo = assert(Walls.resolve(room, nil, Config.templates(), F.limits))
					for _, w in geo.walls do
						local panels = {}
						for _, r in Walls.panelRects(w.length, w.height, w.openings) do
							table.insert(panels, { (r.x1 - r.x0) * gu, (r.y1 - r.y0) * gu, r.y0 * gu })
						end
						for _, d in DETAILS do
							local used = WallSpec.wallDetail(panels, finish, rc, d)
							assert(Detail.level(used) <= Detail.level(d), "wallDetail raised the detail")
							local n = WallSpec.wallPartCount(panels, finish, rc, used)
							local cap = Detail.budget(rc.lod.wallParts, d)
							assert(n <= cap, `{id}/{size} wall {w.index} [{d}->{used}]: {n} parts > {cap}`)
							worst[d] = math.max(worst[d], n)
						end
					end
				end
			end
			print(`    [surfaces] worst wall parts low {worst.low} / med {worst.med} / high {worst.high}`)
		end)

		T.it("lamp dressing: rims + warm glow from med, filaments at high", function()
			local cfg = rc.lod.lightDress
			local lowD = LightDress.shade({ 1, 1, 1 }, true, "low", cfg)
			T.expect(LightDress.partCount(lowD)).toBe(0)
			local med = LightDress.shade({ 1.2, 1, 1 }, true, "med", cfg)
			T.expect(#med.rims).toBe(2)
			T.expect(med.rims[1].axis).toBe("x")
			assert(med.glow and med.glow.brightness > 0, "no glow")
			for _, r in med.rims do
				assert(math.abs(r.offset) + r.length / 2 <= 0.6 + 1e-6, "rim beyond the shade")
			end
			T.expect(LightDress.shade({ 1, 2, 1 }, false, "high", cfg).rims[1].axis).toBe("y")
			T.expect(LightDress.bulb({ 0.3, 0.3, 0.3 }, "low", cfg).glassy).toBe(false)
			T.expect(LightDress.bulb({ 0.3, 0.3, 0.3 }, "med", cfg).filament).toBe(nil)
			assert(LightDress.bulb({ 0.3, 0.3, 0.3 }, "high", cfg).filament, "no filament")
			local warm = LightDress.warm("#FFFFFF", cfg)
			assert(warm ~= "#FFFFFF" and string.match(warm, "^#%x%x%x%x%x%x$"), "glow not warm")
		end)

		T.it("every Enum.Material name Decor uses exists in the reflection database", function()
			local names: { [string]: string } = {}
			local poly = { { 0, 0 }, { 16, 0 }, { 16, 10 }, { 0, 10 } }
			for _, style in STYLES do
				for _, m in { "wood", "tile", "marble", "stone", "brick", "fabric", "plaster" } do
					local plan = WallSpec.floorDetail(floorFinish(style, m), poly, rc, "high")
					names[plan.baseMaterial] = "floor base " .. style
					for _, p in plan.parts do
						names[p.material] = "floor part " .. style
					end
					names[WallSpec.floorDetail(floorFinish(style, m), poly, rc, "low").baseMaterial] =
						"floor low"
				end
			end
			for _, p in { "plain", "brick_print", "wood_panel" } do
				local wall = Finishes.defaultWall(F.decor.finishes)
				wall.pattern = p
				names[WallSpec.wallMaterial(wall)] = "wall " .. p
			end
			for g, look in Config.get("materials").glass do
				names[look.enum] = "glass " .. g
			end
			-- string literals passed to enumMaterial(...) in the renderer
			local src = fs.readFile("src/shared/Decor/Render.luau")
			for lit in string.gmatch(src, 'enumMaterial%("([%w_]+)"') do
				names[lit] = "Render.luau literal"
			end
			for name, where in names do
				assert(materialExists(name), `Enum.Material.{name} does not exist ({where})`)
			end
			assert(not materialExists("NotAMaterial"), "reflection lookup is not discriminating")
		end)
	end)
end
