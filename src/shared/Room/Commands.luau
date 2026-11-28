--!strict
--[[
	Room/Commands — undoable room mutations as History commands. The server
	Room service runs them authoritatively; the client Build controller runs
	the very same commands against its local mirror for instant feedback.

	Commands.place(req, deps)        -> Command   (uid = room.nextUid, reused on redo)
	Commands.move(req, deps)         -> Command   (mounted children follow: they are parent-relative)
	Commands.remove(uid, deps)       -> Command   (removes mounted descendants too; one undo step)
	Commands.duplicate(req, deps)    -> Command   ({uid, cell, rotation}; copies colours/materials/light,
	                                              transform and every mounted child; cmd.uids = new uids)
	Commands.fineTransform(req, deps) -> Command  (SetFineTransform: absolute angle / fine / scale)
	Commands.atomic(name, mutate, uids?) -> Command   snapshot-atomic helper (Room/Group uses it)
	Group ops (SelectionOp, Paste) live in Room/Group.

	Every command's revert restores the room exactly (including nextUid), so
	undoing a whole history returns the initial state.
	Commands.setSlot(req, deps)      -> Command   (colour and/or material for one colour slot)
	Commands.tweak(tweaks, deps)     -> Command   (layout tweak; rejected if any item would become invalid)

	deps = {
	  catalog, template, limits,
	  owns: ((itemId) -> boolean)?,                     ownership / unlock of items
	  canUseMaterial: ((MaterialChoice) -> boolean)?,   e.g. wood finish unlocked
	  now: (() -> number)?,                             placedAt clock (default 0)
	}
]]

local Types = require("../Types")
local History = require("./History")
local State = require("./State")
local Geometry = require("./Geometry")
local Validate = require("../Placement/Validate")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem
type ItemDef = Types.ItemDef
export type Command = History.Command<RoomState>

export type Deps = {
	catalog: Validate.CatalogLike,
	template: Types.TemplateDef,
	limits: Validate.Limits,
	owns: ((itemId: string) -> boolean)?,
	canUseMaterial: ((choice: Types.MaterialChoice) -> boolean)?,
	now: (() -> number)?,
}

local Commands = {}

local function ctxOf(deps: Deps): Validate.Context
	return { owns = deps.owns }
end

local function nowOf(deps: Deps): number
	return if deps.now then (deps.now :: () -> number)() else 0
end

local function copyCell(c: Types.Cell): Types.Cell
	return { x = c.x, y = c.y, z = c.z }
end

local function adjustCounts(room: RoomState, def: ItemDef?, sign: number)
	room.itemCount += sign
	if def and def.light then
		room.lightCount += sign
	end
end

local function newPlaced(uid: number, req: Types.PlaceItemRequest, def: ItemDef, placedAt: number): PlacedItem
	local placed: PlacedItem = {
		uid = uid,
		itemId = req.itemId,
		surface = req.surface,
		cell = copyCell(req.cell),
		rotation = req.rotation,
		wallIndex = if req.surface == "wall" then req.wallIndex else nil,
		parentUid = if req.surface == "mount" then req.parentUid else nil,
		mountPoint = if req.surface == "mount" then req.mountPoint else nil,
		colors = {},
		materials = {},
		placedAt = placedAt,
	}
	if def.light then
		local l = def.light :: Types.LightDef
		placed.light = { color = l.defaultColor, brightness = l.defaultBrightness, range = l.defaultRange }
	end
	return placed
end

function Commands.place(req: Types.PlaceItemRequest, deps: Deps): Command
	local assigned: number? = nil
	local placedAt: number? = nil
	local prevNext: number? = nil
	return {
		name = "place",
		apply = function(room: RoomState): (boolean, string?, number?)
			local ok, reason =
				Validate.place(room, req, deps.catalog, deps.template, deps.limits, ctxOf(deps))
			if not ok then
				return false, reason, nil
			end
			local def = deps.catalog:get(req.itemId) :: ItemDef
			local uid = assigned or room.nextUid
			assigned = uid
			prevNext = room.nextUid
			placedAt = placedAt or nowOf(deps)
			room.items[uid] = newPlaced(uid, req, def, placedAt :: number)
			room.nextUid = math.max(room.nextUid, uid + 1)
			adjustCounts(room, def, 1)
			return true, nil, uid
		end,
		revert = function(room: RoomState)
			local uid = assigned
			if uid and room.items[uid] then
				local def = deps.catalog:get(room.items[uid].itemId)
				room.items[uid] = nil
				adjustCounts(room, def, -1)
			end
			if prevNext ~= nil and uid ~= nil and room.nextUid == uid + 1 then
				room.nextUid = prevNext :: number -- undo restores the room exactly
			end
		end,
	}
end

