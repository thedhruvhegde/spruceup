--!strict
--[[
	Decor/Tools — pure canvas drawing tools (wave 2). Every tool returns
	points { {x, y} } (or pixels { {x, y, index} }) in canvas coordinates
	(x = column, y = row, y = 0 top), deduplicated and, where a size is
	given, clipped to 0..size-1. Nothing here mutates a canvas: callers turn
	the result into Ops.canvasBatch ops (Tools.toRuns / Tools.toPaint).

	  Tools.brush(x, y, size 1..3, shape "round"|"square") -> points
	  Tools.line(x0, y0, x1, y1) -> points                 Bresenham, gap-free (8-connected)
	  Tools.rect(x0, y0, x1, y1, filled) -> points
	  Tools.ellipse(x0, y0, x1, y1, filled) -> points       inside the bounding box
	  Tools.spray(cx, cy, radius, density, seed) -> points  deterministic for a seed
	  Tools.rng(seed) -> () -> number                      LCG in [0, 1)
	  Tools.stamp(points, size, shape) -> points           every point widened by the brush
	  Tools.symmetry(points, mode, canvasSize) -> points   "none"|"horizontal"|"vertical"|"quad"
	  Tools.clip(points, canvasSize) -> points             in-bounds, deduped
	  Tools.floodRegion(grid, x, y) -> points              4-connected same-index region
	  Tools.eyedropper(grid, x, y) -> index?
	  Tools.changes(grid, points, index) -> pixels         only pixels whose value differs
	  Tools.toRuns(pixels) -> runs { {x, y, len, index} }  same row, consecutive x, same index
	  Tools.toPaint(pixels) -> { {x, y, index} }

	"horizontal" symmetry mirrors across the vertical centre line (left <-> right),
	"vertical" across the horizontal centre line (top <-> bottom), "quad" both.
]]

local Canvas = require("./Canvas")

export type Point = { number }
export type Pixel = { number }
export type Run = { number }

local Tools = {}

Tools.SYMMETRY = { "none", "horizontal", "vertical", "quad" }
Tools.SHAPES = { "round", "square" }

local function dedupe(points: { Point }): { Point }
	local seen: { [number]: boolean } = {}
	local out: { Point } = {}
	for _, p in points do
		-- 2^16 stride: coordinates are tiny (canvas sizes ≤ 64) but may be negative
		local k = (p[2] + 4096) * 65536 + (p[1] + 4096)
		if not seen[k] then
			seen[k] = true
			table.insert(out, { p[1], p[2] })
		end
	end
	return out
end

function Tools.clip(points: { Point }, size: number): { Point }
	local inside: { Point } = {}
	for _, p in points do
		if p[1] >= 0 and p[2] >= 0 and p[1] < size and p[2] < size then
			table.insert(inside, p)
		end
	end
	return dedupe(inside)
end

-- Brush footprint offsets. Size 1 = 1 px; 2 = 2x2 (same for both shapes);
-- 3 = 3x3 square or a plus-shaped round tip.
function Tools.brush(x: number, y: number, size: number, shape: string?): { Point }
	local s = math.clamp(math.floor(size), 1, 3)
	local out: { Point } = {}
	if s == 1 then
		return { { x, y } }
	elseif s == 2 then
		for dy = 0, 1 do
			for dx = 0, 1 do
				table.insert(out, { x + dx, y + dy })
			end
		end
		return out
	end
	for dy = -1, 1 do
		for dx = -1, 1 do
			if shape ~= "round" or dx == 0 or dy == 0 then
				table.insert(out, { x + dx, y + dy })
			end
		end
	end
	return out
end

function Tools.line(x0: number, y0: number, x1: number, y1: number): { Point }
	local out: { Point } = {}
	local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
	local sx = if x0 < x1 then 1 else -1
	local sy = if y0 < y1 then 1 else -1
	local err = dx + dy
	local x, y = x0, y0
	-- bounded: a line never needs more than max(|dx|, |dy|) + 1 points
	for _ = 0, math.max(dx, -dy) do
		table.insert(out, { x, y })
		if x == x1 and y == y1 then
			break
		end
		local e2 = 2 * err
		if e2 >= dy then
			err += dy
			x += sx
		end
		if e2 <= dx then
			err += dx
			y += sy
		end
	end
	return out
end

local function order(a: number, b: number): (number, number)
	if a <= b then
		return a, b
	end
	return b, a
end

function Tools.rect(x0: number, y0: number, x1: number, y1: number, filled: boolean): { Point }
	local ax, bx = order(x0, x1)
	local ay, by = order(y0, y1)
	local out: { Point } = {}
	for y = ay, by do
		for x = ax, bx do
			if filled or y == ay or y == by or x == ax or x == bx then
				table.insert(out, { x, y })
			end
		end
	end
	return out
end

