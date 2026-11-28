--!strict
--[[
	Input/Selection — pure multi-select set and group geometry.

	  local s = Selection.new(max?)           ordered set of uids (insertion order), capped (default 50)
	  s:add(uid) -> boolean   s:remove(uid)   s:toggle(uid) -> boolean (now selected?)
	  s:set(list)   s:clear()   s:has(uid)   s:count()   s:list() -> { uid }   s:first() -> uid?
	  s:prune(room) -> boolean                drops uids no longer in the room (true if changed)

	  Selection.roots(room, uids) -> { uid }  sorted; drops items whose mount ancestor is also listed
	                                          (they follow their parent)
	  Selection.footprintRect(it, def, u) -> (x, z, w, d)?    floor/ceiling items, grid units
	  Selection.bounds(room, uids, catalog, u) -> { minX, minZ, maxX, maxZ }?   floor/ceiling roots
	  Selection.pivot(bounds) -> (px, pz)      integer pivot so quarter-turns keep cells integral
	  Selection.rotateSpot(cell, w, d, rotation, k, px, pz) -> (cell, rotation)
]]

local Types = require("../Types")
local Grid = require("../Placement/Grid")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem
type Cell = Types.Cell
type CatalogLike = { get: (self: any, id: string) -> Types.ItemDef? }

local Selection = {}
Selection.__index = Selection

export type Set = typeof(setmetatable({} :: { uids: { number }, max: number }, Selection))

function Selection.new(max: number?): Set
	return setmetatable({ uids = {}, max = max or 50 }, Selection)
end

function Selection.has(self: Set, uid: number): boolean
	return table.find(self.uids, uid) ~= nil
end

function Selection.add(self: Set, uid: number): boolean
	if Selection.has(self, uid) then
		return true
	end
	if #self.uids >= self.max then
		return false
	end
	table.insert(self.uids, uid)
	return true
end

function Selection.remove(self: Set, uid: number)
	local i = table.find(self.uids, uid)
	if i then
		table.remove(self.uids, i)
	end
end

function Selection.toggle(self: Set, uid: number): boolean
	if Selection.has(self, uid) then
		Selection.remove(self, uid)
		return false
	end
	return Selection.add(self, uid)
end

function Selection.set(self: Set, list: { number })
	table.clear(self.uids)
	for _, u in list do
		Selection.add(self, u)
	end
end

function Selection.clear(self: Set)
	table.clear(self.uids)
end

function Selection.count(self: Set): number
	return #self.uids
end

function Selection.list(self: Set): { number }
	return table.clone(self.uids)
end

function Selection.first(self: Set): number?
	return self.uids[1]
end

function Selection.prune(self: Set, room: RoomState?): boolean
	local changed = false
	for i = #self.uids, 1, -1 do
		if room == nil or (room :: RoomState).items[self.uids[i]] == nil then
			table.remove(self.uids, i)
			changed = true
		end
	end
	return changed
end

function Selection.roots(room: RoomState, uids: { number }): { number }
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

function Selection.footprintRect(
	it: PlacedItem,
	def: Types.ItemDef,
	u: number
): (number?, number?, number?, number?)
	if it.surface ~= "floor" and it.surface ~= "ceiling" then
		return nil, nil, nil, nil
	end
	local w, d = Grid.footprint(def.footprint, it.rotation, u)
	return it.cell.x, it.cell.z, w, d
end

export type Bounds = { minX: number, minZ: number, maxX: number, maxZ: number }

function Selection.bounds(room: RoomState, uids: { number }, catalog: CatalogLike, u: number): Bounds?
	local b: Bounds? = nil
	for _, uid in Selection.roots(room, uids) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		if def then
			local x, z, w, d = Selection.footprintRect(it, def, u)
			if x and z and w and d then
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
	end
	return b
end

function Selection.pivot(b: Bounds): (number, number)
	return math.floor((b.minX + b.maxX) / 2), math.floor((b.minZ + b.maxZ) / 2)
end

-- Rotates a floor/ceiling footprint (min-corner cell, unrotated-by-k size w x d at `rotation`)
-- k quarter turns about the integer pivot (px, pz). A quarter turn maps offset (x, z) -> (z, -x),
-- which matches rotation index + 1 (Grid.forward: -Z -> -X -> +Z -> +X).
function Selection.rotateSpot(
	cell: Cell,
	w: number,
	d: number,
	rotation: number,
	k: number,
	px: number,
	pz: number
): (Cell, number)
	local steps = k % 4
	local x0, z0, x1, z1 = cell.x, cell.z, cell.x + w, cell.z + d
	for _ = 1, steps do
		-- rotate both corners, then re-normalise to min/max
		local ax, az = px + (z0 - pz), pz - (x0 - px)
		local bx, bz = px + (z1 - pz), pz - (x1 - px)
		x0, x1 = math.min(ax, bx), math.max(ax, bx)
		z0, z1 = math.min(az, bz), math.max(az, bz)
	end
	return { x = x0, y = cell.y, z = z0 }, (rotation + steps) % 4
end

return Selection
