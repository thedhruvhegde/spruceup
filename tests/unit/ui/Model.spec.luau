--!strict
local Recents = require("../../../src/shared/UI/Recents")
local PaletteModel = require("../../../src/shared/UI/PaletteModel")
local Color = require("../../../src/shared/UI/Color")

local items = {
	sofa = {
		id = "sofa",
		name = "Round Sofa",
		category = "seating",
		tags = { "seat" },
		themeTags = { cozy = 1 },
	},
	chair = { id = "chair", name = "Arm Chair", category = "seating", tags = { "seat" } },
	candle = {
		id = "candle",
		name = "Candle Cluster",
		category = "lighting",
		themeTags = { candlelight = 1 },
	},
}

return function(T)
	T.describe("UI.Recents", function()
		T.it("pushes to front, dedupes, caps", function()
			local l = Recents.push({ "a", "b", "c" }, "b", 3)
			T.expect(table.concat(l, "")).toBe("bac")
			l = Recents.push(l, "d", 3)
			T.expect(table.concat(l, "")).toBe("dba")
			local c = Recents.pushColor({ "#FFAA00" }, "#ffaa00", 4)
			T.expect(#c).toBe(1)
		end)
		T.it("toggles favourites with a cap", function()
			local l, ok = Recents.toggle({ "a" }, "b", 2)
			T.expect(ok).toBe(true)
			T.expect(#l).toBe(2)
			local l2, ok2 = Recents.toggle(l, "c", 2)
			T.expect(ok2).toBe(false)
			T.expect(#l2).toBe(2)
			local l3 = Recents.toggle(l2, "a", 2)
			T.expect(Recents.has(l3, "a")).toBe(false)
			T.expect(#Recents.filter({ "a", "zz" }, function(v)
				return v == "a"
			end)).toBe(1)
		end)
	end)
	T.describe("UI.PaletteModel", function()
		T.it("lists a category sorted by name", function()
			local l = PaletteModel.list(items, { tab = "seating", favorites = {}, recents = {} })
			T.expect(#l).toBe(2)
			T.expect(l[1].id).toBe("chair")
		end)
		T.it("searches across categories by name, tags and theme tags", function()
			T.expect(
				#PaletteModel.list(items, { tab = "seating", text = "candle", favorites = {}, recents = {} })
			)
				.toBe(1)
			T.expect(#PaletteModel.list(items, { tab = "beds", text = "seat", favorites = {}, recents = {} }))
				.toBe(2)
			T.expect(
				#PaletteModel.list(items, { tab = "beds", text = "COZY sofa", favorites = {}, recents = {} })
			)
				.toBe(1)
			T.expect(#PaletteModel.list(items, { tab = "beds", text = "  ", favorites = {}, recents = {} }))
				.toBe(0)
		end)
		T.it("uses an injected search", function()
			local l = PaletteModel.list(items, {
				tab = "seating",
				text = "x",
				favorites = {},
				recents = {},
				search = function()
					return { items.candle }
				end,
			})
			T.expect(l[1].id).toBe("candle")
		end)
		T.it("keeps favourites/recents order and skips unknown ids", function()
			local l = PaletteModel.list(
				items,
				{ tab = "recents", favorites = {}, recents = { "candle", "gone", "sofa" } }
			)
			T.expect(#l).toBe(2)
			T.expect(l[1].id).toBe("candle")
			T.expect(#PaletteModel.list(items, { tab = "favorites", favorites = { "chair" }, recents = {} }))
				.toBe(1)
		end)
		T.it("counts and initials", function()
			T.expect(PaletteModel.counts(items).seating).toBe(2)
			T.expect(PaletteModel.initials("Round Sofa Deluxe")).toBe("RS")
			T.expect(PaletteModel.initials("")).toBe("")
		end)
	end)
	T.describe("UI.Color", function()
		T.it("parses and formats hex", function()
			local r, g, b = Color.toRGB("#FF8000")
			T.expect(r).toBe(255)
			T.expect(g).toBe(128)
			T.expect(b).toBe(0)
			T.expect(Color.fromRGB(255, 128.4, -3)).toBe("#FF8000")
			T.expect(Color.isHex("#12345G")).toBe(false)
			T.expect(Color.lerp("#000000", "#FFFFFF", 0.5)).toBe("#808080")
		end)
		T.it("picks readable ink", function()
			T.expect(Color.inkOn("#FFFFFF", "#3B2F27", "#FFFFFF")).toBe("#3B2F27")
			T.expect(Color.inkOn("#1A1A1A", "#3B2F27", "#FFFFFF")).toBe("#FFFFFF")
			T.expect(Color.contrast("#000000", "#FFFFFF") > 20).toBe(true)
		end)
		T.it("maps warm/cool through white and back", function()
			T.expect(Color.temperature(0.5, "#FFB46B", "#BFD9FF")).toBe("#FFFFFF")
			T.expect(Color.temperature(0, "#FFB46B", "#BFD9FF")).toBe("#FFB46B")
			T.expect(Color.temperatureOf("#FFB46B") < 0.5).toBe(true)
			T.expect(Color.temperatureOf("#BFD9FF") > 0.5).toBe(true)
		end)
	end)
end
