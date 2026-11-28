--!strict
--[[
	Decor/Walls — pure wall/floor geometry used by Decor (canvas placement,
	pipe anchoring bounds, wall panel layout, floor strips).

	All values are GRID UNITS (1 = limits.gridUnitStuds) unless noted.
	A room's floor polygon lives in the XZ plane; y is up.

	WallSpan "along" coordinate: measured from the wall's LEFT end as seen from
	inside the room (looking at the wall). `a` is that left end, `b` the right
	end; `flipped` is true when that order is the reverse of the template's
	vertex order (template slot offsets are converted accordingly).

	Room & Placement owns the authoritative Room/Geometry; until it exposes the
	same shape, Decor derives spans from the TemplateDef with
	Walls.fromTemplate(template, size, tweaks).

	API
	  Walls.fromTemplate(template, size, tweaks) -> Geometry   (fallback)
	  Walls.fromRoomGeometry(roomGeo) -> Geometry             (preferred: Room/Geometry.build output)
	  Walls.resolve(room, geometry?, templates, limits) -> Geometry?
	  Walls.pointInPolygon(poly, x, z) -> boolean
	  Walls.distanceToSegment(px, pz, ax, az, bx, bz) -> number
	  Walls.scanSpans(poly, z) -> { {x0, x1} }   inside-intervals at height z
	  Walls.panelRects(length, height, openings) -> { Rect2 }  wall minus openings
	  Walls.canvasRect(origin, scale, canvasSize, gridUnit) -> Rect2
	  Walls.rectFits(wall, rect, minUp) -> boolean
	  Walls.fitCanvas(wall, scales, canvasSize, gridUnit, cfg, avoid?) -> (origin?, scale?)
]]

-- offset: template-direction offset (Room/Geometry order, used for window slot
-- numbering); finish: the template's WindowFinish, if any (wave 3).
export type Opening = {
	along: number,
	width: number,
	sill: number,
	height: number,
	kind: string,
	offset: number?,
	finish: any?,
}
-- Ceiling window slot (Rooms adds these to Room/Geometry as geo.skylights):
-- rect min corner (x, z), size (width along x, depth along z), ceiling height, grid units.
export type Skylight = { x: number, z: number, width: number, depth: number, height: number, finish: any? }
export type WallSpan = {
	index: number,
	a: { number }, -- {x, z} left end (seen from inside)
	b: { number }, -- {x, z} right end
	length: number,
	height: number,
	normal: { number }, -- {nx, nz} unit, pointing into the room
	flipped: boolean,
	openings: { Opening },
}
export type Geometry = {
	polygon: { { number } },
	height: number,
	walls: { WallSpan },
	skylights: { Skylight }?,
}
export type Rect2 = { x0: number, y0: number, x1: number, y1: number }
export type FitCfg = { defaultUpFraction: number, minUpGrid: number, fitStepGrid: number }

local Walls = {}

function Walls.pointInPolygon(poly: { { number } }, x: number, z: number): boolean
	local inside = false
	local n = #poly
	local j = n
	for i = 1, n do
		local xi, zi = poly[i][1], poly[i][2]
		local xj, zj = poly[j][1], poly[j][2]
		if (zi > z) ~= (zj > z) then
			local xCross = xi + (z - zi) * (xj - xi) / (zj - zi)
			if x < xCross then
				inside = not inside
			end
		end
		j = i
	end
	return inside
end

function Walls.distanceToSegment(
	px: number,
	pz: number,
	ax: number,
	az: number,
	bx: number,
	bz: number
): number
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local t = 0
	if len2 > 0 then
		t = math.clamp(((px - ax) * dx + (pz - az) * dz) / len2, 0, 1)
	end
	local cx, cz = ax + dx * t, az + dz * t
	return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
end

-- Sorted inside-intervals of the polygon along the horizontal line at z.
function Walls.scanSpans(poly: { { number } }, z: number): { { number } }
	local xs: { number } = {}
	local n = #poly
	local j = n
	for i = 1, n do
		local xi, zi = poly[i][1], poly[i][2]
		local xj, zj = poly[j][1], poly[j][2]
		if (zi > z) ~= (zj > z) then
			table.insert(xs, xi + (z - zi) * (xj - xi) / (zj - zi))
		end
		j = i
	end
	table.sort(xs)
	local out: { { number } } = {}
	for k = 1, #xs - 1, 2 do
		if xs[k + 1] > xs[k] then
			table.insert(out, { xs[k], xs[k + 1] })
		end
	end
	return out
end

local function scaledPolygon(template: any, size: string): { { number } }
	local k = (template.sizes and template.sizes[size]) or 1
	local out: { { number } } = {}
	for _, v in template.floorPolygon do
		table.insert(out, { math.floor(v[1] * k + 0.5), math.floor(v[2] * k + 0.5) })
	end
	return out
end

