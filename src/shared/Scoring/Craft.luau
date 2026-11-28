--!strict
--[[
	Scoring/Craft — brief §11.3 craft checks + completeness, pure.

	Craft.compute(room, catalog, template, cfg, opts?) -> CraftBreakdown
	  catalog   anything with :get(id) -> ItemDef?
	  template  TemplateDef of the room
	  cfg       whole data/scoring.json (reads cfg.craft)
	  opts      {
	              occupancy: ((room, catalog, template) -> OccupancyGrid)?,  -- inject
	                  Placement's real grid; default = Craft.defaultOccupancy
	              overlapCount: ((room, catalog) -> number)?,  -- default footprint test
	              defaults: { wallPaint: string?, floorStyle: string?, floorColor: string? }?
	                  -- untreated finish values (Decor/Finishes defaults); default
	                  -- cfg.craft.defaultFinishes
	            }

	Checks (points from cfg.craft.checks): floorTreated, wallsTreated, focalPoint,
	lighting (present and balanced), function (seating/bed/table/...), walkable
	(BFS over free walk cells from a door reaching >= walkableMinPathCells and
	the centre region), overlapFree, variety (>= varietyMinCategories).

	completeness = checksShare * (points/100) + (1 - checksShare) * min(1, items/target)
	Used by the 40% leave rule (cfg.craft.leaveMinCompleteness).

	Default occupancy follows Placement/Grid conventions: a placed item's cell is
	the MIN corner of its rotated footprint, in 0.5-stud grid units.
]]

local Types = require("../Types")

type RoomState = Types.RoomState
type ItemDef = Types.ItemDef
type PlacedItem = Types.PlacedItem
type TemplateDef = Types.TemplateDef
type CraftBreakdown = Types.CraftBreakdown

export type CatalogLike = { get: (self: any, id: string) -> ItemDef? }

-- Coarse walkability grid. Cells are indexed 0..width-1, 0..depth-1.
export type OccupancyGrid = {
	width: number,
	depth: number,
	free: (x: number, z: number) -> boolean, -- inside the room and not blocked
	doors: { { number } }, -- walk cells just inside each door {x, z}
	centre: { number }, -- walk cell nearest the floor centroid {x, z}
}

export type Options = {
	occupancy: ((room: RoomState, catalog: CatalogLike, template: TemplateDef) -> OccupancyGrid)?,
	overlapCount: ((room: RoomState, catalog: CatalogLike) -> number)?,
	defaults: { wallPaint: string?, floorStyle: string?, floorColor: string? }?,
}

local Craft = {}

local function ccfg(cfg: any): any
	return assert(cfg and cfg.craft, "Craft: cfg.craft missing (pass data/scoring.json)")
end

local function footprintGrid(def: ItemDef, rotation: number, gu: number): (number, number)
	local w = math.ceil((def.footprint[1] or 1) / gu - 1e-9)
	local d = math.ceil((def.footprint[2] or 1) / gu - 1e-9)
	if rotation % 2 == 1 then
		return d, w
	end
	return w, d
end

local function pointInPolygon(px: number, pz: number, poly: { { number } }): boolean
	local inside = false
	local n = #poly
	local j = n
	for i = 1, n do
		local xi, zi = poly[i][1], poly[i][2]
		local xj, zj = poly[j][1], poly[j][2]
		if (zi > pz) ~= (zj > pz) and px < (xj - xi) * (pz - zi) / (zj - zi) + xi then
			inside = not inside
		end
		j = i
	end
	return inside
end

local function scaledPolygon(template: TemplateDef, size: string): ({ { number } }, number)
	local s = template.sizes[size] or 1
	local poly = {}
	for _, v in template.floorPolygon do
		table.insert(poly, { v[1] * s, v[2] * s })
	end
	return poly, s
end

local function isBlocking(def: ItemDef, placed: PlacedItem, cc: any): boolean
	if placed.surface ~= "floor" then
		return false
	end
	return not table.find(cc.nonBlockingCategories, def.category)
end

