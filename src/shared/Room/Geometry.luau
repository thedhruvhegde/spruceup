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
	  vault = { axis = "x" | "z", rise = <grid>, shape = "barrel" | "gable" }
	      ("vaulted" ceilings: the vault RUNS along `axis`; across it the ceiling
	      rises from the ceiling height at the bounds to +rise at the middle.)
	  dome = { rise = <grid> }   ("dome" ceilings: spring line at the ceiling
	      height on every wall, apex +rise at the bounds centre. The profile uses
	      the polygon gauge s(p) = max_i n_i.(p - c) / d_i, h = H + rise*sqrt(1 - s^2),
	      so it meets every wall exactly at H. The polygon must be star-shaped
	      around the bounds centre.) Without `dome`, a dome ceiling is flat (wave 1).
	  halfWall = <grid>          walls are capped at this height (rooftop, gazebo)
	  tallWalls = { {wall, height} }   walls exempt from halfWall (decorative full-height
	                             back wall; lets an open-air room host wall canvases)
	  openAir = true             no ceiling at all; the ceiling height is the sky
	                             limit for tall items; ceiling items are rejected
	  glassWalls = "all" | { wallIndex }   glass walls (rendered transparent; no wall items)
	  glassCeiling = true        glass ceiling (rendering only)
	  mezzanine.stairs = { rect = {x, z, w, d}, ascend = "+x" | "-x" | "+z" | "-z" }
	  platforms = { { polygon, height, stairs = { rect, ascend }? } }
	      solid raised floors (split level, decks). Cells under a platform are not
	      ground cells; items stand on the platform at y = height.
	All ceiling profiles are concave, so the minimum ceiling height over any
	rectangle is reached at one of its corners (Validate relies on this).

	  skylights = { {x, z, w, d} }   (wave 3) ceiling slots for skylights, base
	      grid units scaled like the polygon (or {x, z, width, depth, finish?});
	      omitted = none (opt-in per template). Only flat, slanted and vaulted ceilings get
	      ceiling slots (none for dome or open-air rooms); a slot must lie
	      inside the floor and not over a mezzanine.

	Window slots (wave 3): Geometry.windowSlots(geo) -> { {index, kind, wallIndex?, opening?, ceiling?} }
	  wall windows wall by wall in offset order, then geo.ceilingSlots
	  ({rect, cx, cz, height, normal}). RoomState.windows[index] finishes them.

	Levels (floor placement cell.y):
	  Geometry.levelCells(geo, y) -> { [cellKey]: true }?    nil = no such level
	  Geometry.cellOnLevel(geo, y, x, z) -> boolean
	  geo.levels = { { height, kind = "ground" | "mezzanine" | "platform", cells } }
	  geo.stairs = { { rect, ascend, from, to } }  every flight (mezzanine and platforms)
	  Geometry.supportHeightAt(geo, x, z) -> number   top of the solid floor under a cell
	  Geometry.structureSolids(geo) -> { { cells, y0, y1 } }  platforms, mezzanine slab, stairs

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
	finish: Types.WindowFinish?, -- wave 3: template default window finish
}

-- Decor's skylight shape (Decor/Windows.slots reads geo.skylights).
export type Skylight = {
	x: number,
	z: number,
	width: number,
	depth: number,
	height: number,
	finish: Types.WindowFinish?,
	normal: { x: number, y: number, z: number },
}

