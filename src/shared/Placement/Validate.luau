--!strict
--[[
	Placement/Validate — the single placement rule set. The server Room service
	and the client ghost preview call the SAME functions.

	Validate.place(room, req, catalog, template, limits, ctx?) -> (ok, reason?)
	Validate.move(room, req, catalog, template, limits, ctx?) -> (ok, reason?)
	Validate.checkRoom(room, catalog, template, limits, ctx?) -> (ok, reason?, uid?)
	    re-validates every item in place (used after layout tweaks)
	Validate.wallRect(def) / Validate.heightGrid(def, limits)

	ctx (all optional):
	  owns: (itemId) -> boolean      ownership / unlock check (default: allow)
	  geometry: Geometry             pre-built geometry (default: Geometry.cached)

	Placement semantics (see Placement/Grid for axes):
	  floor   cell = min corner (x, z) of the rotated footprint; y = level
	          (0 = ground, mezzanine.height = on the mezzanine).
	  wall    wallIndex required; cell.x = grid units along the wall from its
	          start vertex to the item's left edge, cell.y = bottom height;
	          rotation must be 0 (items face into the room). footprint[1] runs
	          along the wall, footprint[2] protrudes, height is vertical.
	  ceiling cell = min corner (x, z); y must be 0. Item hangs from the ceiling.
	  mount   parentUid + mountPoint; cell is ignored (stored as sent).
	          Rotation is relative to the parent.
	  Rugs (category "rugs" or tag "rug") live on their own floor layer:
	  furniture may stand on rugs, rugs may not overlap rugs.

	Reason codes: unknown_item, unknown_uid, not_owned, item_cap, light_cap,
	bad_surface, bad_rotation, bad_cell, bad_template, out_of_bounds, overlap, clearance,
	too_tall, bad_level, bad_wall, opening, no_parent, no_mount_point,
	mount_incompatible, mount_too_big, mount_occupied, mount_cycle, mount_depth.
]]

local Types = require("../Types")
local Grid = require("./Grid")
local Geometry = require("../Room/Geometry")
local State = require("../Room/State")

type RoomState = Types.RoomState
type ItemDef = Types.ItemDef
type PlacedItem = Types.PlacedItem
type TemplateDef = Types.TemplateDef
type Rect = Grid.Rect
type Geo = Geometry.Geometry

export type CatalogLike = { get: (self: any, id: string) -> ItemDef? }

export type Limits = {
	gridUnitStuds: number,
	itemCap: number,
	lightCap: number,
	maxMountDepth: number?,
	minWallGrid: number?,
	openingMarginGrid: number?,
	mezzanineHeadroomGrid: number?,
	mezzanineThicknessGrid: number?,
	maxRoomExtentGrid: number?,
}

export type Context = {
	owns: ((itemId: string) -> boolean)?,
	geometry: Geo?,
}

-- Anything shaped like a PlaceItemRequest / MoveItemRequest / PlacedItem.
export type Placement = {
	surface: Types.Surface,
	cell: Types.Cell,
	rotation: number,
	wallIndex: number?,
	parentUid: number?,
	mountPoint: string?,
}

local Validate = {}

local function unit(limits: Limits): number
	return limits.gridUnitStuds or 0.5
end

local function hasValue(list: { any }?, v: any): boolean
	if list == nil then
		return false
	end
	for _, x in list :: { any } do
		if x == v then
			return true
		end
	end
	return false
end

local function isRug(def: ItemDef): boolean
	return def.category == "rugs" or hasValue(def.tags, "rug")
end

function Validate.heightGrid(def: ItemDef, limits: Limits): number
	return Grid.toGridCeil(def.height, unit(limits))
end

local function getGeometry(
	room: RoomState,
	template: TemplateDef,
	limits: Limits,
	ctx: Context?
): (Geo?, string?)
	if ctx and ctx.geometry then
		return ctx.geometry, nil
	end
	return Geometry.cached(template, room.size, room.tweaks, limits)
end

type Occupancy = {
	floor: { [number]: { [number]: number } }, -- level -> cellKey -> uid
	rugs: { [number]: { [number]: number } },
	clearance: { [number]: { [number]: number } }, -- level -> cellKey -> uid (zones of others)
	ceiling: { [number]: number },
	wall: { [number]: { { x0: number, x1: number, y0: number, y1: number, uid: number } } },
	mounts: { [string]: number }, -- "parentUid/point" -> uid
}

local function layer(t: { [number]: { [number]: number } }, level: number): { [number]: number }
	local l = t[level]
	if l == nil then
		l = {}
		t[level] = l
	end
	return l
