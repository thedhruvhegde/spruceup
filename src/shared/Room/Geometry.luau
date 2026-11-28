--!strict
--[[
	Room/Geometry — template + size + layout tweaks -> concrete room geometry.

	All coordinates are GRID units (1 unit = limits.gridUnitStuds = 0.5 stud) in
	the room's local (x, z) floor plane; y is up. Multiply by the grid unit to
	get studs. The floor polygon edges are the INNER faces of the walls.

	Geometry.build(template, size, tweaks?, limits?) -> (Geometry?, reason?)
	Geometry.cached(template, size, tweaks?, limits?) -> (Geometry?, reason?)  memoised build
	Geometry.validateTweaks(template, size, tweaks, limits?) -> (boolean, reason?)
	Geometry.ceilingHeightAt(geo, x, z) -> number          ceiling height (grid) at a floor point
	Geometry.wallHeightAt(geo, wall, along) -> number
	Geometry.wallPoint(wall, along) -> Point
	Geometry.cellInside(geo, x, z) / Geometry.cellInMezzanine(geo, x, z) / Geometry.cellInStairs(geo, x, z)
	Geometry.floorRects(geo) / Geometry.mezzanineRects(geo) -> { Rect }     merged, for rendering

	Template extensions read from JSON (not in Types.TemplateDef; see report):
	  slant = { axis = "x" | "z", low = <grid> }   ("slanted" ceilings: the ceiling
	      rises linearly from `low` at the min side of `axis` to the ceiling height
	      at the max side)
	  mezzanine.stairs = { rect = {x, z, w, d}, ascend = "+x" | "-x" | "+z" | "-z" }

	Layout tweaks (Types.LayoutTweaks):
	  wallLengthDeltas[i] = d  moves wall i OUTWARD along its normal by d grid
	      units (negative = inward). For rectangular rooms that lengthens the two
	      neighbouring walls by d ("widen/narrow the room"). Only axis-aligned
	      walls can move, and every resulting vertex must stay on the grid.
	  ceilingHeight            replaces template.wallHeight (the high side of a slant).
	  doorOffset               the (first) door's offset along its wall, final coordinates.
	  windows                  replaces the template windows, final coordinates.
	Template slots are scaled by size (centre preserved, width/height kept) and
	projected onto the moved walls so they stay put in the world.
]]

local Types = require("../Types")
local Grid = require("../Placement/Grid")

type TemplateDef = Types.TemplateDef
type LayoutTweaks = Types.LayoutTweaks
type WallSlot = Types.WallSlot
type CeilingType = Types.CeilingType
export type Point = Grid.Point
export type Rect = Grid.Rect

export type Opening = {
	kind: Types.WallSlotKind,
	offset: number,
	width: number,
	height: number,
	sill: number,
}

export type Wall = {
	index: number,
	a: Point, -- start vertex
	b: Point, -- end vertex
	length: number,
	dir: Point, -- unit vector a -> b
	normal: Point, -- unit vector pointing INTO the room
	outward: Point,
	height: number, -- ceiling height at a
	heightEnd: number, -- ceiling height at b
	axisAligned: boolean,
	openings: { Opening },
}

export type Slant = { axis: "x" | "z", low: number, high: number, min: number, max: number }

export type Stairs = { rect: Rect, ascend: string }

export type Mezzanine = {
	polygon: { Point },
	height: number, -- top surface, grid units above the floor
	thickness: number,
	cells: { [number]: boolean },
	stairs: Stairs?,
}

export type Geometry = {
	templateId: string,
	size: string,
	scale: number,
	polygon: { Point },
	walls: { Wall },
	ceiling: CeilingType,
	ceilingHeight: number,
	slant: Slant?,
	mezzanine: Mezzanine?,
	bounds: { minX: number, minZ: number, maxX: number, maxZ: number },
	cells: { [number]: boolean },
	cellCount: number,
	area: number, -- grid units^2
}