-- Default occupancy: polygon from template x size (tweaks other than doorOffset
-- ignored), floor items rasterised onto walk cells of walkCellGridUnits.
function Craft.defaultOccupancy(
	room: RoomState,
	catalog: CatalogLike,
	template: TemplateDef,
	cfg: any
): OccupancyGrid
	local cc = ccfg(cfg)
	local gu = cc.gridUnitStuds
	local cell = cc.walkCellGridUnits
	local poly, scale = scaledPolygon(template, room.size)
	local maxX, maxZ = 0, 0
	local cx, cz = 0, 0
	for _, v in poly do
		maxX = math.max(maxX, v[1])
		maxZ = math.max(maxZ, v[2])
		cx += v[1]
		cz += v[2]
	end
	local width = math.max(1, math.ceil(maxX / cell))
	local depth = math.max(1, math.ceil(maxZ / cell))
	local blocked: { [number]: boolean } = {}
	local function key(x: number, z: number): number
		return x * 4096 + z
	end
	for _, p in room.items do
		local def = catalog:get(p.itemId)
		if def and isBlocking(def, p, cc) then
			local w, d = footprintGrid(def, p.rotation, gu)
			-- cells strictly covered by at least half a walk cell are blocked
			local x0 = math.floor(p.cell.x / cell)
			local x1 = math.floor((p.cell.x + w - 1) / cell)
			local z0 = math.floor(p.cell.z / cell)
			local z1 = math.floor((p.cell.z + d - 1) / cell)
			for x = x0, x1 do
				for z = z0, z1 do
					blocked[key(x, z)] = true
				end
			end
		end
	end
	local function free(x: number, z: number): boolean
		if x < 0 or z < 0 or x >= width or z >= depth then
			return false
		end
		if blocked[key(x, z)] then
			return false
		end
		return pointInPolygon((x + 0.5) * cell, (z + 0.5) * cell, poly)
	end
	local doors = {}
	for _, slot in template.slots do
		if slot.kind == "door" then
			local a = poly[slot.wallIndex]
			local b = poly[slot.wallIndex % #poly + 1]
			if a and b then
				local len = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
				if len > 0 then
					local off = (room.tweaks and room.tweaks.doorOffset) or slot.offset
					local t = math.clamp((off * scale + slot.width * scale / 2) / len, 0, 1)
					local px, pz = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
					local nx, nz = -(b[2] - a[2]) / len, (b[1] - a[1]) / len
					local inset = cell * 0.5
					local qx, qz = px + nx * inset, pz + nz * inset
					if not pointInPolygon(qx, qz, poly) then
						qx, qz = px - nx * inset, pz - nz * inset
					end
					table.insert(doors, { math.floor(qx / cell), math.floor(qz / cell) })
				end
			end
		end
	end
	return {
		width = width,
		depth = depth,
		free = free,
		doors = doors,
		centre = { math.floor(cx / #poly / cell), math.floor(cz / #poly / cell) },
	}
end

-- BFS from every free door cell. Returns (reachable cells, reached centre?).
function Craft.walk(grid: OccupancyGrid, centreRadius: number): (number, boolean)
	local seen: { [number]: boolean } = {}
	local queue: { { number } } = {}
	local function key(x: number, z: number): number
		return x * 4096 + z
	end
	for _, d in grid.doors do
		if grid.free(d[1], d[2]) and not seen[key(d[1], d[2])] then
			seen[key(d[1], d[2])] = true
			table.insert(queue, d)
		end
	end
	local head, count, centre = 1, 0, false
	local cx, cz = grid.centre[1], grid.centre[2]
	while head <= #queue do
		local c = queue[head]
		head += 1
		count += 1
		if math.abs(c[1] - cx) <= centreRadius and math.abs(c[2] - cz) <= centreRadius then
			centre = true
		end
		for _, dxz in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local nx, nz = c[1] + dxz[1], c[2] + dxz[2]
			local k = key(nx, nz)
			if not seen[k] and grid.free(nx, nz) then
				seen[k] = true
				table.insert(queue, { nx, nz })
			end
		end
	end
	return count, centre
end

-- Pairwise overlap of blocking floor footprints at the same layer (y).
function Craft.defaultOverlapCount(room: RoomState, catalog: CatalogLike, cfg: any): number
	local cc = ccfg(cfg)
	type R = { x: number, z: number, w: number, d: number, y: number }
	local rects: { R } = {}
	local uids: { number } = {}
	for uid in room.items do
		table.insert(uids, uid)
	end
	table.sort(uids)
	for _, uid in uids do
		local p = room.items[uid]
		local def = catalog:get(p.itemId)
		if def and isBlocking(def, p, cc) then
			local w, d = footprintGrid(def, p.rotation, cc.gridUnitStuds)
			table.insert(rects, { x = p.cell.x, z = p.cell.z, w = w, d = d, y = p.cell.y })
		end
	end
	local n = 0
	for i = 1, #rects do
		local a = rects[i]
		for j = i + 1, #rects do
			local b = rects[j]
			if a.y == b.y and a.x < b.x + b.w and b.x < a.x + a.w and a.z < b.z + b.d and b.z < a.z + a.d then
				n += 1
			end
		end
	end
	return n
end

local function hasAny(list: { string }, wanted: { string }): boolean
	for _, t in list do
		if table.find(wanted, t) then
			return true
		end
	end
	return false
end

function Craft.compute(
	room: RoomState,
	catalog: CatalogLike,
	template: TemplateDef,
	cfg: any,
	opts: Options?
): CraftBreakdown
	local cc = ccfg(cfg)
	local o: Options = opts or {}
	local defaults: { wallPaint: string?, floorStyle: string?, floorColor: string? } = o.defaults or {}
	local df = cc.defaultFinishes
	local wallPaint = defaults.wallPaint or df.wallPaint
	local floorStyle = defaults.floorStyle or df.floorStyle
	local floorColor = defaults.floorColor or df.floorColor
	local gu = cc.gridUnitStuds

	local itemCount = 0
	local categories: { [string]: boolean } = {}
	local nCategories = 0
	local hasRug, hasFocal, hasFunction = false, false, false
	local wallDecor: { [number]: number } = {}
	local lights: { { x: number, z: number, b: number } } = {}
	local maxVolume = 0
	for _, p in room.items do
		local def = catalog:get(p.itemId)
		if def then
			itemCount += 1
			if not categories[def.category] then
				categories[def.category] = true
				nCategories += 1
			end
			if def.category == "rugs" then
				hasRug = true
			end
			if table.find(def.tags, "focal_candidate") then
				hasFocal = true
			end
			maxVolume = math.max(maxVolume, (def.footprint[1] or 0) * (def.footprint[2] or 0) * def.height)
			if table.find(cc.functionCategories, def.category) or hasAny(def.tags, cc.functionTags) then
				hasFunction = true
			end
			if p.surface == "wall" and p.wallIndex then
				wallDecor[p.wallIndex] = (wallDecor[p.wallIndex] or 0) + 1
			end
			if def.light then
				local b = if p.light then p.light.brightness else def.light.defaultBrightness
				local w, d = footprintGrid(def, p.rotation, gu)
				table.insert(lights, { x = p.cell.x + w / 2, z = p.cell.z + d / 2, b = b })
			end
		end
	end
	hasFocal = hasFocal or maxVolume >= cc.focalMinVolume or #room.canvases > 0

	local checks: { [string]: boolean } = {}

	-- floor
	local fl = room.floor
	checks.floorTreated = hasRug
		or (
			fl ~= nil and (fl.style ~= floorStyle or string.upper(fl.color or "") ~= string.upper(floorColor))
		)

	-- walls
	local nWalls = #template.floorPolygon
	local treated = 0
	for i = 1, nWalls do
		local wf = room.walls[i]
		local finished = wf ~= nil
			and (
				string.upper(wf.paint or "") ~= string.upper(wallPaint)
				or wf.pattern ~= "plain"
				or wf.wainscoting
				or wf.crownMolding
			)
		if finished or (wallDecor[i] or 0) >= cc.wallDecorPerWall then
			treated += 1
		end
	end
	for _, cv in room.canvases do
		if not room.walls[cv.wallIndex] and (wallDecor[cv.wallIndex] or 0) < cc.wallDecorPerWall then
			treated += 1 -- a drawn wall counts as treated
		end
	end
	checks.wallsTreated = nWalls > 0 and treated >= math.ceil(nWalls * cc.wallsTreatedFraction)

	checks.focalPoint = hasFocal

	-- lighting: present and balanced
	local totalB = 0
	local cx, cz, n = 0, 0, #template.floorPolygon
	local s = template.sizes[room.size] or 1
	for _, v in template.floorPolygon do
		cx += v[1] * s / n
		cz += v[2] * s / n
	end
	local quadrants: { [number]: boolean } = {}
	local nQuad = 0
	for _, l in lights do
		totalB += l.b
		local q = (if l.x >= cx then 1 else 0) + (if l.z >= cz then 2 else 0)
		if not quadrants[q] then
			quadrants[q] = true
			nQuad += 1
		end
	end
	local range = cc.lightTotalBrightness
	local balanced = totalB >= range[1]
		and totalB <= range[2]
		and (#lights < cc.lightSpreadMinCount or nQuad >= cc.lightSpreadMinQuadrants)
	checks.lighting = #lights > 0 and balanced

	checks["function"] = hasFunction

	-- walkable
	local grid = if o.occupancy
		then o.occupancy(room, catalog, template)
		else Craft.defaultOccupancy(room, catalog, template, cfg)
	local reach, centre = Craft.walk(grid, cc.centreRadiusCells)
	checks.walkable = reach >= cc.walkableMinPathCells and centre

	local overlaps = if o.overlapCount
		then o.overlapCount(room, catalog)
		else Craft.defaultOverlapCount(room, catalog, cfg)
	checks.overlapFree = overlaps == 0

	checks.variety = nCategories >= cc.varietyMinCategories

	-- An empty room earns nothing for "absence" checks.
	if itemCount == 0 then
		checks.overlapFree = false
		checks.walkable = false
	end

	local total = 0
	for name, pts in cc.checks do
		if checks[name] then
			total += pts
		end
	end
	local share = cc.completenessChecksShare
	local completeness = share * total / 100
		+ (1 - share) * math.min(1, itemCount / cc.completenessItemTarget)
	return { total = total, checks = checks, completeness = math.clamp(completeness, 0, 1) }
end

-- 40% leave rule helper.
function Craft.keepOnLeave(b: CraftBreakdown, cfg: any): boolean
	return b.completeness >= ccfg(cfg).leaveMinCompleteness
end

return Craft
