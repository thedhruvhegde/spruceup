--!strict
--[[
	Placement/Validate — the single placement rule set. The server Room service
	and the client ghost preview call the SAME functions.

	Validate.place(room, req, catalog, template, limits, ctx?) -> (ok, reason?)
	Validate.move(room, req, catalog, template, limits, ctx?) -> (ok, reason?)
	Validate.checkRoom(room, catalog, template, limits, ctx?) -> (ok, reason?, uid?)
	    re-validates every item in place (used after layout tweaks)
	Validate.heightGrid(def, limits)
	Validate.fits(room, itemId, placement, catalog, template, limits, ignoreUid?, ctx?) -> (ok, reason?)
	Validate.checkTransform(def, placement, limits) / Validate.carryTransform(item, surface, rotation)
	Validate.shapeOf(placement, def, limits) -> Grid.Shape     floor/ceiling footprint (oriented)
	Validate.wallSpanOf(placement, def, limits) -> WallSpan    wall extent + protrusion

	Wave 2 transforms: placements may carry `angle` (free yaw, degrees; needs
	all four rotations; not on walls), `fine` ({dx, dz} in 1/8 grid, |v| <= 3;
	on walls dx runs along the wall and dz is vertical) and `scale`
	(0.75..1.25, footprint and height scale about the pivot). Off-grid shapes are
	rasterised conservatively for bounds and clearance; item-vs-item overlap is
	an exact separating-axis test between the oriented footprints.
	3D: wall items protrude footprint[2] into the room and collide with floor
	items (by height), hanging ceiling items, wall items on other walls, and the
	room structure (platforms, mezzanine slab, stairs). Floor items collide with
	hanging ceiling items. Rugs are flat and never collide in 3D.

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
	too_tall, bad_level, bad_wall, opening, no_parent, no_ceiling, glass_wall, doorway,
	bad_angle, bad_fine, bad_scale, no_mount_point,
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
	fineStepsPerGrid: number?,
	doorClearanceStuds: number?, -- keep-clear depth in front of every door (default 2)
	fineMax: number?,
	scaleRange: { number }?,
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
	angle: number?, -- wave 2 free yaw (degrees), overrides rotation * 90
	fine: { number }?, -- {dx, dz} in 1/fineStepsPerGrid grid units
	scale: number?,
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

-- ------------------------------------------------------------ item shapes

local function fineSteps(limits: Limits): number
	return limits.fineStepsPerGrid or 8
end

local function scaleOf(p: Placement): number
	local s = p.scale
	return if type(s) == "number" then s else 1
end

--- Oriented floor-plane shape of a floor/ceiling placement (grid units).
function Validate.shapeOf(p: Placement, def: ItemDef, limits: Limits): Grid.Shape
	return Grid.itemShape(
		p.cell.x,
		p.cell.z,
		def.footprint,
		p.rotation,
		unit(limits),
		p.angle,
		p.fine,
		p.scale,
		fineSteps(limits)
	)
end

export type WallSpan = { x0: number, x1: number, y0: number, y1: number, depth: number }

--- Continuous extent of a wall placement: along [x0, x1], up [y0, y1], and how
--- far it protrudes into the room (grid). Scale is about the bottom centre.
function Validate.wallSpanOf(p: Placement, def: ItemDef, limits: Limits): WallSpan
	local u = unit(limits)
	local s = scaleOf(p)
	local steps = fineSteps(limits)
	local fx = if p.fine then (p.fine :: { number })[1] / steps else 0
	local fy = if p.fine then (p.fine :: { number })[2] / steps else 0
	local w0 = Grid.toGridCeil(def.footprint[1], u)
	local centre = p.cell.x + w0 / 2 + fx
	local w = w0 * s
	local y0 = p.cell.y + fy
	return {
		x0 = centre - w / 2,
		x1 = centre + w / 2,
		y0 = y0,
		y1 = y0 + Validate.heightGrid(def, limits) * s,
		depth = def.footprint[2] / u * s,
	}
end

local function wallShape(wall: Geometry.Wall, span: WallSpan): Grid.Shape
	local mid = (span.x0 + span.x1) / 2
	local pt = Geometry.wallPoint(wall, mid)
	return {
		cx = pt.x + wall.normal.x * span.depth / 2,
		cz = pt.z + wall.normal.z * span.depth / 2,
		ax = wall.dir.x,
		az = wall.dir.z,
		hw = (span.x1 - span.x0) / 2,
		hd = span.depth / 2,
	}
end

-- Min ceiling height over a rect's corners (exact for the concave ceiling profiles).
local function minCeilingBox(geo: Geo, x0: number, z0: number, x1: number, z1: number): number
	return math.min(
		Geometry.ceilingHeightAt(geo, x0, z0),
		Geometry.ceilingHeightAt(geo, x1, z0),
		Geometry.ceilingHeightAt(geo, x0, z1),
		Geometry.ceilingHeightAt(geo, x1, z1)
	)
end

local function minCeilingShape(geo: Geo, sh: Grid.Shape): number
	local x0, z0, x1, z1 = Grid.shapeBounds(sh)
	return minCeilingBox(geo, x0, z0, x1, z1)
end

-- ------------------------------------------------------------ occupancy

type Solid = {
	uid: number,
	kind: string, -- "floor" | "ceiling" | "wall"
	shape: Grid.Shape,
	y0: number,
	y1: number,
	level: number?,
	wallIndex: number?,
}

type Occupancy = {
	floor: { [number]: { [number]: { number } } }, -- level -> cellKey -> uids
	rugs: { [number]: { [number]: { number } } },
	clearance: { [number]: { [number]: number } }, -- level -> cellKey -> uid (zones of others)
	ceiling: { [number]: { number } },
	wall: { [number]: { { x0: number, x1: number, y0: number, y1: number, uid: number } } },
	mounts: { [string]: number }, -- "parentUid/point" -> uid
	shapes: { [number]: Grid.Shape },
	solids: { Solid },
}

local function layer(t: { [number]: { [number]: any } }, level: number): { [number]: any }
	local l = t[level]
	if l == nil then
		l = {}
		t[level] = l
	end
	return l
end

local function addCell(t: { [number]: { number } }, k: number, uid: number)
	local list = t[k]
	if list == nil then
		t[k] = { uid }
	else
		table.insert(list, uid)
	end
end

local function buildOccupancy(
	room: RoomState,
	catalog: CatalogLike,
	limits: Limits,
	ignore: { [number]: boolean },
	geo: Geo
): Occupancy
	local occ: Occupancy = {
		floor = {},
		rugs = {},
		clearance = {},
		ceiling = {},
		wall = {},
		mounts = {},
		shapes = {},
		solids = {},
	}
	local u = unit(limits)
	for uid, it in room.items do
		if not ignore[uid] then
			local def = catalog:get(it.itemId)
			if def then
				if it.surface == "floor" then
					local sh = Validate.shapeOf(it, def, limits)
					occ.shapes[uid] = sh
					local rug = isRug(def)
					local target = if rug then layer(occ.rugs, it.cell.y) else layer(occ.floor, it.cell.y)
					for _, k in (Grid.shapeCells(sh)) do
						addCell(target, k, uid)
					end
					if not rug then
						local cl = layer(occ.clearance, it.cell.y)
						for _, zone in Grid.clearanceShapes(sh, def.clearance, u) do
							for _, k in (Grid.shapeCells(zone)) do
								cl[k] = uid
							end
						end
						table.insert(occ.solids, {
							uid = uid,
							kind = "floor",
							shape = sh,
							y0 = it.cell.y,
							y1 = it.cell.y + Validate.heightGrid(def, limits) * scaleOf(it),
							level = it.cell.y,
						})
					end
				elseif it.surface == "ceiling" then
					local sh = Validate.shapeOf(it, def, limits)
					occ.shapes[uid] = sh
					for _, k in (Grid.shapeCells(sh)) do
						addCell(occ.ceiling, k, uid)
					end
					local top = minCeilingShape(geo, sh)
					table.insert(occ.solids, {
						uid = uid,
						kind = "ceiling",
						shape = sh,
						y0 = top - Validate.heightGrid(def, limits) * scaleOf(it),
						y1 = top,
					})
				elseif it.surface == "wall" and it.wallIndex then
					local wi = it.wallIndex :: number
					local list = occ.wall[wi]
					if list == nil then
						list = {}
						occ.wall[wi] = list
					end
					local span = Validate.wallSpanOf(it, def, limits)
					table.insert(list, { x0 = span.x0, x1 = span.x1, y0 = span.y0, y1 = span.y1, uid = uid })
					local wall = geo.walls[wi]
					if wall then
						table.insert(occ.solids, {
							uid = uid,
							kind = "wall",
							shape = wallShape(wall, span),
							y0 = span.y0,
							y1 = span.y1,
							wallIndex = wi,
						})
					end
				elseif it.surface == "mount" and it.parentUid and it.mountPoint then
					occ.mounts[`{it.parentUid}/{it.mountPoint}`] = uid
				end
			end
		end
	end
	return occ
end

local SPAN_EPS = 1e-6

local function spanHit(a0: number, a1: number, b0: number, b1: number): boolean
	return a0 < b1 - SPAN_EPS and b0 < a1 - SPAN_EPS
end

-- 3D test of a new solid against every other solid it could intersect
-- (same-level floor items and same-wall items are handled by the 2D layers).
local function hits3D(me: Solid, occ: Occupancy): boolean
	for _, o in occ.solids do
		local sameLayer = (me.kind == "floor" and o.kind == "floor" and me.level == o.level)
			or (me.kind == "wall" and o.kind == "wall" and me.wallIndex == o.wallIndex)
			or (me.kind == "ceiling" and o.kind == "ceiling")
		if not sameLayer and spanHit(me.y0, me.y1, o.y0, o.y1) and Grid.shapesOverlap(me.shape, o.shape) then
			return true
		end
	end
	return false
end

-- Overlap of a shape with the room structure (platform blocks, mezzanine slab, stairs).
local function hitsStructure(geo: Geo, sh: Grid.Shape, y0: number, y1: number): boolean
	local solids = Geometry.structureSolids(geo)
	if #solids == 0 then
		return false
	end
	local keys = Grid.shapeCells(sh)
	for _, sol in solids do
		if spanHit(y0, y1, sol.y0, sol.y1) then
			for _, k in keys do
				if sol.cells[k] then
					return true
				end
			end
		end
	end
	return false
end

local function shapeHitsList(
	sh: Grid.Shape,
	keys: { number },
	cellMap: { [number]: { number } }?,
	occ: Occupancy
): boolean
	if cellMap == nil then
		return false
	end
	local seen: { [number]: boolean } = {}
	for _, k in keys do
		local list = (cellMap :: { [number]: { number } })[k]
		if list then
			for _, other in list do
				if not seen[other] then
					seen[other] = true
					local osh = occ.shapes[other]
					if osh == nil or Grid.shapesOverlap(sh, osh) then
						return true
					end
				end
			end
		end
	end
	return false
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
	local region = Geometry.levelCells(geo, level)
	if region == nil then
		return false, "bad_level"
	end
	local sh = Validate.shapeOf(p, def, limits)
	local keys = Grid.shapeCells(sh)
	local h = Validate.heightGrid(def, limits) * scaleOf(p)
	local underMezz = false
	for _, k in keys do
		if not (region :: { [number]: boolean })[k] then
			return false, "out_of_bounds"
		end
		if level == 0 and mezz and mezz.cells[k] then
			underMezz = true
		end
	end
	local top = level + h
	if top > minCeilingShape(geo, sh) + SPAN_EPS then
		return false, "too_tall"
	end
	if underMezz and mezz and top > mezz.height - mezz.thickness + SPAN_EPS then
		return false, "too_tall"
	end
	local rug = isRug(def)
	local same = if rug then occ.rugs[level] else occ.floor[level]
	local clearanceOfOthers = if rug then nil else occ.clearance[level]
	-- per cell, in order: overlap first, then others' clearance zones (wave-1 reason order)
	for _, k in keys do
		if shapeHitsList(sh, { k }, same, occ) then
			return false, "overlap"
		end
		if clearanceOfOthers and clearanceOfOthers[k] then
			return false, "clearance"
		end
	end
	if not rug then
		local furniture = occ.floor[level]
		for _, zone in Grid.clearanceShapes(sh, def.clearance, u) do
			for _, k in (Grid.shapeCells(zone)) do
				if not (region :: { [number]: boolean })[k] then
					return false, "clearance"
				end
				if furniture and furniture[k] then
					return false, "clearance"
				end
			end
		end
		if hits3D({ uid = 0, kind = "floor", shape = sh, y0 = level, y1 = top, level = level }, occ) then
			return false, "overlap"
		end
		if level == 0 then
			for _, zone in Validate.doorZones(geo, limits) do
				if Grid.shapesOverlap(sh, zone) then
					return false, "doorway"
				end
			end
		end
	end
	return true, nil
end

--- Keep-clear zones in front of every door opening (ground level): the door's
--- width along the wall, limits.doorClearanceStuds deep into the room. Non-rug
--- floor items may not overlap them (reason "doorway").
function Validate.doorZones(geo: Geo, limits: Limits): { Grid.Shape }
	local depth = (limits.doorClearanceStuds or 2) / unit(limits)
	local out: { Grid.Shape } = {}
	if depth <= 0 then
		return out
	end
	for _, wall in geo.walls do
		for _, o in wall.openings do
			if o.kind == "door" then
				table.insert(
					out,
					wallShape(
						wall,
						{ x0 = o.offset, x1 = o.offset + o.width, y0 = 0, y1 = o.height, depth = depth }
					)
				)
			end
		end
	end
	return out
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
	if p.rotation ~= 0 or p.angle ~= nil then
		return false, "bad_rotation"
	end
	local wall = geo.walls[wi :: number]
	if wall.glass then
		return false, "glass_wall"
	end
	local span = Validate.wallSpanOf(p, def, limits)
	local x0, x1, y0, y1 = span.x0, span.x1, span.y0, span.y1
	if x0 < -SPAN_EPS or y0 < -SPAN_EPS or x1 > wall.length + SPAN_EPS then
		return false, "out_of_bounds"
	end
	local maxH = math.min(Geometry.wallHeightAt(geo, wall, x0), Geometry.wallHeightAt(geo, wall, x1))
	if y1 > maxH + SPAN_EPS then
		return false, "out_of_bounds"
	end
	for _, o in wall.openings do
		if spanHit(x0, x1, o.offset, o.offset + o.width) and spanHit(y0, y1, o.sill, o.sill + o.height) then
			return false, "opening"
		end
	end
	local list = occ.wall[wi :: number]
	if list then
		for _, r in list do
			if spanHit(x0, x1, r.x0, r.x1) and spanHit(y0, y1, r.y0, r.y1) then
				return false, "overlap"
			end
		end
	end
	local sh = wallShape(wall, span)
	if hits3D({ uid = 0, kind = "wall", shape = sh, y0 = y0, y1 = y1, wallIndex = wi }, occ) then
		return false, "overlap"
	end
	if hitsStructure(geo, sh, y0, y1) then
		return false, "overlap"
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
	if geo.openAir then
		return false, "no_ceiling"
	end
	if p.cell.y ~= 0 then
		return false, "bad_level"
	end
	local sh = Validate.shapeOf(p, def, limits)
	local keys = Grid.shapeCells(sh)
	local h = Validate.heightGrid(def, limits) * scaleOf(p)
	local floorBelow = 0
	local mezz = geo.mezzanine
	for _, k in keys do
		if not geo.cells[k] then
			return false, "out_of_bounds"
		end
		if mezz and mezz.cells[k] then
			floorBelow = math.max(floorBelow, mezz.height)
		end
		local x, z = Grid.unkey(k)
		floorBelow = math.max(floorBelow, Geometry.supportHeightAt(geo, x, z))
	end
	for _, st in geo.stairs do
		for _, k in Grid.rectCells(st.rect) do
			if table.find(keys, k) then
				floorBelow = math.max(floorBelow, st.to)
			end
		end
	end
	local top = minCeilingShape(geo, sh)
	local bottom = top - h
	if bottom < floorBelow - SPAN_EPS then
		return false, "too_tall"
	end
	if shapeHitsList(sh, keys, occ.ceiling, occ) then
		return false, "overlap"
	end
	if hits3D({ uid = 0, kind = "ceiling", shape = sh, y0 = bottom, y1 = top }, occ) then
		return false, "overlap"
	end
	if hitsStructure(geo, sh, bottom, top) then
		return false, "overlap"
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
		local sc = scaleOf(p)
		local a, b = def.footprint[1] * sc, def.footprint[2] * sc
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

--- Structural check of the wave-2 transform fields (angle, fine, scale).
--- Reasons: bad_angle, bad_fine, bad_scale, bad_rotation (free angle on an item
--- without all four rotations, or on a wall item).
function Validate.checkTransform(def: ItemDef, p: Placement, limits: Limits): (boolean, string?)
	local a: any = p.angle
	if a ~= nil then
		if type(a) ~= "number" or a ~= a or a % 1 ~= 0 or a < 0 or a > 359 then
			return false, "bad_angle"
		end
		if p.surface == "wall" or #def.rotations < 4 then
			return false, "bad_rotation"
		end
	end
	local f: any = p.fine
	if f ~= nil then
		local m = limits.fineMax or 3
		if type(f) ~= "table" or #f ~= 2 then
			return false, "bad_fine"
		end
		for i = 1, 2 do
			local v = f[i]
			if type(v) ~= "number" or v ~= v or v % 1 ~= 0 or v < -m or v > m then
				return false, "bad_fine"
			end
		end
	end
	local sc: any = p.scale
	if sc ~= nil then
		local r = limits.scaleRange or { 0.75, 1.25 }
		if type(sc) ~= "number" or sc ~= sc or sc < r[1] - 1e-9 or sc > r[2] + 1e-9 then
			return false, "bad_scale"
		end
	end
	return true, nil
end

--- The transform an item keeps when it is moved to `surface` with `rotation`:
--- a free angle turns with the quarter rotation (and is dropped on walls or when
--- it lands back on the grid); fine nudge and scale are kept.
function Validate.carryTransform(
	it: { rotation: number, angle: number?, fine: { number }?, scale: number? },
	surface: string,
	rotation: number
): (number?, { number }?, number?)
	local angle: number? = nil
	if it.angle ~= nil and surface ~= "wall" then
		local a = ((it.angle :: number) + (rotation - it.rotation) * 90) % 360
		angle = if a == (rotation % 4) * 90 then nil else a
	end
	local fine = if it.fine then { (it.fine :: { number })[1], (it.fine :: { number })[2] } else nil
	return angle, fine, it.scale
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
	local okT, whyT = Validate.checkTransform(def, p, limits)
	if not okT then
		return false, whyT
	end
	local ignore: { [number]: boolean } = {}
	if movingUid then
		ignore[movingUid :: number] = true
	end
	local occ = buildOccupancy(room, catalog, limits, ignore, geo)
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
	return checkPlacement(room, def, req :: any, catalog, geo, limits, nil)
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
	local angle, fine, scale = Validate.carryTransform(it, req.surface, req.rotation)
	local p: Placement = {
		surface = req.surface,
		cell = req.cell,
		rotation = req.rotation,
		wallIndex = req.wallIndex,
		parentUid = req.parentUid,
		mountPoint = req.mountPoint,
		angle = angle,
		fine = fine,
		scale = scale,
	}
	return checkPlacement(room, def, p, catalog, geo, limits, req.uid)
end

--- Checks one placement (including angle/fine/scale) of `itemId` against the
--- room, ignoring `ignoreUid` (no caps, no ownership). Used by group ops and
--- SetFineTransform.
function Validate.fits(
	room: RoomState,
	itemId: string,
	p: Placement,
	catalog: CatalogLike,
	template: TemplateDef,
	limits: Limits,
	ignoreUid: number?,
	ctx: Context?
): (boolean, string?)
	local def = catalog:get(itemId)
	if def == nil then
		return false, "unknown_item"
	end
	local geo = getGeometry(room, template, limits, ctx)
	if geo == nil then
		return false, "bad_template"
	end
	return checkPlacement(room, def, p, catalog, geo, limits, ignoreUid)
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
