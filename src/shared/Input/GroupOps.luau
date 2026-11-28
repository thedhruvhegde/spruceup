--!strict
--[[
	Input/GroupOps — client-side PREDICTION of the wave-2 group remotes, as History commands that
	run on Build's local mirror. The server (Rooms agent) stays authoritative: when its answer
	differs (reason, uids), Build rolls back by asking for a resync.

	  GroupOps.selectionOp(req, deps) -> (Command, info)
	      req = SelectionOp payload { op, uids, delta?, rotation?, slot?, color? }
	      info.uids is filled on apply with the uids the op produced (duplicate) or touched.
	      "copy" never changes the room: Build does not run it through History.
	  GroupOps.makeClipboard(room, uids, catalog, u) -> Clipboard?   floor/ceiling roots + mounted children
	  GroupOps.paste(clip, req, deps) -> (Command, info)            req = Paste payload { cell, rotation }
	  GroupOps.fineTransform(req, deps, cfg?) -> Command             req = SetFineTransform payload
	  GroupOps.checkFine(req, cfg?) -> (ok, reason?)                 payload range checks (client side)
	  GroupOps.duplicateDelta(room, uids, catalog, u) -> {x, y, z}   default offset: one group width along +X
	  GroupOps.snapAngle(deg, step) -> int 0..359

	Every command is atomic: if any item fails validation the room is restored exactly.
	deps are the same as Room/Commands deps ({catalog, template, limits, owns?, now?}).
]]

local Types = require("../Types")
local History = require("../Room/History")
local State = require("../Room/State")
local Commands = require("../Room/Commands")
local Validate = require("../Placement/Validate")
local Grid = require("../Placement/Grid")
local Selection = require("./Selection")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem
type Cell = Types.Cell
type Command = History.Command<RoomState>
type Deps = Commands.Deps

export type Info = { uids: { number } }

export type ClipEntry = {
	root: PlacedItem, -- deep copy; cell relative to the clipboard's min corner
	w: number,
	d: number,
	subtree: { PlacedItem }, -- mounted descendants (deep copies, parent before child)
}

export type Clipboard = { entries: { ClipEntry }, w: number, d: number }

local GroupOps = {}

local function unit(deps: Deps): number
	return deps.limits.gridUnitStuds or 0.5
end

local function ctxOf(deps: Deps): Validate.Context
	return { owns = deps.owns }
end

local function nowOf(deps: Deps): number
	return if deps.now then (deps.now :: () -> number)() else 0
end

type Snap = { items: { [number]: PlacedItem }, itemCount: number, lightCount: number, nextUid: number }

local function take(room: RoomState): Snap
	return {
		items = State.deepCopy(room.items),
		itemCount = room.itemCount,
		lightCount = room.lightCount,
		nextUid = room.nextUid,
	}
end

local function restore(room: RoomState, s: Snap)
	room.items = State.deepCopy(s.items)
	room.itemCount = s.itemCount
	room.lightCount = s.lightCount
	room.nextUid = s.nextUid
end

local function snapshotCommand(name: string, info: Info, mutate: (RoomState) -> (boolean, string?)): Command
	local snap: Snap? = nil
	return {
		name = name,
		apply = function(room: RoomState): (boolean, string?, number?)
			snap = take(room)
			table.clear(info.uids)
			local ok, reason = mutate(room)
			if not ok then
				restore(room, snap :: Snap)
				table.clear(info.uids)
				return false, reason or "rejected", nil
			end
			return true, nil, info.uids[1]
		end,
		revert = function(room: RoomState)
			if snap then
				restore(room, snap :: Snap)
			end
		end,
	}
end

local function spotReq(it: PlacedItem): Types.MoveItemRequest
	return {
		uid = it.uid,
		surface = it.surface,
		cell = { x = it.cell.x, y = it.cell.y, z = it.cell.z },
		rotation = it.rotation,
		wallIndex = it.wallIndex,
		parentUid = it.parentUid,
		mountPoint = it.mountPoint,
	}
