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

	Wave 2: oriented shapes for free-angle / nudged / scaled items.
	  A Shape is an oriented rectangle in continuous grid coordinates:
	  centre (cx, cz), unit local X axis (ax, az) in the floor plane, half
	  extents hw (along local X) and hd (along local Z). Local Z is (-az, ax);
	  the item's front is -local Z. Yaw t (radians, CFrame.Angles(0, t, 0))
	  maps local X to (cos t, -sin t).
	  Grid.itemShape(cellX, cellZ, footprintStuds, rotation, gridUnit, angle?, fine?, scale?, fineSteps?)
	      the pivot centre is cell + quarter-rotated footprint / 2 (the grid snap),
	      plus fine / fineSteps; `angle` (degrees) overrides rotation * 90 for the yaw;
	      `scale` scales the half extents about the centre.
	  Grid.shapeCells(shape) -> ({ cellKey }, Rect)   conservative rasterisation: every cell the
	      shape covers with positive area (exactly the footprint rect for on-grid items)
	  Grid.shapesOverlap(a, b) -> boolean             SAT, positive-area overlap only
	  Grid.shapeCorners(shape) -> { Point }
	  Grid.shapeBounds(shape) -> (minX, minZ, maxX, maxZ)
	  Grid.localShape(shape, x0, z0, x1, z1) -> Shape a rect given in the shape's local frame
	  Grid.clearanceShapes(shape, clearance, gridUnit) -> { Shape }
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
	-- ------------------------------------------------------------ oriented shapes

	export type Shape = { cx: number, cz: number, ax: number, az: number, hw: number, hd: number }

	local SHAPE_EPS = 1e-6

	--- (cos, sin) of a yaw in degrees, exact for multiples of 90.
	function Grid.yawCosSin(deg: number): (number, number)
		local d = deg % 360
		if d == 0 then
			return 1, 0
		elseif d == 90 then
			return 0, 1
		elseif d == 180 then
			return -1, 0
		elseif d == 270 then
			return 0, -1
		end
		local r = math.rad(d)
		return math.cos(r), math.sin(r)
	end

	function Grid.yawDegrees(rotation: number, angle: number?): number
		if angle ~= nil then
			return angle % 360
		end
		return (rotation % 4) * 90
	end

	function Grid.itemShape(
		cellX: number,
		cellZ: number,
		footprintStuds: { number },
		rotation: number,
		gridUnit: number,
		angle: number?,
		fine: { number }?,
		scale: number?,
		fineSteps: number?
	): Shape
		local wq, dq = Grid.footprint(footprintStuds, rotation, gridUnit)
		local steps = fineSteps or 8
		local fx = if fine then (fine[1] or 0) / steps else 0
		local fz = if fine then (fine[2] or 0) / steps else 0
		local s = scale or 1
		local c, sn = Grid.yawCosSin(Grid.yawDegrees(rotation, angle))
		return {
			cx = cellX + wq / 2 + fx,
			cz = cellZ + dq / 2 + fz,
			ax = c,
			az = -sn,
			hw = Grid.toGridCeil(footprintStuds[1], gridUnit) * s / 2,
			hd = Grid.toGridCeil(footprintStuds[2], gridUnit) * s / 2,
		}
	end

	--- Shape for an axis-aligned rect (cells).
	function Grid.rectShape(r: Rect): Shape
		return { cx = r.x + r.w / 2, cz = r.z + r.d / 2, ax = 1, az = 0, hw = r.w / 2, hd = r.d / 2 }
	end

	function Grid.shapeCorners(sh: Shape): { Point }
		local lx, lz = sh.ax, sh.az -- local X
		local zx, zz = -sh.az, sh.ax -- local Z
		local out: { Point } = {}
		for _, sgn in { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } do
			local u, v = sgn[1] * sh.hw, sgn[2] * sh.hd
			table.insert(out, { x = sh.cx + lx * u + zx * v, z = sh.cz + lz * u + zz * v })
		end
		return out
	end

	function Grid.shapeBounds(sh: Shape): (number, number, number, number)
		local ex = math.abs(sh.ax) * sh.hw + math.abs(sh.az) * sh.hd
		local ez = math.abs(sh.az) * sh.hw + math.abs(sh.ax) * sh.hd
		return sh.cx - ex, sh.cz - ez, sh.cx + ex, sh.cz + ez
	end

	local function radius(sh: Shape, nx: number, nz: number): number
		-- half projection of the shape on unit axis n
		return sh.hw * math.abs(sh.ax * nx + sh.az * nz) + sh.hd * math.abs(-sh.az * nx + sh.ax * nz)
	end

	--- Separating-axis test; touching edges (within 1e-6) do not overlap.
	function Grid.shapesOverlap(a: Shape, b: Shape): boolean
		local dx, dz = b.cx - a.cx, b.cz - a.cz
		local axes = { { a.ax, a.az }, { -a.az, a.ax }, { b.ax, b.az }, { -b.az, b.ax } }
		for _, n in axes do
			local nx, nz = n[1], n[2]
			if math.abs(dx * nx + dz * nz) >= radius(a, nx, nz) + radius(b, nx, nz) - SHAPE_EPS then
				return false
			end
		end
		return true
	end

	local function aligned(sh: Shape): boolean
		return math.abs(sh.az) < 1e-12 or math.abs(sh.ax) < 1e-12
	end

	--- Conservative rasterisation (see header). Returns the cell keys and the
	--- integer bounding rect of those cells.
	function Grid.shapeCells(sh: Shape): ({ number }, Rect)
		local minX, minZ, maxX, maxZ = Grid.shapeBounds(sh)
		local x0 = math.floor(minX + SHAPE_EPS)
		local z0 = math.floor(minZ + SHAPE_EPS)
		local x1 = math.ceil(maxX - SHAPE_EPS)
		local z1 = math.ceil(maxZ - SHAPE_EPS)
		local out: { number } = {}
		local exact = aligned(sh)
		for cellX = x0, x1 - 1 do
			for cellZ = z0, z1 - 1 do
				if
					exact
					or Grid.shapesOverlap(
						sh,
						{ cx = cellX + 0.5, cz = cellZ + 0.5, ax = 1, az = 0, hw = 0.5, hd = 0.5 }
					)
				then
					table.insert(out, Grid.key(cellX, cellZ))
				end
			end
		end
		return out, { x = x0, z = z0, w = math.max(0, x1 - x0), d = math.max(0, z1 - z0) }
	end

	--- A sub-rect of `sh` given in its local frame (local X right, local Z back).
	function Grid.localShape(sh: Shape, u0: number, v0: number, u1: number, v1: number): Shape
		local cu, cv = (u0 + u1) / 2, (v0 + v1) / 2
		return {
			cx = sh.cx + sh.ax * cu - sh.az * cv,
			cz = sh.cz + sh.az * cu + sh.ax * cv,
			ax = sh.ax,
			az = sh.az,
			hw = math.abs(u1 - u0) / 2,
			hd = math.abs(v1 - v0) / 2,
		}
	end

	--- Clearance zones {front, back, left, right} (studs) around a shape. Front is -local Z.
	function Grid.clearanceShapes(sh: Shape, clearance: { number }?, gridUnit: number): { Shape }
		local out: { Shape } = {}
		if clearance == nil then
			return out
		end
		local f = Grid.toGridCeil(clearance[1] or 0, gridUnit)
		local b = Grid.toGridCeil(clearance[2] or 0, gridUnit)
		local l = Grid.toGridCeil(clearance[3] or 0, gridUnit)
		local r = Grid.toGridCeil(clearance[4] or 0, gridUnit)
		local hw, hd = sh.hw, sh.hd
		if f > 0 then
			table.insert(out, Grid.localShape(sh, -hw, -hd - f, hw, -hd))
		end
		if b > 0 then
			table.insert(out, Grid.localShape(sh, -hw, hd, hw, hd + b))
		end
		if l > 0 then
			table.insert(out, Grid.localShape(sh, -hw - l, -hd, -hw, hd))
		end
		if r > 0 then
			table.insert(out, Grid.localShape(sh, hw, -hd, hw + r, hd))
		end
		return out
	end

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

