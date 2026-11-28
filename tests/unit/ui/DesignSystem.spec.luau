--!strict
-- Wave 4 design system: one icon style (no emoji anywhere in the UI),
-- the icon registry, spacing/type/radius tokens, and text stress fixtures.
local Stress = require("../../../src/shared/UI/Stress")
local TextScale = require("../../../src/shared/UI/TextScale")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ui = serde.decode("json", fs.readFile("data/ui.json"))
local manifest = serde.decode("json", fs.readFile("art/ui/icons/manifest.json"))

-- Emoji / emoji-presentation code points (the "vibe-coded" look).
local function isEmoji(cp: number): boolean
	if cp >= 0x1F000 and cp <= 0x1FAFF then
		return true
	end
	if cp == 0xFE0F then
		return true
	end
	local set = {
		0x2600,
		0x2601,
		0x2614,
		0x2615,
		0x267F,
		0x2693,
		0x2699,
		0x26A1,
		0x26AA,
		0x26AB,
		0x26BD,
		0x26BE,
		0x26C4,
		0x26C5,
		0x26D4,
		0x26EA,
		0x26F5,
		0x26FA,
		0x26FD,
		0x2702,
		0x2705,
		0x270A,
		0x270B,
		0x270C,
		0x270F,
		0x2728,
		0x274C,
		0x2753,
		0x2754,
		0x2755,
		0x2757,
		0x2764,
		0x2795,
		0x2796,
		0x2797,
		0x27B0,
		0x27BF,
		0x2B50,
		0x2B55,
		0x231A,
		0x231B,
		0x23F0,
		0x23F3,
		0x263A,
	}
	return table.find(set, cp) ~= nil
end

local function emojiIn(text: string): string?
	for _, cp in utf8.codes(text) do
		if isEmoji(cp) then
			return utf8.char(cp)
		end
	end
	return nil
end

local UI_FILES = {
	"data/ui.json",
	"src/client/controllers/HUD.luau",
	"src/client/controllers/Palette.luau",
	"src/client/controllers/Lobby.luau",
	"src/client/controllers/Tour.luau",
	"src/client/controllers/Results.luau",
	"src/client/controllers/PhotoMode.luau",
	"src/client/controllers/Settings.luau",
	"src/client/controllers/Onboarding.luau",
	"src/client/controllers/UIShell.luau",
	"src/client/controllers/CameraBar.luau",
	"src/client/controllers/SelectionBar.luau",
	"src/client/controllers/Studio.luau",
	"src/client/controllers/PipeKit.luau",
	"src/client/controllers/RoundsUI.luau",
	"src/client/controllers/Inventory.luau",
}

local function allClientUi(): { string }
	local out = table.clone(UI_FILES)
	for _, n in fs.readDir("src/client/ui") do
		if string.sub(n, -5) == ".luau" then
			table.insert(out, "src/client/ui/" .. n)
		end
	end
	return out
end

local function loadDir(dir: string): { [string]: any }
	local out = {}
	for _, n in fs.readDir(dir) do
		if string.sub(n, -5) == ".json" then
			local d = serde.decode("json", fs.readFile(dir .. "/" .. n))
			if type(d) == "table" and d.id then
				out[d.id] = d
			end
		end
	end
	return out
end

