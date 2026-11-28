--!strict
--[[
	Theme linter (brief §10, §19 DoD).
	  ~/.cargo/bin/lune run tools/theme-linter/lint [themeIdFilter]

	For every theme in data/themes:
	  * template exists; availability dates are ISO and ordered
	  * every required tag is carried (weight >= reachWeight) by a FREE item
	  * a greedy room of FREE items only (within item/light caps and a floor
	    budget) scores >= the 75th percentile of random plausible rooms built
	    from the whole catalog, and >= minGreedy
	  * palette/mood consistency: ranges sane and wide enough, and tag-driven
	    rules (candlelight => warm, neon => saturated, spooky => dim, ...)
	Mood is Decor's Lighting.estimateMood when that module is present, else
	the theme's target centre. Exits non-zero on any error.
]]
local process = require("@lune/process")
local Config = require("../../src/shared/Config")
local ThemeMatch = require("../../src/shared/Scoring/ThemeMatch")
local Stats = require("../../src/shared/Scoring/Stats")
local Fixtures = require("../scoring-simulator/Fixtures")
local Rng = require("../scoring-simulator/Rng")
local Greedy = require("./Greedy")

local RANDOM_ROOMS = 200
local MIN_GREEDY = 70
local REACH_WEIGHT = 0.3
local FLOOR_BUDGET_SHARE = 0.4 -- of the template's M-size floor area

-- tag => { field, index, op, value, message }
local RULES: { [string]: { { any } } } = {
	candlelight = { { "warmth", 2, ">=", 0.7, "candlelit themes should allow warm light" } },
	neon = { { "saturation", 2, ">=", 0.7, "neon themes need saturated colours" } },
	spooky = { { "brightness", 1, "<=", 0.3, "spooky themes should allow dim rooms" } },
	gothic = { { "brightness", 1, "<=", 0.35, "gothic themes should allow dim rooms" } },
	halloween = { { "brightness", 1, "<=", 0.3, "halloween themes should allow dim rooms" } },
	space = { { "warmth", 1, "<=", 0.4, "space themes should allow cool light" } },
	scifi = { { "warmth", 1, "<=", 0.4, "sci-fi themes should allow cool light" } },
	colorful = { { "saturation", 2, ">=", 0.8, "colourful themes need saturated colours" } },
	kids = { { "brightness", 2, ">=", 0.7, "kids' themes should allow bright rooms" } },
	minimal = { { "saturation", 1, "<=", 0.2, "minimal themes should allow muted colours" } },
	zen = { { "saturation", 1, "<=", 0.2, "zen themes should allow muted colours" } },
	beach = { { "brightness", 2, ">=", 0.8, "beach themes should allow sunny rooms" } },
	winter = { { "warmth", 2, ">=", 0.6, "winter themes should allow a warm glow" } },
}

local filter = process.args[1]
local cfg = Config.get("scoring")
local limits = Config.get("limits")
local items = Config.items()
local themes = Config.themes()
local templates = Config.templates()
local catalog = Fixtures.catalog(items)

local okL, Lighting = pcall(require, "../../src/shared/Decor/Lighting")
local useDecor = okL and type(Lighting) == "table" and Lighting.estimateMood ~= nil

local function isFree(d: any): boolean
	return d.unlock and d.unlock.type == "free"
end