type Spot = {
	surface: Types.Surface,
	cell: Types.Cell,
	rotation: number,
	wallIndex: number?,
	parentUid: number?,
	mountPoint: string?,
	angle: number?,
	fine: { number }?,
	scale: number?,
}

local function spotOf(it: Spot): Spot
	return {
		surface = it.surface,
		cell = copyCell(it.cell),
		rotation = it.rotation,
		wallIndex = it.wallIndex,
		parentUid = it.parentUid,
		mountPoint = it.mountPoint,
		angle = it.angle,
		fine = if it.fine then table.clone(it.fine :: { number }) else nil,
		scale = it.scale,
	}
end

local function setSpot(it: PlacedItem, s: Spot)
	it.surface = s.surface
	it.cell = copyCell(s.cell)
	it.rotation = s.rotation
	it.wallIndex = if s.surface == "wall" then s.wallIndex else nil
	it.parentUid = if s.surface == "mount" then s.parentUid else nil
	it.mountPoint = if s.surface == "mount" then s.mountPoint else nil
	it.angle = s.angle
	it.fine = if s.fine then table.clone(s.fine :: { number }) else nil
	it.scale = s.scale
end
Commands.spotOf = spotOf
Commands.setSpot = setSpot

function Commands.move(req: Types.MoveItemRequest, deps: Deps): Command
	local before: Spot? = nil
	return {
		name = "move",
		apply = function(room: RoomState): (boolean, string?, number?)
			local ok, reason = Validate.move(room, req, deps.catalog, deps.template, deps.limits, ctxOf(deps))
			if not ok then
				return false, reason, nil
			end
			local it = room.items[req.uid]
			before = spotOf(it)
			local angle, fine, scale = Validate.carryTransform(it, req.surface, req.rotation)
			local target: Spot = spotOf(req :: any)
			target.angle, target.fine, target.scale = angle, fine, scale
			setSpot(it, target)
			return true, nil, req.uid
		end,
		revert = function(room: RoomState)
			local it = room.items[req.uid]
			if it and before then
				setSpot(it, before :: Spot)
			end
		end,
	}
end

function Commands.remove(uid: number, deps: Deps): Command
	local removed: { PlacedItem } = {}
	return {
		name = "remove",
		apply = function(room: RoomState): (boolean, string?, number?)
			if room.items[uid] == nil then
				return false, "unknown_uid", nil
			end
			table.clear(removed)
			local all = { uid }
			for _, d in State.descendants(room, uid) do
				table.insert(all, d)
			end
			for _, u in all do
				local it = room.items[u]
				table.insert(removed, State.deepCopy(it))
				room.items[u] = nil
				adjustCounts(room, deps.catalog:get(it.itemId), -1)
			end
			return true, nil, uid
		end,
		revert = function(room: RoomState)
			for _, it in removed do
				room.items[it.uid] = State.deepCopy(it)
				adjustCounts(room, deps.catalog:get(it.itemId), 1)
			end
		end,
	}
end

export type DuplicateRequest = { uid: number, cell: Types.Cell, rotation: number }

local function copyLook(dst: PlacedItem, src: PlacedItem)
	dst.colors = State.deepCopy(src.colors)
	dst.materials = State.deepCopy(src.materials)
	if src.light then
		dst.light = State.deepCopy(src.light)
	end
end
Commands.copyLook = copyLook

--- Copies `src`'s mounted subtree under `newParent` (same mount points, look and
--- transforms). Appends created uids to `out`; returns (ok, reason). On failure
--- the caller must revert (Commands built with this are snapshot-atomic).
function Commands.copySubtree(
	room: RoomState,
	srcRoom: RoomState,
	srcUid: number,
	newParent: number,
	deps: Deps,
	out: { number }
): (boolean, string?)
	for _, child in State.children(srcRoom, srcUid) do
		local r: Types.PlaceItemRequest = {
			itemId = child.itemId,
			surface = "mount",
			cell = copyCell(child.cell),
			rotation = child.rotation,
			parentUid = newParent,
			mountPoint = child.mountPoint,
		}
		local ok, why = Validate.place(room, r, deps.catalog, deps.template, deps.limits, ctxOf(deps))
		if not ok then
			return false, why
		end
		local def = deps.catalog:get(child.itemId) :: ItemDef
		local uid = room.nextUid
		local copy = newPlaced(uid, r, def, nowOf(deps))
		copyLook(copy, child)
		copy.angle = child.angle
		copy.fine = if child.fine then table.clone(child.fine :: { number }) else nil
		copy.scale = child.scale
		room.items[uid] = copy
		room.nextUid = uid + 1
		adjustCounts(room, def, 1)
		table.insert(out, uid)
		local okSub, whySub = Commands.copySubtree(room, srcRoom, child.uid, uid, deps, out)
		if not okSub then
			return false, whySub
		end
	end
	return true, nil
