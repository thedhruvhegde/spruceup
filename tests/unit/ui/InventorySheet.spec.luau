--!strict
-- Inventory sheet geometry: the grid always shows two full rows (snapshot bug:
-- 88 / 108 px of grid for 112 / 136 px cards).
local Sheet = require("../../../src/shared/UI/Inventory/Sheet")
local Layout = require("../../../src/shared/UI/Layout")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ui = serde.decode("json", fs.readFile("data/ui.json"))
local cfg = ui.inventory.sheet
local HEADER = ui.layout.paletteCollapsedHeight + 8 -- palette header + body inset

local function twoRows(f: any): boolean
	return f.rows >= cfg.minRows and Sheet.gridFor(cfg, cfg.minRows, f.tile) <= f.gridH
end

return function(T)
	T.describe("Inventory.Sheet", function()
		T.it("portrait 390x844 half snap shows two full rows", function()
			local bp = Layout.breakpoint(ui.layout, ui.tapTarget, 390, 844)
			local half = Sheet.halfHeight(844, bp.paletteSize, HEADER, cfg)
			T.expect(half <= 844 * cfg.maxHalfFraction).toBe(true)
			local f = Sheet.fit(390 - 32, half - HEADER, cfg)
			T.expect(f.compact).toBe(false)
			T.expect(twoRows(f)).toBe(true)
			T.expect(f.tile >= ui.minTapTarget).toBe(true)
		end)
		T.it("portrait 360x640 half snap shows two full rows", function()
			local bp = Layout.breakpoint(ui.layout, ui.tapTarget, 360, 640)
			local half = Sheet.halfHeight(640, bp.paletteSize, HEADER, cfg)
			local f = Sheet.fit(360 - 32, half - HEADER, cfg)
			T.expect(twoRows(f)).toBe(true)
		end)
		T.it("landscape 844x390 side panel goes compact and still shows two rows", function()
			local bp = Layout.breakpoint(ui.layout, ui.tapTarget, 844, 390)
			local panelH = 390 - (ui.layout.hudTopHeight + cfg.sideTop) - 8
			local f = Sheet.fit(bp.paletteSize - 32, panelH - HEADER, cfg)
			T.expect(f.compact).toBe(true)
			T.expect(twoRows(f)).toBe(true)
		end)
		T.it("roomy sheets use bigger tiles but never above maxTile", function()
			local f = Sheet.fit(800, 900, cfg)
			T.expect(f.compact).toBe(false)
			T.expect(f.tile).toBe(cfg.maxTile)
			T.expect(f.cols >= 6).toBe(true)
		end)
		T.it("tiles never drop below the tap target", function()
			local f = Sheet.fit(300, 60, cfg)
			T.expect(f.tile >= ui.minTapTarget).toBe(true)
			T.expect(f.rows).toBe(0)
		end)
		T.it("extra rows (folders, chips) switch to compact rather than lose a row", function()
			local a = Sheet.fit(360, 300, cfg, 0)
			local b = Sheet.fit(360, 300, cfg, 46)
			T.expect(a.compact).toBe(false)
			T.expect(b.compact).toBe(true)
			T.expect(twoRows(a)).toBe(true)
			T.expect(twoRows(b)).toBe(true)
		end)
		T.it("narrow sheets keep at least two columns", function()
			local f = Sheet.fit(130, 600, cfg)
			T.expect(f.cols >= 2).toBe(true)
		end)
		T.it("half height respects the old half and the screen cap", function()
			T.expect(Sheet.halfHeight(2000, 900, HEADER, cfg)).toBe(900)
			T.expect(Sheet.halfHeight(500, 100, HEADER, cfg) <= 250).toBe(true)
		end)
	end)
end
