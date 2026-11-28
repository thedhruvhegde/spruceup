--!strict
--[[
	Room/Group — authoritative, pure group operations behind the wave-2 remotes
	SelectionOp and Paste. Every op is ONE atomic History command: if any item
	fails validation the room is restored exactly (and it is a single undo step).

	Group.selectionOp(req, deps) -> (Command, Info)
	    req = { op, uids, delta?, rotation?, slot?, color? } (SelectionOp payload)
	    info.uids is filled on apply: touched roots (move/rotate/remove/recolor),
	    or the new uids (duplicate: roots first, then their mounted copies).
	    "copy" does not change the room; use Group.capture.
	Group.roots(room, uids) -> { uid }      sorted; drops items whose mount ancestor is listed
	Group.bounds(room, uids, catalog, u) -> Bounds?   quarter-rect bounds of floor/ceiling roots
	Group.pivot(bounds) -> (px, pz)                   floor of the bounds centre
	Group.duplicateDelta(room, uids, catalog, u) -> {x, y, z}   one group width along +X
	Group.capture(room, uids, catalog, u) -> (Clip?, reason?)  clipboard (floor/ceiling roots
	    plus their mounted subtrees, look and transforms; wall items are not copied)
	Group.layout(clip, cell, rotation) -> { {cell, rotation, fine?} }  paste targets
	Group.paste(clip, req, deps) -> (Command, Info)    req = { cell, rotation } (Paste payload)
	Group.size(clip, rotation) -> (w, d)               rotated clipboard extent (ghost preview)

	Semantics (shared with the client prediction in Input/GroupOps):
	  move     floor/ceiling: cell += delta (x, y = level, z); wall: along += delta.x,
	           height += delta.y. Mounted items follow their parents.
	  rotate   floor/ceiling roots turn `rotation` quarter turns about Group.pivot;
	           a quarter turn maps offsets (x, z) -> (z, -x) (rotation index + 1). Free
	           angles turn with them and fine nudges are rotated too. Wall items stay.
	  duplicate copies every root (+ mounted children, look, transform) by `delta`
	           (default Group.duplicateDelta).
	  remove   removes roots and their mounted descendants.
	  recolor  sets `slot` to `color` on every listed item that has that slot.
	Reasons: bad_op, unknown_uid, too_many, empty_op, bad_surface, bad_slot,
	empty_clipboard, bad_cell, plus every Validate reason.
]]

local Types = require("../Types")
local History = require("./History")
local State = require("./State")
local Commands = require("./Commands")
local Validate = require("../Placement/Validate")
local Grid = require("../Placement/Grid")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem
type Cell = Types.Cell
type Command = History.Command<RoomState>
type Deps = Commands.Deps

export type Info = { uids: { number } }
export type Bounds = { minX: number, minZ: number, maxX: number, maxZ: number }

export type ClipEntry = {
	root: PlacedItem, -- deep copy; cell relative to the clip's min corner (y relative to min level)
	w: number,
	d: number,
	subtree: { PlacedItem }, -- mounted descendants, parent before child (original uids)
}
export type Clip = { entries: { ClipEntry }, w: number, d: number, count: number }

local Group = {}

Group.MAX_UIDS = 50

local function unit(deps: Deps): number
	return deps.limits.gridUnitStuds or 0.5
end

local function ctxOf(deps: Deps): Validate.Context
	return { owns = deps.owns }
end

local function nowOf(deps: Deps): number
	return if deps.now then (deps.now :: () -> number)() else 0
end

function Group.roots(room: RoomState, uids: { number }): { number }
	local set: { [number]: boolean } = {}
	for _, u in uids do
		set[u] = true
	end
	local out: { number } = {}
	for u in set do
		local it = room.items[u]
		if it then
			local covered = false
			local cur: PlacedItem? = it
			local guard = 0
			while cur and cur.parentUid ~= nil and guard < 64 do
				guard += 1
				if set[cur.parentUid :: number] then
					covered = true
					break
				end
				cur = room.items[cur.parentUid :: number]
			end
			if not covered then
				table.insert(out, u)
			end
		end
	end
	table.sort(out)
	return out