end

type Snap = { items: { [number]: PlacedItem }, itemCount: number, lightCount: number, nextUid: number }

local function takeSnap(room: RoomState): Snap
	return {
		items = State.deepCopy(room.items),
		itemCount = room.itemCount,
		lightCount = room.lightCount,
		nextUid = room.nextUid,
	}
end

local function restoreSnap(room: RoomState, s: Snap)
	room.items = State.deepCopy(s.items)
	room.itemCount = s.itemCount
	room.lightCount = s.lightCount
	room.nextUid = s.nextUid
end

--- An atomic command over the room's items: `mutate` may change anything in
--- room.items / counts / nextUid; on failure (or revert) the exact previous
--- items are restored. `uids` (optional) is cleared and refilled on each apply.
function Commands.atomic(
	name: string,
	mutate: (room: RoomState, uids: { number }) -> (boolean, string?),
	uids: { number }?
): Command
	local snap: Snap? = nil
	local list = uids or {}
	return {
		name = name,
		apply = function(room: RoomState): (boolean, string?, number?)
			snap = takeSnap(room)
			table.clear(list)
			local ok, reason = mutate(room, list)
			if not ok then
				restoreSnap(room, snap :: Snap)
				table.clear(list)
				return false, reason or "rejected", nil
			end
			return true, nil, list[1]
		end,
		revert = function(room: RoomState)
			if snap then
				restoreSnap(room, snap :: Snap)
			end
		end,
	}
end

--- Duplicate: copies colours, materials, light, transform AND every mounted
--- child (recursively) in one undo step. `cmd.uids` lists the new uids
--- (root first).
function Commands.duplicate(req: DuplicateRequest, deps: Deps): Command
	local uids: { number } = {}
	local cmd = Commands.atomic("duplicate", function(room: RoomState, out: { number }): (boolean, string?)
		local src = room.items[req.uid]
		if src == nil then
			return false, "unknown_uid"
		end
		local source = State.deepCopy(room)
		local r: Types.PlaceItemRequest = {
			itemId = src.itemId,
			surface = src.surface,
			cell = copyCell(req.cell),
			rotation = req.rotation,
			wallIndex = src.wallIndex,
		}
		local angle, fine, scale = Validate.carryTransform(src, src.surface, req.rotation)
		local function tryPlace(): (boolean, string?)
			local ok, why = Validate.place(room, r, deps.catalog, deps.template, deps.limits, ctxOf(deps))
			if not ok then
				return false, why
			end
			-- the transform must fit too
			local def = deps.catalog:get(r.itemId) :: ItemDef
			local p: any = spotOf(r :: any)
			p.angle, p.fine, p.scale = angle, fine, scale
			if angle ~= nil or fine ~= nil or scale ~= nil then
				local okT, whyT = Validate.fits(room, r.itemId, p, deps.catalog, deps.template, deps.limits)
				if not okT then
					return false, whyT
				end
			end
			local _ = def
			return true, nil
		end
		if src.surface == "mount" then
			-- find another free, compatible mount point on the same parent
			local parent = room.items[src.parentUid :: number]
			local pdef = if parent then deps.catalog:get(parent.itemId) else nil
			local found = false
			local lastReason: string? = "no_mount_point"
			if pdef then
				for _, mp in pdef.mountPoints do
					r.parentUid = src.parentUid
					r.mountPoint = mp.name
					local ok, why = tryPlace()
					if ok then
						found = true
						break
					end
					lastReason = why
				end
			end
			if not found then
				return false, if lastReason == "mount_occupied" then "no_free_mount" else lastReason
			end
		else
			local ok, why = tryPlace()
			if not ok then
				return false, why
			end
		end
		local def = deps.catalog:get(src.itemId) :: ItemDef
		local uid = room.nextUid
		local copy = newPlaced(uid, r, def, nowOf(deps))
		copyLook(copy, src)
		copy.angle, copy.fine, copy.scale = angle, fine, scale
		room.items[uid] = copy
		room.nextUid = uid + 1
		adjustCounts(room, def, 1)
		table.insert(out, uid)
		return Commands.copySubtree(room, source, req.uid, uid, deps, out)
	end, uids);
	(cmd :: any).uids = uids
	return cmd
end

