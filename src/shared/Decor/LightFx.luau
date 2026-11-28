--!strict
--[[
	Decor/LightFx — pure light animation maths (wave 2, perk "light_anim").

	LightSettings.anim ∈ { "none", "flicker", "pulse", "chase", "twinkle" }
	(nil = none) and animSpeed ∈ [0.25, 4] (data/decor.json lighting.fx.speed).
	The server only stores and validates them; the client renders the
	animation by scaling each Light's Brightness by LightFx.factor every step.

	  LightFx.validate(p, fxCfg) -> (anim?, speed?, reason?)  p = { anim, animSpeed? }
	  LightFx.carry(old, new) -> new                           keeps old anim fields on a re-tint
	  LightFx.factor(anim, speed, t, seed, index, minFactor?) -> 0..1 brightness multiplier
	      seed  = per-light integer (e.g. uid): de-synchronises flicker/twinkle
	      index = position of the light in its room (sorted by uid): drives chase
	  LightFx.stepSeconds(qualityLevel, fxCfg) -> seconds between client updates
	  LightFx.hash(n) -> [0, 1)                                integer hash

	Every animation is a pure function of time, so all clients agree and a
	lowered step rate just samples it less often.
]]

local LightFx = {}

LightFx.ANIMS = { "none", "flicker", "pulse", "chase", "twinkle" }

local VALID: { [string]: boolean } =
	{ none = true, flicker = true, pulse = true, chase = true, twinkle = true }

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

function LightFx.validate(p: any, cfg: any): (string?, number?, string?)
	if type(p) ~= "table" or type(p.anim) ~= "string" or not VALID[p.anim] then
		return nil, nil, "bad_anim"
	end
	local range: { number } = (cfg and cfg.speed) or { 0.25, 4 }
	local speed = p.animSpeed
	if speed == nil then
		speed = (cfg and cfg.defaultSpeed) or 1
	end
	if not finite(speed) then
		return nil, nil, "bad_speed"
	end
	return p.anim, math.clamp(speed, range[1], range[2]), nil
end

function LightFx.carry(old: any, new: any): any
	if type(old) == "table" and old.anim ~= nil and old.anim ~= "none" then
		local out = table.clone(new)
		out.anim = old.anim
		out.animSpeed = old.animSpeed
		return out
	end
	return new
end

function LightFx.hash(n: number): number
	local h = math.floor(n) % 2147483647
	h = (h * 1103515245 + 12345) % 2147483648
	h = (h * 1103515245 + 12345) % 2147483648
	return (h // 65536) % 32768 / 32768
end

local function smooth(a: number, b: number, f: number): number
	local s = f * f * (3 - 2 * f)
	return a + (b - a) * s
end

function LightFx.factor(
	anim: string?,
	speed: number?,
	t: number,
	seed: number,
	index: number,
	minFactor: number?
): number
	local lo = minFactor or 0.15
	local sp = if finite(speed) then math.clamp(speed :: number, 0.25, 4) else 1
	local x = t * sp
	local f: number
	if anim == "flicker" then
		-- value noise at 10 Hz plus rare short dips (candle / failing bulb)
		local k = x * 10
		local i = math.floor(k)
		local a = LightFx.hash(i + seed * 7919)
		local b = LightFx.hash(i + 1 + seed * 7919)
		f = 0.7 + 0.3 * smooth(a, b, k - i)
		if LightFx.hash(i * 3 + seed) < 0.06 then
			f *= 0.45
		end
	elseif anim == "pulse" then
		local phase = LightFx.hash(seed) * 0.25
		f = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(2 * math.pi * (x * 0.5 + phase)))
	elseif anim == "chase" then
		-- a bright window travels across the lights in index order
		local pos = (x * 1.5 - index * 0.2) % 1
		local w = 0.35
		if pos < w then
			f = 0.25 + 0.75 * math.sin(math.pi * pos / w)
		else
			f = 0.25
		end
	elseif anim == "twinkle" then
		local k = x * 2.5 + LightFx.hash(seed + 17)
		local slot = math.floor(k)
		local frac = k - slot
		if LightFx.hash(slot * 31 + seed * 131) > 0.62 then
			f = 0.45 + 0.55 * (1 - math.abs(frac * 2 - 1))
		else
			f = 0.45
		end
	else
		return 1
	end
	return math.clamp(f, lo, 1)
end

function LightFx.stepSeconds(qualityLevel: number?, cfg: any): number
	local steps = (cfg and cfg.stepSeconds) or { high = 0.033, medium = 0.066, low = 0.15 }
	local q = qualityLevel or 10
	if q <= ((cfg and cfg.lowQualityLevel) or 3) then
		return steps.low
	elseif q <= ((cfg and cfg.mediumQualityLevel) or 6) then
		return steps.medium
	end
	return steps.high
end

return LightFx