export type Limits = {
	minWallGrid: number?,
	openingMarginGrid: number?,
	mezzanineHeadroomGrid: number?,
	mezzanineThicknessGrid: number?,
	maxRoomExtentGrid: number?,
}

local Geometry = {}

local EPS = 1e-6

local function round(v: number): number
	return math.floor(v + 0.5)
end

local function sub(a: Point, b: Point): Point
	return { x = a.x - b.x, z = a.z - b.z }
end

local function dot(a: Point, b: Point): number
	return a.x * b.x + a.z * b.z
end

local function len(a: Point): number
	return math.sqrt(a.x * a.x + a.z * a.z)
end

local function signedArea2(poly: { Point }): number
	local s = 0
	local n = #poly
	for i = 1, n do
		local a, b = poly[i], poly[(i % n) + 1]
		s += a.x * b.z - b.x * a.z
	end
	return s
end

local function segmentsCross(p1: Point, p2: Point, p3: Point, p4: Point): boolean
	local function orient(a: Point, b: Point, c: Point): number
		local v = (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
		if math.abs(v) < EPS then
			return 0
		end
		return if v > 0 then 1 else -1
	end
	local o1, o2 = orient(p1, p2, p3), orient(p1, p2, p4)
	local o3, o4 = orient(p3, p4, p1), orient(p3, p4, p2)
	if o1 ~= o2 and o3 ~= o4 then
		return true
	end
	if o1 == 0 and Grid.onSegment(p3.x, p3.z, p1, p2) then
		return true
	end
	if o2 == 0 and Grid.onSegment(p4.x, p4.z, p1, p2) then
		return true
	end
	if o3 == 0 and Grid.onSegment(p1.x, p1.z, p3, p4) then
		return true
	end
	if o4 == 0 and Grid.onSegment(p2.x, p2.z, p3, p4) then
		return true
	end
	return false
end

local function isSimple(poly: { Point }): boolean
	local n = #poly
	for i = 1, n do
		local a1, a2 = poly[i], poly[(i % n) + 1]
		for j = i + 1, n do
			local adjacent = j == i + 1 or (i == 1 and j == n)
			if not adjacent then
				local b1, b2 = poly[j], poly[(j % n) + 1]
				if segmentsCross(a1, a2, b1, b2) then
					return false
				end
			end
		end
	end
	return true
end

local function toPoints(raw: { { number } }, scale: number): { Point }
	local out: { Point } = {}
	for _, v in raw do
		table.insert(out, { x = round(v[1] * scale), z = round(v[2] * scale) })
	end
	return out
end

local function wallFrame(a: Point, b: Point): (Point, Point, number)
	local d = sub(b, a)
	local l = len(d)
	local dir = { x = d.x / l, z = d.z / l }
	-- CCW polygon in (x, z): interior is to the left of a->b, i.e. (-dz, dx).
	local inward = { x = -dir.z, z = dir.x }
	return dir, inward, l
end

-- Intersection of line p + t*u with q + s*v.
local function intersect(p: Point, u: Point, q: Point, v: Point): Point?
	local den = u.x * v.z - u.z * v.x
	if math.abs(den) < EPS then
		return nil
	end
	local t = ((q.x - p.x) * v.z - (q.z - p.z) * v.x) / den
	return { x = p.x + u.x * t, z = p.z + u.z * t }
end

local function slantFromTemplate(template: TemplateDef, high: number, poly: { Point }): (Slant?, string?)
	local raw = (template :: any).slant
	if template.ceiling ~= "slanted" then
		return nil, nil
	end
	if type(raw) ~= "table" or (raw.axis ~= "x" and raw.axis ~= "z") or type(raw.low) ~= "number" then
		return nil, "bad_template"
	end
	if raw.low >= high then
		return nil, "ceiling_limit"
	end
	local minX, minZ, maxX, maxZ = Grid.polygonBounds(poly)
	local axis: "x" | "z" = raw.axis
	return {
		axis = axis,
		low = raw.low,
		high = high,
		min = if axis == "x" then minX else minZ,
		max = if axis == "x" then maxX else maxZ,
	},
		nil
end

local function heightAt(ceilingHeight: number, slant: Slant?, x: number, z: number): number
	if slant == nil then
		return ceilingHeight
	end
	local c = if slant.axis == "x" then x else z
	local t = (c - slant.min) / math.max(slant.max - slant.min, EPS)
	t = math.clamp(t, 0, 1)
	return slant.low + (slant.high - slant.low) * t
end

function Geometry.ceilingHeightAt(geo: Geometry, x: number, z: number): number
	return heightAt(geo.ceilingHeight, geo.slant, x, z)
end

function Geometry.wallPoint(wall: Wall, along: number): Point
	return { x = wall.a.x + wall.dir.x * along, z = wall.a.z + wall.dir.z * along }
end

function Geometry.wallHeightAt(geo: Geometry, wall: Wall, along: number): number
	local p = Geometry.wallPoint(wall, along)
	return Geometry.ceilingHeightAt(geo, p.x, p.z)
end

function Geometry.cellInside(geo: Geometry, x: number, z: number): boolean
	return geo.cells[Grid.key(x, z)] == true
end

function Geometry.cellInMezzanine(geo: Geometry, x: number, z: number): boolean
	local m = geo.mezzanine
	return m ~= nil and m.cells[Grid.key(x, z)] == true
end

function Geometry.cellInStairs(geo: Geometry, x: number, z: number): boolean
	local m = geo.mezzanine
	if m == nil or m.stairs == nil then
		return false
	end
	local r = (m.stairs :: Stairs).rect
	return x >= r.x and x < r.x + r.w and z >= r.z and z < r.z + r.d
end

function Geometry.floorRects(geo: Geometry): { Rect }
	return Grid.mergeRects(geo.cells)
end

function Geometry.mezzanineRects(geo: Geometry): { Rect }
	if geo.mezzanine == nil then
		return {}
	end
	return Grid.mergeRects((geo.mezzanine :: Mezzanine).cells)
end

local function limit(limits: Limits?, key: string, default: number): number
	local v = if limits then (limits :: any)[key] else nil
	return if type(v) == "number" then v else default
end

--- Builds the geometry, or returns (nil, reason) when the template/size/tweaks
--- combination is invalid. Reason codes: bad_template, bad_size, bad_wall,
--- wall_limit, wall_fixed, off_grid, bad_polygon, wall_too_short, too_large,
--- ceiling_limit, door_fixed, too_many_windows, bad_opening, opening_off_wall,
--- opening_overlap, mezzanine_outside, stairs_outside.
function Geometry.build(
	template: TemplateDef,
	size: string,
	tweaks: LayoutTweaks?,
	limits: Limits?
): (Geometry?, string?)
	if type(template) ~= "table" or type(template.floorPolygon) ~= "table" or #template.floorPolygon < 3 then
		return nil, "bad_template"
	end
	local scale = template.sizes and template.sizes[size]
	if type(scale) ~= "number" or scale <= 0 then
		return nil, "bad_size"
	end
	local tw: LayoutTweaks = tweaks or {}
	local tl = template.tweakLimits
	local minWall = limit(limits, "minWallGrid", 8)
	local margin = limit(limits, "openingMarginGrid", 1)
	local maxExtent = limit(limits, "maxRoomExtentGrid", 400)

	-- 1. scaled base polygon
	local base = toPoints(template.floorPolygon, scale)
	local n = #base
	if signedArea2(base) <= 0 or not isSimple(base) then
		return nil, "bad_template"
	end

	-- 2. wall moves
	local moves: { [number]: number } = {}
	if tw.wallLengthDeltas then
		for wi, d in tw.wallLengthDeltas :: { [number]: number } do
			if type(wi) ~= "number" or wi < 1 or wi > n or wi % 1 ~= 0 then
				return nil, "bad_wall"
			end
			if type(d) ~= "number" or d % 1 ~= 0 then
				return nil, "wall_limit"
			end
			if d ~= 0 then
				if tl == nil or d < tl.wallLengthDelta[1] or d > tl.wallLengthDelta[2] then
					return nil, "wall_limit"
				end
				local a, b = base[wi], base[(wi % n) + 1]
				if a.x ~= b.x and a.z ~= b.z then
					return nil, "wall_fixed"
				end
				moves[wi] = d
			end
		end
	end

	local poly: { Point } = base
	if next(moves) ~= nil then
		poly = {}
		local lines: { { p: Point, u: Point } } = {}
		for i = 1, n do
			local a, b = base[i], base[(i % n) + 1]
			local dir, inward = wallFrame(a, b)
			local d = moves[i] or 0
			lines[i] = { p = { x = a.x - inward.x * d, z = a.z - inward.z * d }, u = dir }
		end
		for k = 1, n do
			local prev = if k == 1 then n else k - 1
			if moves[k] == nil and moves[prev] == nil then
				poly[k] = { x = base[k].x, z = base[k].z }
			else
				local p = intersect(lines[prev].p, lines[prev].u, lines[k].p, lines[k].u)
				if p == nil then
					return nil, "bad_polygon"
				end
				local rx, rz = round(p.x), round(p.z)
				if math.abs(p.x - rx) > 1e-4 or math.abs(p.z - rz) > 1e-4 then
					return nil, "off_grid"
				end
				poly[k] = { x = rx, z = rz }
			end
		end
		if signedArea2(poly) <= 0 or not isSimple(poly) then
			return nil, "bad_polygon"
		end
	end

	local minX, minZ, maxX, maxZ = Grid.polygonBounds(poly)
	if minX < -maxExtent or minZ < -maxExtent or maxX > maxExtent or maxZ > maxExtent then
		return nil, "too_large"
	end

	-- 3. ceiling
	local ceilingHeight = template.wallHeight
	if tw.ceilingHeight ~= nil then
		local h = tw.ceilingHeight :: number
		if tl == nil or h % 1 ~= 0 or h < tl.ceilingHeight[1] or h > tl.ceilingHeight[2] then
			return nil, "ceiling_limit"
		end
		ceilingHeight = h
	end
	local slant, slantErr = slantFromTemplate(template, ceilingHeight, poly)
	if slantErr then
		return nil, slantErr
	end

	-- 4. walls
	local walls: { Wall } = {}
	for i = 1, n do
		local a, b = poly[i], poly[(i % n) + 1]
		local dir, inward, l = wallFrame(a, b)
		if l < minWall - EPS then
			return nil, "wall_too_short"
		end
		walls[i] = {
			index = i,
			a = a,
			b = b,
			length = l,
			dir = dir,
			normal = inward,
			outward = { x = -inward.x, z = -inward.z },
			height = heightAt(ceilingHeight, slant, a.x, a.z),
			heightEnd = heightAt(ceilingHeight, slant, b.x, b.z),
			axisAligned = a.x == b.x or a.z == b.z,
			openings = {},
		}
	end

	-- 5. openings: template slots scaled onto the base walls, projected onto the final walls
	local function project(slot: WallSlot): (number?, string?)
		local wi = slot.wallIndex
		if wi < 1 or wi > n then
			return nil, "bad_wall"
		end
		local a, b = base[wi], base[(wi % n) + 1]
		local dir = wallFrame(a, b)
		local rawA = template.floorPolygon[wi]
		local rawB = template.floorPolygon[(wi % n) + 1]
		local rawLen = len({ x = rawB[1] - rawA[1], z = rawB[2] - rawA[2] })
		local baseLen = len(sub(b, a))
		local centre = (slot.offset + slot.width / 2) * (baseLen / math.max(rawLen, EPS))
		local world = { x = a.x + dir.x * centre, z = a.z + dir.z * centre }
		local along = dot(sub(world, walls[wi].a), walls[wi].dir)
		return round(along - slot.width / 2), nil
	end

	local doorDone = false
	local windowCount = 0
	local function addOpening(slot: WallSlot, offset: number): string?
		local wi = slot.wallIndex
		if type(wi) ~= "number" or wi < 1 or wi > n then
			return "bad_wall"
		end
		if
			type(offset) ~= "number"
			or offset % 1 ~= 0
			or type(slot.width) ~= "number"
			or type(slot.height) ~= "number"
			or slot.width <= 0
			or slot.height <= 0
		then
			return "bad_opening"
		end
		local wall = walls[wi]
		local sill = if slot.kind == "door" then 0 else (slot.sill or 0)
		if offset < margin or offset + slot.width > math.floor(wall.length + EPS) - margin then
			return "opening_off_wall"
		end
		local top = sill + slot.height
		local p0 = Geometry.wallPoint(wall, offset)
		local p1 = Geometry.wallPoint(wall, offset + slot.width)
		local h0 = heightAt(ceilingHeight, slant, p0.x, p0.z)
		local h1 = heightAt(ceilingHeight, slant, p1.x, p1.z)
		if top > math.min(h0, h1) - margin + EPS then
			return "opening_off_wall"
		end
		for _, o in wall.openings do
			if
				Grid.spanOverlap(offset - margin, offset + slot.width + margin, o.offset, o.offset + o.width)
			then
				return "opening_overlap"
			end
		end
		table.insert(wall.openings, {
			kind = slot.kind,
			offset = offset,
			width = slot.width,
			height = slot.height,
			sill = sill,
		})
		return nil
	end

	for _, slot in template.slots do
		if slot.kind == "door" then
			local off: number?, err: string?
			if not doorDone and tw.doorOffset ~= nil then
				if tl == nil or not tl.doorMovable then
					return nil, "door_fixed"
				end
				off = tw.doorOffset
			else
				off, err = project(slot)
			end
			if err then
				return nil, err
			end
			local e = addOpening(slot, off :: number)
			if e then
				return nil, e
			end
			doorDone = true
		end
	end
	if tw.windows ~= nil then
		local list = tw.windows :: { WallSlot }
		if tl == nil or #list > tl.maxWindows then
			return nil, "too_many_windows"
		end
		for _, slot in list do
			if slot.kind ~= "window" then
				return nil, "bad_opening"
			end
			local e = addOpening(slot, slot.offset)
			if e then
				return nil, e
			end
			windowCount += 1
		end
	else
		for _, slot in template.slots do
			if slot.kind == "window" then
				local off, err = project(slot)
				if err then
					return nil, err
				end
				local e = addOpening(slot, off :: number)
				if e then
					return nil, e
				end
				windowCount += 1
			end
		end
	end
	for _, w in walls do
		table.sort(w.openings, function(p: Opening, q: Opening): boolean
			return p.offset < q.offset
		end)
	end

	-- 6. floor cells
	local cells, count = Grid.rasterizePolygon(poly)

	-- 7. mezzanine (vertices lying on a moved wall follow it)
	local mezz: Mezzanine? = nil
	if template.mezzanine then
		local rawM: any = template.mezzanine
		local mpoly = toPoints(rawM.polygon, scale)
		for _, v in mpoly do
			local dx, dz = 0, 0
			for wi, d in moves do
				local a, b = base[wi], base[(wi % n) + 1]
				if Grid.onSegment(v.x, v.z, a, b) then
					local _, inward = wallFrame(a, b)
					dx -= inward.x * d
					dz -= inward.z * d
				end
			end
			v.x = round(v.x + dx)
			v.z = round(v.z + dz)
		end
		if signedArea2(mpoly) <= 0 or not isSimple(mpoly) then
			return nil, "bad_template"
		end
		local mcells = Grid.rasterizePolygon(mpoly)
		for k in mcells do
			if not cells[k] then
				return nil, "mezzanine_outside"
			end
		end
		local headroom = limit(limits, "mezzanineHeadroomGrid", 16)
		if ceilingHeight - rawM.height < headroom then
			return nil, "ceiling_limit"
		end
		local stairs: Stairs? = nil
		if type(rawM.stairs) == "table" and type(rawM.stairs.rect) == "table" then
			local r = rawM.stairs.rect
			local rect = {
				x = round(r[1] * scale),
				z = round(r[2] * scale),
				w = math.max(1, round(r[3] * scale)),
				d = math.max(1, round(r[4] * scale)),
			}
			for _, k in Grid.rectCells(rect) do
				if not cells[k] or mcells[k] then
					return nil, "stairs_outside"
				end
			end
			stairs = { rect = rect, ascend = tostring(rawM.stairs.ascend or "+z") }
		end
		mezz = {
			polygon = mpoly,
			height = rawM.height,
			thickness = limit(limits, "mezzanineThicknessGrid", 1),
			cells = mcells,
			stairs = stairs,
		}
	end
	local _ = windowCount

	return {
		templateId = template.id,
		size = size,
		scale = scale,
		polygon = poly,
		walls = walls,
		ceiling = template.ceiling,
		ceilingHeight = ceilingHeight,
		slant = slant,
		mezzanine = mezz,
		bounds = { minX = minX, minZ = minZ, maxX = maxX, maxZ = maxZ },
		cells = cells,
		cellCount = count,
		area = signedArea2(poly) / 2,
	},
		nil
end

local function tweakKey(t: LayoutTweaks?): string
	if t == nil then
		return ""
	end
	local parts: { string } = {}
	if t.wallLengthDeltas then
		local ks: { number } = {}
		for k in t.wallLengthDeltas :: { [number]: number } do
			table.insert(ks, k)
		end
		table.sort(ks)
		for _, k in ks do
			table.insert(parts, `w{k}={(t.wallLengthDeltas :: any)[k]}`)
		end
	end
	if t.ceilingHeight then
		table.insert(parts, `c={t.ceilingHeight}`)
	end
	if t.doorOffset then
		table.insert(parts, `d={t.doorOffset}`)
	end
	if t.windows then
		table.insert(parts, "W")
		for _, w in t.windows :: { WallSlot } do
			table.insert(parts, `{w.wallIndex},{w.offset},{w.width},{w.height},{w.sill or 0}`)
		end
	end
	return table.concat(parts, ";")
end

local cache: { [string]: { geo: Geometry?, reason: string?, template: TemplateDef } } = {}
local cacheSize = 0
local CACHE_MAX = 64

--- Memoised build keyed by template id, size and tweak contents. Never mutate
--- the returned geometry.
function Geometry.cached(
	template: TemplateDef,
	size: string,
	tweaks: LayoutTweaks?,
	limits: Limits?
): (Geometry?, string?)
	local key = `{template.id}|{size}|{tweakKey(tweaks)}`
	local hit = cache[key]
	if hit and hit.template == template then
		return hit.geo, hit.reason
	end
	local geo, reason = Geometry.build(template, size, tweaks, limits)
	if cacheSize >= CACHE_MAX then
		table.clear(cache)
		cacheSize = 0
	end
	cache[key] = { geo = geo, reason = reason, template = template }
	cacheSize += 1
	return geo, reason
end

function Geometry.validateTweaks(
	template: TemplateDef,
	size: string,
	tweaks: LayoutTweaks,
	limits: Limits?
): (boolean, string?)
	local geo, reason = Geometry.build(template, size, tweaks, limits)
	return geo ~= nil, reason
end

return Geometry
