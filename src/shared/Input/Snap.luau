--!strict
--[[
	Input/Snap — pure smart-snapping for the placement ghost (wave 3 "placement comfort").
	Everything is in GRID units (1 grid unit = 0.5 stud) in room-local space; rects are
	{ x, z, w, d } with (x, z) the min corner, exactly like Placement/Grid footprints.

	  Snap.gridStep(studs, gridUnitStuds) -> step       0.5 / 1 / 2 studs -> 1 / 2 / 4 grid units
	  Snap.quantize(v, step) -> number                  nearest multiple of step
	  Snap.forward(rotation) -> (fx, fz)                Grid.forward (rotation 0 faces -Z)
	  Snap.rotationFacing(nx, nz, allowed?) -> rotation?   rotation whose front points along (nx, nz)
	  Snap.wallHug(rect, rotation, walls, cfg, allowed?) -> Candidate?
	      back edge flush against the nearest axis-aligned wall within cfg.wallThreshold, facing
	      into the room (auto face-out)
	  Snap.align(rect, neighbours, cfg, lockAxis?) -> (dx, dz, { Guide })
	      edge-to-edge, edge-to-opposite-edge and centre-to-centre alignment with the nearest
	      neighbour on each axis within cfg.alignThreshold; guides describe the lines to draw
	  Snap.centreOn(rect, surfaces, cfg) -> Candidate?   centre on a rug / table top under the item
	  Snap.mountTarget(point, mounts, cfg) -> MountCandidate?   nearest free mount point
	  Snap.readouts(rect, walls, neighbours, cfg) -> { Readout }   gaps (grid units) to the nearest
	      wall / neighbour on -X, +X, -Z, +Z
	  Snap.score(candidate, cfg) -> number              higher wins (priority weight minus distance)
	  Snap.best(candidates, cfg) -> Candidate?
	  Snap.solve(input, cfg) -> Result                  the whole pipeline (below)

	Snap.solve(input):
	  input = { centre = {x, z} (pointer, float), w, d (footprint at input.rotation), rotation,
	            footprint = {w0, d0} (rotation 0), allowed = {rotations}?, autoFace = bool,
	            walls, neighbours = { Rect }, surfaces = { Rect }, enabled = bool, step = grid step }
	  result = { cell = {x, z}, rotation, w, d, kinds = { [kind]: true }, wallIndex?, guides,
	             readouts }
	  1. min corner from the pointer centre, quantised to `step` (grid size choice);
	  2. if snapping is on: the best of wall-hug and centre-on (scored), then align-to-neighbour
	     on the axes the winner left free; results are always whole grid cells.
]]

export type Rect = { x: number, z: number, w: number, d: number }
export type WallLike = {
	index: number,
	a: { x: number, z: number },
	b: { x: number, z: number },
	normal: { x: number, z: number },
	axisAligned: boolean?,
}
export type Guide = { axis: string, value: number, from: number, to: number, kind: string }
export type Candidate = {
	kind: string,
	dist: number,
	x: number,
	z: number,
	rotation: number?,
	w: number?,
	d: number?,
	wallIndex: number?,
	lockX: boolean?,
	lockZ: boolean?,
}
export type MountLike = {
	parentUid: number,
	name: string,
	pos: { x: number, y: number, z: number },
	free: boolean,
}
export type MountCandidate = { parentUid: number, name: string, dist: number }
export type Readout = {
	dir: string,
	dist: number,
	from: { x: number, z: number },
	to: { x: number, z: number },
	target: string,
}
export type Result = {
	cell: { x: number, z: number },
	rotation: number,
	w: number,
	d: number,
	kinds: { [string]: boolean },
	wallIndex: number?,
	guides: { Guide },
	readouts: { Readout },
}

local Snap = {}

Snap.DEFAULTS = {
	wallThreshold = 3,
	alignThreshold = 1.5,
	centreThreshold = 2,
	mountRadius = 3,
	readoutRange = 40,
	weights = { mount = 4, wall = 3, centre = 2.5, align = 1, grid = 0 },
}

local function num(cfg: any, key: string): number
	local v = cfg and cfg[key]
	if type(v) == "number" then
		return v
	end
	return (Snap.DEFAULTS :: any)[key]
end

local function weight(cfg: any, kind: string): number
	local w = cfg and cfg.weights
	if type(w) == "table" and type(w[kind]) == "number" then
		return w[kind]
	end
	return (Snap.DEFAULTS.weights :: any)[kind] or 0
end

function Snap.gridStep(studs: number, gridUnitStuds: number): number
	local u = if gridUnitStuds > 0 then gridUnitStuds else 0.5
	return math.max(1, math.floor(studs / u + 0.5))
