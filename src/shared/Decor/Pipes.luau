--!strict
--[[
	Decor/Pipes — pure pipe & shelf kit (brief §8 custom pipe and shelf structures).

	Cells are integer PIPE grid units (limits.pipeGridUnitStuds). A segment's
	local shape (cells it occupies, ports = openings on cell faces) is rotated
	by {rx, ry, rz} quarter turns, applied X first, then Y, then Z, all
	right-handed about the world axes (same as Roblox
	CFrame.Angles(0,0,rz) * CFrame.Angles(0,ry,0) * CFrame.Angles(rx,0,0)),
	then offset by `segment.cell`.

	Local shapes (before rotation):
	  straight  length L along +X, cells (0..L-1, 0, 0), ports -X at 0, +X at L-1
	  valve     1 cell, ports -X, +X            end_cap  1 cell, port -X
	  elbow     1 cell, ports -X, +Z            tee      1 cell, ports -X, +X, +Z
	  cross     1 cell, ports -X, +X, -Z, +Z    bracket  1 cell, port -X (mount on +X side)
	  board     length L along +X, ports -Y at both end cells (sits on upright pipes)

	Two segments connect when one has a port (cell c, dir d) and the other a
	port (c + d, -d). A structure must be one connected component. It is
	anchored when any of its cells touches the floor (y = 0), the ceiling
	(y = ceilingY - 1) or a wall (cell centre within 0.71 of a polygon edge).

	Room bounds are injected: { polygon = {{x, z}} (pipe grid units), ceilingY }.

	Ops return (ok, reason?, newPipes?, uid?) and never mutate their inputs.
	  Pipes.add(pipes, req, bounds, cfg, allocUid)     req = { structureId?, segment }
	  Pipes.remove(pipes, segmentUid, bounds, allocUid) splits into components
	  Pipes.setFinish(pipes, structureId, finish?, color?, bounds)
]]

local Walls = require("./Walls")

export type Vec = { x: number, y: number, z: number }
export type Port = { cell: Vec, dir: Vec }
export type Shape = { cells: { Vec }, ports: { Port } }
export type Bounds = { polygon: { { number } }, ceilingY: number }
export type PipeCfg = {
	maxSegmentsPerRoom: number,
	maxStructuresPerRoom: number,
	maxLength: number,
	defaultFinish: any,
	defaultColor: string,
}

local Pipes = {}

local KINDS: { [string]: boolean } = {
	straight = true,
	elbow = true,
	tee = true,
	cross = true,
	valve = true,
	end_cap = true,
	bracket = true,
	board = true,
}
Pipes.KINDS = KINDS

local function v(x: number, y: number, z: number): Vec
	-- "+ 0" turns -0 into 0 so string keys match
	return { x = x + 0, y = y + 0, z = z + 0 }
end

local function key(c: Vec): string
	return `{c.x},{c.y},{c.z}`
end

local function isInt(n: any): boolean
	return type(n) == "number" and n == n and n % 1 == 0 and math.abs(n) < 1e9
end

local function rotX(p: Vec): Vec
	return v(p.x, -p.z, p.y)
end
local function rotY(p: Vec): Vec
	return v(p.z, p.y, -p.x)
end
local function rotZ(p: Vec): Vec
	return v(-p.y, p.x, p.z)
end

function Pipes.rotate(p: Vec, rot: { number }): Vec
	local r = p
	for _ = 1, (rot[1] or 0) % 4 do
		r = rotX(r)
	end
	for _ = 1, (rot[2] or 0) % 4 do
		r = rotY(r)
	end
	for _ = 1, (rot[3] or 0) % 4 do
		r = rotZ(r)
	end
	return r
end

function Pipes.localShape(kind: string, length: number?): Shape
	local L = length or 1
	local X, NX, Z, NZ, NY = v(1, 0, 0), v(-1, 0, 0), v(0, 0, 1), v(0, 0, -1), v(0, -1, 0)
	local o = v(0, 0, 0)
	if kind == "straight" or kind == "board" then
		local cells: { Vec } = {}
		for i = 0, L - 1 do
			table.insert(cells, v(i, 0, 0))
		end
		local last = v(L - 1, 0, 0)
		if kind == "straight" then
			return { cells = cells, ports = { { cell = o, dir = NX }, { cell = last, dir = X } } }
		end
		local ports: { Port } = { { cell = o, dir = NY } }
		if L > 1 then
			table.insert(ports, { cell = last, dir = NY })
		end
		return { cells = cells, ports = ports }
	end
	local dirs: { Vec }
	if kind == "valve" then
		dirs = { NX, X }
	elseif kind == "end_cap" or kind == "bracket" then
		dirs = { NX }
	elseif kind == "elbow" then
		dirs = { NX, Z }
	elseif kind == "tee" then
		dirs = { NX, X, Z }
	elseif kind == "cross" then
		dirs = { NX, X, NZ, Z }
	else
		dirs = {}
	end
	local ports: { Port } = {}
	for _, d in dirs do
		table.insert(ports, { cell = o, dir = d })
	end
	return { cells = { o }, ports = ports }
