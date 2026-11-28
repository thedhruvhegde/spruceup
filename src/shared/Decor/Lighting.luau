--!strict
--[[
	Decor/Lighting — pure light maths (brief §8 lighting).

	  Lighting.configure(decorCfg, limits)          stores defaults for 2-arg estimateMood
	  Lighting.clampSettings(s, limits) -> LightSettings
	  Lighting.clampTime(t, limits) -> number
	  Lighting.temperatureToHex(t, stops) -> hex   (t 0 = warm .. 1 = cool, piecewise-linear)
	  Lighting.hexToTemperature(hex, stops) -> t   (nearest sample; for slider init)
	  Lighting.warmthOf(hex) -> 0..1
	  Lighting.daylight(timeOfDay, limits) -> 0..1
	  Lighting.presetLights(room, preset, catalog, decorCfg, limits) -> { [uid]: LightSettings }
	  Lighting.estimateMood(room, catalog, cfg?) -> { brightness: 0..1, warmth: 0..1 }

	estimateMood formula (all constants from data/decor.json lighting.mood and
	data/limits.json; Scoring's ThemeMatch consumes the result):

	  For every placed item whose ItemDef has `light` (settings = placed.light,
	  else the def defaults; brightness/range clamped by limits):
	      P_i = brightness_i * sqrt(range_i)                 -- light "power"
	      w_i = clamp(0.5 + (R_i - B_i) / 510, 0, 1)         -- colour warmth
	  artificial = 1 - exp(-ΣP_i / lightScale)
	  t          = clamp(room.ambient.timeOfDay, ambientTime)
	  day        = max(0, sin(π * (t - 6) / 12))             -- 0 at 6h/18h, 1 at noon
	  brightness = 1 - (1 - daylightWeight * day) * (1 - artificial)
	  dayWarm    = dayWarmNoon + (dayWarmEdge - dayWarmNoon) * (1 - day)
	  D          = daylightWeight * day * lightScale        -- daylight power
	  warmth     = (ΣP_i*w_i + D*dayWarm) / (ΣP_i + D)       -- neutralWarmth if both 0

	`catalog` is anything with `:get(id) -> ItemDef?` (Catalog.new) or a plain
	{ [id]: ItemDef } map. With no cfg argument the values passed to
	Lighting.configure are used, else the built-in copy of decor.json
	(DEFAULT_MOOD below; a unit test keeps it equal to the data file).
]]

local Color = require("./Color")

export type LightSettings = { color: string, brightness: number, range: number }
export type Stop = { t: number, color: string }
export type MoodCfg = {
	lightScale: number,
	daylightWeight: number,
	dayWarmNoon: number,
	dayWarmEdge: number,
	neutralWarmth: number,
	lightBrightness: { number },
	lightRange: { number },
	ambientTime: { number },
}
export type Mood = { brightness: number, warmth: number }

local Lighting = {}

-- Mirror of data/decor.json lighting.mood + limits.json (kept in sync by tests).
Lighting.DEFAULT_MOOD = {
	lightScale = 25,
	daylightWeight = 0.55,
	dayWarmNoon = 0.45,
	dayWarmEdge = 0.8,
	neutralWarmth = 0.5,
	lightBrightness = { 0, 5 },
	lightRange = { 2, 30 },
	ambientTime = { 6, 22 },
} :: MoodCfg

local configured: MoodCfg? = nil

function Lighting.moodCfg(decorCfg: any, limits: any): MoodCfg
	local m = decorCfg.lighting.mood
	return {
		lightScale = m.lightScale,
		daylightWeight = m.daylightWeight,
		dayWarmNoon = m.dayWarmNoon,
		dayWarmEdge = m.dayWarmEdge,
		neutralWarmth = m.neutralWarmth,
		lightBrightness = limits.lightBrightness,
		lightRange = limits.lightRange,
		ambientTime = limits.ambientTime,
	}
end

function Lighting.configure(decorCfg: any, limits: any)
	configured = Lighting.moodCfg(decorCfg, limits)
end

local function clampRange(v: number, r: { number }): number
	if v ~= v then
		return r[1]
	end
	return math.clamp(v, r[1], r[2])
end

function Lighting.clampTime(t: number, limits: any): number
	return clampRange(t, limits.ambientTime)
end

function Lighting.clampSettings(s: LightSettings, limits: any): LightSettings
	return {
		color = Color.normalize(s.color) or "#FFFFFF",
		brightness = clampRange(s.brightness, limits.lightBrightness),
		range = clampRange(s.range, limits.lightRange),
	}
end

function Lighting.temperatureToHex(t: number, stops: { Stop }): string
	local x = math.clamp(if t ~= t then 0.5 else t, 0, 1)
	if x <= stops[1].t then
		return Color.normalize(stops[1].color) or "#FFFFFF"
	end
	for i = 1, #stops - 1 do
		local a, b = stops[i], stops[i + 1]
		if x <= b.t then
			local span = b.t - a.t
			return Color.lerp(a.color, b.color, if span > 0 then (x - a.t) / span else 0)
		end
	end
	return Color.normalize(stops[#stops].color) or "#FFFFFF"
end

function Lighting.hexToTemperature(hex: string, stops: { Stop }): number
	local c = Color.parse(hex)
	if not c then
		return 0.5
	end
	local best, bestD = 0.5, math.huge
	for i = 0, 100 do
		local t = i / 100
		local s = Color.parse(Lighting.temperatureToHex(t, stops)) :: Color.RGB
		local d = (s.r - c.r) ^ 2 + (s.g - c.g) ^ 2 + (s.b - c.b) ^ 2
		if d < bestD then
			best, bestD = t, d
		end
	end
	return best
end

function Lighting.warmthOf(hex: string): number
	local c = Color.parse(hex)
	if not c then
		return 0.5
	end
	return math.clamp(0.5 + (c.r - c.b) / 510, 0, 1)
end

function Lighting.daylight(timeOfDay: number, limits: any): number
	local t = clampRange(timeOfDay, limits.ambientTime)
	return math.max(0, math.sin(math.pi * (t - 6) / 12))
end

local function catalogGet(catalog: any, id: string): any
	if catalog == nil then
		return nil
	end
	if type(catalog.get) == "function" then
		return catalog:get(id)
	end
	return catalog[id]
end

-- Effective settings of a placed light (placed override, else def defaults).
function Lighting.settingsFor(placed: any, def: any): LightSettings?
	if def == nil or def.light == nil then
		return nil
	end
	local l = placed.light
	if l then
		return { color = l.color, brightness = l.brightness, range = l.range }
	end
	return {
		color = def.light.defaultColor,
		brightness = def.light.defaultBrightness,
		range = def.light.defaultRange,
	}
end

function Lighting.estimateMood(room: any, catalog: any, cfg: MoodCfg?): Mood
	local c: MoodCfg = cfg or configured or Lighting.DEFAULT_MOOD
	local sumP, sumPW = 0, 0
	for _, placed in room.items or {} do
		local s = Lighting.settingsFor(placed, catalogGet(catalog, placed.itemId))
		if s then
			local b = clampRange(s.brightness, c.lightBrightness)
			local r = clampRange(s.range, c.lightRange)
			local p = b * math.sqrt(r)
			sumP += p
			sumPW += p * Lighting.warmthOf(s.color)
		end
	end
	local artificial = 1 - math.exp(-sumP / c.lightScale)
	local tod = if room.ambient and type(room.ambient.timeOfDay) == "number"
		then room.ambient.timeOfDay
		else 12
	local day = Lighting.daylight(tod, c)
	local brightness = 1 - (1 - c.daylightWeight * day) * (1 - artificial)
	local dayWarm = c.dayWarmNoon + (c.dayWarmEdge - c.dayWarmNoon) * (1 - day)
	local d = c.daylightWeight * day * c.lightScale
	local denom = sumP + d
	local warmth = if denom > 0 then (sumPW + d * dayWarm) / denom else c.neutralWarmth
	return { brightness = math.clamp(brightness, 0, 1), warmth = math.clamp(warmth, 0, 1) }
end

-- New LightSettings for every lit item under a mood preset. Lights are visited
-- in ascending uid order so neon colour cycling is deterministic.
function Lighting.presetLights(
	room: any,
	presetName: string,
	catalog: any,
	decorCfg: any,
	limits: any
): { [number]: LightSettings }
	local preset = decorCfg.lighting.presets[presetName]
	local out: { [number]: LightSettings } = {}
	if preset == nil or presetName == "custom" then
		return out
	end
	local uids: { number } = {}
	for uid, placed in room.items or {} do
		local def = catalogGet(catalog, placed.itemId)
		if def and def.light then
			table.insert(uids, uid)
		end
	end
	table.sort(uids)
	for i, uid in uids do
		local placed = room.items[uid]
		local def = catalogGet(catalog, placed.itemId)
		local color: string
		if preset.colors then
			color = preset.colors[(i - 1) % #preset.colors + 1]
		else
			color = Lighting.temperatureToHex(preset.temperature or 0.5, decorCfg.lighting.temperatureStops)
		end
		out[uid] = Lighting.clampSettings({
			color = color,
			brightness = def.light.defaultBrightness * (preset.brightnessMult or 1),
			range = def.light.defaultRange * (preset.rangeMult or 1),
		}, limits)
	end
	return out
end

return Lighting