end

function Snap.quantize(v: number, step: number): number
	local s = if step > 0 then step else 1
	return math.floor(v / s + 0.5) * s
end

local FRONT = { { 0, -1 }, { -1, 0 }, { 0, 1 }, { 1, 0 } }

function Snap.forward(rotation: number): (number, number)
	local f = FRONT[(rotation % 4) + 1]
	return f[1], f[2]
end

local function allows(allowed: { number }?, r: number): boolean
	if allowed == nil then
		return true
	end
	return table.find(allowed :: { number }, r * 90) ~= nil
end

function Snap.rotationFacing(nx: number, nz: number, allowed: { number }?): number?
	local best, bestDot = nil :: number?, 0.7
	for r = 0, 3 do
		local fx, fz = Snap.forward(r)
		local dot = fx * nx + fz * nz
		if dot > bestDot and allows(allowed, r) then
			best, bestDot = r, dot
		end
	end
	return best
end

-- size of a footprint {w0, d0} (rotation 0) at rotation r
local function sized(fp: { number }, r: number): (number, number)
	if r % 2 == 1 then
		return fp[2], fp[1]
	end
	return fp[1], fp[2]
end

function Snap.wallHug(
	rect: Rect,
	rotation: number,
	walls: { WallLike },
	cfg: any,
	allowed: { number }?,
	footprint: { number }?,
	autoFace: boolean?
): Candidate?
	local thr = num(cfg, "wallThreshold")
	local cx, cz = rect.x + rect.w / 2, rect.z + rect.d / 2
	local best: Candidate? = nil
	for _, wall in walls do
		local nx, nz = wall.normal.x, wall.normal.z
		local axis = math.abs(nx) > 0.99 or math.abs(nz) > 0.99
		if axis and wall.axisAligned ~= false then
			local r = rotation
			if autoFace ~= false and footprint then
				r = Snap.rotationFacing(nx, nz, allowed) or rotation
			end
			local w, d = rect.w, rect.d
			if footprint then
				w, d = sized(footprint, r)
			end
			if math.abs(nz) > 0.99 then
				-- horizontal wall (constant z), spans x
				local wz = wall.a.z
				local lo, hi = math.min(wall.a.x, wall.b.x), math.max(wall.a.x, wall.b.x)
				local z = if nz > 0 then wz else wz - d
				local back = if nz > 0 then cz - d / 2 - wz else wz - (cz + d / 2)
				local dist = math.abs(back)
				if hi - lo >= w and dist <= thr and (best == nil or dist < (best :: Candidate).dist) then
					local x = math.clamp(math.floor(cx - w / 2 + 0.5), math.ceil(lo), math.floor(hi - w))
					best = {
						kind = "wall",
						dist = dist,
						x = x,
						z = z,
						rotation = r,
						w = w,
						d = d,
						wallIndex = wall.index,
						lockZ = true,
					} :: Candidate
				end
			else
				local wx = wall.a.x
				local lo, hi = math.min(wall.a.z, wall.b.z), math.max(wall.a.z, wall.b.z)
				local x = if nx > 0 then wx else wx - w
				local back = if nx > 0 then cx - w / 2 - wx else wx - (cx + w / 2)
				local dist = math.abs(back)
				if hi - lo >= d and dist <= thr and (best == nil or dist < (best :: Candidate).dist) then
					local z = math.clamp(math.floor(cz - d / 2 + 0.5), math.ceil(lo), math.floor(hi - d))
					best = {
						kind = "wall",
						dist = dist,
						x = x,
						z = z,
						rotation = r,
						w = w,
						d = d,
						wallIndex = wall.index,
						lockX = true,
					} :: Candidate
				end
			end
		end
	end
	return best
end

-- Best whole-cell shift on one axis: my {lo, mid, hi} against each neighbour's {lo, mid, hi}.
local function axisAlign(
	lo: number,
	size: number,
	others: { Rect },
	axis: string,
	thr: number
): (number?, number, Guide?)
	local offs = { 0, size / 2, size }
	local bestShift: number? = nil
	local bestAbs = math.huge
	local guide: Guide? = nil
	for _, o in others do
		local olo = if axis == "x" then o.x else o.z
		local osz = if axis == "x" then o.w else o.d
		local theirs = { olo, olo + osz / 2, olo + osz }
		for i, off in offs do
			for j, t in theirs do
				-- edges align with edges, centres with centres
				if (i == 2) == (j == 2) then
					local newLo = t - off
					local shift = newLo - lo
					local whole = newLo % 1 == 0 -- results stay on whole grid cells
					if whole and math.abs(shift) <= thr and math.abs(shift) < bestAbs then
						bestAbs = math.abs(shift)
						bestShift = shift
						local plo = if axis == "x" then o.z else o.x
						local psz = if axis == "x" then o.d else o.w
						guide = {
							axis = axis,
							value = t,
							from = plo,
							to = plo + psz,
							kind = if i == 2 then "centre" else "edge",
						}
					end
				end
			end
		end
	end
	return bestShift, bestAbs, guide
