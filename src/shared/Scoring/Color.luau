--!strict
--[[
	Scoring/Color — pure "#RRGGBB" -> HSV conversion plus hue helpers used by
	Theme Match palette fit. No Color3 (pure module rule).
]]

local Color = {}

export type HSV = { h: number, s: number, v: number } -- h in [0, 360), s and v in [0, 1]

-- Returns nil for anything that is not exactly "#RRGGBB".
function Color.hexToRgb(hex: string): (number?, number?, number?)
	if type(hex) ~= "string" or not string.match(hex, "^#%x%x%x%x%x%x$") then
		return nil, nil, nil
	end
	local r = tonumber(string.sub(hex, 2, 3), 16) :: number
	local g = tonumber(string.sub(hex, 4, 5), 16) :: number
	local b = tonumber(string.sub(hex, 6, 7), 16) :: number
	return r / 255, g / 255, b / 255
end

function Color.rgbToHsv(r: number, g: number, b: number): HSV
	local maxc = math.max(r, g, b)
	local minc = math.min(r, g, b)
	local d = maxc - minc
	local h = 0
	if d > 1e-9 then
		if maxc == r then
			h = 60 * (((g - b) / d) % 6)
		elseif maxc == g then
			h = 60 * ((b - r) / d + 2)
		else
			h = 60 * ((r - g) / d + 4)
		end
	end
	if h < 0 then
		h += 360
	end
	local s = if maxc > 1e-9 then d / maxc else 0
	return { h = h % 360, s = s, v = maxc }
end

function Color.hexToHsv(hex: string): HSV?
	local r, g, b = Color.hexToRgb(hex)
	if r == nil or g == nil or b == nil then
		return nil
	end
	return Color.rgbToHsv(r, g, b)
end

function Color.hsvToHex(h: number, s: number, v: number): string
	h = h % 360
	local c = v * s
	local x = c * (1 - math.abs((h / 60) % 2 - 1))
	local m = v - c
	local r, g, b
	if h < 60 then
		r, g, b = c, x, 0
	elseif h < 120 then
		r, g, b = x, c, 0
	elseif h < 180 then
		r, g, b = 0, c, x
	elseif h < 240 then
		r, g, b = 0, x, c
	elseif h < 300 then
		r, g, b = x, 0, c
	else
		r, g, b = c, 0, x
	end
	local function byte(u: number): number
		return math.clamp(math.floor((u + m) * 255 + 0.5), 0, 255)
	end
	return string.format("#%02X%02X%02X", byte(r), byte(g), byte(b))
end

-- Degrees outside the hue range [lo, hi] (wraps when lo > hi); 0 when inside.
function Color.hueDistance(h: number, lo: number, hi: number): number
	h = h % 360
	local inside
	if lo <= hi then
		inside = h >= lo and h <= hi
	else
		inside = h >= lo or h <= hi
	end
	if inside then
		return 0
	end
	local function circ(a: number, b: number): number
		local d = math.abs(a - b) % 360
		return math.min(d, 360 - d)
	end
	return math.min(circ(h, lo), circ(h, hi))
end

-- Centre hue of a range (wrap-aware).
function Color.rangeCentre(lo: number, hi: number): number
	if lo <= hi then
		return (lo + hi) / 2
	end
	return ((lo + hi + 360) / 2) % 360
end

local HUE_NAMES: { { any } } = {
	{ 15, "red" },
	{ 40, "orange" },
	{ 65, "yellow" },
	{ 160, "green" },
	{ 195, "teal" },
	{ 250, "blue" },
	{ 290, "purple" },
	{ 335, "pink" },
	{ 361, "red" },
}

function Color.hueName(h: number): string
	h = h % 360
	for _, e in HUE_NAMES do
		if h < (e[1] :: number) then
			return e[2] :: string
		end
	end
	return "red"
end

return Color
