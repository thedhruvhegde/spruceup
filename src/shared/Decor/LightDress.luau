--!strict
--[[
	Decor/LightDress — pure "dressing" for lit items (wave 4): rims on lamp
	shades, a warm SurfaceLight glow on shades, filaments and glassy bulbs for
	string lights. Render.lightFor applies the result to the item model Art
	builds (parts named after colour slots: "shade", "bulb", "bulbs").
	`cfg` = data/decor.json render.lod.lightDress.

	  LightDress.shade(size, isCylinder, detail?, cfg) -> ShadeDress
	      size = {x, y, z} of the shade part. Cylinders run along local X
	      (Roblox), blocks are treated as running along local Y.
	      ShadeDress = { rims = { Rim }, glow = Glow? }
	      Rim = { axis = "x"|"y", offset, length, scale }   offset along the axis from the centre
	      Glow = { face = "Bottom"|"Left", angle, brightness }   brightness is a multiplier of the light's
	  LightDress.bulb(size, detail?, cfg) -> BulbDress
	      BulbDress = { glassy: boolean, filament: { size = {x,y,z}, color }? }
	  LightDress.warm(hex, cfg) -> hex     the shade glow colour (light colour pulled warm)
	  LightDress.maxBulbs(cfg) -> number   dressing stops after this many bulbs per item
	  LightDress.partCount(dress) -> number extra instances a dress adds (budget tests)

	low: nothing; med: rims + warm glow + glassy bulbs; high: + filaments.
]]

local Color = require("./Color")
local Detail = require("./Detail")

export type Rim = { axis: string, offset: number, length: number, scale: number }
export type Glow = { face: string, angle: number, brightness: number }
export type ShadeDress = { rims: { Rim }, glow: Glow? }
export type BulbDress = { glassy: boolean, filament: { size: { number }, color: string }? }

local LightDress = {}

function LightDress.shade(size: { number }, isCylinder: boolean, detail: string?, cfg: any): ShadeDress
	local out: ShadeDress = { rims = {} }
	local lvl = Detail.level(detail)
	if lvl < 2 then
		return out
	end
	local axis = if isCylinder then "x" else "y"
	local L = if isCylinder then size[1] else size[2]
	local t = math.min(cfg.rimStuds, L * 0.2)
	for _, sgn in { -1, 1 } do
		table.insert(
			out.rims,
			{ axis = axis, offset = sgn * (L / 2 - t / 2), length = t, scale = cfg.rimScale }
		)
	end
	-- glow points out of the shade's open end: -X end for cylinders (Left), Bottom for blocks
	out.glow = {
		face = if isCylinder then "Left" else "Bottom",
		angle = cfg.glowAngle,
		brightness = cfg.glowBrightness,
	}
	return out
end

function LightDress.bulb(size: { number }, detail: string?, cfg: any): BulbDress
	local lvl = Detail.level(detail)
	local out: BulbDress = { glassy = lvl >= 2 }
	if lvl >= 3 then
		local m = math.min(size[1], size[2], size[3])
		out.filament = { size = { m * 0.12, m * 0.5, m * 0.12 }, color = cfg.filamentColor }
	end
	return out
end

function LightDress.warm(hex: string, cfg: any): string
	return Color.lerp(Color.normalize(hex) or "#FFFFFF", cfg.warmColor, cfg.warmMix)
end

function LightDress.maxBulbs(cfg: any): number
	return cfg.maxBulbs
end

function LightDress.partCount(dress: any): number
	local n = 0
	if dress.rims then
		n += #dress.rims
	end
	if dress.glow then
		n += 1
	end
	if dress.filament then
		n += 1
	end
	return n
end

return LightDress
