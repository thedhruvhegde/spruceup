--!strict
--[[
	Scoring/ThemeMatch — brief §11.2. Deterministic, explainable, pure.

	ThemeMatch.compute(room, theme, catalog, cfg, moodInfo) -> ThemeMatchBreakdown
	  room      RoomState
	  theme     ThemeDef
	  catalog   anything with :get(id) -> ItemDef? and :all() -> {ItemDef}
	            (Catalog.new(...) satisfies this; tests pass a shim)
	  cfg       the whole data/scoring.json table (reads cfg.themeMatch)
	  moodInfo  { brightness: 0..1, warmth: 0..1 } from Decor
	            Lighting.estimateMood(room, catalog); nil => neutral 0.5/0.5

	Components (points from cfg.themeMatch):
	  tagCoverage  0..50  required tags, each capped at perTagItemCap items with
	                      diminishing weights; bonus tags can only fill the gap
	                      (at most bonusMaxShare of the required maximum).
	                      Normalised by the best achievable with this catalog.
	                      Anti-stuffing scales it: < minDistinctCategories and
	                      duplicate copies beyond duplicateFreeCopies.
	  paletteFit   0..20  surface-area-weighted HSV fit vs theme hue ranges and
	                      saturation band (item slots + wall/floor finishes).
	  moodFit      0..20  brightness/warmth vs theme targets.
	  offThemePenalty -10..0
	  total        (sum / max sum) * 100, clamped to 0..100.
]]

local Types = require("../Types")
local Color = require("./Color")
local Stats = require("./Stats")

type RoomState = Types.RoomState
type ThemeDef = Types.ThemeDef
type ItemDef = Types.ItemDef
type PlacedItem = Types.PlacedItem
type ThemeMatchBreakdown = Types.ThemeMatchBreakdown

export type CatalogLike = {
	get: (self: any, id: string) -> ItemDef?,
	all: (self: any) -> { ItemDef },
}

export type MoodInfo = { brightness: number, warmth: number }

local ThemeMatch = {}

local CHECK = "✓"
local CROSS = "✗"

local function tmCfg(cfg: any): any
	return assert(cfg and cfg.themeMatch, "ThemeMatch: cfg.themeMatch missing (pass data/scoring.json)")
end

local function sortedItems(room: RoomState): { PlacedItem }
	local list = {}
	for _, p in room.items do
		table.insert(list, p)
	end
	table.sort(list, function(a: PlacedItem, b: PlacedItem): boolean
		return a.uid < b.uid
	end)
	return list
end