function Tools.ellipse(x0: number, y0: number, x1: number, y1: number, filled: boolean): { Point }
	local ax, bx = order(x0, x1)
	local ay, by = order(y0, y1)
	local cx, cy = (ax + bx) / 2, (ay + by) / 2
	local rx, ry = (bx - ax) / 2 + 0.5, (by - ay) / 2 + 0.5
	local function inside(x: number, y: number): boolean
		if x < ax or x > bx or y < ay or y > by then
			return false
		end
		local nx, ny = (x - cx) / rx, (y - cy) / ry
		return nx * nx + ny * ny <= 1.0001
	end
	local out: { Point } = {}
	for y = ay, by do
		for x = ax, bx do
			if inside(x, y) then
				if
					filled
					or not inside(x - 1, y)
					or not inside(x + 1, y)
					or not inside(x, y - 1)
					or not inside(x, y + 1)
				then
					table.insert(out, { x, y })
				end
			end
		end
	end
	return out
end

function Tools.rng(seed: number): () -> number
	local s = math.floor(math.abs(seed)) % 2147483647
	if s == 0 then
		s = 1
	end
	return function(): number
		s = (s * 48271) % 2147483647
		return (s - 1) / 2147483646
	end
end

function Tools.spray(cx: number, cy: number, radius: number, density: number, seed: number): { Point }
	local r = math.max(0, math.floor(radius))
	local disc: { Point } = {}
	for dy = -r, r do
		for dx = -r, r do
			if dx * dx + dy * dy <= r * r + r then
				table.insert(disc, { cx + dx, cy + dy })
			end
		end
	end
	local want = math.clamp(math.ceil(#disc * math.clamp(density, 0, 1)), 1, #disc)
	local rand = Tools.rng(seed * 7919 + cx * 131 + cy)
	-- partial Fisher-Yates: `want` distinct disc pixels
	for i = 1, want do
		local j = i + math.floor(rand() * (#disc - i + 1))
		disc[i], disc[j] = disc[j], disc[i]
	end
	local out: { Point } = {}
	for i = 1, want do
		table.insert(out, disc[i])
	end
	return out
end

function Tools.stamp(points: { Point }, size: number, shape: string?): { Point }
	if size <= 1 then
		return dedupe(points)
	end
	local out: { Point } = {}
	for _, p in points do
		for _, q in Tools.brush(p[1], p[2], size, shape) do
			table.insert(out, q)
		end
	end
	return dedupe(out)
end

function Tools.symmetry(points: { Point }, mode: string?, size: number): { Point }
	if mode == nil or mode == "none" then
		return dedupe(points)
	end
	local out: { Point } = {}
	local h = mode == "horizontal" or mode == "quad"
	local v = mode == "vertical" or mode == "quad"
	for _, p in points do
		local mx, my = size - 1 - p[1], size - 1 - p[2]
		table.insert(out, p)
		if h then
			table.insert(out, { mx, p[2] })
		end
		if v then
			table.insert(out, { p[1], my })
		end
		if h and v then
			table.insert(out, { mx, my })
		end
	end
	return dedupe(out)
end

function Tools.floodRegion(g: Canvas.Grid, x: number, y: number): { Point }
	if not Canvas.inBounds(g, x, y) then
		return {}
	end
	local size = g.size
	local target = g.px[y * size + x + 1]
	local seen: { [number]: boolean } = { [y * size + x] = true }
	local stack: { number } = { y * size + x }
	local out: { Point } = {}
	while #stack > 0 do
		local k = table.remove(stack) :: number
		local px, py = k % size, k // size
		table.insert(out, { px, py })
		local function visit(nk: number)
			if not seen[nk] and g.px[nk + 1] == target then
				seen[nk] = true
				table.insert(stack, nk)
			end
		end
		if px > 0 then
			visit(k - 1)
		end
		if px < size - 1 then
			visit(k + 1)
		end
		if py > 0 then
			visit(k - size)
		end
		if py < size - 1 then
			visit(k + size)
		end
	end
	return out
end

function Tools.eyedropper(g: Canvas.Grid, x: number, y: number): number?
	if not Canvas.inBounds(g, x, y) then
		return nil
	end
	return Canvas.get(g, x, y)
end

function Tools.changes(g: Canvas.Grid, points: { Point }, index: number): { Pixel }
	local out: { Pixel } = {}
	for _, p in Tools.clip(points, g.size) do
		if Canvas.get(g, p[1], p[2]) ~= index then
			table.insert(out, { p[1], p[2], index })
		end
	end
	return out
end

-- Pixels -> horizontal runs. Later pixels at the same position win, so the
-- result paints exactly what applying `pixels` in order would.
function Tools.toRuns(pixels: { Pixel }): { Run }
	local last: { [number]: Pixel } = {}
	local keys: { number } = {}
	for _, p in pixels do
		local k = (p[2] + 4096) * 65536 + (p[1] + 4096)
		if last[k] == nil then
			table.insert(keys, k)
		end
		last[k] = p
	end
	table.sort(keys)
	local out: { Run } = {}
	local cur: Run? = nil
	for _, k in keys do
		local p = last[k]
		local c = cur
		if c and c[2] == p[2] and c[1] + c[3] == p[1] and c[4] == p[3] then
			c[3] += 1
		else
			cur = { p[1], p[2], 1, p[3] }
			table.insert(out, cur :: Run)
		end
	end
	return out
end

function Tools.toPaint(pixels: { Pixel }): { Pixel }
	local out: { Pixel } = {}
	for _, p in pixels do
		table.insert(out, { p[1], p[2], p[3] })
	end
	return out
end

return Tools
