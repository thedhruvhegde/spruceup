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

export type Note = { key: string, verdict: string?, marks: number, detail: string?, tag: string? }

local GOOD, BAD = "✓", "✗"

local function trim(s: string): string
	return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

-- Parses one Scoring/ThemeMatch note. Real formats (ThemeMatch.compute):
--   "<tag> ✓✓" | "<tag> ✗"            required tag hits
--   "bonus <tag> ✓"                    bonus tag hits
--   "palette ✓" | "palette ✗ <why>"    "mood ✓" | "mood ✗ <why>"
--   "variety ✗ <why>"  "duplicates ✗ <why>"  "off-theme <tag> ✗"
-- The legacy "key: detail" form is still accepted.
function ThemeExplain.parseNote(n: string): Note?
	if type(n) ~= "string" then
		return nil
	end
	local s = string.find(n, GOOD, 1, true)
	local s2 = string.find(n, BAD, 1, true)
	local first = if s and s2 then math.min(s, s2) else (s or s2)
	if first == nil then
		local p, rest = string.match(n, "^%s*([%w_%- ]+)%s*:%s*(.+)$")
		if p and rest then
			local key = string.lower(trim(p))
			return { key = if key == "off-theme" then "offtheme" else key, marks = 0, detail = trim(rest) }
		end
		return nil
	end
	local head = trim(string.sub(n, 1, first - 1))
	-- count the glyph run (each glyph is multi-byte UTF-8)
	local i, marks, verdict = first, 0, nil
	while true do
		if string.sub(n, i, i + #GOOD - 1) == GOOD then
			marks += 1
			verdict = verdict or "good"
			i += #GOOD
		elseif string.sub(n, i, i + #BAD - 1) == BAD then
			verdict = "bad"
			i += #BAD
		else
			break
		end
	end
	local tail = trim(string.sub(n, i))
	local detail = if tail ~= "" then tail else nil
	local lower = string.lower(head)
	if string.sub(lower, 1, 10) == "off-theme " then
		return {
			key = "offtheme",
			verdict = verdict,
			marks = marks,
			detail = detail,
			tag = trim(string.sub(head, 11)),
		}
	elseif string.sub(lower, 1, 6) == "bonus " then
		return {
			key = "bonus",
			verdict = verdict,
			marks = marks,
			detail = detail,
			tag = trim(string.sub(head, 7)),
		}
	elseif lower == "palette" or lower == "mood" or lower == "variety" or lower == "duplicates" then
		return { key = lower, verdict = verdict, marks = marks, detail = detail }
	end
	return { key = "tag", verdict = verdict, marks = marks, detail = detail, tag = head }
end

-- Detail of the first note for `key` ("mood", "palette", "offtheme", ...).
-- Off-theme notes come one per tag: their tags are joined ("cactus, robot").
function ThemeExplain.noteFor(notes: { string }?, key: string): string?
	if not notes then
		return nil
	end
	local k = if key == "off-theme" then "offtheme" else key
	if k == "offtheme" then
		local tags = {}
		for _, n in notes do
			local p = ThemeExplain.parseNote(n)
			if p and p.key == "offtheme" then
				table.insert(tags, p.tag or p.detail or "")
			end
		end
		return if #tags > 0 then table.concat(tags, ", ") else nil
	end
	for _, n in notes do
		local p = ThemeExplain.parseNote(n)
		if p and p.key == k then
			return p.detail
		end
	end
	return nil
end

-- "good" | "bad" | nil: the scorer's own verdict for `key`, when it wrote one.
function ThemeExplain.verdictFor(notes: { string }?, key: string): string?
	for _, n in notes or {} do
		local p = ThemeExplain.parseNote(n)
		if p and p.key == key then
			return p.verdict
		end
	end
	return nil
end

-- Notes the summary line does not already say (variety, duplicates), as
-- friendly sentences. Results shows these under the summary instead of the
-- raw note list, so nothing is ever said twice.
function ThemeExplain.extraNotes(notes: { string }?): { string }
	local out = {}
	for _, n in notes or {} do
		local p = ThemeExplain.parseNote(n)
		if p and (p.key == "variety" or p.key == "duplicates") and p.detail then
			local d = p.detail
			table.insert(out, (string.gsub(d, "^%l", string.upper)) .. ".")
		end
	end
	return out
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

export type Chip = { text: string, good: boolean, key: string }

local function prettyWord(s: string): string
	local w = string.gsub(s, "_", " ")
	return (string.gsub(w, "^%l", string.upper))
end

-- Compact chips for the podium ("Glow ✓✓", "Palette ✗"): theme hits first
-- (most checks first), then palette and mood, then misses. At most `max`
-- chips; `more` counts the rest for a "+N" disclosure. Built from the
-- scorer's own notes (tagHits as a fallback), never a number.
function ThemeExplain.chips(b: any, max: number, glyphs: Glyphs): { chips: { Chip }, more: number }
	type Hit = { chip: Chip, rank: number, marks: number }
	local hits: { Hit } = {}
	local seenTag: { [string]: boolean } = {}
	for _, n in (if type(b) == "table" and type(b.notes) == "table" then b.notes else {}) do
		local p = ThemeExplain.parseNote(n)
		if p then
			if (p.key == "tag" or p.key == "bonus") and p.tag then
				seenTag[p.tag] = true
				local good = p.verdict == "good"
				local mark = if good then string.rep(glyphs.good, math.clamp(p.marks, 1, 3)) else glyphs.bad
				table.insert(hits, {
					chip = { text = `{prettyWord(p.tag)} {mark}`, good = good, key = p.tag },
					rank = if good then 1 else 4,
					marks = p.marks,
				})
			elseif p.key == "palette" or p.key == "mood" then
				local good = p.verdict == "good"
				table.insert(hits, {
					chip = {
						text = `{prettyWord(p.key)} {if good then glyphs.good else glyphs.bad}`,
						good = good,
						key = p.key,
					},
					rank = if good then 2 else 3,
					marks = 0,
				})
			elseif p.key == "offtheme" then
				table.insert(hits, {
					chip = { text = `Off-theme {glyphs.bad}`, good = false, key = "offtheme" },
					rank = 5,
					marks = 0,
				})
			end
		end
	end
	if type(b) == "table" and type(b.tagHits) == "table" then
		for tag, n in b.tagHits do
			if not seenTag[tag] then
				local good = n > 0
				table.insert(hits, {
					chip = {
						text = `{prettyWord(tag)} {if good
							then string.rep(glyphs.good, math.clamp(n, 1, 3))
							else glyphs.bad}`,
						good = good,
						key = tag,
					},
					rank = if good then 1 else 4,
					marks = n,
				})
			end
		end
	end
	-- one chip per key (off-theme notes come one per tag)
	local byKey: { [string]: boolean } = {}
	local uniq: { Hit } = {}
	for _, h in hits do
		if not byKey[h.chip.key] then
			byKey[h.chip.key] = true
			table.insert(uniq, h)
		end
	end
	table.sort(uniq, function(a: Hit, c: Hit): boolean
		if a.rank ~= c.rank then
			return a.rank < c.rank
		end
		if a.marks ~= c.marks then
			return a.marks > c.marks
		end
		return a.chip.text < c.chip.text
	end)
	local out: { Chip } = {}
	for i, h in uniq do
		if i > max then
			break
		end
		table.insert(out, h.chip)
	end
	return { chips = out, more = math.max(0, #uniq - max) }
end

-- "books ✓✓, candlelight ✓, palette ✓, mood ✗ too bright"
function ThemeExplain.summary(b: any, glyphs: Glyphs): string
	local parts = {}
	for _, t in ThemeExplain.tagRows(b.tagHits, glyphs) do
		table.insert(parts, t.text)
	end
	local function judged(key: string, value: number, max: number)
		-- the scorer's written verdict wins over the numeric threshold, so the
		-- summary can never disagree with the note it shows
		local v = ThemeExplain.verdictFor(b.notes, key)
		local ok = if v then v == "good" else value >= max * 0.55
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
