--!strict
--[[
	Decor/Canvas — pure wall-drawing model (brief §8 wall drawing, §16 safety).

	A canvas is a size×size grid (limits.canvasSize = 32) of palette indices:
	0 = transparent / eraser, 1..paletteSize = data/decor.json canvas.palette.

	Coordinates: x = column 0..size-1 (left→right as seen from inside the room),
	y = row 0..size-1 with y = 0 the TOP row (GUI order). Storage is a flat
	array, index y*size + x + 1.

	Wire / storage format (Types.CanvasRLE): row-major runs { {index, run}, ... }
	that may wrap across rows; runs sum to exactly size*size. `Canvas.pack`
	gives a compact string form (2 chars per run of ≤64) for Room/Codec.

	Every mutating op validates its whole input first and mutates only if all of
	it is valid, returning (ok, reason?).

	API
	  Canvas.new(size) -> Grid                Canvas.clone(g)
	  Canvas.encode(g) -> CanvasRLE           Canvas.decode(rle, size, paletteSize) -> (Grid?, reason?)
	  Canvas.pack(rle) -> string              Canvas.unpack(s, maxPixels) -> CanvasRLE?
	  Canvas.paint(g, pixels, opts)           pixels = { {x, y, index} } (≤ opts.maxPixels)
	  Canvas.erase(g, points, opts)           points = { {x, y} }
	  Canvas.fill(g, x, y, index, opts)       4-connected flood fill
	  Canvas.stamp(g, stamp, cx, cy, opts)    stamp centred on (cx, cy), clipped
	  Canvas.clear(g)
	  Canvas.parseStamp(def, maxSize, paletteSize) -> (Stamp?, reason?)
	  Canvas.loadStamps(defs, maxSize, paletteSize) -> ({[id]: Stamp}, {string})
	  Canvas.toRuns(g) -> { Rect }            horizontal runs (h = 1)
	  Canvas.toRects(g) -> { Rect }           runs merged vertically (fewer Frames)
	  Canvas.averageColor(g, palette) -> hex? Canvas.isEmpty(g), Canvas.count(g)

	Wave 2 (sizes 32 | 64, curated palette sets)
	  Canvas.fill(...) also returns how many pixels it changed (3rd value)
	  Canvas.applyRuns(g, runs, opts) -> (ok, reason?, count?)  runs = { {x, y, len, index} }
	  Canvas.runTotal(rle)                     Canvas.sizeOf(canvas, sizes, default)
	  Canvas.paletteSet(canvasCfg, id?) -> ({hex}, id)   Canvas.hasPaletteSet(canvasCfg, id)
	  Canvas.paletteFor(canvas, canvasCfg) -> {hex}
]]

local Color = require("./Color")

export type Grid = { size: number, px: { number } }
export type Rect = { x: number, y: number, w: number, h: number, index: number }
export type StampDef = { id: string, name: string?, key: { [string]: number }, rows: { string } }
export type Stamp = { id: string, w: number, h: number, cells: { { number } } } -- {dx, dy, index}
export type PaintOpts = { mirror: boolean?, maxPixels: number?, paletteSize: number }

local Canvas = {}

local function isInt(v: any): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v > -math.huge and v < math.huge
end

function Canvas.new(size: number): Grid
	return { size = size, px = table.create(size * size, 0) }
end

function Canvas.clone(g: Grid): Grid
	return { size = g.size, px = table.clone(g.px) }
end

function Canvas.get(g: Grid, x: number, y: number): number
	return g.px[y * g.size + x + 1]
end

function Canvas.inBounds(g: Grid, x: number, y: number): boolean
	return isInt(x) and isInt(y) and x >= 0 and y >= 0 and x < g.size and y < g.size
end

function Canvas.mirrorX(g: Grid, x: number): number
	return g.size - 1 - x
end

function Canvas.clear(g: Grid)
	for i = 1, #g.px do
		g.px[i] = 0
	end
end

function Canvas.count(g: Grid): number
	local n = 0
	for _, v in g.px do
		if v ~= 0 then
			n += 1
		end
	end
	return n
end

function Canvas.isEmpty(g: Grid): boolean
	return Canvas.count(g) == 0
end

-- ------------------------------------------------------------------ RLE

function Canvas.encode(g: Grid): { { number } }
	local out: { { number } } = {}
	local px = g.px
	local cur = px[1]
	local run = 0
	for i = 1, #px do
		local v = px[i]
		if v == cur then
			run += 1
		else
			table.insert(out, { cur, run })
			cur = v
			run = 1
		end
	end
	if run > 0 then
		table.insert(out, { cur, run })
	end
	return out