end

function Pipes.shape(seg: any): Shape
	local base = Pipes.localShape(seg.kind, seg.length)
	local c = seg.cell
	local cells: { Vec } = {}
	for _, p in base.cells do
		local r = Pipes.rotate(p, seg.rotation)
		table.insert(cells, v(r.x + c.x, r.y + c.y, r.z + c.z))
	end
	local ports: { Port } = {}
	for _, p in base.ports do
		local r = Pipes.rotate(p.cell, seg.rotation)
		table.insert(
			ports,
			{ cell = v(r.x + c.x, r.y + c.y, r.z + c.z), dir = Pipes.rotate(p.dir, seg.rotation) }
		)
	end
	return { cells = cells, ports = ports }
end

function Pipes.validateSegment(seg: any, cfg: PipeCfg): (boolean, string?)
	if type(seg) ~= "table" or not KINDS[seg.kind] then
		return false, "bad_kind"
	end
	local c = seg.cell
	if type(c) ~= "table" or not (isInt(c.x) and isInt(c.y) and isInt(c.z)) then
		return false, "bad_cell"
	end
	local r = seg.rotation
	if type(r) ~= "table" or #r ~= 3 then
		return false, "bad_rotation"
	end
	for i = 1, 3 do
		if not isInt(r[i]) or r[i] < 0 or r[i] > 3 then
			return false, "bad_rotation"
		end
	end
	if seg.kind == "straight" or seg.kind == "board" then
		if not isInt(seg.length) or seg.length < 1 or seg.length > cfg.maxLength then
			return false, "bad_length"
		end
	elseif seg.length ~= nil and seg.length ~= 1 then
		return false, "bad_length"
	end
	return true, nil
end

-- --------------------------------------------------------------- bounds

local WALL_TOUCH = 0.71

function Pipes.cellInBounds(c: Vec, b: Bounds): boolean
	return c.y >= 0 and c.y <= b.ceilingY - 1 and Walls.pointInPolygon(b.polygon, c.x + 0.5, c.z + 0.5)
end

function Pipes.cellTouches(c: Vec, b: Bounds): boolean
	if c.y == 0 or c.y == b.ceilingY - 1 then
		return true
	end
	local poly = b.polygon
	local n = #poly
	for i = 1, n do
		local p, q = poly[i], poly[i % n + 1]
		if Walls.distanceToSegment(c.x + 0.5, c.z + 0.5, p[1], p[2], q[1], q[2]) <= WALL_TOUCH then
			return true
		end
	end
	return false
end

-- --------------------------------------------------------------- graph

-- Adjacency between segments (by uid) via matching ports.
function Pipes.graph(segments: { any }): { [number]: { number } }
	local portAt: { [string]: { number } } = {} -- "cell|dir" -> uids having that port
	local shapes: { [number]: Shape } = {}
	local adj: { [number]: { number } } = {}
	for _, s in segments do
		local sh = Pipes.shape(s)
		shapes[s.uid] = sh
		adj[s.uid] = {}
		for _, p in sh.ports do
			local k = key(p.cell) .. "|" .. key(p.dir)
			portAt[k] = portAt[k] or {}
			table.insert(portAt[k], s.uid)
		end
	end
	for _, s in segments do
		for _, p in shapes[s.uid].ports do
			local nc = v(p.cell.x + p.dir.x, p.cell.y + p.dir.y, p.cell.z + p.dir.z)
			local nd = v(-p.dir.x, -p.dir.y, -p.dir.z)
			for _, other in portAt[key(nc) .. "|" .. key(nd)] or {} do
				if other ~= s.uid and not table.find(adj[s.uid], other) then
					table.insert(adj[s.uid], other)
				end
			end
		end
	end
	return adj
end

function Pipes.components(segments: { any }): { { number } }
	local adj = Pipes.graph(segments)
	local seen: { [number]: boolean } = {}
	local out: { { number } } = {}
	for _, s in segments do
		if not seen[s.uid] then
			local comp: { number } = {}
			local stack = { s.uid }
			seen[s.uid] = true
			while #stack > 0 do
				local u = table.remove(stack) :: number
				table.insert(comp, u)
				for _, w in adj[u] do
					if not seen[w] then
						seen[w] = true
						table.insert(stack, w)
					end
				end
			end
			table.sort(comp)
			table.insert(out, comp)
		end
	end
	return out
end

function Pipes.isConnected(segments: { any }): boolean
	return #segments > 0 and #Pipes.components(segments) == 1
end

function Pipes.isAnchored(segments: { any }, b: Bounds): boolean
	for _, s in segments do
		for _, c in Pipes.shape(s).cells do
			if Pipes.cellTouches(c, b) then
				return true
			end
		end
	end
	return false
end

-- --------------------------------------------------------------- ops

local function copyStructure(st: any): any
	return {
		id = st.id,
		segments = table.clone(st.segments),
		finish = st.finish,
		color = st.color,
		anchored = st.anchored,
	}
end