end

local function buildOccupancy(
	room: RoomState,
	catalog: CatalogLike,
	limits: Limits,
	ignore: { [number]: boolean }
): Occupancy
	local occ: Occupancy = { floor = {}, rugs = {}, clearance = {}, ceiling = {}, wall = {}, mounts = {} }
	local u = unit(limits)
	for uid, it in room.items do
		if not ignore[uid] then
			local def = catalog:get(it.itemId)
			if def then
				if it.surface == "floor" then
					local fp = Grid.footprintRect(it.cell.x, it.cell.z, def.footprint, it.rotation, u)
					local target = if isRug(def)
						then layer(occ.rugs, it.cell.y)
						else layer(occ.floor, it.cell.y)
					for _, k in Grid.rectCells(fp) do
						target[k] = uid
					end
					if not isRug(def) then
						local cl = layer(occ.clearance, it.cell.y)
						for _, r in Grid.clearanceRects(fp, it.rotation, def.clearance, u) do
							for _, k in Grid.rectCells(r) do
								cl[k] = uid
							end
						end
					end
				elseif it.surface == "ceiling" then
					local fp = Grid.footprintRect(it.cell.x, it.cell.z, def.footprint, it.rotation, u)
					for _, k in Grid.rectCells(fp) do
						occ.ceiling[k] = uid
					end
				elseif it.surface == "wall" and it.wallIndex then
					local wi = it.wallIndex :: number
					local list = occ.wall[wi]
					if list == nil then
						list = {}
						occ.wall[wi] = list
					end
					table.insert(list, {
						x0 = it.cell.x,
						x1 = it.cell.x + Grid.toGridCeil(def.footprint[1], u),
						y0 = it.cell.y,
						y1 = it.cell.y + Validate.heightGrid(def, limits),
						uid = uid,
					})
				elseif it.surface == "mount" and it.parentUid and it.mountPoint then
					occ.mounts[`{it.parentUid}/{it.mountPoint}`] = uid
				end
			end
		end
	end
	return occ
end

-- Min ceiling height over a rect's corners (exact for planar/shed ceilings).
local function minCeiling(geo: Geo, r: Rect): number
	return math.min(
		Geometry.ceilingHeightAt(geo, r.x, r.z),
		Geometry.ceilingHeightAt(geo, r.x + r.w, r.z),
		Geometry.ceilingHeightAt(geo, r.x, r.z + r.d),
		Geometry.ceilingHeightAt(geo, r.x + r.w, r.z + r.d)
	)
end

local function checkFloor(
	geo: Geo,
	def: ItemDef,
	p: Placement,
	occ: Occupancy,
	limits: Limits
): (boolean, string?)
	local u = unit(limits)
	local level = p.cell.y
	local mezz = geo.mezzanine
	if level ~= 0 and not (mezz and level == mezz.height) then
		return false, "bad_level"
	end
	local fp = Grid.footprintRect(p.cell.x, p.cell.z, def.footprint, p.rotation, u)
	local h = Validate.heightGrid(def, limits)
	local underMezz = false
	local function inRegion(x: number, z: number): boolean
		if level == 0 then
			return Geometry.cellInside(geo, x, z) and not Geometry.cellInStairs(geo, x, z)
		end
		return Geometry.cellInMezzanine(geo, x, z)
	end
	for x = fp.x, fp.x + fp.w - 1 do
		for z = fp.z, fp.z + fp.d - 1 do
			if not inRegion(x, z) then
				return false, "out_of_bounds"
			end
			if level == 0 and Geometry.cellInMezzanine(geo, x, z) then
				underMezz = true
			end
		end
	end
	local top = level + h
	if top > minCeiling(geo, fp) then
		return false, "too_tall"
	end
	if underMezz and mezz and top > mezz.height - mezz.thickness then
		return false, "too_tall"
	end
	local rug = isRug(def)
	local same = if rug then occ.rugs[level] else occ.floor[level]
	local clearanceOfOthers = occ.clearance[level]
	for _, k in Grid.rectCells(fp) do
		if same and same[k] then
			return false, "overlap"
		end
		if not rug and clearanceOfOthers and clearanceOfOthers[k] then
			return false, "clearance"
		end
	end
	if not rug then
		local furniture = occ.floor[level]
		for _, r in Grid.clearanceRects(fp, p.rotation, def.clearance, u) do
			for x = r.x, r.x + r.w - 1 do
				for z = r.z, r.z + r.d - 1 do
					if not inRegion(x, z) then
						return false, "clearance"
					end
					if furniture and furniture[Grid.key(x, z)] then
						return false, "clearance"
					end
				end
			end
		end
	end
	return true, nil