-- Sum of diminishing[1..cap] — the best a single tag can reach with weight-1 items.
local function dimSum(tc: any, weights: { number }): number
	table.sort(weights, function(a: number, b: number): boolean
		return a > b
	end)
	local s = 0
	local cap = tc.perTagItemCap
	for i = 1, math.min(cap, #weights) do
		local d = tc.diminishing[i] or tc.diminishing[#tc.diminishing]
		s += d * weights[i]
	end
	return s
end

-- Best achievable per-tag contribution with this catalog (cached per catalog).
local maxCache: { [any]: { tc: any, map: { [string]: number } } } = setmetatable({}, { __mode = "k" }) :: any

local function tagMax(tc: any, catalog: CatalogLike, tag: string): number
	local entry = maxCache[catalog]
	local perCat = if entry and entry.tc == tc then entry.map else nil
	if perCat == nil then
		local built: { [string]: number } = {}
		local weightsByTag: { [string]: { number } } = {}
		for _, def in catalog:all() do
			for t, w in def.themeTags do
				local ws = weightsByTag[t]
				if ws == nil then
					ws = {}
					weightsByTag[t] = ws
				end
				-- an item may be placed up to duplicateFreeCopies times and still count fully
				for _ = 1, math.max(1, tc.duplicateFreeCopies) do
					table.insert(ws, w)
				end
			end
		end
		for t, ws in weightsByTag do
			built[t] = dimSum(tc, ws)
		end
		perCat = built
		maxCache[catalog] = { tc = tc, map = built }
	end
	local m = (perCat :: { [string]: number })[tag]
	return if m and m > 0 then m else 0
end

function ThemeMatch.clearCache()
	table.clear(maxCache)
end

local function rangeFit(x: number, lo: number, hi: number, falloff: number): number
	if x >= lo and x <= hi then
		return 1
	end
	local d = if x < lo then lo - x else x - hi
	return Stats.clamp(1 - d / falloff, 0, 1)
end

type Swatch = { hex: string, area: number }

local function itemSwatches(def: ItemDef, placed: PlacedItem, out: { Swatch })
	local w, d = def.footprint[1] or 1, def.footprint[2] or 1
	local h = def.height
	local area = w * d + 2 * (w + d) * h
	local slots = def.colorSlots
	if #slots == 0 then
		return
	end
	local per = area / #slots
	for _, slot in slots do
		local hex = (placed.colors and placed.colors[slot]) or def.defaultColors[slot]
		if hex then
			table.insert(out, { hex = hex, area = per })
		end
	end
end

local function finishSwatches(room: RoomState, pc: any, out: { Swatch })
	local wallArea = pc.wallArea * pc.finishAreaScale
	local wallIdx = {}
	for i in room.walls do
		table.insert(wallIdx, i)
	end
	table.sort(wallIdx)
	for _, i in wallIdx do
		local wf = room.walls[i]
		local paintShare = 1
		if wf.pattern ~= "plain" and wf.patternColor then
			table.insert(out, { hex = wf.patternColor, area = wallArea * pc.patternShare })
			paintShare -= pc.patternShare
		end
		if wf.wainscoting and wf.wainscotColor then
			table.insert(out, { hex = wf.wainscotColor, area = wallArea * pc.wainscotShare })
			paintShare -= pc.wainscotShare
		end
		table.insert(out, { hex = wf.paint, area = wallArea * math.max(0, paintShare) })
	end
	if room.floor and room.floor.color then
		table.insert(out, { hex = room.floor.color, area = pc.floorArea * pc.finishAreaScale })
	end
end

-- Palette fit in 0..1 plus the dominant off-palette direction for notes.
local function paletteScore(swatches: { Swatch }, theme: ThemeDef, pc: any): (number, string?)
	local total, fit = 0, 0
	local satLo, satHi = theme.palette.saturation[1], theme.palette.saturation[2]
	local satLowArea, satHighArea, offHueArea = 0, 0, 0
	for _, sw in swatches do
		local hsv = Color.hexToHsv(sw.hex)
		if hsv and sw.area > 0 then
			total += sw.area
			local f
			if hsv.s < pc.neutralSatMax or hsv.v < pc.neutralValueMin then
				f = pc.neutralCredit
			else
				local best = math.huge
				for _, r in theme.palette.hueRanges do
					best = math.min(best, Color.hueDistance(hsv.h, r[1], r[2]))
				end
				local hueFit = Stats.clamp(1 - best / pc.hueFalloffDeg, 0, 1)
				local satFit = rangeFit(hsv.s, satLo, satHi, pc.satFalloff)
				f = hueFit * (1 - pc.satShare) + satFit * pc.satShare
				if hueFit < 0.5 then
					offHueArea += sw.area
				end
				if hsv.s < satLo then
					satLowArea += sw.area
				elseif hsv.s > satHi then
					satHighArea += sw.area
				end
			end
			fit += f * sw.area
		end
	end
	if total <= 0 then
		return 0, "palette " .. CROSS .. " add some colour"
	end
	local score = fit / total
	local hint: string? = nil
	if score < pc.goodThreshold then
		if offHueArea >= math.max(satLowArea, satHighArea) then
			local r = theme.palette.hueRanges[1]
			local name = if r then Color.hueName(Color.rangeCentre(r[1], r[2])) else "theme"
			hint = `palette {CROSS} try more {name} tones`
		elseif satHighArea > satLowArea then
			hint = `palette {CROSS} colours too loud`
		else
			hint = `palette {CROSS} colours too washed out`
		end
	end
	return score, hint
end

local function marks(n: number): string
	if n <= 0 then
		return CROSS
	end
	return string.rep(CHECK, n)
end

local function sortedTagKeys(map: { [string]: number }): { string }
	local keys = Stats.sortedStringKeys(map)
	table.sort(keys, function(a: string, b: string): boolean
		if map[a] == map[b] then
			return a < b
		end
		return math.abs(map[a]) > math.abs(map[b])
	end)
	return keys
end

function ThemeMatch.compute(
	room: RoomState,
	theme: ThemeDef,
	catalog: CatalogLike,
	cfg: any,
	moodInfo: MoodInfo?
): ThemeMatchBreakdown
	local tc = tmCfg(cfg)
	local pc = tc.palette
	local items = sortedItems(room)
	local notes: { string } = {}
	local tagHits: { [string]: number } = {}

	-- Gather per-tag weights, counting at most duplicateFreeCopies of one item id.
	local copies: { [string]: number } = {}
	local categories: { [string]: boolean } = {}
	local nCategories = 0
	local extraCopies = 0
	local tagWeights: { [string]: { number } } = {}
	local swatches: { Swatch } = {}
	for _, p in items do
		local def = catalog:get(p.itemId)
		if def then
			local c = (copies[p.itemId] or 0) + 1
			copies[p.itemId] = c
			if not categories[def.category] then
				categories[def.category] = true
				nCategories += 1
			end
			itemSwatches(def, p, swatches)
			if c > tc.duplicateFreeCopies then
				extraCopies += 1
			else
				for t, w in def.themeTags do
					local ws = tagWeights[t]
					if ws == nil then
						ws = {}
						tagWeights[t] = ws
					end
					table.insert(ws, w)
				end
			end
		end
	end

	local function contribution(tag: string): (number, number)
		local ws = tagWeights[tag]
		if ws == nil then
			return 0, 0
		end
		return dimSum(tc, table.clone(ws)), math.min(#ws, tc.perTagItemCap)
	end

	-- Tag coverage ------------------------------------------------------------
	local reqGot, reqMax = 0, 0
	for _, tag in sortedTagKeys(theme.requiredTags) do
		local wt = theme.requiredTags[tag]
		local got, hits = contribution(tag)
		local mx = tagMax(tc, catalog, tag)
		if mx <= 0 then
			mx = dimSum(tc, { 1, 1, 1 })
		end
		reqGot += wt * math.min(got, mx)
		reqMax += wt * mx
		tagHits[tag] = hits
		table.insert(notes, `{tag} {marks(hits)}`)
	end
	local bonusGot = 0
	for _, tag in sortedTagKeys(theme.bonusTags) do
		local wt = theme.bonusTags[tag]
		local got, hits = contribution(tag)
		if hits > 0 then
			bonusGot += wt * got
			tagHits[tag] = hits
			table.insert(notes, `bonus {tag} {marks(hits)}`)
		end
	end
	-- Bonus tags only fill a gap, and at most bonusMaxShare of the required total.
	local bonusFill = math.min(bonusGot, reqMax * tc.bonusMaxShare)
	local coverageFrac = if reqMax > 0 then math.min(1, (reqGot + bonusFill) / reqMax) else 0

	-- Anti-stuffing: category variety and duplicates.
	if nCategories < tc.minDistinctCategories then
		coverageFrac *= nCategories / tc.minDistinctCategories
		if #items > 0 then
			table.insert(
				notes,
				`variety {CROSS} only {nCategories} kinds of things (aim for {tc.minDistinctCategories})`
			)
		end
	end
	local tagCoverage = tc.tagCoveragePoints * coverageFrac
	if extraCopies > 0 then
		local pen = math.min(tc.duplicatePenaltyMax, extraCopies * tc.duplicatePenaltyPerExtra)
		tagCoverage = math.max(0, tagCoverage - pen)
		table.insert(notes, `duplicates {CROSS} {extraCopies} extra copies don't count`)
	end

	-- Palette -----------------------------------------------------------------
	finishSwatches(room, pc, swatches)
	local pScore, pHint = paletteScore(swatches, theme, pc)
	local paletteFit = tc.palettePoints * pScore
	table.insert(notes, pHint or `palette {CHECK}`)

	-- Mood --------------------------------------------------------------------
	local mood: MoodInfo = moodInfo or { brightness = 0.5, warmth = 0.5 }
	local mc = tc.mood
	local bLo, bHi = theme.mood.brightness[1], theme.mood.brightness[2]
	local wLo, wHi = theme.mood.warmth[1], theme.mood.warmth[2]
	local bFit = rangeFit(mood.brightness, bLo, bHi, mc.falloff)
	local wFit = rangeFit(mood.warmth, wLo, wHi, mc.falloff)
	local moodFit = tc.moodPoints * (bFit + wFit) / 2
	if bFit >= mc.goodThreshold and wFit >= mc.goodThreshold then
		table.insert(notes, `mood {CHECK}`)
	else
		local why = {}
		if bFit < mc.goodThreshold then
			table.insert(why, if mood.brightness > bHi then "too bright" else "too dark")
		end
		if wFit < mc.goodThreshold then
			table.insert(why, if mood.warmth > wHi then "too warm" else "too cool")
		end
		table.insert(notes, `mood {CROSS} {table.concat(why, ", ")}`)
	end

	-- Off-theme penalty -------------------------------------------------------
	local offRaw = 0
	local full = dimSum(tc, { 1, 1, 1, 1, 1, 1, 1, 1 })
	for _, tag in sortedTagKeys(theme.offThemeTags) do
		local got, hits = contribution(tag)
		if hits > 0 then
			offRaw += math.abs(theme.offThemeTags[tag]) * got / full
			table.insert(notes, `off-theme {tag} {CROSS}`)
		end
	end
	local offThemePenalty = -math.min(tc.offThemeMaxPenalty, tc.offThemeMaxPenalty * offRaw)

	local maxSum = tc.tagCoveragePoints + tc.palettePoints + tc.moodPoints
	local total = Stats.clamp((tagCoverage + paletteFit + moodFit + offThemePenalty) / maxSum * 100, 0, 100)

	return {
		total = total,
		tagCoverage = tagCoverage,
		paletteFit = paletteFit,
		moodFit = moodFit,
		offThemePenalty = offThemePenalty,
		tagHits = tagHits,
		notes = notes,
	}
end

-- Coarse "how is my room doing?" view (brief §17): each category as 0, 0.5 or 1
-- of its maximum, so the preview guides without exposing exact numbers.
function ThemeMatch.preview(b: ThemeMatchBreakdown, cfg: any, numeric: boolean?): ThemeMatchBreakdown
	if numeric then
		return b
	end
	local tc = tmCfg(cfg)
	local function bucket(v: number, mx: number): number
		local f = if mx > 0 then v / mx else 0
		local q = if f >= 0.75 then 1 elseif f >= 0.4 then 0.5 else 0
		return q * mx
	end
	return {
		total = bucket(b.total, 100),
		tagCoverage = bucket(b.tagCoverage, tc.tagCoveragePoints),
		paletteFit = bucket(b.paletteFit, tc.palettePoints),
		moodFit = bucket(b.moodFit, tc.moodPoints),
		offThemePenalty = if b.offThemePenalty < -0.5 then -tc.offThemeMaxPenalty / 2 else 0,
		tagHits = b.tagHits,
		notes = b.notes,
	}
end

return ThemeMatch
