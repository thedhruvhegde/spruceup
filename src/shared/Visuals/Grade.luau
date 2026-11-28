--!strict
--[[
	Visuals/Grade — colour-grading maths for world presets (pure).

	Colours are "#RRGGBB" strings; channels are returned as 0..1 numbers so the
	client can build Color3.new(r, g, b) directly.

	  Grade.isHex(s)                    -> boolean
	  Grade.toRGB(hex)                  -> (r, g, b) 0..1 (invalid -> white)
	  Grade.fromRGB(r, g, b)            -> hex (clamped)
	  Grade.lerp(a, b, t) / lerpHex     -> number / hex (t clamped 0..1)
	  Grade.lerpClock(a, b, t)          -> hours, shortest way round the 24 h dial
	  Grade.luminance(hex)              -> 0..1 relative luminance (WCAG, linear)
	  Grade.saturate(hex, factor)       -> hex; 0 = grey, 1 = unchanged, >1 = punchier
	  Grade.warmth(hex, amount)         -> hex; amount -1 (cool blue) .. +1 (warm amber)
	  Grade.multiply(a, b)              -> hex; channel-wise product (tint stacking)
	  Grade.ease(t)                     -> smoothstep-like ease in/out (0..1)
]]

local Grade = {}

local WARM = { 1.0, 0.82, 0.6 }
local COOL = { 0.72, 0.84, 1.0 }

function Grade.isHex(s: any): boolean
	return type(s) == "string" and string.match(s, "^#%x%x%x%x%x%x$") ~= nil
end

function Grade.toRGB(hex: string): (number, number, number)
	if not Grade.isHex(hex) then
		return 1, 1, 1
	end
	local r = tonumber(string.sub(hex, 2, 3), 16) :: number
	local g = tonumber(string.sub(hex, 4, 5), 16) :: number
	local b = tonumber(string.sub(hex, 6, 7), 16) :: number
	return r / 255, g / 255, b / 255
end

function Grade.fromRGB(r: number, g: number, b: number): string
	local function c(x: number): number
		if x ~= x then
			return 0
		end
		return math.clamp(math.floor(x * 255 + 0.5), 0, 255)
	end
	return string.format("#%02X%02X%02X", c(r), c(g), c(b))
end

function Grade.lerp(a: number, b: number, t: number): number
	t = math.clamp(t, 0, 1)
	return a + (b - a) * t
end

function Grade.lerpHex(a: string, b: string, t: number): string
	local r1, g1, b1 = Grade.toRGB(a)
	local r2, g2, b2 = Grade.toRGB(b)
	return Grade.fromRGB(Grade.lerp(r1, r2, t), Grade.lerp(g1, g2, t), Grade.lerp(b1, b2, t))
end

-- Interpolates clock hours the short way round (22 -> 2 passes midnight).
function Grade.lerpClock(a: number, b: number, t: number): number
	local d = (b - a) % 24
	if d > 12 then
		d -= 24
	end
	return (a + d * math.clamp(t, 0, 1)) % 24
end

local function linear(c: number): number
	return if c <= 0.03928 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4
end

function Grade.luminance(hex: string): number
	local r, g, b = Grade.toRGB(hex)
	return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
end

function Grade.saturate(hex: string, factor: number): string
	local r, g, b = Grade.toRGB(hex)
	local y = 0.299 * r + 0.587 * g + 0.114 * b
	return Grade.fromRGB(y + (r - y) * factor, y + (g - y) * factor, y + (b - y) * factor)
end

function Grade.warmth(hex: string, amount: number): string
	amount = math.clamp(amount, -1, 1)
	local target = if amount >= 0 then WARM else COOL
	local k = math.abs(amount)
	local r, g, b = Grade.toRGB(hex)
	return Grade.fromRGB(
		r * (1 + (target[1] - 1) * k),
		g * (1 + (target[2] - 1) * k),
		b * (1 + (target[3] - 1) * k)
	)
end

function Grade.multiply(a: string, b: string): string
	local r1, g1, b1 = Grade.toRGB(a)
	local r2, g2, b2 = Grade.toRGB(b)
	return Grade.fromRGB(r1 * r2, g1 * g2, b1 * b2)
end

function Grade.ease(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

return Grade