-- ------------------------------------------------------------ oriented shapes

export type Shape = { cx: number, cz: number, ax: number, az: number, hw: number, hd: number }

local SHAPE_EPS = 1e-6

--- (cos, sin) of a yaw in degrees, exact for multiples of 90.
function Grid.yawCosSin(deg: number): (number, number)
	local d = deg % 360
	if d == 0 then
		return 1, 0
	elseif d == 90 then
		return 0, 1
	elseif d == 180 then
		return -1, 0
	elseif d == 270 then
		return 0, -1
	end
	local r = math.rad(d)
	return math.cos(r), math.sin(r)
end

function Grid.yawDegrees(rotation: number, angle: number?): number
	if angle ~= nil then
		return angle % 360
	end
	return (rotation % 4) * 90
end

function Grid.itemShape(
	cellX: number,
	cellZ: number,
	footprintStuds: { number },
	rotation: number,
	gridUnit: number,
	angle: number?,
	fine: { number }?,
	scale: number?,
	fineSteps: number?
): Shape
	local wq, dq = Grid.footprint(footprintStuds, rotation, gridUnit)
	local steps = fineSteps or 8
	local fx = if fine then (fine[1] or 0) / steps else 0
	local fz = if fine then (fine[2] or 0) / steps else 0
	local s = scale or 1
	local c, sn = Grid.yawCosSin(Grid.yawDegrees(rotation, angle))
	return {
		cx = cellX + wq / 2 + fx,
		cz = cellZ + dq / 2 + fz,
		ax = c,
		az = -sn,
		hw = Grid.toGridCeil(footprintStuds[1], gridUnit) * s / 2,
		hd = Grid.toGridCeil(footprintStuds[2], gridUnit) * s / 2,
	}