local function polygonArea(poly: { { number } }, scale: number): number
	local a = 0
	for i = 1, #poly do
		local p, q = poly[i], poly[i % #poly + 1]
		a += p[1] * q[2] - q[1] * p[2]
	end
	return math.abs(a) / 2 * scale * scale * limits.gridUnitStuds * limits.gridUnitStuds
end

local function isoDate(s: any): number?
	if type(s) ~= "string" then
		return nil
	end
	local y, m, d = string.match(s, "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if not y then
		return nil
	end
	return tonumber(y) :: number * 10000 + tonumber(m) :: number * 100 + tonumber(d) :: number
end

local errors: { string } = {}
local warnings: { string } = {}
local rows = {}
local ids = Stats.sortedStringKeys(themes)

for _, id in ids do
	if filter == nil or string.find(id, filter, 1, true) then
		local t = themes[id]
		local function err(msg: string)
			table.insert(errors, `{id}: {msg}`)
		end
		local template = templates[t.template]
		if template == nil then
			err(`unknown template {t.template}`)
		end
		if t.availability then
			local a, b = isoDate(t.availability.startsAt), isoDate(t.availability.endsAt)
			if (t.availability.startsAt and not a) or (t.availability.endsAt and not b) then
				err("availability dates must be YYYY-MM-DD")
			elseif a and b and a >= b then
				err("availability startsAt must be before endsAt")
			end
		end

		-- reachability with FREE items
		for tag in t.requiredTags do
			local best = 0
			for _, d in items do
				if isFree(d) then
					best = math.max(best, d.themeTags[tag] or 0)
				end
			end
			if best < REACH_WEIGHT then
				err(`required tag '{tag}' not carried (>= {REACH_WEIGHT}) by any free item`)
			end
		end

		-- palette / mood consistency
		for _, key in { "brightness", "warmth" } do
			local r = t.mood[key]
			if r[2] - r[1] < 0.2 then
				err(`mood.{key} range narrower than 0.2`)
			end
		end
		local sat = t.palette.saturation
		if sat[2] - sat[1] < 0.2 then
			err("palette.saturation range narrower than 0.2")
		end
		local hueSpan = 0
		for _, r in t.palette.hueRanges do
			hueSpan += if r[1] <= r[2] then r[2] - r[1] else r[2] + 360 - r[1]
		end
		if hueSpan < 15 then
			err("palette hue ranges cover less than 15 degrees")
		end
		for tag in t.requiredTags do
			for _, rule in RULES[tag] or {} do
				local field, idx, op, value, msg = rule[1], rule[2], rule[3], rule[4], rule[5]
				local range = if field == "saturation" then sat else t.mood[field]
				local v = range[idx]
				local ok = if op == ">=" then v >= value else v <= value
				if not ok then
					err(`{msg} ({field}[{idx}] = {v}, want {op} {value})`)
				end
			end
		end
		for _, mb in t.moodBoard or {} do
			if items[mb] == nil then
				err(`moodBoard item {mb} missing`)
			end
		end

		-- greedy free room vs random plausible rooms
		local centre = Greedy.moodCentre(t)
		local moodFn = if useDecor
			then function(room: any): any
				return Lighting.estimateMood(room, catalog)
			end
			else function(_room: any): any
				return centre
			end
		local nWalls = if template then #template.floorPolygon else 4
		local budget = if template
			then polygonArea(template.floorPolygon, template.sizes.M or 1) * FLOOR_BUDGET_SHARE
			else 160
		local _, best = Greedy.build(t, catalog, cfg, {
			filter = isFree,
			itemCap = limits.itemCap,
			lightCap = limits.lightCap,
			floorBudget = budget,
			walls = nWalls,
			moodFn = moodFn,
			times = { 12, 17, 21 },
		})
		local rng = Rng.new(#id * 131 + 7)
		local samples = {}
		for _ = 1, RANDOM_ROOMS do
			local room = Greedy.randomRoom(t, catalog, rng, { lightCap = limits.lightCap, walls = nWalls })
			table.insert(samples, ThemeMatch.compute(room, t, catalog, cfg, moodFn(room)).total)
		end
		table.sort(samples)
		local p75 = samples[math.ceil(#samples * 0.75)]
		local median = samples[math.ceil(#samples * 0.5)]
		if best.total < p75 then
			err(string.format("free greedy room %.1f below random p75 %.1f", best.total, p75))
		end
		if best.total < MIN_GREEDY then
			err(string.format("free greedy room %.1f below minimum %d", best.total, MIN_GREEDY))
		end
		local missing = {}
		for tag in t.requiredTags do
			if (best.tagHits[tag] or 0) < 2 then
				table.insert(missing, tag)
			end
		end
		if #missing > 0 then
			table.sort(missing)
			table.insert(warnings, `{id}: free greedy room has < 2 items for {table.concat(missing, ", ")}`)
		end
		table.insert(rows, { id = id, greedy = best.total, p75 = p75, median = median, mood = best.moodFit })
	end
end

print(string.format("%-26s %8s %8s %8s %6s", "theme", "greedy", "rand p75", "median", "mood"))
for _, r in rows do
	print(string.format("%-26s %8.1f %8.1f %8.1f %6.1f", r.id, r.greedy, r.p75, r.median, r.mood))
end
for _, w in warnings do
	print("WARN " .. w)
end
for _, e in errors do
	print("ERROR " .. e)
end
print(
	string.format(
		"theme linter: %d themes, %d items (%s mood), %d error(s), %d warning(s)",
		#rows,
		#catalog:all(),
		if useDecor then "Decor" else "target-centre",
		#errors,
		#warnings
	)
)
process.exit(if #errors == 0 then 0 else 1)
