--!strict
--[[
	tools/uisim/Text.luau — text measurement for the UI simulator.

	Metrics: tools/uisim/FontMetrics.luau holds real advance widths (1/1000 em) for Nunito, the
	family data/ui.json uses, measured in Chromium by tools/uisim/gen_metrics.js for weights
	Regular..Black, with the same fallback stack as the HTML renderer (DejaVu Sans for symbols,
	Noto Color Emoji for emoji). A string's width is the sum of its glyph advances x TextSize.
	Kerning is ignored (sums run ~1-3% wide on kerned pairs, which errs towards reporting overflow).
	Line height = TextSize x LineHeight (Roblox measures LineHeight in em), so a single line's
	TextBounds.Y equals TextSize at the default LineHeight of 1.

	Wrapping follows Roblox: break at spaces; a word wider than the box is broken between
	characters; explicit newlines always break. RichText tags are stripped and entities decoded
	(<font size> and <b> are ignored: an approximation).

	API
	  Text.width(s, size, weight) -> px
	  Text.measure(s, size, weight, wrapWidth?, lineHeight?) -> (w, h, lines: {{text, w}})
	  Text.scaled(s, boxW, boxH, weight, wrapped, minSize?, maxSize?, lineHeight?) -> size
	  Text.plain(s, richText) -> string
	  Text.weightName(fontFace) -> "Medium" | ...
]]
local Metrics = require("./FontMetrics") :: any

local Text = {}

local WEIGHTS = {
	Thin = "Regular",
	ExtraLight = "Regular",
	Light = "Regular",
	Regular = "Regular",
	Medium = "Medium",
	SemiBold = "SemiBold",
	Bold = "Bold",
	ExtraBold = "ExtraBold",
	Heavy = "Black",
	Black = "Black",
}

function Text.weightName(font: any): string
	if font == nil then
		return "Regular"
	end
	local ok, w = pcall(function()
		return font.Weight.Name
	end)
	if ok and type(w) == "string" then
		return WEIGHTS[w] or "Medium"
	end
	return "Medium"
end

-- advance for one code point, in 1/1000 em
local cache: { [string]: { [number]: number } } = {}
local function adv(weight: string, cp: number): number
	local wc = cache[weight]
	if wc == nil then
		wc = {}
		cache[weight] = wc
	end
	local v = wc[cp]
	if v then
		return v
	end
	local tab = (Metrics[weight] or Metrics.Medium).adv
	local a = tab[utf8.char(cp)]
	if a == nil then
		if cp == 0xFE0F or cp == 0xFE0E or cp == 0x200D or cp == 0x200B then
			a = 0
		elseif cp >= 0x1F000 then
			a = 1248 -- colour emoji (measured: Noto Color Emoji advance at Nunito size)
		elseif cp >= 0x2000 then
			a = 840 -- symbol from the fallback font
		else
			a = tab["n"] or 560
		end
	end
	wc[cp] = a
	return a
end
Text.advance = adv

local ENT = { lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }
function Text.plain(s: string, rich: boolean?): string
	if not rich then
		return s
	end
	local out = string.gsub(s, "<br%s*/?>", "\n")
	out = string.gsub(out, "<[^>]*>", "")
	out = string.gsub(out, "&(%a+);", function(e)
		return ENT[e] or ("&" .. e .. ";")
	end)
	return out
end

local function codes(s: string): { number }
	local t = {}
	local ok = pcall(function()
		for _, c in utf8.codes(s) do
			table.insert(t, c)
		end
	end)
	if not ok then
		t = {}
		for i = 1, #s do
			table.insert(t, string.byte(s, i))
		end
	end
	return t
end

function Text.width(s: string, size: number, weight: string): number
	local sum = 0
	for _, c in codes(s) do
		sum += adv(weight, c)
	end
	return sum * size / 1000
end

-- Returns lines as { text, w } and the bounding size.
function Text.measure(
	s: string,
	size: number,
	weight: string,
	wrapWidth: number?,
	lineHeight: number?
): (number, number, { { text: string, w: number } })
	local lh = size * (lineHeight or 1)
	local lines: { { text: string, w: number } } = {}
	local scale = size / 1000
	for para in string.gmatch(s .. "\n", "(.-)\n") do
		if wrapWidth == nil then
			table.insert(lines, { text = para, w = Text.width(para, size, weight) })
		else
			local limit = math.max(wrapWidth, 1) + 0.01
			local cps = codes(para)
			local cur, curW = {}, 0
			local lastSpace = 0 -- index in cur after which we can break
			local function flush(upto: number)
				local t = {}
				local wsum = 0
				for i = 1, upto do
					table.insert(t, utf8.char(cur[i]))
				end
				-- trailing spaces do not count towards the width
				local j = upto
				while j >= 1 and cur[j] == 32 do
					j -= 1
				end
				for i = 1, j do
					wsum += adv(weight, cur[i]) * scale
				end
				table.insert(lines, { text = table.concat(t), w = wsum })
				local rest = {}
				for i = upto + 1, #cur do
					table.insert(rest, cur[i])
				end
				-- drop leading spaces on the new line
				while rest[1] == 32 do
					table.remove(rest, 1)
				end
				cur = rest
				curW = 0
				for _, c in cur do
					curW += adv(weight, c) * scale
				end
				lastSpace = 0
				for i, c in cur do
					if c == 32 then
						lastSpace = i
					end
				end
			end
			for _, c in cps do
				local a = adv(weight, c) * scale
				if c == 32 then
					table.insert(cur, c)
					curW += a
					lastSpace = #cur
				elseif curW + a > limit and #cur > 0 then
					-- width without trailing spaces
					if lastSpace > 0 then
						flush(lastSpace)
					else
						flush(#cur)
					end
					table.insert(cur, c)
					curW += a
				else
					table.insert(cur, c)
					curW += a
				end
			end
			local t = {}
			for _, c in cur do
				table.insert(t, utf8.char(c))
			end
			local j = #cur
			local wsum = 0
			while j >= 1 and cur[j] == 32 do
				j -= 1
			end
			for i = 1, j do
				wsum += adv(weight, cur[i]) * scale
			end
			table.insert(lines, { text = table.concat(t), w = wsum })
		end
	end
	local w = 0
	for _, l in lines do
		w = math.max(w, l.w)
	end
	if s == "" then
		return 0, lh, lines
	end
	return w, #lines * lh, lines
end

-- Largest integer TextSize (1..100, clamped) whose text fits the box. Roblox's TextScaled.
function Text.scaled(
	s: string,
	boxW: number,
	boxH: number,
	weight: string,
	wrapped: boolean,
	minSize: number?,
	maxSize: number?,
	lineHeight: number?
): number
	local lo, hi = 1, math.min(100, maxSize or 100)
	local best = 1
	while lo <= hi do
		local mid = (lo + hi) // 2
		local w, h = Text.measure(s, mid, weight, if wrapped then boxW else nil, lineHeight)
		if w <= boxW + 0.01 and h <= boxH + 0.01 then
			best = mid
			lo = mid + 1
		else
			hi = mid - 1
		end
	end
	if minSize then
		best = math.max(best, minSize)
	end
	return best
end

return Text