end

function Canvas.decode(rle: any, size: number, paletteSize: number): (Grid?, string?)
	if type(rle) ~= "table" then
		return nil, "bad_rle"
	end
	local total = size * size
	local px: { number } = table.create(total, 0)
	local n = 0
	for _, pair in rle do
		if type(pair) ~= "table" then
			return nil, "bad_rle"
		end
		local idx, run = pair[1], pair[2]
		if not isInt(idx) or idx < 0 or idx > paletteSize then
			return nil, "bad_index"
		end
		if not isInt(run) or run < 1 or n + run > total then
			return nil, "bad_run"
		end
		for i = n + 1, n + run do
			px[i] = idx
		end
		n += run
	end
	if n ~= total then
		return nil, "bad_length"
	end
	return { size = size, px = px }, nil
end

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local CHAR_VALUE: { [string]: number } = {}
for i = 1, #ALPHABET do
	CHAR_VALUE[string.sub(ALPHABET, i, i)] = i - 1
end

-- Compact string: per run two chars (index, run-1); runs > 64 are split.
-- Worst case (1024 single-pixel runs) is 2048 bytes.
function Canvas.pack(rle: { { number } }): string
	local parts: { string } = {}
	for _, pair in rle do
		local idx, run = pair[1], pair[2]
		while run > 0 do
			local r = math.min(run, 64)
			table.insert(parts, string.sub(ALPHABET, idx + 1, idx + 1) .. string.sub(ALPHABET, r, r))
			run -= r
		end
	end
	return table.concat(parts)
end