return function(T)
	T.describe("UI design system", function()
		T.it("no emoji in any UI file or in data/ui.json", function()
			local bad = {}
			for _, f in allClientUi() do
				local i = 0
				for line in string.gmatch(fs.readFile(f), "[^\n]*") do
					i += 1
					local e = emojiIn(line)
					if e then
						table.insert(bad, `{f}:{i} {e}`)
					end
				end
			end
			if #bad > 0 then
				print("    emoji found:\n      " .. table.concat(bad, "\n      "))
			end
			T.expect(#bad).toBe(0)
		end)
		T.it("the icon registry matches the generated monoline set", function()
			local n = 0
			for id, e in manifest.icons do
				n += 1
				T.expect(ui.icons[id] ~= nil).toBe(true)
				T.expect(ui.icons[id].glyph).toBe(e.glyph)
				T.expect(fs.isFile(e.files["64"].path)).toBe(true)
				T.expect(fs.isFile(e.files["128"].path)).toBe(true)
			end
			T.expect(n >= 60).toBe(true)
			for id in ui.icons do
				T.expect(manifest.icons[id] ~= nil).toBe(true)
			end
		end)
		T.it("every icon fallback is short, emoji-free text", function()
			for id, e in ui.icons do
				T.expect(emojiIn(e.glyph)).toBe(nil)
				-- shapes only: letter abbreviations ("Se", "L") read as unfinished
				T.expect(string.find(e.glyph, "%a")).toBe(nil)
				T.expect((utf8.len(e.glyph) or 0) >= 1 and (utf8.len(e.glyph) or 0) <= 2).toBe(true)
				T.expect(type(e.assetId)).toBe("number")
				local _ = id
			end
		end)
		T.it("every icon field in ui.json names a registry icon", function()
			local function check(list: any, field: string)
				for _, x in list do
					T.expect(ui.icons[x[field]] ~= nil).toBe(true)
				end
			end
			check(ui.palette.categories, "icon")
			check(ui.cameraModes, "icon")
			check(ui.studio.tools, "icon")
			check(ui.studio.symmetry, "icon")
			check(ui.studio.stampCategories, "icon")
			check(ui.finishes.wallStyles, "icon")
			check(ui.lightAnims, "icon")
			for _, v in ui.variants do
				T.expect(ui.icons[v.icon] ~= nil).toBe(true)
			end
			for _, v in ui.emptyStates do
				T.expect(ui.icons[v.icon] ~= nil).toBe(true)
			end
		end)
		T.it("spacing sits on a 4-pt grid; radii are consistent", function()
			for k, v in ui.spacing do
				if k ~= "xxs" then
					T.expect(v % 4).toBe(0)
				end
			end
			T.expect(ui.radius.small < ui.radius.medium and ui.radius.medium < ui.radius.large).toBe(true)
			for _, k in { "small", "medium", "large" } do
				T.expect(ui.radius[k] % 4).toBe(0)
			end
		end)
		T.it("the type scale is strictly ordered and every role has a weight", function()
			local s = ui.text.sizes
			T.expect(s.caption < s.body).toBe(true)
			T.expect(s.body <= s.label).toBe(true)
			T.expect(s.label < s.title).toBe(true)
			T.expect(s.title < s.heading).toBe(true)
			T.expect(s.heading < s.display).toBe(true)
			for _, role in ui.type.roles do
				T.expect(s[role] ~= nil).toBe(true)
			end
		end)
	end)

	T.describe("UI text stress fixtures", function()
		local items = loadDir("data/items")
		local themes = loadDir("data/themes")
		T.it("picks the longest real item name and theme title", function()
			local l = Stress.longest(items, themes)
			for _, d in items do
				T.expect(utf8.len(d.name) <= utf8.len(l.itemName)).toBe(true)
			end
			for _, t in themes do
				T.expect(utf8.len(t.title) <= utf8.len(l.themeTitle)).toBe(true)
			end
		end)
		T.it("fixtures are sized at the largest text scale and stay within bounds", function()
			local fx = Stress.fixtures(items, themes, ui.text, 390, 844)
			T.expect(#fx >= 10).toBe(true)
			for _, f in fx do
				local normal = TextScale.size(ui.text, f.role, 1, 390, 844)
				T.expect(f.px >= normal).toBe(true)
				T.expect(f.px <= ui.text.maxSize).toBe(true)
			end
		end)
		T.it("width estimate is monotonic and scales with size", function()
			T.expect(Stress.width("ab", 16) < Stress.width("abc", 16)).toBe(true)
			T.expect(Stress.width("Sofa", 24) > Stress.width("Sofa", 16)).toBe(true)
			T.expect(Stress.width("MMMM", 16) > Stress.width("iiii", 16)).toBe(true)
		end)
		T.it("long localised button labels need the button text cap (ellipsis)", function()
			local px = TextScale.size(ui.text, "label", Stress.SCALE, 390, 844)
			local cap = ui.type.maxButtonText
			T.expect(Stress.fits(Stress.LOCALISED.button, px, cap)).toBe(false)
			local shown = Stress.truncate(Stress.LOCALISED.button, px, cap)
			T.expect(string.sub(shown, -3)).toBe("…")
			T.expect(Stress.width(shown, px) <= cap).toBe(true)
		end)
		T.it("the longest theme title still shows its first word in the HUD prompt", function()
			local l = Stress.longest(items, themes)
			local px = TextScale.size(ui.text, "title", Stress.SCALE, 360, 640)
			local promptW = 360 - 16 - (56 + 8 + 48 + 8) - 24 -- HUD row 1 minus ring, gear and padding
			local shown = Stress.truncate(l.themeTitle, px, promptW)
			local firstWord = string.match(l.themeTitle, "^%S+") or ""
			T.expect(string.sub(shown, 1, math.min(#firstWord, 3)))
				.toBe(string.sub(firstWord, 1, math.min(#firstWord, 3)))
		end)
	end)
end
