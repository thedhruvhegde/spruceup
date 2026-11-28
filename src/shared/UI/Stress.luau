--!strict
--[[
	UI/Stress — text-length stress fixtures and a text-width estimate (pure).
	Used by the UI tests and the UI-Sim layout simulator to prove that no
	text overlaps or overflows at the worst case: the longest real strings in
	the data, long localised-style strings, at the largest text scale (1.5x).

	Stress.SCALE = 1.5            the largest user text scale (Settings.TEXT_SCALE max)
	Stress.LOCALISED              long, realistic translated-style strings
	Stress.longest(items, themes) -> { itemName, themeTitle, collection, subcategory, twist? }
	Stress.fixtures(items, themes, textCfg, viewW, viewH, extra?) -> { Fixture }
	  Fixture = { id, text, role, px }   px = the role's size at Stress.SCALE
	Stress.width(text, px) -> estimated rendered width in px (font-agnostic
	  average glyph widths; conservative, i.e. slightly wide)
	Stress.fits(text, px, boxW) -> boolean
	Stress.truncate(text, px, boxW) -> the text a TextTruncate.AtEnd label
	  would show ("…" appended), for checking that ellipsis keeps meaning
]]

local TextScale = require("./TextScale")

export type Fixture = { id: string, text: string, role: string, px: number }

local Stress = {}

Stress.SCALE = 1.5

Stress.LOCALISED = {
	button = "Raumgestaltungseinstellungen übernehmen",
	toast = "Verbindungsprobleme: Bitte versuche es in einem Augenblick noch einmal.",
	header = "Wettbewerbsergebnisse der Innenraumgestaltung",
	tab = "Lieblingsgegenstände",
	chip = "Passt hervorragend zum Thema",
	pill = "Freischaltbar ab Stufe 10",
	caption = "Tippe auf einen Gegenstand und dann auf den Boden, um ihn zu platzieren.",
	french = "Paramètres d'éclairage d'ambiance personnalisés",
}

local function len(s: string): number
	return utf8.len(s) or #s
end

local function longestOf(values: { string }): string
	local best = ""
	for _, v in values do
		if type(v) == "string" and (len(v) > len(best) or (len(v) == len(best) and v < best)) then
			best = v
		end
	end
	return best
end

function Stress.longest(items: { [string]: any }, themes: { [string]: any }): { [string]: string }
	local names, titles, collections, subs = {}, {}, {}, {}
	for _, d in items do
		table.insert(names, d.name or d.id)
		if type(d.collection) == "string" then
			table.insert(collections, d.collection)
		end
		if type(d.subcategory) == "string" then
			table.insert(subs, d.subcategory)
		end
	end
	for _, t in themes do
		table.insert(titles, t.title or t.id)
	end
	return {
		itemName = longestOf(names),
		themeTitle = longestOf(titles),
		collection = longestOf(collections),
		subcategory = longestOf(subs),
	}
end

local ROLE_FOR = {
	itemName = "caption", -- inventory card label
	themeTitle = "title", -- HUD prompt card
	collection = "caption",
	subcategory = "caption",
	button = "label",
	toast = "body",
	header = "title",
	tab = "label",
	chip = "caption",
	pill = "caption",
	caption = "caption",
	french = "label",
}

function Stress.fixtures(
	items: { [string]: any },
	themes: { [string]: any },
	textCfg: any,
	viewW: number,
	viewH: number,
	extra: { [string]: string }?
): { Fixture }
	local out: { Fixture } = {}
	local function add(id: string, text: string)
		local role = ROLE_FOR[id] or "body"
		table.insert(out, {
			id = id,
			text = text,
			role = role,
			px = TextScale.size(textCfg, role, Stress.SCALE, viewW, viewH),
		})
	end
	local l = Stress.longest(items, themes)
	for _, k in { "itemName", "themeTitle", "collection", "subcategory" } do
		if l[k] ~= "" then
			add(k, l[k])
		end
	end
	local keys = {}
	for k in Stress.LOCALISED do
		table.insert(keys, k)
	end
	table.sort(keys)
	for _, k in keys do
		add(k, Stress.LOCALISED[k])
	end
	for k, v in extra or {} do
		add(k, v)
	end
	return out
end

-- Average advance widths in em, by character class (rounded up a little).
local NARROW = "[ilIjtf%.,:;'!|%(%)%[%]]"
local WIDE = "[mwMW@%%]"

function Stress.width(text: string, px: number): number
	local w = 0
	for _, cp in utf8.codes(text) do
		local ch = utf8.char(cp)
		local em
		if cp > 0x2E80 then
			em = 1.0 -- CJK / wide symbols
		elseif cp > 0x7F then
			em = 0.62 -- accented Latin, arrows, shapes
		elseif string.match(ch, NARROW) then
			em = 0.3
		elseif string.match(ch, WIDE) then
			em = 0.88
		elseif string.match(ch, "%u") then
			em = 0.66
		elseif string.match(ch, "%d") then
			em = 0.56
		else
			em = 0.54
		end
		w += em * px
	end
	return math.ceil(w)
end

function Stress.fits(text: string, px: number, boxW: number): boolean
	return Stress.width(text, px) <= boxW
end

function Stress.truncate(text: string, px: number, boxW: number): string
	if Stress.fits(text, px, boxW) then
		return text
	end
	local ell = "…"
	local out = ""
	for _, cp in utf8.codes(text) do
		local nextText = out .. utf8.char(cp)
		if Stress.width(nextText .. ell, px) > boxW then
			break
		end
		out = nextText
	end
	return out .. ell
end

return Stress