-- `maxPixels` (e.g. size*size) bounds the work: a valid canvas never needs
-- more than 2 chars per pixel, and runs may not sum past it.
-- Defaults to 32*32 (limits.canvasSize) when omitted.
function Canvas.unpack(s: string, maxPixelsArg: number?): { { number } }?
	local maxPixels = maxPixelsArg or 1024
	if type(s) ~= "string" or #s % 2 ~= 0 or #s > 2 * maxPixels then
		return nil
	end
	local total = 0
	local out: { { number } } = {}
	for i = 1, #s, 2 do
		local idx = CHAR_VALUE[string.sub(s, i, i)]
		local r = CHAR_VALUE[string.sub(s, i + 1, i + 1)]
		if idx == nil or r == nil then
			return nil
		end
		total += r + 1
		if total > maxPixels then
			return nil
		end
		local last = out[#out]
		if last and last[1] == idx then
			last[2] += r + 1
		else
			table.insert(out, { idx, r + 1 })
		end
	end
	return out
end

-- ------------------------------------------------------------------ ops

local function withMirror(g: Grid, pixels: { { number } }, mirror: boolean?): { { number } }
	if not mirror then
		return pixels
	end
	local out = table.clone(pixels)
	for _, p in pixels do
		local mx = Canvas.mirrorX(g, p[1])
		if mx ~= p[1] then
			table.insert(out, { mx, p[2], p[3] })
		end
	end
	return out
end

function Canvas.paint(g: Grid, pixels: any, opts: PaintOpts): (boolean, string?)
	if type(pixels) ~= "table" or #pixels == 0 then
		return false, "no_pixels"
	end
	-- count every key (not #) so hash-keyed or holey tables can't slip past the cap
	local n = 0
	for k in pixels do
		n += 1
		if type(k) ~= "number" or k % 1 ~= 0 or k < 1 then
			return false, "bad_pixels"
		end
	end
	if n ~= #pixels then
		return false, "bad_pixels"
	end
	if opts.maxPixels and n > opts.maxPixels then
		return false, "too_many_pixels"
	end
	for _, p in pixels do
		if type(p) ~= "table" or not Canvas.inBounds(g, p[1], p[2]) then
			return false, "out_of_bounds"
		end
		if not isInt(p[3]) or p[3] < 0 or p[3] > opts.paletteSize then
			return false, "bad_index"
		end
	end
	for _, p in withMirror(g, pixels, opts.mirror) do
		g.px[p[2] * g.size + p[1] + 1] = p[3]
	end
	return true, nil
end

function Canvas.erase(g: Grid, points: { { number } }, opts: PaintOpts): (boolean, string?)
	local px: { { number } } = {}
	for _, p in points do
		table.insert(px, { p[1], p[2], 0 })
	end
	return Canvas.paint(g, px, opts)
end

local function floodOne(g: Grid, x: number, y: number, index: number): number
	local size = g.size
	local px = g.px
	local target = px[y * size + x + 1]
	if target == index then
		return 0
	end
	local changed = 0
	local stack: { number } = { y * size + x }
	while #stack > 0 do
		local k = table.remove(stack) :: number
		if px[k + 1] == target then
			px[k + 1] = index
			changed += 1
			local cx, cy = k % size, k // size
			if cx > 0 then
				table.insert(stack, k - 1)
			end
			if cx < size - 1 then
				table.insert(stack, k + 1)
			end
			if cy > 0 then
				table.insert(stack, k - size)
			end
			if cy < size - 1 then
				table.insert(stack, k + size)
			end
		end
	end
	return changed
end

function Canvas.fill(
	g: Grid,
	x: number,
	y: number,
	index: number,
	opts: PaintOpts
): (boolean, string?, number?)
	if not Canvas.inBounds(g, x, y) then
		return false, "out_of_bounds", nil
	end
	if not isInt(index) or index < 0 or index > opts.paletteSize then
		return false, "bad_index", nil
	end
	local n = floodOne(g, x, y, index)
	if opts.mirror then
		n += floodOne(g, Canvas.mirrorX(g, x), y, index)
	end
	return true, nil, n
end

-- Horizontal runs { {x, y, len, index} }; validated in full before any write.
-- `opts.maxPixels` (optional) caps the summed run length.
function Canvas.applyRuns(g: Grid, runs: any, opts: PaintOpts): (boolean, string?, number?)
	if type(runs) ~= "table" or #runs == 0 then
		return false, "no_pixels", nil
	end
	local n = 0
	for k in runs do
		n += 1
		if type(k) ~= "number" or k % 1 ~= 0 or k < 1 then
			return false, "bad_runs", nil
		end
	end
	if n ~= #runs then
		return false, "bad_runs", nil
	end
	local total = 0
	for _, r in runs do
		if type(r) ~= "table" or not Canvas.inBounds(g, r[1], r[2]) then
			return false, "out_of_bounds", nil
		end
		local len = r[3]
		if not isInt(len) or len < 1 or r[1] + len > g.size then
			return false, "out_of_bounds", nil
		end
		if not isInt(r[4]) or r[4] < 0 or r[4] > opts.paletteSize then
			return false, "bad_index", nil
		end
		total += len
	end
	if opts.maxPixels and total > opts.maxPixels then
		return false, "too_many_pixels", nil
	end
	local size = g.size
	for _, r in runs do
		local base = r[2] * size + r[1]
		for i = 1, r[3] do
			g.px[base + i] = r[4]
		end
	end
	return true, nil, total
end

-- ------------------------------------------------------------------ size / palette

function Canvas.runTotal(rle: any): number
	local total = 0
	if type(rle) ~= "table" then
		return 0
	end
	for _, pair in rle do
		if type(pair) == "table" and type(pair[2]) == "number" then
			total += pair[2]
		end
	end
	return total
end

-- canvas.size when it is one of `sizes`, else inferred from the RLE pixel total
-- (Room/Codec keeps only the runs), else `default`.
function Canvas.sizeOf(canvas: any, sizes: { number }, default: number): number
	if type(canvas) ~= "table" then
		return default
	end
	if canvas.size ~= nil and table.find(sizes, canvas.size) then
		return canvas.size
	end
	local total = Canvas.runTotal(canvas.pixels)
	for _, s in sizes do
		if s * s == total then
			return s
		end
	end
	return default
end

-- Colours of a curated palette set (falls back to canvasCfg.palette).
function Canvas.paletteSet(canvasCfg: any, id: string?): ({ string }, string)
	local defaultId = canvasCfg.defaultPalette or "classic"
	local want = id or defaultId
	for _, set in canvasCfg.paletteSets or {} do
		if set.id == want then
			return set.colors, set.id
		end
	end
	return canvasCfg.palette, defaultId
end

function Canvas.hasPaletteSet(canvasCfg: any, id: any): boolean
	if type(id) ~= "string" then
		return false
	end
	for _, set in canvasCfg.paletteSets or {} do
		if set.id == id then
			return true
		end
	end
	return false
end

function Canvas.paletteFor(canvas: any, canvasCfg: any): { string }
	local colors = Canvas.paletteSet(canvasCfg, if type(canvas) == "table" then canvas.palette else nil)
	return colors
end

-- ------------------------------------------------------------------ stamps

function Canvas.parseStamp(def: any, maxSize: number, paletteSize: number): (Stamp?, string?)
	if
		type(def) ~= "table"
		or type(def.id) ~= "string"
		or type(def.rows) ~= "table"
		or type(def.key) ~= "table"
	then
		return nil, "bad_stamp"
	end
	local h = #def.rows
	if h == 0 or h > maxSize then
		return nil, "bad_height"
	end
	local w = #(def.rows[1] :: string)
	if w == 0 or w > maxSize then
		return nil, "bad_width"
	end
	local cells: { { number } } = {}
	for dy, row in def.rows do
		if type(row) ~= "string" or #row ~= w then
			return nil, "ragged_rows"
		end
		for dx = 1, w do
			local ch = string.sub(row, dx, dx)
			if ch ~= "." then
				local idx = def.key[ch]
				if not isInt(idx) or idx < 1 or idx > paletteSize then
					return nil, "bad_key"
				end
				table.insert(cells, { dx - 1, dy - 1, idx })
			end
		end
	end
	if #cells == 0 then
		return nil, "empty_stamp"
	end
	return { id = def.id, w = w, h = h, cells = cells }, nil
end

function Canvas.loadStamps(
	defs: { [string]: any },
	maxSize: number,
	paletteSize: number
): ({ [string]: Stamp }, { string })
	local out: { [string]: Stamp } = {}
	local errors: { string } = {}
	for id, def in defs do
		local s, reason = Canvas.parseStamp(def, maxSize, paletteSize)
		if s then
			out[s.id] = s
		else
			table.insert(errors, `{id}: {reason}`)
		end
	end
	return out, errors
end

-- Pixels a stamp would paint when centred at (cx, cy), clipped to the canvas.
function Canvas.stampPixels(g: Grid, stamp: Stamp, cx: number, cy: number): { { number } }
	local ox = cx - stamp.w // 2
	local oy = cy - stamp.h // 2
	local out: { { number } } = {}
	for _, c in stamp.cells do
		local x, y = ox + c[1], oy + c[2]
		if x >= 0 and y >= 0 and x < g.size and y < g.size then
			table.insert(out, { x, y, c[3] })
		end
	end
	return out
end

function Canvas.stamp(g: Grid, stamp: Stamp, cx: number, cy: number, opts: PaintOpts): (boolean, string?)
	if not Canvas.inBounds(g, cx, cy) then
		return false, "out_of_bounds"
	end
	local px = Canvas.stampPixels(g, stamp, cx, cy)
	if #px == 0 then
		return false, "no_pixels"
	end
	-- stamps are not bound by the per-op pixel cap (their size is data-bounded)
	return Canvas.paint(g, px, { mirror = opts.mirror, paletteSize = opts.paletteSize })
end

-- ------------------------------------------------------------------ render helpers

function Canvas.toRuns(g: Grid): { Rect }
	local out: { Rect } = {}
	local size = g.size
	for y = 0, size - 1 do
		local x = 0
		while x < size do
			local v = g.px[y * size + x + 1]
			local x2 = x
			while x2 + 1 < size and g.px[y * size + x2 + 2] == v do
				x2 += 1
			end
			if v ~= 0 then
				table.insert(out, { x = x, y = y, w = x2 - x + 1, h = 1, index = v })
			end
			x = x2 + 1
		end
	end
	return out
end

-- Greedy 2D merge: identical runs (same x, w, index) in consecutive rows become
-- one taller rect. Never overlaps, covers exactly the non-zero pixels.
function Canvas.toRects(g: Grid): { Rect }
	local out: { Rect } = {}
	local active: { [string]: Rect } = {}
	local lastRow = -1
	local rowRuns: { Rect } = {}
	local function flushRow(y: number)
		local nextActive: { [string]: Rect } = {}
		for _, r in rowRuns do
			local key = `{r.x}:{r.w}:{r.index}`
			local a = active[key]
			if a and a.y + a.h == y then
				a.h += 1
				nextActive[key] = a
			else
				table.insert(out, r)
				nextActive[key] = r
			end
		end
		active = nextActive
		rowRuns = {}
	end
	for _, r in Canvas.toRuns(g) do
		if r.y ~= lastRow then
			if lastRow >= 0 then
				flushRow(lastRow)
			end
			lastRow = r.y
		end
		table.insert(rowRuns, r)
	end
	if lastRow >= 0 then
		flushRow(lastRow)
	end
	return out
end

function Canvas.averageColor(g: Grid, palette: { string }): string?
	local list: { string } = {}
	for _, v in g.px do
		if v ~= 0 and palette[v] then
			table.insert(list, palette[v])
		end
	end
	return Color.average(list)
end

return Canvas
