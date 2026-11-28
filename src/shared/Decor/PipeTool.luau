--!strict
--[[
	Decor/PipeTool — pure planning for the client pipe-kit tool (wave 2):
	ghost segment, snapping to the nearest open port, rotation about world
	axes, length changes, and request builders for the PipeOp remote.
	Validity is the server's own rule (Pipes.add as a dry run), so a ghost
	shown as valid is accepted unless the room changed meanwhile.

	  PipeTool.ROTATIONS                    the 24 distinct {rx, ry, rz} orientations
	  PipeTool.canonical(rot) -> rot        smallest triple with the same orientation
	  PipeTool.rotate(rot, axis) -> rot     quarter turn about world "x" | "y" | "z", after `rot`
	  PipeTool.ghost(kind, rot?, length?) -> Ghost
	  PipeTool.setLength(ghost, length, cfg) -> Ghost   clamped 1..cfg.maxLength (straight/board)
	  PipeTool.openPorts(pipes, bounds) -> { OpenPort }
	  PipeTool.place(pipes, ghost, cursor, bounds, cfg, snapRadius) -> Placement
	  PipeTool.segmentAt(pipes, cell) -> (segmentUid?, structureId?)
	  PipeTool.addRequest(placement) / removeRequest(uid) / finishRequest(id, finish?, color?)

	OpenPort = { cell, dir, structureId }: a new segment needs a port AT `cell`
	facing `dir` to connect. Placement = { segment, structureId?, snapped, valid, reason? }.
]]

local Pipes = require("./Pipes")

type Vec = Pipes.Vec
export type Ghost = { kind: string, rotation: { number }, length: number? }
export type OpenPort = { cell: Vec, dir: Vec, structureId: number }
export type Placement = {
	segment: { kind: string, cell: Vec, rotation: { number }, length: number? },
	structureId: number?,
	snapped: boolean,
	valid: boolean,
	reason: string?,
}

local PipeTool = {}

local function vkey(c: Vec): string
	return `{c.x},{c.y},{c.z}`
end

local BASIS: { Vec } = { { x = 1, y = 0, z = 0 }, { x = 0, y = 1, z = 0 }, { x = 0, y = 0, z = 1 } }

local function signature(rot: { number }): string
	local parts: { string } = {}
	for _, e in BASIS do
		table.insert(parts, vkey(Pipes.rotate(e, rot)))
	end
	return table.concat(parts, "|")
end

local ROTATIONS: { { number } } = {}
local BY_SIG: { [string]: { number } } = {}
for rz = 0, 3 do
	for ry = 0, 3 do
		for rx = 0, 3 do
			local r = { rx, ry, rz }
			local sig = signature(r)
			if BY_SIG[sig] == nil then
				BY_SIG[sig] = r
				table.insert(ROTATIONS, r)
			end
		end
	end
end
PipeTool.ROTATIONS = ROTATIONS

function PipeTool.canonical(rot: { number }): { number }
	local r = BY_SIG[signature(rot)]
	return { r[1], r[2], r[3] }
end

local function turn(v: Vec, axis: string): Vec
	local r = if axis == "x" then { 1, 0, 0 } elseif axis == "y" then { 0, 1, 0 } else { 0, 0, 1 }
	return Pipes.rotate(v, r)
end

function PipeTool.rotate(rot: { number }, axis: string): { number }
	local parts: { string } = {}
	for _, e in BASIS do
		table.insert(parts, vkey(turn(Pipes.rotate(e, rot), axis)))
	end
	local r = BY_SIG[table.concat(parts, "|")]
	return { r[1], r[2], r[3] }
end

local function hasLength(kind: string): boolean
	return kind == "straight" or kind == "board"
end

function PipeTool.ghost(kind: string, rot: { number }?, length: number?): Ghost
	local r = rot or { 0, 0, 0 }
	return {
		kind = kind,
		rotation = { r[1], r[2], r[3] },
		length = if hasLength(kind) then (length or 2) else nil,
	}
end

function PipeTool.setLength(g: Ghost, length: number, cfg: any): Ghost
	if not hasLength(g.kind) then
		return g
	end
	local out = table.clone(g)
	out.length = math.clamp(math.floor(length), 1, cfg.maxLength)
	return out
end

local function occupancy(pipes: { any }): { [string]: boolean }
	local occ: { [string]: boolean } = {}
	for _, st in pipes do
		for _, s in st.segments do
			for _, c in Pipes.shape(s).cells do
				occ[vkey(c)] = true
			end
		end
	end
	return occ
end

