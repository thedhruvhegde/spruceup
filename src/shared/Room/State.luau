--!strict
--[[
	Room/State — RoomState construction and small pure helpers.

	State.new(ownerUserId, templateId, size, template?) -> RoomState
	    `template` (optional) fills one default WallFinish per wall.
	State.defaultWallFinish() / State.defaultFloorFinish() / State.defaultAmbient()
	State.clone(room) -> RoomState                 deep copy
	State.equal(a, b) -> boolean                   deep structural equality
	State.children(room, uid) -> { PlacedItem }    items mounted directly on uid
	State.descendants(room, uid) -> { Uid }        all mounted descendants (depth-first)
	State.mountDepth(room, uid) -> number          0 for a root item
	State.recount(room, catalog) -> (items, lights) recomputes itemCount / lightCount
	State.sortedUids(room) -> { Uid }
]]

local Types = require("../Types")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem
type WallFinish = Types.WallFinish
type FloorFinish = Types.FloorFinish
type AmbientSettings = Types.AmbientSettings

export type CatalogLike = { get: (self: any, id: string) -> Types.ItemDef? }

local State = {}

State.SCHEMA_VERSION = 1
State.DEFAULT_NAME = "My Room"

function State.defaultWallFinish(): WallFinish
	return {
		paint = "#EFE6D8",
		pattern = "plain",
		patternColor = "#D9CBB6",
		patternScale = 1,
		wainscoting = false,
		baseboard = true,
		crownMolding = false,
	}
end

function State.defaultFloorFinish(): FloorFinish
	return { style = "planks", color = "#C49A6C", material = { material = "wood", wood = "oak" } }
end

function State.defaultAmbient(): AmbientSettings
	return { timeOfDay = 14, preset = "bright" }
end

function State.new(
	ownerUserId: number,
	templateId: string,
	size: string,
	template: Types.TemplateDef?
): RoomState
	local walls: { [number]: WallFinish } = {}
	if template then
		for i = 1, #template.floorPolygon do
			walls[i] = State.defaultWallFinish()
		end
	end
	return {
		schemaVersion = State.SCHEMA_VERSION,
		ownerUserId = ownerUserId,
		templateId = templateId,
		size = size,
		tweaks = {},
		name = State.DEFAULT_NAME,
		items = {},
		walls = walls,
		floor = State.defaultFloorFinish(),
		ambient = State.defaultAmbient(),
		canvases = {},
		pipes = {},
		nextUid = 1,
		itemCount = 0,
		lightCount = 0,
	}
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end
State.deepCopy = deepCopy

function State.clone(room: RoomState): RoomState
	return deepCopy(room)
end

local function deepEqual(a: any, b: any): boolean
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

function State.equal(a: any, b: any): boolean
	return deepEqual(a, b)
end

function State.sortedUids(room: RoomState): { number }
	local out: { number } = {}
	for uid in room.items do
		table.insert(out, uid)
	end
	table.sort(out)
	return out
end

function State.children(room: RoomState, uid: number): { PlacedItem }
	local out: { PlacedItem } = {}
	for _, u in State.sortedUids(room) do
		local it = room.items[u]
		if it.parentUid == uid then
			table.insert(out, it)
		end
	end
	return out
end

function State.descendants(room: RoomState, uid: number): { number }
	local out: { number } = {}
	local function walk(u: number)
		for _, c in State.children(room, u) do
			table.insert(out, c.uid)
			walk(c.uid)
		end
	end
	walk(uid)
	return out
end

function State.mountDepth(room: RoomState, uid: number): number
	local depth = 0
	local cur = room.items[uid]
	local guard = 0
	while cur and cur.parentUid ~= nil and guard < 64 do
		depth += 1
		guard += 1
		cur = room.items[cur.parentUid :: number]
	end
	return depth
end

function State.recount(room: RoomState, catalog: CatalogLike): (number, number)
	local items, lights = 0, 0
	for _, it in room.items do
		items += 1
		local def = catalog:get(it.itemId)
		if def and def.light then
			lights += 1
		end
	end
	room.itemCount = items
	room.lightCount = lights
	return items, lights
end

return State
