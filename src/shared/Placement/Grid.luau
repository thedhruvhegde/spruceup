--!strict
--[[
	Placement/Grid — pure grid maths shared by Validate, Geometry, the server
	Room service and the client ghost preview.

	Conventions (docs/CONVENTIONS.md §10, D-001):
	  * 1 grid unit = `gridUnit` studs (0.5, from data/limits.json).
	  * Floor/ceiling cells are integer (x, z); cell (x, z) covers the square
	    [x, x+1] x [z, z+1] in grid units.
	  * A placed item's `cell` is the MIN corner of its (rotated) footprint.
	    The item's bottom-centre pivot is at (x + w/2, y, z + d/2).
	  * Rotation r (0..3) is r quarter turns about +Y, i.e.
	    CFrame.Angles(0, r * pi/2, 0). Rotation 0 faces -Z.
	      r = 0 -> front (0, -1)   r = 1 -> front (-1, 0)
	      r = 2 -> front (0,  1)   r = 3 -> front ( 1, 0)
	    "Right" is the item's RightVector: r=0 -> +X, r=1 -> -Z, r=2 -> -X, r=3 -> +Z.
]]

export type Rect = { x: number, z: number, w: number, d: number }
export type Point = { x: number, z: number }

local Grid = {}

local KEY_OFFSET = 4096
local KEY_STRIDE = 8192

--- Packs an integer cell into a single number key (supports -4096..4095).
function Grid.key(x: number, z: number): number
	return (x + KEY_OFFSET) * KEY_STRIDE + (z + KEY_OFFSET)
end

function Grid.unkey(k: number): (number, number)
	local z = k % KEY_STRIDE
	local x = (k - z) / KEY_STRIDE
	return x - KEY_OFFSET, z - KEY_OFFSET
end

--- Studs -> grid units, rounded to the nearest unit.
function Grid.toGrid(studs: number, gridUnit: number): number
	return math.floor(studs / gridUnit + 0.5)
end

--- Studs -> grid units, rounded up (sizes that must be fully covered).
function Grid.toGridCeil(studs: number, gridUnit: number): number
	return math.ceil(studs / gridUnit - 1e-9)
end

function Grid.toStuds(grid: number, gridUnit: number): number
	return grid * gridUnit
end

function Grid.normalizeRotation(r: number): number
	return r % 4
end

--- Rotated footprint in grid units: {w, d} studs swap on odd quarter turns.
function Grid.footprint(footprintStuds: { number }, rotation: number, gridUnit: number): (number, number)
	local w = Grid.toGridCeil(footprintStuds[1], gridUnit)
	local d = Grid.toGridCeil(footprintStuds[2], gridUnit)
	if rotation % 2 == 1 then
		return d, w
	end
	return w, d
end

local FRONT: { Point } = {
	{ x = 0, z = -1 },
	{ x = -1, z = 0 },
	{ x = 0, z = 1 },
	{ x = 1, z = 0 },
}

function Grid.forward(rotation: number): (number, number)
	local f = FRONT[(rotation % 4) + 1]
	return f.x, f.z
end

function Grid.right(rotation: number): (number, number)
	-- Right = forward rotated a quarter turn clockwise seen from above.
	local fx, fz = Grid.forward(rotation)
	return -fz, fx
end

--- Rect cells as a list of keys.
function Grid.rectCells(r: Rect): { number }
	local out: { number } = {}
	for x = r.x, r.x + r.w - 1 do
		for z = r.z, r.z + r.d - 1 do
			table.insert(out, Grid.key(x, z))
		end
	end
	return out
end

--- Footprint rect (min corner + rotated size).
function Grid.footprintRect(
	cellX: number,
	cellZ: number,
	footprintStuds: { number },
	rotation: number,
	gridUnit: number
): Rect
	local w, d = Grid.footprint(footprintStuds, rotation, gridUnit)
	return { x = cellX, z = cellZ, w = w, d = d }
end

--- Clearance zones around a footprint rect. `clearance` is
--- {front, back, left, right} in studs (ItemDef.clearance), item-relative.
function Grid.clearanceRects(fp: Rect, rotation: number, clearance: { number }?, gridUnit: number): { Rect }
	local out: { Rect } = {}
	if clearance == nil then
		return out
	end
	local amounts = {
		front = Grid.toGridCeil(clearance[1] or 0, gridUnit),
		back = Grid.toGridCeil(clearance[2] or 0, gridUnit),
		left = Grid.toGridCeil(clearance[3] or 0, gridUnit),
		right = Grid.toGridCeil(clearance[4] or 0, gridUnit),
	}
	local fx, fz = Grid.forward(rotation)
	local rx, rz = Grid.right(rotation)
	local dirs: { { dx: number, dz: number, n: number } } = {
		{ dx = fx, dz = fz, n = amounts.front },
		{ dx = -fx, dz = -fz, n = amounts.back },
		{ dx = -rx, dz = -rz, n = amounts.left },
		{ dx = rx, dz = rz, n = amounts.right },
	}
	for _, dir in dirs do
		local n = dir.n
		if n > 0 then
			if dir.dx == 1 then
				table.insert(out, { x = fp.x + fp.w, z = fp.z, w = n, d = fp.d })
			elseif dir.dx == -1 then
				table.insert(out, { x = fp.x - n, z = fp.z, w = n, d = fp.d })
			elseif dir.dz == 1 then
				table.insert(out, { x = fp.x, z = fp.z + fp.d, w = fp.w, d = n })
			else
				table.insert(out, { x = fp.x, z = fp.z - n, w = fp.w, d = n })
			end
		end
	end
	return out
