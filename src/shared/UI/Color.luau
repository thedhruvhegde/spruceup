--!strict
--[[
	UI/Color — "#RRGGBB" helpers for the UI (pure). The client converts the
	returned 0..255 triples to Color3.fromRGB.
]]

local Color = {}

function Color.isHex(s: any): boolean
	return type(s) == "string" and string.match(s, "^#%x%x%x%x%x%x$") ~= nil
end

function Color.toRGB(hex: string): (number, number, number)
	if not Color.isHex(hex) then
		return 0, 0, 0
	end
	return tonumber(string.sub(hex, 2, 3), 16) :: number,
		tonumber(string.sub(hex, 4, 5), 16) :: number,
		tonumber(string.sub(hex, 6, 7), 16) :: number
end

function Color.fromRGB(r: number, g: number, b: number): string
	local function c(x: number): number
		return math.clamp(math.floor(x + 0.5), 0, 255)
	end
	return string.format("#%02X%02X%02X", c(r), c(g), c(b))
end

function Color.lerp(a: string, b: string, t: number): string
	local r1, g1, b1 = Color.toRGB(a)
	local r2, g2, b2 = Color.toRGB(b)
	t = math.clamp(t, 0, 1)
	return Color.fromRGB(r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t)
end

-- Relative luminance (sRGB, WCAG).
function Color.luminance(hex: string): number
	local r, g, b = Color.toRGB(hex)
	local function ch(c: number): number
		local s = c / 255
		return if s <= 0.03928 then s / 12.92 else ((s + 0.055) / 1.055) ^ 2.4
	end
	return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
end

function Color.contrast(a: string, b: string): number
	local la, lb = Color.luminance(a), Color.luminance(b)
	local hi, lo = math.max(la, lb), math.min(la, lb)
	return (hi + 0.05) / (lo + 0.05)
end

-- Picks whichever ink reads better on `bg`.
function Color.inkOn(bg: string, dark: string, light: string): string
	return if Color.contrast(bg, dark) >= Color.contrast(bg, light) then dark else light
end

-- Warm <-> cool slider fallback (when Shared/Decor/Lighting isn't loaded):
-- t = 0 warm, 1 cool, through white in the middle so neutral stays neutral.
function Color.temperature(t: number, warm: string, cool: string): string
	t = math.clamp(t, 0, 1)
	if t < 0.5 then
		return Color.lerp(warm, "#FFFFFF", t * 2)
	end
	return Color.lerp("#FFFFFF", cool, (t - 0.5) * 2)
end

-- Inverse of temperature() for positioning the slider from a light's colour:
-- compares red vs blue balance. Returns 0..1.
function Color.temperatureOf(hex: string): number
	local r, _, b = Color.toRGB(hex)
	if r + b == 0 then
		return 0.5
	end
	return math.clamp(0.5 + (b - r) / 255, 0, 1)
end

return Color