end

local function checkWall(
	geo: Geo,
	def: ItemDef,
	p: Placement,
	occ: Occupancy,
	limits: Limits
): (boolean, string?)
	local wi = p.wallIndex
	if wi == nil or geo.walls[wi :: number] == nil then
		return false, "bad_wall"
	end
	if p.rotation ~= 0 then
		return false, "bad_rotation"
	end
	local wall = geo.walls[wi :: number]
	local u = unit(limits)
	local w = Grid.toGridCeil(def.footprint[1], u)
	local h = Validate.heightGrid(def, limits)
	local x0, y0 = p.cell.x, p.cell.y
	local x1, y1 = x0 + w, y0 + h
	if x0 < 0 or y0 < 0 or x1 > wall.length + 1e-6 then
		return false, "out_of_bounds"
	end
	local maxH = math.min(Geometry.wallHeightAt(geo, wall, x0), Geometry.wallHeightAt(geo, wall, x1))
	if y1 > maxH + 1e-6 then
		return false, "out_of_bounds"
	end
	for _, o in wall.openings do
		if
			Grid.spanOverlap(x0, x1, o.offset, o.offset + o.width)
			and Grid.spanOverlap(y0, y1, o.sill, o.sill + o.height)
		then
			return false, "opening"
		end
	end
	local list = occ.wall[wi :: number]
	if list then
		for _, r in list do
			if Grid.spanOverlap(x0, x1, r.x0, r.x1) and Grid.spanOverlap(y0, y1, r.y0, r.y1) then
				return false, "overlap"
			end
		end
	end
	return true, nil
end

local function checkCeiling(
	geo: Geo,
	def: ItemDef,
	p: Placement,
	occ: Occupancy,
	limits: Limits
): (boolean, string?)
	if p.cell.y ~= 0 then
		return false, "bad_level"
	end
	local u = unit(limits)
	local fp = Grid.footprintRect(p.cell.x, p.cell.z, def.footprint, p.rotation, u)
	local h = Validate.heightGrid(def, limits)
	local overMezz = false
	for x = fp.x, fp.x + fp.w - 1 do
		for z = fp.z, fp.z + fp.d - 1 do
			if not Geometry.cellInside(geo, x, z) then
				return false, "out_of_bounds"
			end
			if Geometry.cellInMezzanine(geo, x, z) then
				overMezz = true
			end
		end
	end
	local bottom = minCeiling(geo, fp) - h
	local mezz = geo.mezzanine
	local floorBelow = if overMezz and mezz then mezz.height else 0
	if bottom < floorBelow then
		return false, "too_tall"
	end
	for _, k in Grid.rectCells(fp) do
		if occ.ceiling[k] then
			return false, "overlap"
		end
	end
	return true, nil
end

local function checkMount(
	room: RoomState,
	def: ItemDef,
	p: Placement,
	catalog: CatalogLike,
	occ: Occupancy,
	limits: Limits,
	movingUid: number?
): (boolean, string?)
	local parentUid = p.parentUid
	if parentUid == nil or p.mountPoint == nil then
		return false, "no_parent"
	end
	local parent = room.items[parentUid :: number]
	if parent == nil then
		return false, "no_parent"
	end
	if movingUid ~= nil then
		if parentUid == movingUid then
			return false, "mount_cycle"
		end
		for _, d in State.descendants(room, movingUid :: number) do
			if d == parentUid then
				return false, "mount_cycle"
			end
		end
	end
	local depth = State.mountDepth(room, parentUid :: number) + 1
	if movingUid ~= nil then
		-- the moved subtree keeps its internal depth
		local sub = 0
		local function walk(uid: number, dd: number)
			sub = math.max(sub, dd)
			for _, c in State.children(room, uid) do
				walk(c.uid, dd + 1)
			end
		end
		walk(movingUid :: number, 0)
		depth += sub
	end
	if depth > (limits.maxMountDepth or 3) then
		return false, "mount_depth"
	end
	local pdef = catalog:get(parent.itemId)
	if pdef == nil then
		return false, "no_parent"
	end
	local mp: Types.MountPointDef? = nil
	for _, m in pdef.mountPoints do
		if m.name == p.mountPoint then
			mp = m
			break
		end
	end
	if mp == nil then
		return false, "no_mount_point"
	end
	local accepted = false
	for _, tag in def.tags do
		if hasValue(mp.accepts, tag) then
			accepted = true
			break
		end
	end
	if not accepted then
		return false, "mount_incompatible"
	end
	if mp.maxFootprint then
		local mf = mp.maxFootprint :: { number }
		local a, b = def.footprint[1], def.footprint[2]
		local fitsStraight = a <= mf[1] + 1e-9 and b <= mf[2] + 1e-9
		local fitsTurned = b <= mf[1] + 1e-9 and a <= mf[2] + 1e-9
		local fits = if p.rotation % 2 == 0 then fitsStraight else fitsTurned
		if not fits then
			return false, "mount_too_big"
		end
	end
	if occ.mounts[`{parentUid}/{p.mountPoint}`] then
		return false, "mount_occupied"
	end
	return true, nil
