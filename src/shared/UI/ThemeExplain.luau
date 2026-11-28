--!strict
--[[
	UI/ThemeExplain — turns Scoring's ThemeMatchBreakdown / CraftBreakdown into
	player-facing rows and one-line explanations (pure).

	The live preview never shows a number: categories map to a word level and
	0..4 pips, always paired with a glyph so colour is never the only signal.
]]

export type Level = "great" | "good" | "some" | "low"
export type Glyph = "good" | "warn" | "bad"

export type Row = {
	key: string,
	label: string,
	level: Level,
	glyph: Glyph,
	pips: number, -- 0..4
	detail: string?,
}

export type TagRow = { tag: string, checks: number, text: string, glyph: Glyph }
export type CheckRow = { key: string, label: string, ok: boolean }

export type Glyphs = { good: string, bad: string }

local ThemeExplain = {}

ThemeExplain.LEVEL_WORDS = {
	great = "Great",
	good = "Good",
	some = "Getting there",
	low = "Needs work",
} :: { [Level]: string }

ThemeExplain.CRAFT_ORDER = {
	"floorTreated",
	"wallsTreated",
	"focalPoint",
	"lighting",
	"function",
	"walkable",
	"overlapFree",
	"variety",
}

ThemeExplain.CRAFT_LABELS = {
	floorTreated = "Floor finished",
	wallsTreated = "Walls finished",
	focalPoint = "A focal point",
	lighting = "Balanced lighting",
	["function"] = "Seating or function",
	walkable = "A walkable path",
	overlapFree = "Nothing overlapping",
	variety = "Item variety",
} :: { [string]: string }

function ThemeExplain.level(value: number, max: number): Level
	local f = if max > 0 then value / max else 0
	if f >= 0.8 then
		return "great"
	elseif f >= 0.55 then
		return "good"
	elseif f >= 0.3 then
		return "some"
	end
	return "low"
end

local function glyphFor(level: Level): Glyph
	if level == "great" or level == "good" then
		return "good"
	elseif level == "some" then
		return "warn"
	end
	return "bad"
end

local function pips(value: number, max: number): number
	if max <= 0 then
		return 0
	end
	return math.clamp(math.floor(value / max * 4 + 0.5), 0, 4)
end

-- Finds the first note beginning with "<prefix>:" and returns its detail.
function ThemeExplain.noteFor(notes: { string }?, prefix: string): string?
	if not notes then
		return nil
	end
	for _, n in notes do
		local p, rest = string.match(n, "^%s*([%w_ ]+)%s*:%s*(.+)$")
		if p and string.lower(p) == prefix then
			return rest
		end
	end
	return nil
end

function ThemeExplain.rows(b: any): { Row }
	local notes = b.notes
	local function row(key: string, label: string, value: number, max: number): Row
		local lv = ThemeExplain.level(value, max)
		return {
			key = key,
			label = label,
			level = lv,
			glyph = glyphFor(lv),
			pips = pips(value, max),
			detail = ThemeExplain.noteFor(notes, key),
		}
	end
	local out = {
		row("items", "Theme items", b.tagCoverage or 0, 50),
		row("palette", "Colour palette", b.paletteFit or 0, 20),
		row("mood", "Lighting mood", b.moodFit or 0, 20),
	}
	local pen = b.offThemePenalty or 0
	local offLevel: Level = if pen >= -0.5 then "great" elseif pen >= -4 then "some" else "low"
	table.insert(out, {
		key = "offtheme",
		label = "Off-theme items",
		level = offLevel,
		glyph = glyphFor(offLevel),
		pips = pips(10 + pen, 10),
		detail = ThemeExplain.noteFor(notes, "offtheme") or ThemeExplain.noteFor(notes, "off-theme"),
	})
	return out
end

function ThemeExplain.tagRows(tagHits: { [string]: number }?, glyphs: Glyphs): { TagRow }
	local out: { TagRow } = {}
	if not tagHits then
		return out
	end
	for tag, hits in tagHits do
		local n = math.clamp(math.floor(hits), 0, 3)
		local mark = if n > 0 then string.rep(glyphs.good, n) else glyphs.bad
		local g: Glyph = if n >= 2 then "good" elseif n == 1 then "warn" else "bad"
		local label = string.gsub(tag, "_", " ")
		local row: TagRow = { tag = tag, checks = n, text = `{label} {mark}`, glyph = g }
		table.insert(out, row)
	end
	table.sort(out, function(a: TagRow, b: TagRow): boolean
		if a.checks ~= b.checks then
			return a.checks > b.checks
		end
		return a.tag < b.tag
	end)
	return out
end

-- "books ✓✓, candlelight ✓, palette ✓, mood ✗ too bright"
function ThemeExplain.summary(b: any, glyphs: Glyphs): string
	local parts = {}
	for _, t in ThemeExplain.tagRows(b.tagHits, glyphs) do
		table.insert(parts, t.text)
	end
	local function judged(key: string, value: number, max: number)
		local ok = value >= max * 0.55
		local s = `{key} {if ok then glyphs.good else glyphs.bad}`
		local note = ThemeExplain.noteFor(b.notes, key)
		if note and not ok then
			s ..= " " .. note
		end
		table.insert(parts, s)
	end
	judged("palette", b.paletteFit or 0, 20)
	judged("mood", b.moodFit or 0, 20)
	if (b.offThemePenalty or 0) < -0.5 then
		local note = ThemeExplain.noteFor(b.notes, "offtheme")
		table.insert(parts, "off-theme " .. glyphs.bad .. (if note then " " .. note else ""))
	end
	return table.concat(parts, ", ")
end

function ThemeExplain.craftChecklist(craft: any): { CheckRow }
	local out: { CheckRow } = {}
	local checks: { [string]: boolean } = (craft and craft.checks) or {}
	local seen: { [string]: boolean } = {}
	for _, key in ThemeExplain.CRAFT_ORDER do
		if checks[key] ~= nil then
			table.insert(
				out,
				{ key = key, label = ThemeExplain.CRAFT_LABELS[key] or key, ok = checks[key] == true }
			)
			seen[key] = true
		end
	end
	local extra = {}
	for key in checks do
		if not seen[key] then
			table.insert(extra, key)
		end
	end
	table.sort(extra)
	for _, key in extra do
		table.insert(out, { key = key, label = key, ok = checks[key] == true })
	end
	return out
end

-- One encouraging next step for the live preview (lowest category first).
function ThemeExplain.nextTip(b: any): string
	local rows = ThemeExplain.rows(b)
	local worst = rows[1]
	for _, r in rows do
		if r.pips < worst.pips then
			worst = r
		end
	end
	if worst.pips >= 4 then
		return "Looking great! Add a few finishing touches."
	end
	local tips: { [string]: string } = {
		items = "Add more items that fit the theme.",
		palette = "Try colours closer to the theme's palette.",
		mood = "Adjust your lights to match the mood.",
		offtheme = "Swap out items that clash with the theme.",
	}
	local tip = tips[worst.key] or "Keep going!"
	if worst.detail then
		tip ..= ` ({worst.detail})`
	end
	return tip
end

return ThemeExplain
