--!strict
--[[
	Greedy "best effort" room builder and random "plausible player" rooms, used
	by the theme linter (brief §19 DoD: free items reach a top-quartile Theme
	Match) and by the scoring simulator's anti-stuffing checks.

	Greedy.build(theme, catalog, cfg, opts) -> (RoomState, ThemeMatchBreakdown)
	  Adds, one at a time, the allowed item with the largest Theme Match gain,
	  within the item cap, light cap and a floor-area budget. Item colours stay
	  at their defaults; only wall and floor finishes are set to the theme palette.
	Greedy.randomRoom(theme, catalog, rng, opts) -> RoomState
]]
local Types = require("../../src/shared/Types")
local ThemeMatch = require("../../src/shared/Scoring/ThemeMatch")
local Color = require("../../src/shared/Scoring/Color")
local Fixtures = require("../scoring-simulator/Fixtures")
local Rng = require("../scoring-simulator/Rng")

type ThemeDef = Types.ThemeDef
type ItemDef = Types.ItemDef
type RoomState = Types.RoomState

export type Opts = {
	filter: ((def: ItemDef) -> boolean)?,
	itemCap: number?,
	lightCap: number?,
	floorBudget: number?, -- studs² of floor footprint allowed
	maxItems: number?,
	walls: number?,
	mood: ThemeMatch.MoodInfo?,
	moodFn: ((room: RoomState) -> ThemeMatch.MoodInfo)?,
	minGain: number?,
	times: { number }?, -- ambient times of day to try (best wins); default { 20 }
	timeOfDay: number?,
}

local Greedy = {}

function Greedy.moodCentre(theme: ThemeDef): ThemeMatch.MoodInfo
	return {
		brightness = (theme.mood.brightness[1] + theme.mood.brightness[2]) / 2,
		warmth = (theme.mood.warmth[1] + theme.mood.warmth[2]) / 2,
	}
end