end

function Snap.align(
	rect: Rect,
	neighbours: { Rect },
	cfg: any,
	lockX: boolean?,
	lockZ: boolean?
): (number, number, { Guide })
	local thr = num(cfg, "alignThreshold")
	local guides: { Guide } = {}
	local dx, dz = 0, 0
	if not lockX then
		local s, _, g = axisAlign(rect.x, rect.w, neighbours, "x", thr)
		if s and g then
			dx = s
			local gg = g :: Guide
			-- extend the guide line across both rects
			gg.from = math.min(gg.from, rect.z)
			gg.to = math.max(gg.to, rect.z + rect.d)
			table.insert(guides, gg)
		end
	end
	if not lockZ then
		local s, _, g = axisAlign(rect.z, rect.d, neighbours, "z", thr)
		if s and g then
			dz = s
			local gg = g :: Guide
			gg.from = math.min(gg.from, rect.x)
			gg.to = math.max(gg.to, rect.x + rect.w)
			table.insert(guides, gg)
		end
	end
	return dx, dz, guides
end

local function overlaps(a: Rect, b: Rect): boolean
	return a.x < b.x + b.w and b.x < a.x + a.w and a.z < b.z + b.d and b.z < a.z + a.d
end

function Snap.centreOn(rect: Rect, surfaces: { Rect }, cfg: any): Candidate?
	local thr = num(cfg, "centreThreshold")
	local cx, cz = rect.x + rect.w / 2, rect.z + rect.d / 2
	local best: Candidate? = nil
	for _, s in surfaces do
		if overlaps(rect, s) and s.w >= rect.w and s.d >= rect.d then
			local sx, sz = s.x + s.w / 2, s.z + s.d / 2
			local nx, nz = sx - rect.w / 2, sz - rect.d / 2
			local dist = math.sqrt((sx - cx) ^ 2 + (sz - cz) ^ 2)
			-- only whole cells: an odd/even size mismatch cannot centre exactly
			if
				nx % 1 == 0
				and nz % 1 == 0
				and dist <= thr
				and (best == nil or dist < (best :: Candidate).dist)
			then
				best =
					{ kind = "centre", dist = dist, x = nx, z = nz, lockX = true, lockZ = true } :: Candidate
			end
		end
	end
	return best
end

function Snap.mountTarget(
	point: { x: number, y: number, z: number },
	mounts: { MountLike },
	cfg: any
): MountCandidate?
	local r = num(cfg, "mountRadius")
	local best: MountCandidate? = nil
	for _, m in mounts do
		if m.free then
			local d = math.sqrt((m.pos.x - point.x) ^ 2 + (m.pos.y - point.y) ^ 2 + (m.pos.z - point.z) ^ 2)
			if d <= r and (best == nil or d < (best :: MountCandidate).dist) then
				best = { parentUid = m.parentUid, name = m.name, dist = d }
			end
		end
	end
	return best
end

function Snap.score(c: Candidate, cfg: any): number
	local thr = if c.kind == "wall"
		then num(cfg, "wallThreshold")
		elseif c.kind == "centre" then num(cfg, "centreThreshold")
		elseif c.kind == "mount" then num(cfg, "mountRadius")
		else num(cfg, "alignThreshold")
	return weight(cfg, c.kind) - math.min(c.dist / math.max(thr, 1e-6), 1)
end

function Snap.best(cands: { Candidate }, cfg: any): Candidate?
	local best: Candidate? = nil
	local bestScore = -math.huge
	for _, c in cands do
		local s = Snap.score(c, cfg)
		if s > bestScore then
			best, bestScore = c, s
		end
	end
	return best
end