end

-- Shared core: def + placement against the room, ignoring `ignore` uids.
local function finiteInt(v: any, bound: number): boolean
	return type(v) == "number" and v == v and v % 1 == 0 and v >= -bound and v <= bound
end

local function checkPlacement(
	room: RoomState,
	def: ItemDef,
	p: Placement,
	catalog: CatalogLike,
	geo: Geo,
	limits: Limits,
	movingUid: number?
): (boolean, string?)
	local bound = limits.maxRoomExtentGrid or 400
	local c: any = p.cell
	if
		type(c) ~= "table"
		or not finiteInt(c.x, bound)
		or not finiteInt(c.y, bound)
		or not finiteInt(c.z, bound)
	then
		return false, "bad_cell"
	end
	if p.wallIndex ~= nil and not finiteInt(p.wallIndex, 64) then
		return false, "bad_wall"
	end
	if not hasValue(def.surfaces, p.surface) then
		return false, "bad_surface"
	end
	if type(p.rotation) ~= "number" or p.rotation % 1 ~= 0 or p.rotation < 0 or p.rotation > 3 then
		return false, "bad_rotation"
	end
	if not hasValue(def.rotations, p.rotation * 90) then
		return false, "bad_rotation"
	end
	local ignore: { [number]: boolean } = {}
	if movingUid then
		ignore[movingUid :: number] = true
	end
	local occ = buildOccupancy(room, catalog, limits, ignore)
	if p.surface == "floor" then
		return checkFloor(geo, def, p, occ, limits)
	elseif p.surface == "wall" then
		return checkWall(geo, def, p, occ, limits)
	elseif p.surface == "ceiling" then
		return checkCeiling(geo, def, p, occ, limits)
	elseif p.surface == "mount" then
		return checkMount(room, def, p, catalog, occ, limits, movingUid)
	end
	return false, "bad_surface"
end

function Validate.place(
	room: RoomState,
	req: Types.PlaceItemRequest,
	catalog: CatalogLike,
	template: TemplateDef,
	limits: Limits,
	ctx: Context?
): (boolean, string?)
	local def = catalog:get(req.itemId)
	if def == nil then
		return false, "unknown_item"
	end
	if ctx and ctx.owns and not (ctx.owns :: (string) -> boolean)(req.itemId) then
		return false, "not_owned"
	end
	if room.itemCount >= limits.itemCap then
		return false, "item_cap"
	end
	if def.light and room.lightCount >= limits.lightCap then
		return false, "light_cap"
	end
	local geo = getGeometry(room, template, limits, ctx)
	if geo == nil then
		return false, "bad_template"
	end
	return checkPlacement(room, def, req, catalog, geo, limits, nil)
end

function Validate.move(
	room: RoomState,
	req: Types.MoveItemRequest,
	catalog: CatalogLike,
	template: TemplateDef,
	limits: Limits,
	ctx: Context?
): (boolean, string?)
	local it = room.items[req.uid]
	if it == nil then
		return false, "unknown_uid"
	end
	local def = catalog:get(it.itemId)
	if def == nil then
		return false, "unknown_item"
	end
	local geo = getGeometry(room, template, limits, ctx)
	if geo == nil then
		return false, "bad_template"
	end
	return checkPlacement(room, def, req, catalog, geo, limits, req.uid)
end

function Validate.checkRoom(
	room: RoomState,
	catalog: CatalogLike,
	template: TemplateDef,
	limits: Limits,
	ctx: Context?
): (boolean, string?, number?)
	local geo, reason = getGeometry(room, template, limits, ctx)
	if geo == nil then
		return false, reason or "bad_template", nil
	end
	for _, uid in State.sortedUids(room) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		if def == nil then
			return false, "unknown_item", uid
		end
		if it.surface ~= "mount" then
			local ok, why = checkPlacement(room, def, it, catalog, geo, limits, uid)
			if not ok then
				return false, why, uid
			end
		end
	end
	return true, nil, nil
end

return Validate
