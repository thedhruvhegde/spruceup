--!strict
local Canvas = require("../../../src/shared/Decor/Canvas")
local Guard = require("../../../src/shared/Guard")
local Ext = require("../../../src/shared/Remotes/Ext/Decor")
local Config = require("../../../src/shared/Config")
local F = require("./Wave2Fixtures")

local SETS = {
	"cozy",
	"fantasy",
	"space",
	"ocean",
	"spooky_cute",
	"food",
	"nature",
	"holiday",
	"shapes",
	"letters",
	"digits",
}

return function(T)
	T.describe("Decor stamps (wave 2)", function()
		T.it("60+ stamps, every one loads and fits a 32 canvas, ids match files", function()
			local defs = Config.stamps()
			local stamps, errors = Canvas.loadStamps(defs, 32, 16)
			T.expect(#errors).toBe(0)
			local n = 0
			for id, s in stamps do
				n += 1
				assert(defs[id].id == id, id)
				assert(s.w <= 32 and s.h <= 32, id .. " too big")
				assert(type(defs[id].name) == "string" and #defs[id].name > 0, id .. " needs a name")
				local g = Canvas.new(32)
				assert(Canvas.stamp(g, s, 16, 16, { paletteSize = 16 }))
				local g64 = Canvas.new(64)
				assert(Canvas.stamp(g64, s, 40, 40, { paletteSize = 16 }))
			end
			assert(n >= 60, "need 60+ stamps, got " .. n)
		end)

		T.it("themed sets, A-Z and 0-9 are all present", function()
			local defs = Config.stamps()
			local bySet: { [string]: number } = {}
			for _, d in defs do
				assert(type(d.set) == "string", d.id .. " has no set")
				bySet[d.set] = (bySet[d.set] or 0) + 1
			end
			for _, s in SETS do
				assert((bySet[s] or 0) >= 4, "set " .. s .. " too small")
			end
			for c = string.byte("a"), string.byte("z") do
				assert(defs["letter_" .. string.char(c)], "missing letter " .. string.char(c))
			end
			for d = 0, 9 do
				assert(defs["digit_" .. d], "missing digit " .. d)
			end
		end)
	end)

	T.describe("Remotes/Ext/Decor (wave 2)", function()
		local fixtures: { [string]: any } = {
			CanvasBatch = {
				wallIndex = 1,
				size = 64,
				palette = "ocean_deep",
				ops = {
					{ op = "paint", pixels = { { 63, 0, 3 } } },
					{ op = "runs", runs = { { 0, 5, 64, 0 } } },
					{ op = "fill", at = { 1, 1 }, paletteIndex = 2 },
					{ op = "stamp", at = { 30, 30 }, stampId = "heart" },
					{ op = "clear" },
				},
			},
			CanvasSetPalette = { wallIndex = 2, palette = "candy_pop" },
			SetWallFinish2 = {
				wallIndex = 1,
				scope = "all",
				finish = {
					pattern = "scallop",
					treatment = "split",
					splitHeight = 0.4,
					secondColor = "#112233",
					stencil = "",
				},
			},
			SetFloorFinish2 = {
				finish = {
					pattern = "polka",
					border = { enabled = true, color = "#123456", width = 1, inset = 1 },
				},
			},
			SetLightFx = { uid = 4, anim = "chase", animSpeed = 1.5 },
			SetWindowFinish = {
				slot = 2,
				finish = {
					style = "bay",
					glass = "stained",
					frameColor = "#FFFFFF",
					tint = "#AA3366",
					treatment = "curtains",
					treatmentColor = "#EEDDCC",
				},
			},
			SetSlotPattern = {
				uid = 7,
				slot = "cushion",
				pattern = "stripes",
				color = "#112233",
				scale = 1.5,
			},
		}

		T.it("every remote has a schema, a rate limit and build phases; fixtures pass", function()
			for name, def in Ext do
				assert(def.direction == "ClientToServer" and type(def.schema) == "function", name)
				assert(def.rate and def.rate.capacity > 0 and def.rate.refillPerSecond > 0, name .. " rate")
				assert(def.phases and table.find(def.phases, "Build"), name .. " phases")
				local fx = assert(fixtures[name], "no fixture for " .. name)
				local ok, err = Guard.validate(def.schema, fx)
				assert(ok, name .. ": " .. tostring(err))
			end
		end)

		T.it("schemas reject out-of-range, unknown and oversized payloads", function()
			local bad: { { any } } = {
				{ "CanvasBatch", { wallIndex = 1, ops = { { op = "paint", pixels = { { 64, 0, 1 } } } } } },
				{ "CanvasBatch", { wallIndex = 1, ops = { { op = "runs", runs = { { 0, 0, 65, 1 } } } } } },
				{ "CanvasBatch", { wallIndex = 1, ops = { { op = "nuke" } } } },
				{ "CanvasBatch", { wallIndex = 1, ops = { { op = "clear", coins = 5 } } } },
				{ "CanvasBatch", { wallIndex = 1, ops = {}, size = 128 } },
				{ "CanvasSetPalette", { wallIndex = 1, palette = "Bad Id" } },
				{ "SetWallFinish2", { wallIndex = 1, finish = { pattern = "zebra" } } },
				{ "SetWallFinish2", { wallIndex = 1, finish = { paint = "#12345" } } },
				{ "SetFloorFinish2", { finish = { border = { color = "#123456" } } } },
				{ "SetLightFx", { uid = 1, anim = "strobe" } },
				{ "SetLightFx", { uid = 1, anim = "pulse", animSpeed = 10 } },
			}
			for _, case in bad do
				local ok = Guard.validate(Ext[case[1]].schema, case[2])
				assert(not ok, case[1] .. " accepted a bad payload")
			end
			local ops = {}
			for _ = 1, 33 do
				table.insert(ops, { op = "clear" })
			end
			assert(not Guard.validate(Ext.CanvasBatch.schema, { wallIndex = 1, ops = ops }), "33 ops")
		end)

		T.it("schema enums mirror data/decor.json", function()
			local walls = Ext.SetWallFinish2.schema
			for _, p in F.decor.finishes.wall2.patterns do
				assert(Guard.validate(walls, { wallIndex = 1, finish = { pattern = p } }), p)
			end
			for _, p in F.decor.finishes.floor2.patterns do
				assert(Guard.validate(Ext.SetFloorFinish2.schema, { finish = { pattern = p } }), p)
			end
			for _, a in F.decor.lighting.fx.anims do
				assert(Guard.validate(Ext.SetLightFx.schema, { uid = 1, anim = a }), a)
			end
			T.expect(F.decor.canvas.batch.maxOps).toBe(32)
			T.expect(F.decor.canvas.batch.maxPixelsPerOp).toBe(256)
			T.expect(F.decor.canvas.batch.maxRunsPerOp).toBe(128)
			T.expect(F.decor.canvas.sizes[#F.decor.canvas.sizes]).toBe(64)
		end)
	end)
end