function Greedy.paletteColor(theme: ThemeDef, i: number, value: number): string
	local ranges = theme.palette.hueRanges
	local r = ranges[((i - 1) % #ranges) + 1]
	local sat = (theme.palette.saturation[1] + theme.palette.saturation[2]) / 2
	return Color.hsvToHex(Color.rangeCentre(r[1], r[2]), sat, value)
end

local function themedFinishes(theme: ThemeDef, nWalls: number): ({ [number]: any }, any)
	local walls = {}
	for i = 1, nWalls do
		walls[i] = Fixtures.wall(Greedy.paletteColor(theme, 1, 0.8))
	end
	local floor =
		{ style = "planks", color = Greedy.paletteColor(theme, 2, 0.5), material = { material = "wood" } }
	return walls, floor
end

local function onFloorOnly(def: ItemDef): boolean
	local surfaces: { any } = def.surfaces
	return table.find(surfaces, "wall") == nil and table.find(surfaces, "ceiling") == nil
end

local buildAt: (ThemeDef, any, any, Opts) -> (RoomState, any)

function Greedy.build(theme: ThemeDef, catalog: any, cfg: any, o: Opts?): (RoomState, any)
	local opts: Opts = o or {}
	local bestRoom, bestB = nil, nil
	for _, tod in opts.times or { 20 } do
		local oo = table.clone(opts)
		oo.timeOfDay = tod
		local r, b = buildAt(theme, catalog, cfg, oo)
		if bestB == nil or b.total > bestB.total then
			bestRoom, bestB = r, b
		end
	end
	return bestRoom :: RoomState, bestB
end

function buildAt(theme: ThemeDef, catalog: any, cfg: any, opts: Opts): (RoomState, any)
	local filter: (ItemDef) -> boolean = opts.filter or function(_d: ItemDef): boolean
		return true
	end
	local itemCap = opts.itemCap or 150
	local lightCap = opts.lightCap or 12
	local floorBudget = opts.floorBudget or 200
	local maxItems = math.min(opts.maxItems or 40, itemCap)
	local minGain = opts.minGain or 0.05
	local walls, floor = themedFinishes(theme, opts.walls or 4)

	-- Candidates: anything carrying a relevant tag, plus one item per category for variety.
	local relevant: { [string]: boolean } = {}
	for t in theme.requiredTags do
		relevant[t] = true
	end
	for t in theme.bonusTags do
		relevant[t] = true
	end
	local candidates: { ItemDef } = {}
	local seenCat: { [string]: boolean } = {}
	for _, def in catalog:all() do
		if filter(def) then
			local rel = false
			for t in def.themeTags do
				if relevant[t] then
					rel = true
				end
			end
			local off = false
			for t in def.themeTags do
				if theme.offThemeTags[t] then
					off = true
				end
			end
			if (rel or not seenCat[def.category]) and not (off and not rel) then
				seenCat[def.category] = true
				table.insert(candidates, def)
			end
		end
	end

	local placements: { Fixtures.Placement } = {}
	local lights, floorUsed = 0, 0
	local function roomOf(extra: string?): RoomState
		local ps = table.clone(placements)
		if extra then
			table.insert(ps, { itemId = extra })
		end
		return Fixtures.room(ps, { walls = walls, floor = floor, timeOfDay = opts.timeOfDay })
	end
	local function score(room: RoomState): any
		local mood = if opts.moodFn then opts.moodFn(room) else (opts.mood or Greedy.moodCentre(theme))
		return ThemeMatch.compute(room, theme, catalog, cfg, mood)
	end
	local best = score(roomOf(nil))
	while #placements < maxItems do
		local pick: ItemDef? = nil
		local pickB: any = nil
		for _, def in candidates do
			local isLight = def.light ~= nil
			local area = if onFloorOnly(def) then def.footprint[1] * def.footprint[2] else 0
			if (not isLight or lights < lightCap) and floorUsed + area <= floorBudget then
				local b = score(roomOf(def.id))
				if b.total > (if pickB then pickB.total else best.total + minGain) then
					pick, pickB = def, b
				end
			end
		end
		if pick == nil then
			break
		end
		local chosen = pick :: ItemDef
		table.insert(placements, { itemId = chosen.id })
		if chosen.light then
			lights += 1
		end
		if onFloorOnly(chosen) then
			floorUsed += chosen.footprint[1] * chosen.footprint[2]
		end
		best = pickB
	end
	return roomOf(nil), best
end

-- A plausible player room: 8..30 items, about half picked from on-theme items,
-- finishes half the time near the palette, default item colours.
function Greedy.randomRoom(theme: ThemeDef, catalog: any, rng: Rng.Rng, o: Opts?): RoomState
	local opts: Opts = o or {}
	local all: { ItemDef } = {}
	local themed: { ItemDef } = {}
	for _, def in catalog:all() do
		if opts.filter == nil or opts.filter(def) then
			table.insert(all, def)
			for t in def.themeTags do
				if theme.requiredTags[t] or theme.bonusTags[t] then
					table.insert(themed, def)
					break
				end
			end
		end
	end
	local n = rng:int(8, 30)
	local ps: { Fixtures.Placement } = {}
	local lights = 0
	for _ = 1, n do
		local def = if #themed > 0 and rng:next() < 0.5 then rng:pick(themed) else rng:pick(all)
		if def.light == nil or lights < (opts.lightCap or 12) then
			if def.light then
				lights += 1
			end
			table.insert(ps, { itemId = def.id })
		end
	end
	local walls = {}
	local paint = if rng:next() < 0.5
		then Greedy.paletteColor(theme, 1, 0.8)
		else Color.hsvToHex(rng:next() * 360, rng:next() * 0.7, 0.5 + rng:next() * 0.4)
	for i = 1, opts.walls or 4 do
		walls[i] = Fixtures.wall(paint)
	end
	local floor = {
		style = "planks",
		color = Color.hsvToHex(rng:next() * 360, rng:next() * 0.6, 0.3 + rng:next() * 0.4),
		material = { material = "wood" },
	}
	return Fixtures.room(ps, { walls = walls, floor = floor })
end

return Greedy
