--!strict
--[[
	Visuals/Presets — world look presets, theme -> preset mapping and phase
	blending (pure). Data: data/visuals.json (passed in as `cfg`).

	A Preset is a flat-ish table merged over cfg.defaults, so every resolved
	preset carries every key:
	  clockTime, brightness, exposure, ambient, outdoorAmbient, colorShiftTop,
	  envDiffuse, envSpecular,
	  atmosphere      { density, offset, color, decay, glare, haze }   (the "fog")
	  colorCorrection { brightness, contrast, saturation, tint }
	  bloom           { intensity, size, threshold }
	  sunRays         { intensity, spread }
	  dof             { focusDistance, inFocusRadius, nearIntensity, farIntensity }

	API
	  Presets.merge(base, over)                 deep copy of base with over on top
	  Presets.blend(a, b, t)                    numbers lerp, hex colours lerp,
	                                            clockTime the short way round
	  Presets.scale(preset, { ["bloom.intensity"] = 1.2 })
	  Presets.presetIdFor(cfg, themeOrId, themes?) -> presetId
	      explicit theme override > id keyword > theme family > cfg.fallbackPreset
	  Presets.phaseFor(roundPhase) -> "hub"|"intermission"|"build"|"tour"|"podium"
	  Presets.resolve(cfg, themeOrPreset, phase, opts?) -> Resolved
	      themeOrPreset: theme id, ThemeDef, preset id, a preset table, or nil
	      opts = { themes: {[id]: ThemeDef}?, tier: string? }
	  Presets.validate(cfg) -> { string }       data errors (empty = fine)

	Resolved = { preset: Preset, presetId: string, phase: string,
	             skip: {[key]: true}, enabled: {[effect]: boolean} }
	`skip` lists Lighting keys the client must leave alone in that phase (the
	builder's own room ambient owns them during build and tour).
]]

local Grade = require("./Grade")

export type Preset = { [string]: any }
export type Resolved = {
	preset: Preset,
	presetId: string,
	phase: string,
	skip: { [string]: boolean },
	enabled: { [string]: boolean },
}

local Presets = {}

Presets.EFFECTS = { "atmosphere", "colorCorrection", "bloom", "sunRays", "dof" }

-- Per-effect key that decides whether the effect does anything at all.
local STRENGTH: { [string]: string } = {
	bloom = "intensity",
	sunRays = "intensity",
	atmosphere = "density",
}

local PHASES: { [string]: string } = {
	Intermission = "intermission",
	Briefing = "intermission",
	Build = "build",
	Practice = "build",
	Freeplay = "build",
	Lockout = "build",
	Tour = "tour",
	Results = "podium",
}

local function deepCopy(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

function Presets.merge(base: any, over: any): any
	local out = deepCopy(base or {})
	if type(over) ~= "table" then
		return out
	end
	for k, v in over do
		if type(v) == "table" and type(out[k]) == "table" then
			out[k] = Presets.merge(out[k], v)
		else
			out[k] = deepCopy(v)
		end
	end
	return out
end

local function blendValue(key: string, a: any, b: any, t: number): any
	if a == nil then
		return deepCopy(b)
	elseif b == nil then
		return deepCopy(a)
	end
	if type(a) == "number" and type(b) == "number" then
		if key == "clockTime" then
			return Grade.lerpClock(a, b, t)
		end
		return Grade.lerp(a, b, t)
	elseif Grade.isHex(a) and Grade.isHex(b) then
		return Grade.lerpHex(a, b, t)
	elseif type(a) == "table" and type(b) == "table" then
		local out = {}
		for k, v in a do
			out[k] = blendValue(tostring(k), v, b[k], t)
		end
		for k, v in b do
			if out[k] == nil then
				out[k] = deepCopy(v)
			end
		end
		return out
	end
	return deepCopy(if t < 0.5 then a else b)
end

function Presets.blend(a: Preset, b: Preset, t: number): Preset
	return blendValue("", a, b, math.clamp(t, 0, 1))
end

function Presets.scale(preset: Preset, factors: { [string]: number }?): Preset
	local out = deepCopy(preset)
	if factors == nil then
		return out
	end
	for path, f in factors do
		local dot = string.find(path, ".", 1, true)
		if dot then
			local group, key = string.sub(path, 1, dot - 1), string.sub(path, dot + 1)
			local g = out[group]
			if type(g) == "table" and type(g[key]) == "number" then
				g[key] *= f
			end
		elseif type(out[path]) == "number" then
			out[path] *= f
		end
	end
	return out
end

function Presets.phaseFor(roundPhase: string?): string
	return PHASES[roundPhase or ""] or "hub"
end

local function themeOf(themeOrId: any, themes: { [string]: any }?): any
	if type(themeOrId) == "table" then
		return themeOrId
	elseif type(themeOrId) == "string" and themes then
		return themes[themeOrId]
	end
	return nil
end

function Presets.presetIdFor(cfg: any, themeOrId: any, themes: { [string]: any }?): string
	local fallback = cfg.fallbackPreset or "hub"
	local theme = themeOf(themeOrId, themes)
	local id = if type(themeOrId) == "string" then themeOrId elseif theme then theme.id else nil
	if type(id) == "string" then
		local o = cfg.themeOverrides and cfg.themeOverrides[id]
		if type(o) == "string" and cfg.presets[o] then
			return o
		end
		for _, kw in cfg.keywordOverrides or {} do
			if string.find(id, kw.match, 1, true) and cfg.presets[kw.preset] then
				return kw.preset
			end
		end
	end
	local fam = theme and theme.family
	local mapped = type(fam) == "string" and cfg.familyMap and cfg.familyMap[fam]
	if type(mapped) == "string" and cfg.presets[mapped] then
		return mapped
	end
	return fallback
end

-- Nudges a theme preset toward the theme's own mood ranges (brightness and
-- warmth centres): a warm theme gets a slightly amber grade, a dim one a
-- touch less exposure. Small by design; the preset does the heavy lifting.
local function moodAdjust(cfg: any, p: Preset, theme: any): Preset
	local m = theme and theme.mood
	local mc = cfg.mood
	if type(m) ~= "table" or type(mc) ~= "table" then
		return p
	end
	local out = deepCopy(p)
	if type(m.warmth) == "table" and #m.warmth == 2 then
		local w = ((m.warmth[1] + m.warmth[2]) / 2 - 0.5) * 2
		out.colorCorrection.tint = Grade.warmth(out.colorCorrection.tint, w * (mc.warmthTint or 0))
	end
	if type(m.brightness) == "table" and #m.brightness == 2 then
		local b = (m.brightness[1] + m.brightness[2]) / 2 - 0.5
		out.exposure += b * (mc.brightnessExposure or 0)
	end
	return out
end

local function presetTable(cfg: any, key: any, themes: { [string]: any }?): (Preset, string, any)
	if type(key) == "table" and key.family == nil and key.id == nil then
		return Presets.merge(cfg.defaults, key), "custom", nil
	end
	if type(key) == "string" and cfg.presets[key] and not (themes and themes[key]) then
		return Presets.merge(cfg.defaults, cfg.presets[key]), key, nil
	end
	if key == nil then
		local id = cfg.fallbackPreset or "hub"
		return Presets.merge(cfg.defaults, cfg.presets[id]), id, nil
	end
	local theme = themeOf(key, themes)
	local id = Presets.presetIdFor(cfg, key, themes)
	return moodAdjust(cfg, Presets.merge(cfg.defaults, cfg.presets[id]), theme), id, theme
end

function Presets.resolve(cfg: any, themeOrPreset: any, phase: string, opts: any?): Resolved
	local o = opts or {}
	local ph = (cfg.phases and cfg.phases[phase]) or {}
	local themePreset, presetId = presetTable(cfg, themeOrPreset, o.themes)
	local p: Preset
	if type(ph.base) == "string" and cfg.presets[ph.base] then
		local base = Presets.merge(cfg.defaults, cfg.presets[ph.base])
		local mix = if themeOrPreset == nil then 0 else (ph.themeMix or 0)
		p = Presets.blend(base, themePreset, mix)
		if mix < 0.5 then
			presetId = ph.base
		end
	else
		p = themePreset
	end
	p = Presets.merge(p, ph.overrides)
	p = Presets.scale(p, ph.scale)

	local tier = (cfg.tiers and o.tier and cfg.tiers[o.tier]) or {}
	p = Presets.scale(p, tier.scale)

	local disabled: { [string]: boolean } = {}
	for _, e in tier.disable or {} do
		disabled[e] = true
	end
	local enabled: { [string]: boolean } = {}
	for _, e in Presets.EFFECTS do
		local g = p[e]
		local on = type(g) == "table" and not disabled[e]
		if on and STRENGTH[e] then
			on = (g[STRENGTH[e]] or 0) > 0
		elseif on and e == "dof" then
			on = (g.nearIntensity or 0) > 0 or (g.farIntensity or 0) > 0
		end
		enabled[e] = on
	end

	local skip: { [string]: boolean } = {}
	for _, k in ph.skip or {} do
		skip[k] = true
	end
	return { preset = p, presetId = presetId, phase = phase, skip = skip, enabled = enabled }
end

local REQUIRED_TOP = {
	"clockTime",
	"brightness",
	"exposure",
	"ambient",
	"outdoorAmbient",
	"colorShiftTop",
	"envDiffuse",
	"envSpecular",
}

function Presets.validate(cfg: any): { string }
	local errs: { string } = {}
	local function check(cond: boolean, msg: string)
		if not cond then
			table.insert(errs, msg)
		end
	end
	check(type(cfg.defaults) == "table", "missing defaults")
	check(type(cfg.presets) == "table", "missing presets")
	if #errs > 0 then
		return errs
	end
	for _, k in REQUIRED_TOP do
		check(cfg.defaults[k] ~= nil, "defaults." .. k .. " missing")
	end
	for _, e in Presets.EFFECTS do
		check(type(cfg.defaults[e]) == "table", "defaults." .. e .. " missing")
	end
	local function walk(where: string, t: any, ref: any)
		for k, v in t do
			local r = ref[k]
			if r == nil then
				table.insert(errs, where .. "." .. tostring(k) .. " unknown key")
			elseif type(r) == "table" then
				if type(v) ~= "table" then
					table.insert(errs, where .. "." .. tostring(k) .. " must be a table")
				else
					walk(where .. "." .. tostring(k), v, r)
				end
			elseif Grade.isHex(r) then
				check(Grade.isHex(v), where .. "." .. tostring(k) .. " must be #RRGGBB")
			elseif type(r) ~= type(v) then
				table.insert(errs, where .. "." .. tostring(k) .. " wrong type")
			end
		end
	end
	for id, p in cfg.presets do
		walk("presets." .. id, p, cfg.defaults)
		if type(p.clockTime) == "number" then
			check(p.clockTime >= 0 and p.clockTime < 24, "presets." .. id .. ".clockTime out of range")
		end
	end
	for fam, id in cfg.familyMap or {} do
		check(cfg.presets[id] ~= nil, "familyMap." .. fam .. " -> unknown preset " .. tostring(id))
	end
	for theme, id in cfg.themeOverrides or {} do
		check(cfg.presets[id] ~= nil, "themeOverrides." .. theme .. " -> unknown preset " .. tostring(id))
	end
	for i, kw in cfg.keywordOverrides or {} do
		check(
			type(kw.match) == "string" and cfg.presets[kw.preset] ~= nil,
			"keywordOverrides[" .. i .. "] invalid"
		)
	end
	check(cfg.presets[cfg.fallbackPreset or "hub"] ~= nil, "fallbackPreset unknown")
	for name, ph in cfg.phases or {} do
		if ph.base ~= nil then
			check(cfg.presets[ph.base] ~= nil, "phases." .. name .. ".base unknown")
		end
		if ph.overrides then
			walk("phases." .. name .. ".overrides", ph.overrides, cfg.defaults)
		end
	end
	for _, phase in { "hub", "intermission", "build", "tour", "podium" } do
		check(cfg.phases ~= nil and cfg.phases[phase] ~= nil, "phases." .. phase .. " missing")
	end
	return errs
end

return Presets