export type Wall = {
	index: number,
	glass: boolean,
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

export type Stairs = { rect: Rect, ascend: string, from: number, to: number }

export type Mezzanine = {
	polygon: { Point },
	height: number, -- top surface, grid units above the floor
	thickness: number,
	cells: { [number]: boolean },
	stairs: Stairs?,
}

export type Platform = {
	polygon: { Point },
	height: number,
	cells: { [number]: boolean },
	stairs: Stairs?,
}

export type Level = { height: number, kind: string, cells: { [number]: boolean } }

-- Wave 3 skylight slot: a rect on the ceiling (grid units) with the ceiling
-- height at its centre and the ceiling's downward-facing surface normal there
-- (studs-agnostic: {x, y, z} unit vector, y < 0 for a ceiling).
export type CeilingSlot = {
	finish: Types.WindowFinish?,
	rect: Rect,
	cx: number,
	cz: number,
	height: number,
	normal: { x: number, y: number, z: number },
}

-- One entry per window slot, in the order RoomState.windows is keyed by.
export type WindowSlot = {
	index: number,
	kind: "wall" | "ceiling",
	wallIndex: number?,
	opening: Opening?,
	ceiling: CeilingSlot?,
}

export type Vault = { axis: "x" | "z", rise: number, shape: string, min: number, max: number }

export type Dome = { rise: number, cx: number, cz: number, edges: { { number } } } -- {nx, nz, d}

export type Geometry = {
	templateId: string,
	size: string,
	scale: number,
	polygon: { Point },
	walls: { Wall },
	ceiling: CeilingType,
	ceilingHeight: number,
	slant: Slant?,
	vault: Vault?,
	dome: Dome?,
	openAir: boolean,
	halfWall: number?,
	tallWalls: { [number]: number }, -- wallIndex -> height exempt from the half-wall cap
	glassCeiling: boolean,
	mezzanine: Mezzanine?,
	platforms: { Platform },
	levels: { Level },
	levelIndex: { [number]: { [number]: boolean } },
	stairs: { Stairs },
	ceilingSlots: { CeilingSlot },
	skylights: { Skylight }, -- the same slots in Decor's {x, z, width, depth, height, finish} shape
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

local function vaultAt(v: Vault, x: number, z: number): number
	local c = if v.axis == "x" then z else x
	local t = 2 * (c - v.min) / math.max(v.max - v.min, EPS) - 1
	t = math.clamp(t, -1, 1)
	local f = if v.shape == "gable" then 1 - math.abs(t) else math.sqrt(math.max(0, 1 - t * t))
	return v.rise * f
end

--- Polygon gauge around the dome centre (1 on the walls, 0 at the centre).
function Geometry.domeGauge(d: Dome, x: number, z: number): number
	local s = 0
	for _, e in d.edges do
		s = math.max(s, (e[1] * (x - d.cx) + e[2] * (z - d.cz)) / e[3])
	end
	return s
end

local function domeAt(d: Dome, x: number, z: number): number
	local s = math.clamp(Geometry.domeGauge(d, x, z), 0, 1)
	return d.rise * math.sqrt(math.max(0, 1 - s * s))
end

local function profileAt(h: number, slant: Slant?, vault: Vault?, dome: Dome?, x: number, z: number): number
	if vault then
		return h + vaultAt(vault, x, z)
	elseif dome then
		return h + domeAt(dome, x, z)
	end
	return heightAt(h, slant, x, z)
end

function Geometry.ceilingHeightAt(geo: Geometry, x: number, z: number): number
	return profileAt(geo.ceilingHeight, geo.slant, geo.vault, geo.dome, x, z)
end

function Geometry.wallPoint(wall: Wall, along: number): Point
	return { x = wall.a.x + wall.dir.x * along, z = wall.a.z + wall.dir.z * along }
end

local function wallTop(
	h: number,
	slant: Slant?,
	vault: Vault?,
	dome: Dome?,
	half: number?,
	x: number,
	z: number
): number
	local top = if dome then h else profileAt(h, slant, vault, nil, x, z)
	if half then
		top = math.min(top, half)
	end
	return top
end

--- Height of the physical wall at `along` (the ceiling line, capped by half walls;
--- the dome's spring line).
function Geometry.wallHeightAt(geo: Geometry, wall: Wall, along: number): number
	local p = Geometry.wallPoint(wall, along)
	local tall = geo.tallWalls[wall.index]
	return wallTop(geo.ceilingHeight, geo.slant, geo.vault, geo.dome, tall or geo.halfWall, p.x, p.z)
end

--- True when the wall's top is not a straight line (vault gable ends, chamfers under vaults).
function Geometry.wallCurved(geo: Geometry, wall: Wall): boolean
	if geo.vault == nil or geo.halfWall ~= nil then
		return false
	end
	local v = geo.vault :: Vault
	if v.shape == "gable" then
		-- piecewise linear: curved only if the ridge crosses the wall
		local c0 = if v.axis == "x" then wall.a.z else wall.a.x
		local c1 = if v.axis == "x" then wall.b.z else wall.b.x
		local mid = (v.min + v.max) / 2
		return (c0 - mid) * (c1 - mid) < 0
	end
	local c0 = if v.axis == "x" then wall.a.z else wall.a.x
	local c1 = if v.axis == "x" then wall.b.z else wall.b.x
	return math.abs(c0 - c1) > EPS
end

--- Every window slot in RoomState.windows order: wall windows wall by wall
--- (by offset along the wall), then skylight (ceiling) slots. Doors are not slots.
function Geometry.windowSlots(geo: Geometry): { WindowSlot }
	local out: { WindowSlot } = {}
	for _, w in geo.walls do
		for _, o in w.openings do
			if o.kind == "window" then
				table.insert(
					out,
					{ index = #out + 1, kind = "wall" :: "wall", wallIndex = w.index, opening = o }
				)
			end
		end
	end
	for _, c in geo.ceilingSlots do
		table.insert(out, { index = #out + 1, kind = "ceiling" :: "ceiling", ceiling = c })
	end
	return out
end

function Geometry.levelCells(geo: Geometry, y: number): { [number]: boolean }?
	return geo.levelIndex[y]
end

function Geometry.cellOnLevel(geo: Geometry, y: number, x: number, z: number): boolean
	local set = geo.levelIndex[y]
	return set ~= nil and set[Grid.key(x, z)] == true
end

function Geometry.cellInPlatform(geo: Geometry, x: number, z: number): Platform?
	local k = Grid.key(x, z)
	for _, p in geo.platforms do
		if p.cells[k] then
			return p
		end
	end
	return nil
end

--- Top of the solid floor under a cell (platform height, else 0). A mezzanine
--- is not solid underneath.
function Geometry.supportHeightAt(geo: Geometry, x: number, z: number): number
	local p = Geometry.cellInPlatform(geo, x, z)
	return if p then p.height else 0
end

export type Solid = { cells: { [number]: boolean }, y0: number, y1: number }

--- Solid structure volumes items must not intersect (wall items, ceiling items).
function Geometry.structureSolids(geo: Geometry): { Solid }
	local out: { Solid } = {}
	for _, p in geo.platforms do
		table.insert(out, { cells = p.cells, y0 = 0, y1 = p.height })
	end
	local m = geo.mezzanine
	if m then
		table.insert(out, { cells = m.cells, y0 = m.height - m.thickness, y1 = m.height })
	end
	for _, st in geo.stairs do
		local set: { [number]: boolean } = {}
		for _, k in Grid.rectCells(st.rect) do
			set[k] = true
		end
		table.insert(out, { cells = set, y0 = st.from, y1 = st.to })
	end
	return out
end

function Geometry.cellInside(geo: Geometry, x: number, z: number): boolean
	return geo.cells[Grid.key(x, z)] == true
end

function Geometry.cellInMezzanine(geo: Geometry, x: number, z: number): boolean
	local m = geo.mezzanine
	return m ~= nil and m.cells[Grid.key(x, z)] == true
end

function Geometry.cellInStairs(geo: Geometry, x: number, z: number): boolean
	for _, st in geo.stairs do
		local r = st.rect
		if x >= r.x and x < r.x + r.w and z >= r.z and z < r.z + r.d then
			return true
		end
	end
	return false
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
--- opening_overlap, mezzanine_outside, stairs_outside, platform_outside, platform_overlap.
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
	local raw: any = template
	local vault: Vault? = nil
	local dome: Dome? = nil
	if template.ceiling == "vaulted" and type(raw.vault) == "table" then
		local v = raw.vault
		if (v.axis ~= "x" and v.axis ~= "z") or type(v.rise) ~= "number" or v.rise <= 0 then
			return nil, "bad_template"
		end
		local axis: "x" | "z" = v.axis
		vault = {
			axis = axis,
			rise = v.rise,
			shape = if v.shape == "gable" then "gable" else "barrel",
			min = if axis == "x" then minZ else minX,
			max = if axis == "x" then maxZ else maxX,
		}
	elseif template.ceiling == "dome" and type(raw.dome) == "table" then
		local rise = raw.dome.rise
		if type(rise) ~= "number" or rise <= 0 then
			return nil, "bad_template"
		end
		local cx, cz = (minX + maxX) / 2, (minZ + maxZ) / 2
		local edges: { { number } } = {}
		local np = #poly
		for i = 1, np do
			local a, b = poly[i], poly[(i % np) + 1]
			local _, inward = wallFrame(a, b)
			local nx, nz = -inward.x, -inward.z
			local d = nx * (a.x - cx) + nz * (a.z - cz)
			if d <= EPS then
				return nil, "bad_template" -- not star-shaped around the centre
			end
			table.insert(edges, { nx, nz, d })
		end
		dome = { rise = rise, cx = cx, cz = cz, edges = edges }
	end
	local openAir = raw.openAir == true
	local halfWall: number? = if type(raw.halfWall) == "number" then raw.halfWall else nil
	if halfWall ~= nil and (halfWall <= 0 or halfWall > ceilingHeight) then
		return nil, "bad_template"
	end
	local glassSet: { [number]: boolean } = {}
	if raw.glassWalls == "all" then
		for i = 1, n do
			glassSet[i] = true
		end
	elseif type(raw.glassWalls) == "table" then
		for _, i in raw.glassWalls do
			glassSet[i] = true
		end
	end
	-- tallWalls = { {wall, height} }: walls exempt from the half-wall cap (a
	-- decorative full-height back wall on an open-air terrace)
	local tallWalls: { [number]: number } = {}
	if type(raw.tallWalls) == "table" then
		for _, tw2 in raw.tallWalls do
			local wi, h = tw2 and tw2.wall, tw2 and tw2.height
			if
				type(wi) ~= "number"
				or wi < 1
				or wi > n
				or type(h) ~= "number"
				or h <= 0
				or h > ceilingHeight
			then
				return nil, "bad_template"
			end
			tallWalls[wi] = h
		end
	end
	local curWall = 0
	local function topAt(x: number, z: number): number
		return wallTop(ceilingHeight, slant, vault, dome, tallWalls[curWall] or halfWall, x, z)
	end

	-- 4. walls
	local walls: { Wall } = {}
	for i = 1, n do
		curWall = i
		local a, b = poly[i], poly[(i % n) + 1]
		local dir, inward, l = wallFrame(a, b)
		if l < minWall - EPS then
			return nil, "wall_too_short"
		end
		walls[i] = {
			index = i,
			glass = glassSet[i] == true,
			a = a,
			b = b,
			length = l,
			dir = dir,
			normal = inward,
			outward = { x = -inward.x, z = -inward.z },
			height = topAt(a.x, a.z),
			heightEnd = topAt(b.x, b.z),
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
		local height = slot.height
		local p0 = Geometry.wallPoint(wall, offset)
		local p1 = Geometry.wallPoint(wall, offset + slot.width)
		curWall = wi
		local h0 = topAt(p0.x, p0.z)
		local h1 = topAt(p1.x, p1.z)
		if halfWall ~= nil and tallWalls[wi] == nil and slot.kind == "door" then
			-- a door in a half wall is a gap through the full wall height
			height = math.min(height, math.min(h0, h1))
		elseif sill + height > math.min(h0, h1) - margin + EPS then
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
			height = height,
			sill = sill,
			finish = if type(slot.finish) == "table" then table.clone(slot.finish :: any) else nil,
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

	-- 7. mezzanine and platforms (vertices lying on a moved wall follow it)
	local function follow(rawPoly: { { number } }): { Point }
		local out = toPoints(rawPoly, scale)
		for _, v in out do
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
		return out
	end
	local headroom = limit(limits, "mezzanineHeadroomGrid", 16)
	local claimed: { [number]: boolean } = {} -- cells used by raised levels or stairs
	local allStairs: { Stairs } = {}
	local function stairsOf(rawSt: any, to: number, own: { [number]: boolean }): (Stairs?, string?)
		if type(rawSt) ~= "table" or type(rawSt.rect) ~= "table" then
			return nil, nil
		end
		local r = rawSt.rect
		local rect = {
			x = round(r[1] * scale),
			z = round(r[2] * scale),
			w = math.max(1, round(r[3] * scale)),
			d = math.max(1, round(r[4] * scale)),
		}
		local ascend = tostring(rawSt.ascend or "+z")
		if ascend ~= "+x" and ascend ~= "-x" and ascend ~= "+z" and ascend ~= "-z" then
			return nil, "bad_template"
		end
		for _, k in Grid.rectCells(rect) do
			if not cells[k] or own[k] or claimed[k] then
				return nil, "stairs_outside"
			end
		end
		return { rect = rect, ascend = ascend, from = 0, to = to }, nil
	end

	local mezz: Mezzanine? = nil
	if template.mezzanine then
		local rawM: any = template.mezzanine
		local mpoly = follow(rawM.polygon)
		if signedArea2(mpoly) <= 0 or not isSimple(mpoly) then
			return nil, "bad_template"
		end
		local mcells = Grid.rasterizePolygon(mpoly)
		for k in mcells do
			if not cells[k] then
				return nil, "mezzanine_outside"
			end
		end
		if ceilingHeight - rawM.height < headroom then
			return nil, "ceiling_limit"
		end
		local stairs, stErr = stairsOf(rawM.stairs, rawM.height, mcells)
		if stErr then
			return nil, stErr
		end
		mezz = {
			polygon = mpoly,
			height = rawM.height,
			thickness = limit(limits, "mezzanineThicknessGrid", 1),
			cells = mcells,
			stairs = stairs,
		}
		if stairs then
			table.insert(allStairs, stairs)
			for _, k in Grid.rectCells(stairs.rect) do
				claimed[k] = true
			end
		end
	end

	local platforms: { Platform } = {}
	if type(raw.platforms) == "table" then
		for _, rp in raw.platforms do
			if type(rp) ~= "table" or type(rp.polygon) ~= "table" or type(rp.height) ~= "number" then
				return nil, "bad_template"
			end
			if rp.height <= 0 or rp.height % 1 ~= 0 or ceilingHeight - rp.height < headroom then
				return nil, "ceiling_limit"
			end
			local ppoly = follow(rp.polygon)
			if signedArea2(ppoly) <= 0 or not isSimple(ppoly) then
				return nil, "bad_template"
			end
			local pcells = Grid.rasterizePolygon(ppoly)
			for k in pcells do
				if not cells[k] then
					return nil, "platform_outside"
				end
				if claimed[k] or (mezz and (mezz :: Mezzanine).cells[k]) then
					return nil, "platform_overlap"
				end
			end
			local stairs, stErr = stairsOf(rp.stairs, rp.height, pcells)
			if stErr then
				return nil, stErr
			end
			for k in pcells do
				claimed[k] = true
			end
			if stairs then
				table.insert(allStairs, stairs)
				for _, k in Grid.rectCells(stairs.rect) do
					claimed[k] = true
				end
			end
			table.insert(platforms, { polygon = ppoly, height = rp.height, cells = pcells, stairs = stairs })
		end
	end

	-- 8. levels
	local ground: { [number]: boolean } = {}
	for k in cells do
		if not claimed[k] then
			ground[k] = true
		end
	end
	local levels: { Level } = { { height = 0, kind = "ground", cells = ground } }
	if mezz then
		table.insert(levels, { height = mezz.height, kind = "mezzanine", cells = mezz.cells })
	end
	for _, p in platforms do
		table.insert(levels, { height = p.height, kind = "platform", cells = p.cells })
	end
	local levelIndex: { [number]: { [number]: boolean } } = {}
	for _, l in levels do
		local set = levelIndex[l.height]
		if set == nil then
			levelIndex[l.height] = l.cells
		else
			local merged = table.clone(set)
			for k in l.cells do
				merged[k] = true
			end
			levelIndex[l.height] = merged
		end
	end
	local _ = windowCount

	-- 9. skylight slots (flat, slanted and vaulted ceilings only)
	local ceilingSlots: { CeilingSlot } = {}
	if not openAir and dome == nil and template.ceiling ~= "dome" then
		local rects: { Rect } = {}
		local finishes: { [number]: any } = {}
		if type(raw.skylights) == "table" then
			for _, r in raw.skylights do
				-- {x, z, w, d} or { x, z, width, depth, finish? }
				local x = if type(r) == "table" then (r.x or r[1]) else nil
				local z = if type(r) == "table" then (r.z or r[2]) else nil
				local w = if type(r) == "table" then (r.width or r[3]) else nil
				local d = if type(r) == "table" then (r.depth or r[4]) else nil
				if
					type(x) == "number"
					and type(z) == "number"
					and type(w) == "number"
					and type(d) == "number"
				then
					table.insert(rects, {
						x = round(x * scale),
						z = round(z * scale),
						w = math.max(2, round(w * scale)),
						d = math.max(2, round(d * scale)),
					})
					if type(r.finish) == "table" then
						finishes[#rects] = table.clone(r.finish)
					end
				end
			end
		end
		local mzCells = if mezz then (mezz :: Mezzanine).cells else {}
		for ri, r in rects do
			local ok = r.w > 0 and r.d > 0
			for _, k in Grid.rectCells(r) do
				if not cells[k] or mzCells[k] then
					ok = false -- outside the room, or above the mezzanine (no clear shaft)
					break
				end
			end
			if ok then
				local cxr, czr = r.x + r.w / 2, r.z + r.d / 2
				local function h(x: number, z: number): number
					return profileAt(ceilingHeight, slant, vault, dome, x, z)
				end
				local e = 0.5
				local gx = (h(cxr + e, czr) - h(cxr - e, czr)) / (2 * e)
				local gz = (h(cxr, czr + e) - h(cxr, czr - e)) / (2 * e)
				local gradLen = math.sqrt(gx * gx + 1 + gz * gz)
				table.insert(ceilingSlots, {
					finish = finishes[ri],
					rect = r,
					cx = cxr,
					cz = czr,
					height = h(cxr, czr),
					normal = { x = gx / gradLen, y = -1 / gradLen, z = gz / gradLen },
				})
			end
		end
	end

	local skylights: { Skylight } = {}
	for _, c in ceilingSlots do
		table.insert(skylights, {
			x = c.rect.x,
			z = c.rect.z,
			width = c.rect.w,
			depth = c.rect.d,
			height = c.height,
			finish = c.finish,
			normal = c.normal,
		})
	end

	return {
		ceilingSlots = ceilingSlots,
		skylights = skylights,
		templateId = template.id,
		size = size,
		scale = scale,
		polygon = poly,
		walls = walls,
		ceiling = template.ceiling,
		ceilingHeight = ceilingHeight,
		slant = slant,
		vault = vault,
		dome = dome,
		openAir = openAir,
		halfWall = halfWall,
		tallWalls = tallWalls,
		glassCeiling = raw.glassCeiling == true,
		mezzanine = mezz,
		platforms = platforms,
		levels = levels,
		levelIndex = levelIndex,
		stairs = allStairs,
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