function Walls.fromTemplate(template: any, size: string, tweaks: any?): Geometry
	local k = (template.sizes and template.sizes[size]) or 1
	local poly = scaledPolygon(template, size)
	local tw = tweaks or {}
	local height = tw.ceilingHeight or template.wallHeight
	-- slots: template doors (+doorOffset tweak), template windows unless tweaks.windows replaces them
	local slots: { any } = {}
	for _, s in template.slots or {} do
		if s.kind == "door" then
			local d = table.clone(s)
			local centre = (s.offset + s.width / 2) * k
			d.offset = if tw.doorOffset ~= nil then tw.doorOffset else math.floor(centre - s.width / 2 + 0.5)
			table.insert(slots, d)
		elseif tw.windows == nil then
			local w = table.clone(s)
			w.offset = math.floor((s.offset + s.width / 2) * k - s.width / 2 + 0.5)
			table.insert(slots, w)
		end
	end
	for _, s in tw.windows or {} do
		table.insert(slots, s)
	end

	local walls: { WallSpan } = {}
	local n = #poly
	for i = 1, n do
		local p, q = poly[i], poly[i % n + 1]
		local dx, dz = q[1] - p[1], q[2] - p[2]
		local len = math.sqrt(dx * dx + dz * dz)
		if len > 0 then
			local ux, uz = dx / len, dz / len
			-- inward normal: whichever perpendicular points inside the polygon
			local nx, nz = -uz, ux
			local mx, mz = (p[1] + q[1]) / 2, (p[2] + q[2]) / 2
			if not Walls.pointInPolygon(poly, mx + nx * 0.01, mz + nz * 0.01) then
				nx, nz = -nx, -nz
			end
			-- viewer-right when facing the wall from inside = (nz, -nx)
			local flipped = (ux * nz + uz * -nx) < 0
			local a, b = p, q
			if flipped then
				a, b = q, p
			end
			local openings: { Opening } = {}
			for _, s in slots do
				if s.wallIndex == i then
					local along = if flipped then len - s.offset - s.width else s.offset
					table.insert(openings, {
						along = along,
						width = s.width,
						sill = s.sill or 0,
						height = s.height,
						kind = s.kind,
						offset = s.offset,
						finish = s.finish,
					})
				end
			end
			table.insert(walls, {
				index = i,
				a = { a[1], a[2] },
				b = { b[1], b[2] },
				length = len,
				height = height,
				normal = { nx, nz },
				flipped = flipped,
				openings = openings,
			})
		end
	end
	return { polygon = poly, height = height, walls = walls }
end

-- Adapter for Room/Geometry output (Points are {x=, z=}; wall a -> b is the
-- template vertex order; openings measured from a; slanted walls carry
-- height/heightEnd). Returns the Decor Geometry shape.
function Walls.fromRoomGeometry(geo: any): Geometry
	local poly: { { number } } = {}
	for _, p in geo.polygon do
		table.insert(poly, { p.x, p.z })
	end
	local walls: { WallSpan } = {}
	for _, w in geo.walls do
		local nx, nz = w.normal.x, w.normal.z
		local ux, uz = w.b.x - w.a.x, w.b.z - w.a.z
		local flipped = (ux * nz + uz * -nx) < 0
		local a, b = { w.a.x, w.a.z }, { w.b.x, w.b.z }
		if flipped then
			a, b = b, a
		end
		local openings: { Opening } = {}
		for _, o in w.openings or {} do
			table.insert(openings, {
				along = if flipped then w.length - o.offset - o.width else o.offset,
				width = o.width,
				sill = o.sill or 0,
				height = o.height,
				kind = o.kind,
				offset = o.offset,
				finish = o.finish,
			})
		end
		table.insert(walls, {
			index = w.index,
			a = a,
			b = b,
			length = w.length,
			height = math.min(w.height, w.heightEnd or w.height),
			normal = { nx, nz },
			flipped = flipped,
			openings = openings,
		})
	end
	local skylights: { Skylight }? = nil
	local src = geo.skylights or geo.ceilingSlots
	if type(src) == "table" then
		local list: { Skylight } = {}
		for _, k in src do
			table.insert(list, {
				x = k.x,
				z = k.z,
				width = k.width,
				depth = k.depth,
				height = k.height or geo.ceilingHeight or 0,
				finish = k.finish,
			})
		end
		skylights = list
	end
	return { polygon = poly, height = geo.ceilingHeight or 0, walls = walls, skylights = skylights }
end