end

local function quarterRect(it: PlacedItem, def: Types.ItemDef, u: number): (number, number, number, number)
	local w, d = Grid.footprint(def.footprint, it.rotation, u)
	return it.cell.x, it.cell.z, w, d
end

function Group.bounds(room: RoomState, uids: { number }, catalog: Validate.CatalogLike, u: number): Bounds?
	local b: Bounds? = nil
	for _, uid in Group.roots(room, uids) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		if def and (it.surface == "floor" or it.surface == "ceiling") then
			local x, z, w, d = quarterRect(it, def, u)
			if b == nil then
				b = { minX = x, minZ = z, maxX = x + w, maxZ = z + d }
			else
				local bb = b :: Bounds
				bb.minX = math.min(bb.minX, x)
				bb.minZ = math.min(bb.minZ, z)
				bb.maxX = math.max(bb.maxX, x + w)
				bb.maxZ = math.max(bb.maxZ, z + d)
			end
		end
	end
	return b
end

function Group.pivot(b: Bounds): (number, number)
	return math.floor((b.minX + b.maxX) / 2), math.floor((b.minZ + b.maxZ) / 2)
end

function Group.duplicateDelta(
	room: RoomState,
	uids: { number },
	catalog: Validate.CatalogLike,
	u: number
): { x: number, y: number, z: number }
	local b = Group.bounds(room, uids, catalog, u)
	if b then
		return { x = (b :: Bounds).maxX - (b :: Bounds).minX, y = 0, z = 0 }
	end
	for _, uid in uids do
		local it = room.items[uid]
		local def = it and catalog:get(it.itemId)
		if def then
			return { x = Grid.toGridCeil(def.footprint[1], u), y = 0, z = 0 }
		end
	end
	return { x = 2, y = 0, z = 0 }
end

-- One quarter turn of a min-corner rect about (px, pz): (x, z) -> (px + (z - pz), pz - (x - px)).
local function turnRect(x0: number, z0: number, w: number, d: number, px: number, pz: number)
	local ax, az = px + (z0 - pz), pz - (x0 - px)
	local bx, bz = px + (z0 + d - pz), pz - (x0 + w - px)
	return math.min(ax, bx), math.min(az, bz), d, w
end

local function turnFine(f: { number }?): { number }?
	if f == nil then
		return nil
	end
	local ff = f :: { number }
	-- offset (x, z) -> (z, -x); avoid -0
	return { ff[2], if ff[1] == 0 then 0 else -ff[1] }
end

local function vec(d: any): (number, number, number)
	if type(d) ~= "table" then
		return 0, 0, 0
	end
	local function n(v: any): number
		return if type(v) == "number" and v == v and v % 1 == 0 then v else 0
	end
	return n(d.x), n(d.y), n(d.z)
end

local function revalidate(room: RoomState, uids: { number }, deps: Deps): (boolean, string?)
	for _, u in uids do
		local it = room.items[u]
		local ok, why = Validate.fits(
			room,
			it.itemId,
			it :: any,
			deps.catalog,
			deps.template,
			deps.limits,
			u,
			ctxOf(deps)
		)
		if not ok then
			return false, why
		end
	end
	return true, nil
end

-- ------------------------------------------------------------ ops