local function copyAll(pipes: { any }): { any }
	local out = {}
	for i, st in pipes do
		out[i] = copyStructure(st)
	end
	return out
end

function Pipes.segmentCount(pipes: { any }): number
	local n = 0
	for _, st in pipes do
		n += #st.segments
	end
	return n
end

function Pipes.recompute(pipes: { any }, b: Bounds)
	for _, st in pipes do
		st.anchored = Pipes.isAnchored(st.segments, b)
	end
end

local function connectsTo(seg: any, segments: { any }): boolean
	local probe = table.clone(segments)
	table.insert(probe, seg)
	local adj = Pipes.graph(probe)
	return #adj[seg.uid] > 0
end

function Pipes.add(
	pipes: { any },
	req: any,
	b: Bounds,
	cfg: PipeCfg,
	allocUid: () -> number
): (boolean, string?, { any }?, number?)
	local segReq = req.segment
	local ok, reason = Pipes.validateSegment(segReq, cfg)
	if not ok then
		return false, reason, nil, nil
	end
	if Pipes.segmentCount(pipes) >= cfg.maxSegmentsPerRoom then
		return false, "pipe_cap", nil, nil
	end
	local seg = {
		uid = 0,
		kind = segReq.kind,
		cell = { x = segReq.cell.x, y = segReq.cell.y, z = segReq.cell.z },
		rotation = { segReq.rotation[1], segReq.rotation[2], segReq.rotation[3] },
		length = segReq.length,
	}
	local occupied: { [string]: boolean } = {}
	for _, st in pipes do
		for _, s in st.segments do
			for _, c in Pipes.shape(s).cells do
				occupied[key(c)] = true
			end
		end
	end
	for _, c in Pipes.shape(seg).cells do
		if not Pipes.cellInBounds(c, b) then
			return false, "out_of_bounds", nil, nil
		end
		if occupied[key(c)] then
			return false, "overlap", nil, nil
		end
	end

	local out = copyAll(pipes)
	-- structures this segment would join
	local joined: { number } = {}
	for i, st in out do
		if connectsTo(seg, st.segments) then
			table.insert(joined, i)
		end
	end
	local target: any = nil
	if req.structureId ~= nil then
		for i, st in out do
			if st.id == req.structureId then
				if not table.find(joined, i) then
					return false, "not_connected", nil, nil
				end
				target = st
			end
		end
		if target == nil then
			return false, "no_structure", nil, nil
		end
	elseif #joined > 0 then
		target = out[joined[1]]
	end

	seg.uid = allocUid()
	if target == nil then
		if #out >= cfg.maxStructuresPerRoom then
			return false, "structure_cap", nil, nil
		end
		target = {
			id = allocUid(),
			segments = {},
			finish = cfg.defaultFinish,
			color = cfg.defaultColor,
			anchored = false,
		}
		table.insert(out, target)
	end
	table.insert(target.segments, seg)
	-- merge every other structure the new segment bridges into the target
	for idx = #joined, 1, -1 do
		local st = out[joined[idx]]
		if st ~= target then
			for _, s in st.segments do
				table.insert(target.segments, s)
			end
			table.remove(out, joined[idx])
		end
	end
	Pipes.recompute(out, b)
	return true, nil, out, seg.uid
end

function Pipes.remove(
	pipes: { any },
	segmentUid: number,
	b: Bounds,
	allocUid: () -> number
): (boolean, string?, { any }?, number?)
	local out = copyAll(pipes)
	for i, st in out do
		for j, s in st.segments do
			if s.uid == segmentUid then
				table.remove(st.segments, j)
				if #st.segments == 0 then
					table.remove(out, i)
				else
					local comps = Pipes.components(st.segments)
					if #comps > 1 then
						table.sort(comps, function(p: { number }, q: { number }): boolean
							return #p > #q
						end)
						local byUid: { [number]: any } = {}
						for _, s2 in st.segments do
							byUid[s2.uid] = s2
						end
						local function segsOf(comp: { number }): { any }
							local list = {}
							for _, u in comp do
								table.insert(list, byUid[u])
							end
							return list
						end
						st.segments = segsOf(comps[1])
						for k = 2, #comps do
							table.insert(out, {
								id = allocUid(),
								segments = segsOf(comps[k]),
								finish = st.finish,
								color = st.color,
								anchored = false,
							})
						end
					end
				end
				Pipes.recompute(out, b)
				return true, nil, out, segmentUid
			end
		end
	end
	return false, "no_segment", nil, nil
end

function Pipes.setFinish(
	pipes: { any },
	structureId: number,
	finish: any?,
	color: string?,
	b: Bounds
): (boolean, string?, { any }?, number?)
	if finish == nil and color == nil then
		return false, "nothing_to_set", nil, nil
	end
	local out = copyAll(pipes)
	for _, st in out do
		if st.id == structureId then
			if finish then
				st.finish = { material = finish.material, wood = finish.wood }
			end
			if color then
				st.color = color
			end
			Pipes.recompute(out, b)
			return true, nil, out, structureId
		end
	end
	return false, "no_structure", nil, nil
end

return Pipes