end

function Grid.rectsOverlap(a: Rect, b: Rect): boolean
	return a.x < b.x + b.w and b.x < a.x + a.w and a.z < b.z + b.d and b.z < a.z + a.d
end

--- 1D open-interval overlap.
function Grid.spanOverlap(a0: number, a1: number, b0: number, b1: number): boolean
	return a0 < b1 and b0 < a1
end

local EPS = 1e-9

local function onSegment(px: number, pz: number, a: Point, b: Point): boolean
	local cross = (b.x - a.x) * (pz - a.z) - (b.z - a.z) * (px - a.x)
	if math.abs(cross) > EPS then
		return false
	end
	return px >= math.min(a.x, b.x) - EPS
		and px <= math.max(a.x, b.x) + EPS
		and pz >= math.min(a.z, b.z) - EPS
		and pz <= math.max(a.z, b.z) + EPS
end
Grid.onSegment = onSegment

--- Point in polygon; points on the boundary count as inside when `inclusive`.
function Grid.pointInPolygon(px: number, pz: number, poly: { Point }, inclusive: boolean?): boolean
	local n = #poly
	local inside = false
	local j = n
	for i = 1, n do
		local a, b = poly[i], poly[j]
		if onSegment(px, pz, a, b) then
			return inclusive == true
		end
		if (a.z > pz) ~= (b.z > pz) then
			local xCross = (b.x - a.x) * (pz - a.z) / (b.z - a.z) + a.x
			if px < xCross then
				inside = not inside
			end
		end
		j = i
	end
	return inside
end

--- A unit cell is inside an integer-vertex polygon iff all four corners are
--- inside or on the boundary (exact for simple polygons on the lattice,
--- including concave L-shapes; conservative for diagonal walls).
function Grid.cellInPolygon(x: number, z: number, poly: { Point }): boolean
	return Grid.pointInPolygon(x, z, poly, true)
		and Grid.pointInPolygon(x + 1, z, poly, true)
		and Grid.pointInPolygon(x, z + 1, poly, true)
		and Grid.pointInPolygon(x + 1, z + 1, poly, true)
		and Grid.pointInPolygon(x + 0.5, z + 0.5, poly, false)
end

function Grid.polygonBounds(poly: { Point }): (number, number, number, number)
	local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
	for _, p in poly do
		minX = math.min(minX, p.x)
		minZ = math.min(minZ, p.z)
		maxX = math.max(maxX, p.x)
		maxZ = math.max(maxZ, p.z)
	end
	return minX, minZ, maxX, maxZ
end

--- Every cell inside the polygon, as a key set.
function Grid.rasterizePolygon(poly: { Point }): ({ [number]: boolean }, number)
	local set: { [number]: boolean } = {}
	local count = 0
	local minX, minZ, maxX, maxZ = Grid.polygonBounds(poly)
	for x = math.floor(minX), math.ceil(maxX) - 1 do
		for z = math.floor(minZ), math.ceil(maxZ) - 1 do
			if Grid.cellInPolygon(x, z, poly) then
				set[Grid.key(x, z)] = true
				count += 1
			end
		end
	end
	return set, count
end

--- Greedy merge of a cell set into axis-aligned rectangles (for rendering).
function Grid.mergeRects(set: { [number]: boolean }): { Rect }
	local remaining: { [number]: boolean } = table.clone(set)
	local keys: { number } = {}
	for k in set do
		table.insert(keys, k)
	end
	table.sort(keys)
	local out: { Rect } = {}
	for _, k in keys do
		if remaining[k] then
			local x0, z0 = Grid.unkey(k)
			-- grow along z
			local d = 1
			while remaining[Grid.key(x0, z0 + d)] do
				d += 1
			end
			-- grow along x while the whole column is free
			local w = 1
			while true do
				local ok = true
				for dz = 0, d - 1 do
					if not remaining[Grid.key(x0 + w, z0 + dz)] then
						ok = false
						break
					end
				end
				if not ok then
					break
				end
				w += 1
			end
			for dx = 0, w - 1 do
				for dz = 0, d - 1 do
					remaining[Grid.key(x0 + dx, z0 + dz)] = nil
				end
			end
			table.insert(out, { x = x0, z = z0, w = w, d = d })
		end
	end
	return out
end

return Grid