end

--- Shape for an axis-aligned rect (cells).
function Grid.rectShape(r: Rect): Shape
	return { cx = r.x + r.w / 2, cz = r.z + r.d / 2, ax = 1, az = 0, hw = r.w / 2, hd = r.d / 2 }
end

function Grid.shapeCorners(sh: Shape): { Point }
	local lx, lz = sh.ax, sh.az -- local X
	local zx, zz = -sh.az, sh.ax -- local Z
	local out: { Point } = {}
	for _, sgn in { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } do
		local u, v = sgn[1] * sh.hw, sgn[2] * sh.hd
		table.insert(out, { x = sh.cx + lx * u + zx * v, z = sh.cz + lz * u + zz * v })
	end
	return out
end

function Grid.shapeBounds(sh: Shape): (number, number, number, number)
	local ex = math.abs(sh.ax) * sh.hw + math.abs(sh.az) * sh.hd
	local ez = math.abs(sh.az) * sh.hw + math.abs(sh.ax) * sh.hd
	return sh.cx - ex, sh.cz - ez, sh.cx + ex, sh.cz + ez
end

local function radius(sh: Shape, nx: number, nz: number): number
	-- half projection of the shape on unit axis n
	return sh.hw * math.abs(sh.ax * nx + sh.az * nz) + sh.hd * math.abs(-sh.az * nx + sh.ax * nz)
end

--- Separating-axis test; touching edges (within 1e-6) do not overlap.
function Grid.shapesOverlap(a: Shape, b: Shape): boolean
	local dx, dz = b.cx - a.cx, b.cz - a.cz
	local axes = { { a.ax, a.az }, { -a.az, a.ax }, { b.ax, b.az }, { -b.az, b.ax } }
	for _, n in axes do
		local nx, nz = n[1], n[2]
		if math.abs(dx * nx + dz * nz) >= radius(a, nx, nz) + radius(b, nx, nz) - SHAPE_EPS then
			return false
		end
	end
	return true
end

local function aligned(sh: Shape): boolean
	return math.abs(sh.az) < 1e-12 or math.abs(sh.ax) < 1e-12
end

--- Conservative rasterisation (see header). Returns the cell keys and the
--- integer bounding rect of those cells.
function Grid.shapeCells(sh: Shape): ({ number }, Rect)
	local minX, minZ, maxX, maxZ = Grid.shapeBounds(sh)
	local x0 = math.floor(minX + SHAPE_EPS)
	local z0 = math.floor(minZ + SHAPE_EPS)
	local x1 = math.ceil(maxX - SHAPE_EPS)
	local z1 = math.ceil(maxZ - SHAPE_EPS)
	local out: { number } = {}
	local exact = aligned(sh)
	for x = x0, x1 - 1 do
		for z = z0, z1 - 1 do
			if
				exact
				or Grid.shapesOverlap(sh, { cx = x + 0.5, cz = z + 0.5, ax = 1, az = 0, hw = 0.5, hd = 0.5 })
			then
				table.insert(out, Grid.key(x, z))
			end
		end
	end
	return out, { x = x0, z = z0, w = math.max(0, x1 - x0), d = math.max(0, z1 - z0) }
end

--- A sub-rect of `sh` given in its local frame (local X right, local Z back).
function Grid.localShape(sh: Shape, u0: number, v0: number, u1: number, v1: number): Shape
	local cu, cv = (u0 + u1) / 2, (v0 + v1) / 2
	return {
		cx = sh.cx + sh.ax * cu - sh.az * cv,
		cz = sh.cz + sh.az * cu + sh.ax * cv,
		ax = sh.ax,
		az = sh.az,
		hw = math.abs(u1 - u0) / 2,
		hd = math.abs(v1 - v0) / 2,
	}
end

--- Clearance zones {front, back, left, right} (studs) around a shape. Front is -local Z.
function Grid.clearanceShapes(sh: Shape, clearance: { number }?, gridUnit: number): { Shape }
	local out: { Shape } = {}
	if clearance == nil then
		return out
	end
	local f = Grid.toGridCeil(clearance[1] or 0, gridUnit)
	local b = Grid.toGridCeil(clearance[2] or 0, gridUnit)
	local l = Grid.toGridCeil(clearance[3] or 0, gridUnit)
	local r = Grid.toGridCeil(clearance[4] or 0, gridUnit)
	local hw, hd = sh.hw, sh.hd
	if f > 0 then
		table.insert(out, Grid.localShape(sh, -hw, -hd - f, hw, -hd))
	end
	if b > 0 then
		table.insert(out, Grid.localShape(sh, -hw, hd, hw, hd + b))
	end
	if l > 0 then
		table.insert(out, Grid.localShape(sh, -hw - l, -hd, -hw, hd))
	end
	if r > 0 then
		table.insert(out, Grid.localShape(sh, hw, -hd, hw + r, hd))
	end
	return out
end

return Grid
