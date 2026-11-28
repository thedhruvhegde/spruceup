--!strict
--[[
	Decor/Color — pure "#RRGGBB" helpers shared by the Decor modules.
	No Roblox APIs: colours stay hex strings; renderers convert with Color3.fromHex.
]]

local Color = {}

export type RGB = { r: number, g: number, b: number } -- 0..255 each

function Color.isHex(s: any): boolean
	return type(s) == "string" and #s == 7 and string.match(s, "^#%x%x%x%x%x%x$") ~= nil
end

function Color.parse(hex: string): RGB?
	if not Color.isHex(hex) then
		return nil
	end
	local r = tonumber(string.sub(hex, 2, 3), 16)
	local g = tonumber(string.sub(hex, 4, 5), 16)
	local b = tonumber(string.sub(hex, 6, 7), 16)
	if r == nil or g == nil or b == nil then
		return nil
	end
	return { r = r, g = g, b = b }
end

local function byte(v: number): number
	return math.clamp(math.floor(v + 0.5), 0, 255)
end

function Color.format(c: RGB): string
	return string.format("#%02X%02X%02X", byte(c.r), byte(c.g), byte(c.b))
end

-- Normalises case ("#ffaa00" -> "#FFAA00"); returns nil for invalid input.
function Color.normalize(hex: string): string?
	local c = Color.parse(hex)
	return if c then Color.format(c) else nil
end

function Color.lerp(a: string, b: string, t: number): string
	local ca = Color.parse(a) or { r = 0, g = 0, b = 0 }
	local cb = Color.parse(b) or { r = 0, g = 0, b = 0 }
	local k = math.clamp(t, 0, 1)
	return Color.format({
		r = ca.r + (cb.r - ca.r) * k,
		g = ca.g + (cb.g - ca.g) * k,
		b = ca.b + (cb.b - ca.b) * k,
	})
end

-- Mean colour of a list of hex strings (invalid entries are skipped).
function Color.average(list: { string }): string?
	local r, g, b, n = 0, 0, 0, 0
	for _, h in list do
		local c = Color.parse(h)
		if c then
			r += c.r
			g += c.g
			b += c.b
			n += 1
		end
	end
	if n == 0 then
		return nil
	end
	return Color.format({ r = r / n, g = g / n, b = b / n })
end

-- Relative luminance 0..1 (sRGB approximation, no gamma).
function Color.luminance(hex: string): number
	local c = Color.parse(hex)
	if not c then
		return 0
	end
	return (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) / 255
end

-- Deterministic brightness jitter in [-amount, amount] keyed by an integer seed.
function Color.jitter(hex: string, amount: number, seed: number): string
	local c = Color.parse(hex)
	if not c then
		return hex
	end
	-- cheap integer hash -> [-1, 1]
	local h = (seed * 2654435761) % 4294967296
	h = (h // 65536) % 2001
	local f = 1 + amount * ((h - 1000) / 1000)
	return Color.format({ r = c.r * f, g = c.g * f, b = c.b * f })
end

return Color