end

local function validateMoved(room: RoomState, uids: { number }, deps: Deps): (boolean, string?)
	for _, u in uids do
		local ok, reason =
			Validate.move(room, spotReq(room.items[u]), deps.catalog, deps.template, deps.limits, ctxOf(deps))
		if not ok then
			return false, reason
		end
	end
	return true, nil
end

local function allExist(room: RoomState, uids: { number }): boolean
	if #uids == 0 then
		return false
	end
	for _, u in uids do
		if room.items[u] == nil then
			return false
		end
	end
	return true
end

local function hasValue(list: { any }?, val: any): boolean
	return list ~= nil and table.find(list :: { any }, val) ~= nil
end

local function vec(d: any): (number, number, number)
	if type(d) ~= "table" then
		return 0, 0, 0
	end
	local x = if type(d.x) == "number" then d.x else 0
	local y = if type(d.y) == "number" then d.y else 0
	local z = if type(d.z) == "number" then d.z else 0
	return x, y, z
end

-- Inserts a copy of `src` (with new uid / spot) after validating it as a fresh placement.
local function placeCopy(room: RoomState, src: PlacedItem, spot: any, deps: Deps): (number?, string?)
	local req: Types.PlaceItemRequest = {
		itemId = src.itemId,
		surface = spot.surface,
		cell = { x = spot.cell.x, y = spot.cell.y, z = spot.cell.z },
		rotation = spot.rotation,
		wallIndex = spot.wallIndex,
		parentUid = spot.parentUid,
		mountPoint = spot.mountPoint,
	}
	local ok, reason = Validate.place(room, req, deps.catalog, deps.template, deps.limits, ctxOf(deps))
	if not ok then
		return nil, reason
	end
	local uid = room.nextUid
	local copy: PlacedItem = State.deepCopy(src)
	copy.uid = uid
	copy.surface = req.surface
	copy.cell = req.cell
	copy.rotation = req.rotation
	copy.wallIndex = if req.surface == "wall" then req.wallIndex else nil
	copy.parentUid = if req.surface == "mount" then req.parentUid else nil
	copy.mountPoint = if req.surface == "mount" then req.mountPoint else nil
	copy.placedAt = nowOf(deps)
	room.items[uid] = copy
	room.nextUid = uid + 1
	room.itemCount += 1
	local def = deps.catalog:get(src.itemId)
	if def and def.light then
		room.lightCount += 1
	end
	return uid, nil
end

-- Copies the mounted subtree (parent-before-child order) under the new parent uids in `map`.
local function placeSubtree(
	room: RoomState,
	subtree: { PlacedItem },
	map: { [number]: number },
	info: Info,
	deps: Deps
): (boolean, string?)
	for _, child in subtree do
		local newParent = map[child.parentUid :: number]
		if newParent == nil then
			return false, "no_parent"
		end
		local uid, reason = placeCopy(room, child, {
			surface = "mount",
			cell = child.cell,
			rotation = child.rotation,
			parentUid = newParent,
			mountPoint = child.mountPoint,
		}, deps)
		if uid == nil then
			return false, reason
		end
		map[child.uid] = uid :: number
		table.insert(info.uids, uid :: number)
	end
	return true, nil
end

local function subtreeOf(room: RoomState, uid: number): { PlacedItem }
	local out: { PlacedItem } = {}
	for _, d in State.descendants(room, uid) do
		table.insert(out, State.deepCopy(room.items[d]))
	end
	return out
end

-- ------------------------------------------------------------ SelectionOp

