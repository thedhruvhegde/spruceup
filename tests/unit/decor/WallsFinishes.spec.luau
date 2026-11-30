--!strict
local Walls = require("../../../src/shared/Decor/Walls")
local Finishes = require("../../../src/shared/Decor/Finishes")
local Config = require("../../../src/shared/Config")

local L_SHAPE = {
	id = "l_test",
	sizes = { M = 1 },
	floorPolygon = { { 0, 0 }, { 40, 0 }, { 40, 20 }, { 20, 20 }, { 20, 40 }, { 0, 40 } },
	wallHeight = 24,
	slots = { { kind = "window", wallIndex = 2, offset = 4, width = 12, height = 8, sill = 8 } },
}

return function(T)
	Config.setSource(nil)
	local decor = Config.get("decor")
	local limits = Config.get("limits")

	T.describe("Decor.Walls", function()
		T.it("derives inward normals and left-to-right spans for every template", function()
			local templates = Config.templates()
			templates.l_test = L_SHAPE
			for id, tpl in templates do
				for size in tpl.sizes do
					local geo = Walls.fromTemplate(tpl, size, nil)
					T.expect(#geo.walls).toBe(#tpl.floorPolygon)
					for _, w in geo.walls do
						local mx, mz = (w.a[1] + w.b[1]) / 2, (w.a[2] + w.b[2]) / 2
						assert(
							Walls.pointInPolygon(geo.polygon, mx + w.normal[1] * 0.1, mz + w.normal[2] * 0.1),
							id .. " normal"
						)
						local dx, dz = w.b[1] - w.a[1], w.b[2] - w.a[2]
						assert(dx * w.normal[2] + dz * -w.normal[1] > 0, id .. " a->b is not viewer-right")
						for _, o in w.openings do
							assert(
								o.along >= 0 and o.along + o.width <= w.length + 1e-6,
								id .. " opening off wall"
							)
						end
					end
				end
			end
		end)

		T.it("panelRects tile the wall minus openings", function()
			local geo = Walls.fromTemplate(L_SHAPE, "M", nil)
			local w = geo.walls[2]
			T.expect(#w.openings).toBe(1)
			local rects = Walls.panelRects(w.length, w.height, w.openings)
			local area = 0
			for _, r in rects do
				area += (r.x1 - r.x0) * (r.y1 - r.y0)
				for _, o in w.openings do
					local orc = Walls.openingRect(o)
					assert(
						not (r.x0 < orc.x1 and orc.x0 < r.x1 and r.y0 < orc.y1 and orc.y0 < r.y1),
						"panel over opening"
					)
				end
			end
			T.expect(area).toBe(w.length * w.height - 12 * 8)
			T.expect(#Walls.panelRects(40, 24, {})).toBe(1)
		end)

		T.it("fits a canvas clear of doors and windows, or reports no space", function()
			local tpl = Config.templates().square_small
			for size in tpl.sizes do
				local geo = Walls.fromTemplate(tpl, size, nil)
				for _, w in geo.walls do
					local origin, scale =
						Walls.fitCanvas(w, limits.canvasScales, 32, limits.gridUnitStuds, decor.canvas)
					assert(origin and scale, "no fit on wall " .. w.index)
					local r = Walls.canvasRect(origin, scale, 32, limits.gridUnitStuds)
					assert(Walls.rectFits(w, r, decor.canvas.minUpGrid), "fit result invalid")
				end
			end
			local tiny = {
				index = 1,
				a = { 0, 0 },
				b = { 6, 0 },
				length = 6,
				height = 6,
				normal = { 0, 1 },
				flipped = false,
				openings = {},
			}
			T.expect((Walls.fitCanvas(tiny, limits.canvasScales, 32, limits.gridUnitStuds, decor.canvas)))
				.toBe(nil)
		end)

		T.it("resolve prefers Room/Geometry and agrees with the template fallback", function()
			local tpl = Config.templates().square_small
			local room = { templateId = "square_small", size = "M", tweaks = {} }
			local geo = assert(Walls.resolve(room, nil, Config.templates(), limits))
			local fallback = Walls.fromTemplate(tpl, "M", nil)
			T.expect(#geo.walls).toBe(#fallback.walls)
			for i, w in geo.walls do
				T.expect(w.length).toBe(fallback.walls[i].length)
				T.expect(#w.openings).toBe(#fallback.walls[i].openings)
				local dx, dz = w.b[1] - w.a[1], w.b[2] - w.a[2]
				assert(dx * w.normal[2] + dz * -w.normal[1] > 0, "resolved a->b is not viewer-right")
			end
			-- already-converted geometry passes through untouched
			T.expect(Walls.resolve(room, geo, Config.templates(), limits)).toBe(geo)
			T.expect(Walls.resolve({ templateId = "nope", size = "M" }, nil, Config.templates(), limits))
				.toBe(nil)
		end)

		T.it("scanSpans handles concave polygons", function()
			local spans = Walls.scanSpans(L_SHAPE.floorPolygon, 10)
			T.expect(#spans).toBe(1)
			T.expect(spans[1][2]).toBe(40)
			local upper = Walls.scanSpans(L_SHAPE.floorPolygon, 30)
			T.expect(upper[1][2]).toBe(20)
		end)
	end)

	T.describe("Decor.Finishes", function()
		local cfg = decor.finishes
		T.it("defaults validate and are fresh copies", function()
			local w = Finishes.defaultWall(cfg)
			assert(Finishes.validateWall(w))
			w.paint = "#000000"
			T.expect(Finishes.defaultWall(cfg).paint ~= "#000000").toBe(true)
			assert(Finishes.validateFloor(Finishes.defaultFloor(cfg), cfg))
			assert(Finishes.validateAmbient(Finishes.defaultAmbient(cfg), limits))
			T.expect(Finishes.isTreated(Finishes.defaultWall(cfg), Finishes.defaultWall(cfg))).toBe(false)
			T.expect(Finishes.isTreated(w, Finishes.defaultWall(cfg))).toBe(true)
		end)

		T.it("rejects bad finishes and coerces floor materials", function()
			local w = Finishes.defaultWall(cfg)
			w.patternScale = 3
			T.expect((Finishes.validateWall(w))).toBe(nil)
			local f = Finishes.defaultFloor(cfg)
			f.style = "carpet"
			local norm = assert(Finishes.validateFloor(f, cfg))
			T.expect(norm.material.material).toBe("fabric")
			T.expect(norm.material.wood).toBe(nil)
			T.expect(
				(
					Finishes.validateFloor(
						{ style = "lava", color = "#000000", material = { material = "wood" } },
						cfg
					)
				)
			).toBe(nil)
			local a = assert(Finishes.validateAmbient({ timeOfDay = 2, preset = "cozy" }, limits))
			T.expect(a.timeOfDay).toBe(6)
		end)

		T.it("recent colours are deduped, most-recent-first and capped", function()
			local list: { string } = {}
			for i = 1, 20 do
				list = Finishes.pushRecent(list, string.format("#0000%02X", i), cfg.recentCap)
			end
			T.expect(#list).toBe(12)
			T.expect(list[1]).toBe("#000014")
			list = Finishes.pushRecent(list, "#00000f", cfg.recentCap)
			T.expect(list[1]).toBe("#00000F")
			T.expect(#list).toBe(12)
			local seen = {}
			for _, h in list do
				assert(not seen[h], "duplicate")
				seen[h] = true
			end
			T.expect(#Finishes.pushRecent(list, "nope", cfg.recentCap)).toBe(12)
			assert(#Finishes.palettes(cfg) >= 6, "WallsFinishes:169")
		end)
	end)
end
