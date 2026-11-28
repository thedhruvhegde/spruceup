--!strict
--[[
	UI/Settings — player UI settings: defaults, bounds and sanitising (pure).

	The persisted shape matches Data's profile.settings (Shared/Data/Schema)
	and Economy's `SaveSettings` remote (Remotes/Ext/Economy.luau):
	  { textScale 0.8..1.5, reducedMotion, colorblind, musicVolume 0..1, sfxVolume 0..1 }
	`uiCues` is a client-only extra (not sent; stripped by toWire).
]]

export type UISettings = {
	textScale: number,
	reducedMotion: boolean,
	colorblind: boolean,
	musicVolume: number,
	sfxVolume: number,
	uiCues: boolean,
}

export type WireSettings = {
	textScale: number,
	reducedMotion: boolean,
	colorblind: boolean,
	musicVolume: number,
	sfxVolume: number,
}

local Settings = {}

Settings.TEXT_SCALE = { 0.8, 1.5 }

function Settings.defaults(): UISettings
	return {
		textScale = 1,
		reducedMotion = false,
		colorblind = false,
		musicVolume = 0.6,
		sfxVolume = 0.8,
		uiCues = true,
	}
end

local function num(v: any, lo: number, hi: number, d: number): number
	if type(v) ~= "number" or v ~= v then
		return d
	end
	return math.clamp(v, lo, hi)
end

local function bool(v: any, d: boolean): boolean
	if type(v) == "boolean" then
		return v
	end
	return d
end

-- Accepts anything (stored profile data, older versions) and returns a valid table.
function Settings.sanitize(raw: any): UISettings
	local d = Settings.defaults()
	if type(raw) ~= "table" then
		return d
	end
	local cb = raw.colorblind
	if cb == nil then
		cb = raw.colorBlind -- tolerate the camelCase spelling
	end
	if type(cb) == "string" then
		cb = cb ~= "off"
	end
	return {
		textScale = num(raw.textScale, Settings.TEXT_SCALE[1], Settings.TEXT_SCALE[2], d.textScale),
		reducedMotion = bool(raw.reducedMotion, d.reducedMotion),
		colorblind = bool(cb, d.colorblind),
		musicVolume = num(raw.musicVolume, 0, 1, d.musicVolume),
		sfxVolume = num(raw.sfxVolume, 0, 1, d.sfxVolume),
		uiCues = bool(raw.uiCues, d.uiCues),
	}
end

-- Payload for Economy's SaveSettings remote.
function Settings.toWire(s: UISettings): WireSettings
	return {
		textScale = s.textScale,
		reducedMotion = s.reducedMotion,
		colorblind = s.colorblind,
		musicVolume = s.musicVolume,
		sfxVolume = s.sfxVolume,
	}
end

function Settings.equal(a: UISettings, b: UISettings): boolean
	return a.textScale == b.textScale
		and a.reducedMotion == b.reducedMotion
		and a.colorblind == b.colorblind
		and a.musicVolume == b.musicVolume
		and a.sfxVolume == b.sfxVolume
		and a.uiCues == b.uiCues
end

function Settings.with(s: UISettings, key: string, value: any): UISettings
	local t: any = table.clone(s)
	t[key] = value
	return Settings.sanitize(t)
end

return Settings
