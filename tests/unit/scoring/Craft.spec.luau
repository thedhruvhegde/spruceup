--!strict
local Craft = require("../../../src/shared/Scoring/Craft")
local Config = require("../../../src/shared/Config")
local H = require("./helpers")

local F = H.Fixtures
local cfg = H.cfg()
local cat = F.standardCatalog()
local template = Config.templates().square_small

local function finished(): any
	local w = F.wall("#6A40A0")
	return F.room({
		{ itemId = "cozy_sofa", x = 4, z = 28 },
		{ itemId = "oak_table", x = 26, z = 28 },
		{ itemId = "wool_rug", x = 14, z = 14 },
		{ itemId = "candle_cluster", x = 2, z = 2 },
		{ itemId = "candelabra", x = 34, z = 2 },
		{ itemId = "chrome_lamp", x = 34, z = 34 },
		{ itemId = "bookshelf_tall", x = 2, z = 12 },
		{ itemId = "fern", x = 34, z = 18 },
		{ itemId = "painting", surface = "wall", wallIndex = 2, x = 10, y = 10 },
	}, { walls = { w, w, w, w }, floor = { style = "herringbone", color = "#7A5030" } })
end

return function(T)
	T.describe("Craft", function()
		T.it("an empty room scores 0 with 0 completeness", function()
			local b = Craft.compute(F.room({}), cat, template, cfg)
			T.expect(b.total).toBe(0)
			T.expect(b.completeness).toBe(0)
			T.expect(Craft.keepOnLeave(b, cfg)).toBe(false)
		end)
		T.it("a finished room passes every check", function()
			local b = Craft.compute(finished(), cat, template, cfg)
			for _, name in
				{
					"floorTreated",
					"wallsTreated",
					"focalPoint",
					"lighting",
					"function",
					"walkable",
					"overlapFree",
					"variety",
				}
			do
				if not b.checks[name] then
					error("check failed: " .. name)
				end
			end
			T.expect(b.total).toBe(100)
			T.expect(b.completeness > 0.5).toBe(true)
			T.expect(Craft.keepOnLeave(b, cfg)).toBe(true)
		end)
		T.it("blocking the door breaks the walkable path", function()
			local r = finished()
			local n = r.nextUid
			r.items[n] = {
				uid = n,
				itemId = "oak_table",
				surface = "floor",
				cell = { x = 16, y = 0, z = 0 },
				rotation = 0,
				colors = {},
				materials = {},
				placedAt = n,
			}
			local b = Craft.compute(r, cat, template, cfg)
			T.expect(b.checks.walkable).toBe(false)
		end)
		T.it("detects overlapping floor footprints but ignores rugs", function()
			local r =
				F.room({ { itemId = "oak_table", x = 10, z = 10 }, { itemId = "desk", x = 12, z = 12 } })
			T.expect(Craft.defaultOverlapCount(r, cat, cfg)).toBe(1)
			local r2 =
				F.room({ { itemId = "oak_table", x = 10, z = 10 }, { itemId = "wool_rug", x = 8, z = 8 } })
			T.expect(Craft.defaultOverlapCount(r2, cat, cfg)).toBe(0)
		end)
		T.it("uses an injected occupancy grid", function()
			local called = false
			local b = Craft.compute(finished(), cat, template, cfg, {
				occupancy = function(_room, _cat, _tpl): any
					called = true
					return {
						width = 1,
						depth = 1,
						free = function(_x: number, _z: number): boolean
							return false
						end,
						doors = { { 0, 0 } },
						centre = { 0, 0 },
					}
				end,
			})
			T.expect(called).toBe(true)
			T.expect(b.checks.walkable).toBe(false)
		end)
		T.it("unbalanced lighting fails the lighting check", function()
			local r = F.room({
				{ itemId = "ceiling_lamp", surface = "ceiling", x = 2, z = 2, brightness = 5 },
				{ itemId = "candle_cluster", x = 3, z = 3, brightness = 5 },
				{ itemId = "candelabra", x = 4, z = 4, brightness = 5 },
			})
			T.expect(Craft.compute(r, cat, template, cfg).checks.lighting).toBe(false)
		end)
		T.it("works for every launch template", function()
			for _, tpl in Config.templates() do
				local b = Craft.compute(finished(), cat, tpl, cfg)
				T.expect(b.total >= 0 and b.total <= 100).toBe(true)
			end
		end)
	end)
end