-- Gap from the rect to the nearest wall / neighbour in each direction.
function Snap.readouts(rect: Rect, walls: { WallLike }, neighbours: { Rect }, cfg: any): { Readout }
	local range = num(cfg, "readoutRange")
	local cx, cz = rect.x + rect.w / 2, rect.z + rect.d / 2
	local x0, x1, z0, z1 = rect.x, rect.x + rect.w, rect.z, rect.z + rect.d
	local out: { Readout } = {}
	local dirs = {
		{ "-x", -1, 0 },
		{ "+x", 1, 0 },
		{ "-z", 0, -1 },
		{ "+z", 0, 1 },
	}
	for _, dd in dirs do
		local name, sx, sz = dd[1] :: string, dd[2] :: number, dd[3] :: number
		local edge = if sx < 0 then x0 elseif sx > 0 then x1 elseif sz < 0 then z0 else z1
		local best, target = math.huge, "none"
		for _, wall in walls do
			local nx, nz = wall.normal.x, wall.normal.z
			if sx ~= 0 and math.abs(nx) > 0.99 and nx == -sx then
				local lo, hi = math.min(wall.a.z, wall.b.z), math.max(wall.a.z, wall.b.z)
				local gap = (wall.a.x - edge) * sx
				if cz >= lo and cz <= hi and gap >= 0 and gap < best then
					best, target = gap, "wall"
				end
			elseif sz ~= 0 and math.abs(nz) > 0.99 and nz == -sz then
				local lo, hi = math.min(wall.a.x, wall.b.x), math.max(wall.a.x, wall.b.x)
				local gap = (wall.a.z - edge) * sz
				if cx >= lo and cx <= hi and gap >= 0 and gap < best then
					best, target = gap, "wall"
				end
			end
		end
		for _, o in neighbours do
			if sx ~= 0 and o.z < z1 and o.z + o.d > z0 then
				local gap = if sx > 0 then o.x - x1 else x0 - (o.x + o.w)
				if gap >= 0 and gap < best then
					best, target = gap, "item"
				end
			elseif sz ~= 0 and o.x < x1 and o.x + o.w > x0 then
				local gap = if sz > 0 then o.z - z1 else z0 - (o.z + o.d)
				if gap >= 0 and gap < best then
					best, target = gap, "item"
				end
			end
		end
		if best <= range then
			local fx = if sx ~= 0 then edge else cx
			local fz = if sz ~= 0 then edge else cz
			table.insert(out, {
				dir = name,
				dist = best,
				from = { x = fx, z = fz },
				to = { x = fx + sx * best, z = fz + sz * best },
				target = target,
			})
		end
	end
	return out
end

function Snap.solve(input: any, cfg: any): Result
	local step = if type(input.step) == "number" and input.step > 0 then input.step else 1
	local rotation = input.rotation or 0
	local w, d = input.w, input.d
	local x = Snap.quantize(input.centre.x - w / 2, step)
	local z = Snap.quantize(input.centre.z - d / 2, step)
	local kinds: { [string]: boolean } = { grid = true }
	local guides: { Guide } = {}
	local wallIndex: number? = nil
	local neighbours: { Rect } = input.neighbours or {}
	if input.enabled ~= false then
		local rect: Rect = { x = input.centre.x - w / 2, z = input.centre.z - d / 2, w = w, d = d }
		local cands: { Candidate } = {}
		local wc = Snap.wallHug(
			rect,
			rotation,
			input.walls or {},
			cfg,
			input.allowed,
			input.footprint,
			input.autoFace
		)
		if wc then
			table.insert(cands, wc)
		end
		local cc = Snap.centreOn(rect, input.surfaces or {}, cfg)
		if cc then
			table.insert(cands, cc)
		end
		local win = Snap.best(cands, cfg)
		local lockX, lockZ = false, false
		if win then
			kinds[win.kind] = true
			x, z = win.x, win.z
			if win.rotation ~= nil then
				rotation = win.rotation :: number
				w, d = win.w :: number, win.d :: number
			end
			wallIndex = win.wallIndex
			lockX, lockZ = win.lockX == true, win.lockZ == true
		end
		if not (lockX and lockZ) then
			local ax = if lockX then x else input.centre.x - w / 2
			local az = if lockZ then z else input.centre.z - d / 2
			local dx, dz, g = Snap.align({ x = ax, z = az, w = w, d = d }, neighbours, cfg, lockX, lockZ)
			for _, gg in g do
				if gg.axis == "x" then
					x = ax + dx
				else
					z = az + dz
				end
				table.insert(guides, gg)
				kinds.align = true
			end
		end
	end
	x = math.floor(x + 0.5)
	z = math.floor(z + 0.5)
	local final: Rect = { x = x, z = z, w = w, d = d }
	return {
		cell = { x = x, z = z },
		rotation = rotation,
		w = w,
		d = d,
		kinds = kinds,
		wallIndex = wallIndex,
		guides = guides,
		readouts = Snap.readouts(final, input.walls or {}, neighbours, cfg),
	}
end

return Snap