local function opMove(room: RoomState, req: any, deps: Deps, out: { number }): (boolean, string?)
	local dx, dy, dz = vec(req.delta)
	if dx == 0 and dy == 0 and dz == 0 then
		return false, "empty_op"
	end
	local moved: { number } = {}
	for _, u in Group.roots(room, req.uids) do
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
	table.move(moved, 1, #moved, 1, out)
	return revalidate(room, moved, deps)
end

local function opRotate(room: RoomState, req: any, deps: Deps, out: { number }): (boolean, string?)
	local k = if type(req.rotation) == "number" then req.rotation % 4 else 0
	if k == 0 then
		return false, "empty_op"
	end
	local u = unit(deps)
	local b = Group.bounds(room, req.uids, deps.catalog, u)
	if b == nil then
		return false, "bad_surface"
	end
	local px, pz = Group.pivot(b :: Bounds)
	local moved: { number } = {}
	for _, uid in Group.roots(room, req.uids) do
		local it = room.items[uid]
		local def = deps.catalog:get(it.itemId)
		if def and (it.surface == "floor" or it.surface == "ceiling") then
			local x, z, w, d = quarterRect(it, def, u)
			local fine = it.fine
			for _ = 1, k do
				x, z, w, d = turnRect(x, z, w, d, px, pz)
				fine = turnFine(fine)
			end
			it.cell = { x = x, y = it.cell.y, z = z }
			it.rotation = (it.rotation + k) % 4
			it.fine = fine
			if it.angle ~= nil then
				it.angle = ((it.angle :: number) + 90 * k) % 360
			end
			table.insert(moved, uid)
		end
	end
	if #moved == 0 then
		return false, "bad_surface"
	end
	table.move(moved, 1, #moved, 1, out)
	return revalidate(room, moved, deps)
end

-- Places a copy of `src` at `spot` (validated as a fresh placement incl. caps,
-- ownership and the carried transform). Returns the new uid.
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
	local ok, why = Validate.place(room, req, deps.catalog, deps.template, deps.limits, ctxOf(deps))
	if not ok then
		return nil, why
	end
	local p: any = table.clone(req)
	p.angle, p.fine, p.scale = spot.angle, spot.fine, spot.scale
	if p.angle ~= nil or p.fine ~= nil or p.scale ~= nil then
		local okT, whyT = Validate.fits(room, req.itemId, p, deps.catalog, deps.template, deps.limits)
		if not okT then
			return nil, whyT
		end
	end
	local def = deps.catalog:get(src.itemId) :: Types.ItemDef
	local uid = room.nextUid
	local copy: PlacedItem = {
		uid = uid,
		itemId = src.itemId,
		surface = req.surface,
		cell = req.cell,
		rotation = req.rotation,
		wallIndex = if req.surface == "wall" then req.wallIndex else nil,
		parentUid = if req.surface == "mount" then req.parentUid else nil,
		mountPoint = if req.surface == "mount" then req.mountPoint else nil,
		colors = {},
		materials = {},
		placedAt = nowOf(deps),
		angle = p.angle,
		fine = if p.fine then table.clone(p.fine) else nil,
		scale = p.scale,
	}
	Commands.copyLook(copy, src)
	if copy.light == nil and def.light then
		local l = def.light :: Types.LightDef
		copy.light = { color = l.defaultColor, brightness = l.defaultBrightness, range = l.defaultRange }
	end
	room.items[uid] = copy
	room.nextUid = uid + 1
	room.itemCount += 1
	if def.light then
		room.lightCount += 1
	end
	return uid, nil
end

-- Copies a captured subtree (parent before child) under the new parents in `map`.
local function placeSubtree(
	room: RoomState,
	subtree: { PlacedItem },
	map: { [number]: number },
	out: { number },
	deps: Deps
): (boolean, string?)
	for _, child in subtree do
		local newParent = map[child.parentUid :: number]
		if newParent == nil then
			return false, "no_parent"
		end
		local uid, why = placeCopy(room, child, {
			surface = "mount",
			cell = child.cell,
			rotation = child.rotation,
			parentUid = newParent,
			mountPoint = child.mountPoint,
			angle = child.angle,
			fine = child.fine,
			scale = child.scale,
		}, deps)
		if uid == nil then
			return false, why
		end
		map[child.uid] = uid :: number
		table.insert(out, uid :: number)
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

local function opDuplicate(room: RoomState, req: any, deps: Deps, out: { number }): (boolean, string?)
	local dx, dy, dz = vec(req.delta)
	if req.delta == nil then
		local d = Group.duplicateDelta(room, req.uids, deps.catalog, unit(deps))
		dx, dy, dz = d.x, d.y, d.z
	end
	local roots: { number } = {}
	for _, u in Group.roots(room, req.uids) do
		if room.items[u].surface ~= "mount" then
			table.insert(roots, u)
		end
	end
	if #roots == 0 then
		return false, "bad_surface"
	end
	-- capture first: copies must not see each other's sources mutate
	local sources: { [number]: PlacedItem } = {}
	local subtrees: { [number]: { PlacedItem } } = {}
	for _, u in roots do
		sources[u] = State.deepCopy(room.items[u])
		subtrees[u] = subtreeOf(room, u)
	end
	local rootUids: { number } = {}
	local childUids: { number } = {}
	local map: { [number]: number } = {}
	for _, u in roots do
		local src = sources[u]
		local uid, why = placeCopy(room, src, {
			surface = src.surface,
			cell = {
				x = src.cell.x + dx,
				y = src.cell.y + dy,
				z = if src.surface == "wall" then src.cell.z else src.cell.z + dz,
			},
			rotation = src.rotation,
			wallIndex = src.wallIndex,
			angle = src.angle,
			fine = src.fine,
			scale = src.scale,
		}, deps)
		if uid == nil then
			return false, why
		end
		map[u] = uid :: number
		table.insert(rootUids, uid :: number)
		local ok, whySub = placeSubtree(room, subtrees[u], map, childUids, deps)
		if not ok then
			return false, whySub
		end
	end
	table.move(rootUids, 1, #rootUids, 1, out)
	table.move(childUids, 1, #childUids, #out + 1, out)
	return true, nil
end

local function opRemove(room: RoomState, req: any, deps: Deps, out: { number }): (boolean, string?)
	for _, u in Group.roots(room, req.uids) do
		local ok, why = Commands.remove(u, deps).apply(room)
		if not ok then
			return false, why
		end
		table.insert(out, u)
	end
	return true, nil
end

local function opRecolor(room: RoomState, req: any, deps: Deps, out: { number }): (boolean, string?)
	if type(req.slot) ~= "string" or type(req.color) ~= "string" then
		return false, "empty_op"
	end
	if not string.match(req.color, "^#%x%x%x%x%x%x$") then
		return false, "bad_color"
	end
	local sorted = table.clone(req.uids)
	table.sort(sorted)
	for _, u in sorted do
		local it = room.items[u]
		local def = deps.catalog:get(it.itemId)
		if def and table.find(def.colorSlots, req.slot) then
			it.colors[req.slot] = string.upper(req.color)
			table.insert(out, u)
		end
	end
	if #out == 0 then
		return false, "bad_slot"
	end
	return true, nil
end

local OPS: { [string]: (RoomState, any, Deps, { number }) -> (boolean, string?) } = {
	move = opMove,
	rotate = opRotate,
	duplicate = opDuplicate,
	remove = opRemove,
	recolor = opRecolor,
}

local function checkUids(room: RoomState, uids: any): string?
	if type(uids) ~= "table" or #uids == 0 then
		return "unknown_uid"
	end
	if #uids > Group.MAX_UIDS then
		return "too_many"
	end
	local seen: { [number]: boolean } = {}
	for _, u in uids do
		if type(u) ~= "number" or room.items[u] == nil or seen[u] then
			return "unknown_uid"
		end
		seen[u] = true
	end
	return nil
end

function Group.selectionOp(req: any, deps: Deps): (Command, Info)
	local info: Info = { uids = {} }
	local name = "selection_" .. tostring(req.op)
	local cmd = Commands.atomic(name, function(room: RoomState, out: { number }): (boolean, string?)
		local fn = OPS[req.op]
		if fn == nil then
			return false, "bad_op"
		end
		local bad = checkUids(room, req.uids)
		if bad then
			return false, bad
		end
		return fn(room, req, deps, out)
	end, info.uids)
	return cmd, info
end

-- ------------------------------------------------------------ clipboard

function Group.capture(
	room: RoomState,
	uids: { number },
	catalog: Validate.CatalogLike,
	u: number
): (Clip?, string?)
	local bad = checkUids(room, uids)
	if bad then
		return nil, bad
	end
	local entries: { ClipEntry } = {}
	local minX: number, minZ: number, minY: number = math.huge, math.huge, math.huge
	local maxX: number, maxZ: number = -math.huge, -math.huge
	local count = 0
	for _, uid in Group.roots(room, uids) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		if def and (it.surface == "floor" or it.surface == "ceiling") then
			local x, z, w, d = quarterRect(it, def, u)
			minX = math.min(minX, x)
			minZ = math.min(minZ, z)
			maxX = math.max(maxX, x + w)
			maxZ = math.max(maxZ, z + d)
			if it.surface == "floor" then
				minY = math.min(minY, it.cell.y)
			end
			local sub = subtreeOf(room, uid)
			count += 1 + #sub
			table.insert(entries, { root = State.deepCopy(it), w = w, d = d, subtree = sub })
		end
	end
	if #entries == 0 then
		return nil, "bad_surface"
	end
	if minY == math.huge then
		minY = 0
	end
	for _, e in entries do
		local c = e.root.cell
		e.root.cell = {
			x = c.x - minX,
			y = if e.root.surface == "floor" then c.y - minY else 0,
			z = c.z - minZ,
		}
		e.root.placedAt = 0
	end
	return { entries = entries, w = maxX - minX, d = maxZ - minZ, count = count }, nil
end

export type Target = { cell: Cell, rotation: number, fine: { number }?, angle: number? }

--- Where each clip root lands for a paste with its rotated min corner at `cell`.
function Group.layout(clip: Clip, cell: Cell, rotation: number): { Target }
	local k = rotation % 4
	local out: { Target } = {}
	local minX: number, minZ: number = math.huge, math.huge
	for _, e in clip.entries do
		local x, z, w, d = e.root.cell.x, e.root.cell.z, e.w, e.d
		local fine = e.root.fine
		for _ = 1, k do
			x, z, w, d = turnRect(x, z, w, d, 0, 0)
			fine = turnFine(fine)
		end
		local angle = if e.root.angle ~= nil then ((e.root.angle :: number) + 90 * k) % 360 else nil
		table.insert(out, {
			cell = { x = x, y = e.root.cell.y, z = z },
			rotation = (e.root.rotation + k) % 4,
			fine = fine,
			angle = angle,
		})
		minX = math.min(minX, x)
		minZ = math.min(minZ, z)
	end
	for _, t in out do
		t.cell = { x = t.cell.x - minX + cell.x, y = t.cell.y + cell.y, z = t.cell.z - minZ + cell.z }
	end
	return out
end

function Group.size(clip: Clip, rotation: number): (number, number)
	if rotation % 2 == 1 then
		return clip.d, clip.w
	end
	return clip.w, clip.d
end

function Group.paste(clip: Clip?, req: any, deps: Deps): (Command, Info)
	local info: Info = { uids = {} }
	local cmd = Commands.atomic("paste", function(room: RoomState, out: { number }): (boolean, string?)
		if clip == nil or #(clip :: Clip).entries == 0 then
			return false, "empty_clipboard"
		end
		local c = clip :: Clip
		local cell = req.cell
		if type(cell) ~= "table" or type(cell.x) ~= "number" or type(cell.z) ~= "number" then
			return false, "bad_cell"
		end
		local base = { x = cell.x, y = if type(cell.y) == "number" then cell.y else 0, z = cell.z }
		local layout = Group.layout(c, base, if type(req.rotation) == "number" then req.rotation else 0)
		local map: { [number]: number } = {}
		local rootUids: { number } = {}
		local childUids: { number } = {}
		for i, e in c.entries do
			local t = layout[i]
			local uid, why = placeCopy(room, e.root, {
				surface = e.root.surface,
				cell = t.cell,
				rotation = t.rotation,
				angle = if t.angle ~= nil and t.angle == t.rotation * 90 then nil else t.angle,
				fine = t.fine,
				scale = e.root.scale,
			}, deps)
			if uid == nil then
				return false, why
			end
			map[e.root.uid] = uid :: number
			table.insert(rootUids, uid :: number)
			local ok, whySub = placeSubtree(room, e.subtree, map, childUids, deps)
			if not ok then
				return false, whySub
			end
		end
		table.move(rootUids, 1, #rootUids, 1, out)
		table.move(childUids, 1, #childUids, #out + 1, out)
		return true, nil
	end, info.uids)
	return cmd, info
end

return Group