function Commands.setSlot(req: Types.SetSlotRequest, deps: Deps): Command
	local prevColor: string? = nil
	local prevMaterial: Types.MaterialChoice? = nil
	return {
		name = "set_slot",
		apply = function(room: RoomState): (boolean, string?, number?)
			local it = room.items[req.uid]
			if it == nil then
				return false, "unknown_uid", nil
			end
			local def = deps.catalog:get(it.itemId)
			if def == nil then
				return false, "unknown_item", nil
			end
			if not table.find(def.colorSlots, req.slot) then
				return false, "bad_slot", nil
			end
			if req.color == nil and req.material == nil then
				return false, "empty_op", nil
			end
			if req.material then
				local m = req.material :: Types.MaterialChoice
				local options = def.materialOptions[req.slot]
				if options == nil or not table.find(options, m.material) then
					return false, "bad_material", nil
				end
				if m.wood ~= nil and m.material ~= "wood" then
					return false, "bad_material", nil
				end
				if
					deps.canUseMaterial and not (deps.canUseMaterial :: (Types.MaterialChoice) -> boolean)(m)
				then
					return false, "material_locked", nil
				end
			end
			prevColor = it.colors[req.slot]
			prevMaterial = if it.materials[req.slot] then State.deepCopy(it.materials[req.slot]) else nil
			if req.color then
				it.colors[req.slot] = string.upper(req.color :: string)
			end
			if req.material then
				local m = req.material :: Types.MaterialChoice
				it.materials[req.slot] = { material = m.material, wood = m.wood }
			end
			return true, nil, req.uid
		end,
		revert = function(room: RoomState)
			local it = room.items[req.uid]
			if it then
				it.colors[req.slot] = prevColor
				it.materials[req.slot] = prevMaterial
			end
		end,
	}
end

export type FineRequest = {
	uid: number,
	angle: number?,
	fine: any?, -- {dx = , dz = } (remote payload) or {dx, dz}
	scale: number?,
}

--- Reads a fine nudge from either payload shape; nil when absent.
function Commands.fineOf(f: any): { number }?
	if type(f) ~= "table" then
		return nil
	end
	local dx = if f.dx ~= nil then f.dx else f[1]
	local dz = if f.dz ~= nil then f.dz else f[2]
	return { dx, dz }
end

--- SetFineTransform: sets the absolute free angle (degrees), fine nudge and/or
--- scale of one item. Values that mean "on the grid" (angle == rotation*90,
--- fine {0,0}, scale 1) are stored as nil. Validated like a move (bounds,
--- overlap, clearance, 3D). Scale is rounded to 0.01.
function Commands.fineTransform(req: FineRequest, deps: Deps): Command
	local before: Spot? = nil
	return {
		name = "fine_transform",
		apply = function(room: RoomState): (boolean, string?, number?)
			local it = room.items[req.uid]
			if it == nil then
				return false, "unknown_uid", nil
			end
			if req.angle == nil and req.fine == nil and req.scale == nil then
				return false, "empty_op", nil
			end
			local target = spotOf(it)
			if req.angle ~= nil then
				local a = req.angle :: number
				if type(a) ~= "number" or a % 1 ~= 0 or a < 0 or a > 359 then
					return false, "bad_angle", nil
				end
				target.angle = if a == (it.rotation % 4) * 90 then nil else a
			end
			if req.fine ~= nil then
				local f = Commands.fineOf(req.fine)
				if f == nil then
					return false, "bad_fine", nil
				end
				local ff = f :: { number }
				target.fine = if ff[1] == 0 and ff[2] == 0 then nil else ff
			end
			if req.scale ~= nil then
				local sc = req.scale :: number
				if type(sc) ~= "number" or sc ~= sc then
					return false, "bad_scale", nil
				end
				sc = math.floor(sc * 100 + 0.5) / 100
				target.scale = if sc == 1 then nil else sc
			end
			local ok, why = Validate.fits(
				room,
				it.itemId,
				target :: any,
				deps.catalog,
				deps.template,
				deps.limits,
				req.uid,
				ctxOf(deps)
			)
			if not ok then
				return false, why, nil
			end
			before = spotOf(it)
			setSpot(it, target)
			return true, nil, req.uid
		end,
		revert = function(room: RoomState)
			local it = room.items[req.uid]
			if it and before then
				setSpot(it, before :: Spot)
			end
		end,
	}
end

function Commands.tweak(tweaks: Types.LayoutTweaks, deps: Deps): Command
	local before: Types.LayoutTweaks? = nil
	return {
		name = "tweak",
		apply = function(room: RoomState): (boolean, string?, number?)
			local geo, reason = Geometry.build(deps.template, room.size, tweaks, deps.limits)
			if geo == nil then
				return false, reason, nil
			end
			local old = room.tweaks
			room.tweaks = State.deepCopy(tweaks)
			local ok, why =
				Validate.checkRoom(room, deps.catalog, deps.template, deps.limits, { geometry = geo })
			if not ok then
				room.tweaks = old
				local _ = why
				return false, "items_blocked", nil
			end
			before = old
			return true, nil, nil
		end,
		revert = function(room: RoomState)
			if before then
				room.tweaks = before :: Types.LayoutTweaks
			end
		end,
	}
end

return Commands