local function opMove(room: RoomState, req: any, deps: Deps, info: Info): (boolean, string?)
	local dx, dy, dz = vec(req.delta)
	if dx == 0 and dy == 0 and dz == 0 then
		return false, "empty_op"
	end
	local moved: { number } = {}
	for _, u in Selection.roots(room, req.uids) do
		local it = room.items[u]
		if it.surface ~= "mount" then
			it.cell = {
				x = it.cell.x + dx,
				y = it.cell.y + dy,
				z = if it.surface == "wall" then it.cell.z else it.cell.z + dz,
			}
			table.insert(moved, u)
		end
	end
	if #moved == 0 then
		return false, "bad_surface"
	end
	table.move(moved, 1, #moved, 1, info.uids)
	return validateMoved(room, moved, deps)
end

local function opRotate(room: RoomState, req: any, deps: Deps, info: Info): (boolean, string?)
	local k = if type(req.rotation) == "number" then req.rotation % 4 else 0
	if k == 0 then
		return false, "empty_op"
	end
	local u = unit(deps)
	local b = Selection.bounds(room, req.uids, deps.catalog, u)
	if b == nil then
		return false, "bad_surface"
	end
	local px, pz = Selection.pivot(b :: Selection.Bounds)
	local moved: { number } = {}
	for _, uid in Selection.roots(room, req.uids) do
		local it = room.items[uid]
		local def = deps.catalog:get(it.itemId)
		if def and (it.surface == "floor" or it.surface == "ceiling") then
			local w, d = Grid.footprint(def.footprint, it.rotation, u)
			local cell, rot = Selection.rotateSpot(it.cell, w, d, it.rotation, k, px, pz)
			if not hasValue(def.rotations, rot * 90) then
				return false, "bad_rotation"
			end
			it.cell = cell
			it.rotation = rot
			if it.angle ~= nil then
				it.angle = ((it.angle :: number) + 90 * k) % 360
			end
			table.insert(moved, uid)
		end
	end
	if #moved == 0 then
		return false, "bad_surface"
	end
	table.move(moved, 1, #moved, 1, info.uids)
	return validateMoved(room, moved, deps)
end

local function opDuplicate(room: RoomState, req: any, deps: Deps, info: Info): (boolean, string?)
	local dx, dy, dz = vec(req.delta)
	if req.delta == nil then
		local d = GroupOps.duplicateDelta(room, req.uids, deps.catalog, unit(deps))
		dx, dy, dz = d.x, d.y, d.z
	end
	local map: { [number]: number } = {}
	local any = false
	for _, u in Selection.roots(room, req.uids) do
		local src = room.items[u]
		if src.surface ~= "mount" then
			any = true
			local subtree = subtreeOf(room, u)
			local spot = {
				surface = src.surface,
				cell = {
					x = src.cell.x + dx,
					y = src.cell.y + dy,
					z = if src.surface == "wall" then src.cell.z else src.cell.z + dz,
				},
				rotation = src.rotation,
				wallIndex = src.wallIndex,
			}
			local uid, reason = placeCopy(room, src, spot, deps)
			if uid == nil then
				return false, reason
			end
			map[u] = uid :: number
			table.insert(info.uids, uid :: number)
			local ok, why = placeSubtree(room, subtree, map, info, deps)
			if not ok then
				return false, why
			end
		end
	end
	if not any then
		return false, "bad_surface"
	end
	return true, nil
end

local function opRemove(room: RoomState, req: any, deps: Deps, info: Info): (boolean, string?)
	for _, u in Selection.roots(room, req.uids) do
		local ok, reason = Commands.remove(u, deps).apply(room)
		if not ok then
			return false, reason
		end
		table.insert(info.uids, u)
	end
	return true, nil
end

local function opRecolor(room: RoomState, req: any, deps: Deps, info: Info): (boolean, string?)
	if type(req.slot) ~= "string" or type(req.color) ~= "string" then
		return false, "empty_op"
	end
	for _, u in req.uids do
		local it = room.items[u]
		local def = deps.catalog:get(it.itemId)
		if def and hasValue(def.colorSlots, req.slot) then
			it.colors[req.slot] = string.upper(req.color)
			table.insert(info.uids, u)
		end
	end
	if #info.uids == 0 then
		return false, "bad_slot"
	end
	return true, nil
end

local OPS: { [string]: (RoomState, any, Deps, Info) -> (boolean, string?) } = {
	move = opMove,
	rotate = opRotate,
	duplicate = opDuplicate,
	remove = opRemove,
	recolor = opRecolor,
	copy = function(_room: RoomState, _req: any, _deps: Deps, _info: Info): (boolean, string?)
		return true, nil
	end,
}

function GroupOps.selectionOp(req: any, deps: Deps): (Command, Info)
	local info: Info = { uids = {} }
	local cmd = snapshotCommand(
		"selection_" .. tostring(req.op),
		info,
		function(room: RoomState): (boolean, string?)
			local fn = OPS[req.op]
			if fn == nil then
				return false, "bad_op"
			end
			if type(req.uids) ~= "table" or #req.uids > 50 or not allExist(room, req.uids) then
				return false, "unknown_uid"
			end
			return fn(room, req, deps, info)
		end
	)
	return cmd, info
end

function GroupOps.duplicateDelta(
	room: RoomState,
	uids: { number },
	catalog: any,
	u: number
): { x: number, y: number, z: number }
	local b = Selection.bounds(room, uids, catalog, u)
	if b then
		return { x = (b :: Selection.Bounds).maxX - (b :: Selection.Bounds).minX, y = 0, z = 0 }
	end
	-- wall-only groups: shift along the wall by the first item's width
	for _, uid in uids do
		local it = room.items[uid]
		local def = it and catalog:get(it.itemId)
		if def then
			return { x = Grid.toGridCeil(def.footprint[1], u), y = 0, z = 0 }
		end
	end
	return { x = 2, y = 0, z = 0 }
end

-- ------------------------------------------------------------ clipboard / Paste

function GroupOps.makeClipboard(room: RoomState, uids: { number }, catalog: any, u: number): Clipboard?
	local entries: { ClipEntry } = {}
	local minX: number, minZ: number, minY: number = math.huge, math.huge, math.huge
	local maxX: number, maxZ: number = -math.huge, -math.huge
	for _, uid in Selection.roots(room, uids) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		if def and (it.surface == "floor" or it.surface == "ceiling") then
			local w, d = Grid.footprint(def.footprint, it.rotation, u)
			minX = math.min(minX, it.cell.x)
			minZ = math.min(minZ, it.cell.z)
			minY = math.min(minY, it.cell.y)
			maxX = math.max(maxX, it.cell.x + w)
			maxZ = math.max(maxZ, it.cell.z + d)
			table.insert(entries, { root = State.deepCopy(it), w = w, d = d, subtree = subtreeOf(room, uid) })
		end
	end
	if #entries == 0 then
		return nil
	end
	for _, e in entries do
		e.root.cell = { x = e.root.cell.x - minX, y = e.root.cell.y - minY, z = e.root.cell.z - minZ }
	end
	return { entries = entries, w = maxX - minX, d = maxZ - minZ }
end

-- Where each clipboard root lands for a paste at `cell` (min corner) with `rotation` quarter turns.
function GroupOps.pasteLayout(
	clip: Clipboard,
	cell: Cell,
	rotation: number
): { { cell: Cell, rotation: number } }
	local out: { { cell: Cell, rotation: number } } = {}
	local minX: number, minZ: number = math.huge, math.huge
	for _, e in clip.entries do
		local c, r = Selection.rotateSpot(e.root.cell, e.w, e.d, e.root.rotation, rotation, 0, 0)
		table.insert(out, { cell = c, rotation = r })
		minX = math.min(minX, c.x)
		minZ = math.min(minZ, c.z)
	end
	for _, s in out do
		s.cell = { x = s.cell.x - minX + cell.x, y = s.cell.y + cell.y, z = s.cell.z - minZ + cell.z }
	end
	return out
end

function GroupOps.paste(clip: Clipboard?, req: any, deps: Deps): (Command, Info)
	local info: Info = { uids = {} }
	local cmd = snapshotCommand("paste", info, function(room: RoomState): (boolean, string?)
		if clip == nil or #(clip :: Clipboard).entries == 0 then
			return false, "empty_clipboard"
		end
		local c = clip :: Clipboard
		local cell = req.cell
		if type(cell) ~= "table" then
			return false, "bad_cell"
		end
		local layout =
			GroupOps.pasteLayout(c, cell, if type(req.rotation) == "number" then req.rotation else 0)
		local map: { [number]: number } = {}
		for i, e in c.entries do
			local def = deps.catalog:get(e.root.itemId)
			if def == nil then
				return false, "unknown_item"
			end
			if not hasValue(def.rotations, layout[i].rotation * 90) then
				return false, "bad_rotation"
			end
			local uid, reason = placeCopy(room, e.root, {
				surface = e.root.surface,
				cell = layout[i].cell,
				rotation = layout[i].rotation,
			}, deps)
			if uid == nil then
				return false, reason
			end
			map[e.root.uid] = uid :: number
			table.insert(info.uids, uid :: number)
			local ok, why = placeSubtree(room, e.subtree, map, info, deps)
			if not ok then
				return false, why
			end
		end
		return true, nil
	end)
	return cmd, info
end

-- ------------------------------------------------------------ SetFineTransform

function GroupOps.snapAngle(deg: number, step: number): number
	local a = deg % 360
	if step > 0 then
		a = math.floor(a / step + 0.5) * step
	else
		a = math.floor(a + 0.5)
	end
	return a % 360
end

function GroupOps.checkFine(req: any, cfg: any?): (boolean, string?)
	local c = cfg or {}
	local fmin = if type(c.fineMin) == "number" then c.fineMin else -3
	local fmax = if type(c.fineMax) == "number" then c.fineMax else 3
	local smin = if type(c.scaleMin) == "number" then c.scaleMin else 0.75
	local smax = if type(c.scaleMax) == "number" then c.scaleMax else 1.25
	if type(req) ~= "table" or type(req.uid) ~= "number" then
		return false, "unknown_uid"
	end
	if req.angle == nil and req.fine == nil and req.scale == nil then
		return false, "empty_op"
	end
	if req.angle ~= nil then
		local a = req.angle
		if type(a) ~= "number" or a % 1 ~= 0 or a < 0 or a > 359 then
			return false, "bad_angle"
		end
	end
	if req.fine ~= nil then
		local f = req.fine
		if type(f) ~= "table" or type(f.dx) ~= "number" or type(f.dz) ~= "number" then
			return false, "bad_fine"
		end
		for _, n in { f.dx, f.dz } do
			if n % 1 ~= 0 or n < fmin or n > fmax then
				return false, "bad_fine"
			end
		end
	end
	if req.scale ~= nil then
		local s = req.scale
		if type(s) ~= "number" or s ~= s or s < smin or s > smax then
			return false, "bad_scale"
		end
	end
	return true, nil
end

function GroupOps.fineTransform(req: any, deps: Deps, cfg: any?): Command
	local info: Info = { uids = {} }
	return snapshotCommand("fine_transform", info, function(room: RoomState): (boolean, string?)
		local ok, reason = GroupOps.checkFine(req, cfg)
		if not ok then
			return false, reason
		end
		local it = room.items[req.uid]
		if it == nil then
			return false, "unknown_uid"
		end
		if req.angle ~= nil then
			it.angle = req.angle
		end
		if req.fine ~= nil then
			it.fine = { req.fine.dx, req.fine.dz }
		end
		if req.scale ~= nil then
			it.scale = req.scale
		end
		table.insert(info.uids, req.uid)
		return validateMoved(room, { req.uid }, deps)
	end)
end

-- Same surface as Room/Group, so callers can use either module.
GroupOps.roots = Selection.roots
GroupOps.bounds = Selection.bounds
GroupOps.pivot = Selection.pivot
GroupOps.capture = GroupOps.makeClipboard
GroupOps.layout = GroupOps.pasteLayout

return GroupOps
