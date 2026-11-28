--!strict
--[[
	Room/Commands — undoable room mutations as History commands. The server
	Room service runs them authoritatively; the client Build controller runs
	the very same commands against its local mirror for instant feedback.

	Commands.place(req, deps)        -> Command   (uid = room.nextUid, reused on redo)
	Commands.move(req, deps)         -> Command   (mounted children follow: they are parent-relative)
	Commands.remove(uid, deps)       -> Command   (removes mounted descendants too; one undo step)
	Commands.duplicate(req, deps)    -> Command   ({uid, cell, rotation}; copies colours/materials/light)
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
}

local function spotOf(it: Spot): Spot
	return {
		surface = it.surface,
		cell = copyCell(it.cell),
		rotation = it.rotation,
		wallIndex = it.wallIndex,
		parentUid = it.parentUid,
		mountPoint = it.mountPoint,
	}
end

local function setSpot(it: PlacedItem, s: Spot)
	it.surface = s.surface
	it.cell = copyCell(s.cell)
	it.rotation = s.rotation
	it.wallIndex = if s.surface == "wall" then s.wallIndex else nil
	it.parentUid = if s.surface == "mount" then s.parentUid else nil
	it.mountPoint = if s.surface == "mount" then s.mountPoint else nil
end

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
			setSpot(it, req)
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

function Commands.duplicate(req: DuplicateRequest, deps: Deps): Command
	local inner: Command? = nil
	local source: PlacedItem? = nil
	return {
		name = "duplicate",
		apply = function(room: RoomState): (boolean, string?, number?)
			if inner == nil then
				local src = room.items[req.uid]
				if src == nil then
					return false, "unknown_uid", nil
				end
				source = State.deepCopy(src)
				local r: Types.PlaceItemRequest = {
					itemId = src.itemId,
					surface = src.surface,
					cell = copyCell(req.cell),
					rotation = req.rotation,
					wallIndex = src.wallIndex,
				}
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
							local ok, why =
								Validate.place(room, r, deps.catalog, deps.template, deps.limits, ctxOf(deps))
							if ok then
								found = true
								break
							end
							lastReason = why
						end
					end
					if not found then
						return false,
							if lastReason == "mount_occupied" then "no_free_mount" else lastReason,
							nil
					end
				end
				inner = Commands.place(r, deps)
			end
			local ok, reason, uid = (inner :: Command).apply(room)
			if not ok then
				return false, reason, nil
			end
			local copy = room.items[uid :: number]
			local src = source :: PlacedItem
			copy.colors = State.deepCopy(src.colors)
			copy.materials = State.deepCopy(src.materials)
			if src.light then
				copy.light = State.deepCopy(src.light)
			end
			return true, nil, uid
		end,
		revert = function(room: RoomState)
			if inner then
				(inner :: Command).revert(room)
			end
		end,
	}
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