-- Best available Decor Geometry for a room:
--   1. `geometry` already in Decor shape, or Room/Geometry shape (converted);
--   2. Room/Geometry.build(template, size, tweaks, limits) when that module loads;
--   3. Walls.fromTemplate fallback.
function Walls.resolve(room: any, geometry: any, templates: { [string]: any }, limits: any): Geometry?
	if type(geometry) == "table" and type(geometry.walls) == "table" and geometry.walls[1] then
		local n = geometry.walls[1].normal
		if type(n) == "table" and n[1] ~= nil then
			return geometry
		elseif type(n) == "table" and n.x ~= nil then
			return Walls.fromRoomGeometry(geometry)
		end
	end
	local template = templates[room.templateId]
	if template == nil then
		return nil
	end
	local ok, RoomGeometry = pcall(require, "../Room/Geometry")
	if ok and type(RoomGeometry) == "table" and type((RoomGeometry :: any).cached) == "function" then
		local built, geo = pcall((RoomGeometry :: any).cached, template, room.size, room.tweaks, limits)
		if built and geo then
			return Walls.fromRoomGeometry(geo)
		end
	end
	return Walls.fromTemplate(template, room.size, room.tweaks)
end

local function overlaps(r: Rect2, s: Rect2): boolean
	return r.x0 < s.x1 and s.x0 < r.x1 and r.y0 < s.y1 and s.y0 < r.y1
end

function Walls.openingRect(o: Opening): Rect2
	return { x0 = o.along, y0 = o.sill, x1 = o.along + o.width, y1 = o.sill + o.height }
end

-- Rectangles covering [0,length]×[0,height] minus the openings (vertical slices).
function Walls.panelRects(length: number, height: number, openings: { Opening }): { Rect2 }
	local xs: { number } = { 0, length }
	for _, o in openings do
		table.insert(xs, math.clamp(o.along, 0, length))
		table.insert(xs, math.clamp(o.along + o.width, 0, length))
	end
	table.sort(xs)
	local out: { Rect2 } = {}
	for i = 1, #xs - 1 do
		local x0, x1 = xs[i], xs[i + 1]
		if x1 - x0 > 1e-6 then
			local mid = (x0 + x1) / 2
			local blocked: { { number } } = {}
			for _, o in openings do
				if mid > o.along and mid < o.along + o.width then
					table.insert(blocked, { math.max(0, o.sill), math.min(height, o.sill + o.height) })
				end
			end
			table.sort(blocked, function(p: { number }, q: { number }): boolean
				return p[1] < q[1]
			end)
			local y = 0
			for _, bl in blocked do
				if bl[1] > y then
					table.insert(out, { x0 = x0, y0 = y, x1 = x1, y1 = bl[1] })
				end
				y = math.max(y, bl[2])
			end
			if height > y then
				table.insert(out, { x0 = x0, y0 = y, x1 = x1, y1 = height })
			end
		end
	end
	-- merge horizontally adjacent slices with identical vertical extent
	local merged: { Rect2 } = {}
	for _, r in out do
		local joined = false
		for _, m in merged do
			if math.abs(m.x1 - r.x0) < 1e-6 and m.y0 == r.y0 and m.y1 == r.y1 then
				m.x1 = r.x1
				joined = true
				break
			end
		end
		if not joined then
			table.insert(merged, r)
		end
	end
	return merged
end

function Walls.canvasRect(origin: { number }, scale: number, canvasSize: number, gridUnit: number): Rect2
	local side = canvasSize * scale / gridUnit
	return { x0 = origin[1], y0 = origin[2], x1 = origin[1] + side, y1 = origin[2] + side }
end

function Walls.rectFits(wall: WallSpan, rect: Rect2, minUp: number, avoid: { Rect2 }?): boolean
	if rect.x0 < 0 or rect.y0 < minUp or rect.x1 > wall.length + 1e-6 or rect.y1 > wall.height + 1e-6 then
		return false
	end
	for _, o in wall.openings do
		if overlaps(rect, Walls.openingRect(o)) then
			return false
		end
	end
	for _, r in avoid or {} do
		if overlaps(rect, r) then
			return false
		end
	end
	return true
end

-- Largest scale first; prefer centred horizontally at defaultUpFraction of the
-- wall height, then scan outward in fitStepGrid steps (left/right, down/up).
function Walls.fitCanvas(
	wall: WallSpan,
	scales: { number },
	canvasSize: number,
	gridUnit: number,
	cfg: FitCfg,
	avoid: { Rect2 }?
): ({ number }?, number?)
	local sorted: { number } = table.clone(scales)
	table.sort(sorted, function(p: number, q: number): boolean
		return p > q
	end)
	for _, scale in sorted do
		local side = canvasSize * scale / gridUnit
		local cx = math.floor((wall.length - side) / 2)
		local cy = math.floor(wall.height * cfg.defaultUpFraction - side / 2)
		local step = math.max(1, cfg.fitStepGrid)
		local maxD = math.ceil(math.max(wall.length, wall.height) / step)
		for d = 0, maxD do
			for _, dy in { 0, -d, d } do
				for _, dx in { 0, -d, d } do
					local origin = { cx + dx * step, math.max(cfg.minUpGrid, cy + dy * step) }
					if
						Walls.rectFits(
							wall,
							Walls.canvasRect(origin, scale, canvasSize, gridUnit),
							cfg.minUpGrid,
							avoid
						)
					then
						return origin, scale
					end
				end
			end
		end
	end
	return nil, nil
end

return Walls