function PipeTool.openPorts(pipes: { any }, bounds: Pipes.Bounds): { OpenPort }
	local occ = occupancy(pipes)
	local out: { OpenPort } = {}
	for _, st in pipes do
		for _, s in st.segments do
			for _, p in Pipes.shape(s).ports do
				local nc = { x = p.cell.x + p.dir.x, y = p.cell.y + p.dir.y, z = p.cell.z + p.dir.z }
				if not occ[vkey(nc)] and Pipes.cellInBounds(nc, bounds) then
					table.insert(out, {
						cell = nc,
						dir = { x = -p.dir.x + 0, y = -p.dir.y + 0, z = -p.dir.z + 0 },
						structureId = st.id,
					})
				end
			end
		end
	end
	return out
end

local function dryAdd(
	pipes: { any },
	seg: any,
	structureId: number?,
	bounds: Pipes.Bounds,
	cfg: any
): (boolean, string?)
	local n = 1_000_000
	local ok, reason = Pipes.add(
		pipes,
		{ structureId = structureId, segment = seg },
		bounds,
		cfg,
		function(): number
			n += 1
			return n
		end
	)
	return ok, reason
end

local function sameDir(a: Vec, b: Vec): boolean
	return a.x == b.x and a.y == b.y and a.z == b.z
end

-- Rotations to try for a snap: the ghost's own first, then the others.
local function rotationOrder(rot: { number }): { { number } }
	local own = PipeTool.canonical(rot)
	local out = { own }
	for _, r in ROTATIONS do
		if signature(r) ~= signature(own) then
			table.insert(out, r)
		end
	end
	return out
end

function PipeTool.place(
	pipes: { any },
	g: Ghost,
	cursor: Vec,
	bounds: Pipes.Bounds,
	cfg: any,
	snapRadius: number
): Placement
	local ports = PipeTool.openPorts(pipes, bounds)
	local function dist(p: OpenPort): number
		return math.sqrt((p.cell.x - cursor.x) ^ 2 + (p.cell.y - cursor.y) ^ 2 + (p.cell.z - cursor.z) ^ 2)
	end
	table.sort(ports, function(a: OpenPort, b: OpenPort): boolean
		local da, db = dist(a), dist(b)
		if da ~= db then
			return da < db
		end
		return vkey(a.cell) < vkey(b.cell)
	end)
	for _, port in ports do
		if dist(port) > snapRadius then
			break
		end
		for _, rot in rotationOrder(g.rotation) do
			local local0 = Pipes.shape({
				kind = g.kind,
				length = g.length,
				rotation = rot,
				cell = { x = 0, y = 0, z = 0 },
			})
			for _, lp in local0.ports do
				if sameDir(lp.dir, port.dir) then
					local cell = {
						x = port.cell.x - lp.cell.x,
						y = port.cell.y - lp.cell.y,
						z = port.cell.z - lp.cell.z,
					}
					local seg = {
						kind = g.kind,
						cell = cell,
						rotation = { rot[1], rot[2], rot[3] },
						length = g.length,
					}
					if dryAdd(pipes, seg, port.structureId, bounds, cfg) then
						return { segment = seg, structureId = port.structureId, snapped = true, valid = true }
					end
				end
			end
		end
	end
	local seg = {
		kind = g.kind,
		cell = { x = cursor.x, y = cursor.y, z = cursor.z },
		rotation = { g.rotation[1], g.rotation[2], g.rotation[3] },
		length = g.length,
	}
	local ok, reason = dryAdd(pipes, seg, nil, bounds, cfg)
	return { segment = seg, structureId = nil, snapped = false, valid = ok, reason = reason }
end

function PipeTool.segmentAt(pipes: { any }, cell: Vec): (number?, number?)
	local k = vkey(cell)
	for _, st in pipes do
		for _, s in st.segments do
			for _, c in Pipes.shape(s).cells do
				if vkey(c) == k then
					return s.uid, st.id
				end
			end
		end
	end
	return nil, nil
end

function PipeTool.addRequest(p: Placement): any
	local seg = p.segment
	return {
		op = "add",
		structureId = p.structureId,
		segment = {
			kind = seg.kind,
			cell = { x = seg.cell.x, y = seg.cell.y, z = seg.cell.z },
			rotation = { seg.rotation[1], seg.rotation[2], seg.rotation[3] },
			length = seg.length,
		},
	}
end

function PipeTool.removeRequest(segmentUid: number): any
	return { op = "remove", segmentUid = segmentUid }
end

function PipeTool.finishRequest(structureId: number, finish: any?, color: string?): any
	return { op = "set_finish", structureId = structureId, finish = finish, color = color }
end

return PipeTool
