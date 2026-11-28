--!strict
--[[
	Visuals/HubLayout — the procedural lobby plaza, plot surroundings and the
	tour stage as plain data (pure). The Hub service turns each Piece into an
	anchored Part; all placement decisions live here so they can be tested
	(instance budget, no overlaps, clear of the plots and the tour stage).

	  HubLayout.hub(cfg) -> Layout          cfg = visuals.hub; world positions
	  HubLayout.plot(bounds, cfg) -> Layout  bounds = room-local studs
	                                         { minX, maxX, minZ, maxZ }; cfg = visuals.hub.plots;
	                                         positions are relative to the plot origin
	  HubLayout.tourStage(cfg) -> Layout     cfg = visuals.hub.tourStage; relative to a stage origin
	  HubLayout.bounds(pieces) -> AABB       { min = {x,y,z}, max = {x,y,z} } (exact for yaw-only
	                                         boxes and vertical discs, conservative otherwise)
	  HubLayout.overlaps(a, b) -> boolean    AABB / zone overlap (2D zones or 3D AABBs)
	  HubLayout.facingYaw(dx, dz) -> deg     yaw that points a part's front (-Z) along (dx, dz)

	Piece = {
	  name, group: string,                   group = Folder under the hub model
	  shape: "Block" | "Ball" | "Cylinder" | "Wedge",
	  pos: {x,y,z}, size: {x,y,z},
	  rot: {x,y,z}?                          degrees, applied as CFrame.fromOrientation
	  look: {x,y,z}?                         CFrame.lookAt target (overrides rot)
	  color: hex, material: string, transparency: number?, collide: boolean?,
	  light: { kind: "Point"|"Spot"|"Surface", color, brightness, range, angle?, face? }?,
	  tag: string?, marker: string?, data: any?,
	}
	Markers the Hub service decorates: "spawn", "spray", "billboard", "gallery",
	"leaderboard", "portal", "sign", "shimmer".
	Layout = { pieces: {Piece}, zones: {Zone}, lights: number }
	Zone = { name, minX, maxX, minZ, maxZ } footprints on the ground (overlap tests)
]]

export type Vec = { number }
export type Piece = { [string]: any }
export type Zone = { name: string, minX: number, maxX: number, minZ: number, maxZ: number }
export type Layout = { pieces: { Piece }, zones: { Zone }, lights: number }

local HubLayout = {}

local rad = math.rad

-- Rotates a local (x, z) offset by yaw degrees, matching Roblox's Y rotation
-- (CFrame.fromOrientation(0, yaw, 0)): x' = x cos + z sin, z' = -x sin + z cos.
local function rotY(x: number, z: number, yaw: number): (number, number)
	local c, s = math.cos(rad(yaw)), math.sin(rad(yaw))
	return x * c + z * s, -x * s + z * c
end

-- Half extents of the AABB of a (2hx x 2hz) rectangle rotated by yaw.
local function rotatedHalf(hx: number, hz: number, yaw: number): (number, number)
	local c, s = math.abs(math.cos(rad(yaw))), math.abs(math.sin(rad(yaw)))
	return hx * c + hz * s, hx * s + hz * c
end

function HubLayout.facingYaw(dx: number, dz: number): number
	-- front = (-sin yaw, -cos yaw)
	return math.deg(math.atan2(-dx, -dz))
end

local function newLayout(): Layout
	return { pieces = {}, zones = {}, lights = 0 }
end

local function add(L: Layout, p: Piece): Piece
	p.shape = p.shape or "Block"
	p.material = p.material or "SmoothPlastic"
	table.insert(L.pieces, p)
	if p.light then
		L.lights += 1
	end
	return p
end

local function zone(L: Layout, name: string, x: number, z: number, hx: number, hz: number)
	table.insert(L.zones, { name = name, minX = x - hx, maxX = x + hx, minZ = z - hz, maxZ = z + hz })
end

-- A flat disc (vertical-axis cylinder) whose top sits at `top`.
local function disc(
	L: Layout,
	group: string,
	name: string,
	x: number,
	z: number,
	top: number,
	r: number,
	h: number,
	color: string,
	material: string?
): Piece
	return add(L, {
		group = group,
		name = name,
		shape = "Cylinder",
		pos = { x, top - h / 2, z },
		size = { h, r * 2, r * 2 },
		rot = { 0, 0, 90 },
		color = color,
		material = material,
	})
end

-- A vertical column from y0 to y1.
local function column(
	L: Layout,
	group: string,
	name: string,
	x: number,
	z: number,
	y0: number,
	y1: number,
	r: number,
	color: string,
	material: string?
): Piece
	return add(L, {
		group = group,
		name = name,
		shape = "Cylinder",
		pos = { x, (y0 + y1) / 2, z },
		size = { y1 - y0, r * 2, r * 2 },
		rot = { 0, 0, 90 },
		color = color,
		material = material,
	})
end

-- A block placed in a local frame (origin ox,oz, yaw) at local (lx, y, lz).
local function localBlock(
	L: Layout,
	group: string,
	name: string,
	ox: number,
	oz: number,
	yaw: number,
	lx: number,
	y: number,
	lz: number,
	size: Vec,
	color: string,
	material: string?,
	extra: Piece?
): Piece
	local wx, wz = rotY(lx, lz, yaw)
	local p: Piece = {
		group = group,
		name = name,
		pos = { ox + wx, y, oz + wz },
		size = size,
		rot = { 0, yaw, 0 },
		color = color,
		material = material,
	}
	if extra then
		for k, v in extra do
			p[k] = v
		end
	end
	return add(L, p)
end

local function ball(
	L: Layout,
	group: string,
	name: string,
	pos: Vec,
	d: number,
	color: string,
	extra: Piece?
): Piece
	local p: Piece =
		{ group = group, name = name, shape = "Ball", pos = pos, size = { d, d, d }, color = color }
	if extra then
		for k, v in extra do
			p[k] = v
		end
	end
	return add(L, p)
end

-- A thin rod between two points (oriented with lookAt; length along local Z).
local function rod(
	L: Layout,
	group: string,
	name: string,
	a: Vec,
	b: Vec,
	thick: number,
	color: string
): Piece?
	local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
	local len = math.sqrt(dx * dx + dy * dy + dz * dz)
	if len < 0.05 then
		return nil
	end
	return add(L, {
		group = group,
		name = name,
		pos = { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2 },
		size = { thick, thick, len },
		look = b,
		color = color,
		collide = false,
	})
end

local function insideZones(zones: { Zone }, x: number, z: number, pad: number): boolean
	for _, zn in zones do
		if x >= zn.minX - pad and x <= zn.maxX + pad and z >= zn.minZ - pad and z <= zn.maxZ + pad then
			return true
		end
	end
	return false
end

-- --------------------------------------------------------------- hub

local function buildStage(L: Layout, cfg: any, pal: any, O: Vec)
	local s = cfg.stage
	local x, z = O[1] + s.pos[1], O[3] + s.pos[3]
	local top = O[2] + 0.2
	for i, r in s.radii do
		top += s.tierHeight
		disc(
			L,
			"Stage",
			"Tier" .. i,
			x,
			z,
			top,
			r,
			s.tierHeight + 0.2,
			if i % 2 == 1 then pal.trim else pal.stone
		)
		disc(L, "Stage", "TierTrim" .. i, x, z, top - 0.25, r + 0.25, 0.35, pal.gold, "SmoothPlastic")
	end
	zone(L, "stage", x, z, s.radii[1], s.radii[1])
	-- spotlight rig: two posts, a crossbar, hanging spot heads aimed at the stage top
	local R = s.radii[1] + 3
	local H = s.rigHeight
	local bz = z - s.radii[1] * 0.5
	for side = -1, 1, 2 do
		add(L, {
			group = "Stage",
			name = "RigPost",
			pos = { x + side * R, O[2] + H / 2, bz },
			size = { 1.2, H, 1.2 },
			color = pal.metal,
			material = "Metal",
		})
		zone(L, "rigpost", x + side * R, bz, 0.8, 0.8)
	end
	add(L, {
		group = "Stage",
		name = "RigBar",
		pos = { x, O[2] + H, bz },
		size = { 2 * R + 1.2, 1.2, 1.2 },
		color = pal.metal,
		material = "Metal",
	})
	local target = { x, top, z + s.radii[#s.radii] * 0.5 }
	for i = 1, s.spotlights do
		local t = if s.spotlights == 1 then 0.5 else (i - 1) / (s.spotlights - 1)
		local hx = x - R * 0.75 + t * R * 1.5
		add(L, {
			group = "Stage",
			name = "Spot" .. i,
			pos = { hx, O[2] + H - 1.6, bz },
			size = { 1.4, 1.4, 2.2 },
			look = target,
			color = pal.metalDark,
			material = "Metal",
			light = {
				kind = "Spot",
				color = if i % 2 == 0 then pal.spotB else pal.spotA,
				brightness = s.spotBrightness,
				range = s.spotRange,
				angle = s.spotAngle,
				face = "Front",
			},
			tag = "SpruceHubLight",
		})
	end
	-- podium "1" block in the centre of the top tier
	add(L, {
		group = "Stage",
		name = "Pedestal",
		shape = "Cylinder",
		pos = { x, top + 0.6, z },
		size = { 1.2, 4, 4 },
		rot = { 0, 0, 90 },
		color = pal.gold,
		material = "SmoothPlastic",
	})
end

local function buildBillboard(L: Layout, cfg: any, pal: any, O: Vec)
	local b = cfg.billboard
	local x, y, z = O[1] + b.pos[1], O[2] + b.pos[2], O[3] + b.pos[3]
	local w, h = b.size[1], b.size[2]
	add(L, {
		group = "Billboard",
		name = "Frame",
		pos = { x, y, z },
		size = { w + 2, h + 2, 1.2 },
		rot = { 0, 180, 0 },
		color = pal.trim,
	})
	add(L, {
		group = "Billboard",
		name = "Screen",
		pos = { x, y, z + 0.7 },
		size = { w, h, 0.3 },
		rot = { 0, 180, 0 },
		color = pal.screen,
		marker = "billboard",
	})
	add(L, {
		group = "Billboard",
		name = "Crest",
		pos = { x, y + h / 2 + 1.5, z },
		size = { w + 4, 1, 2 },
		rot = { 0, 180, 0 },
		color = pal.accent,
	})
	add(L, {
		group = "Billboard",
		name = "Glow",
		pos = { x, y - h / 2 - 0.4, z + 0.8 },
		size = { w, 0.35, 0.35 },
		color = pal.accent,
		material = "Neon",
		collide = false,
	})
	local legH = y - h / 2 - 1 - O[2]
	for side = -1, 1, 2 do
		local lx = x + side * (w / 2 - 2)
		add(L, {
			group = "Billboard",
			name = "Leg",
			pos = { lx, O[2] + legH / 2, z },
			size = { 1.6, legH, 1.6 },
			color = pal.metal,
			material = "Metal",
		})
		zone(L, "billboardLeg", lx, z, 1, 1)
	end
end

local function buildWall(
	L: Layout,
	group: string,
	O: Vec,
	spec: any,
	pal: any,
	count: number,
	frameSize: Vec,
	marker: string,
	title: string
)
	local ox, oz, yaw = O[1] + spec.pos[1], O[3] + spec.pos[3], spec.facing
	local spacing = frameSize[1] + spec.gap
	local len = count * spacing + spec.gap
	local H = spec.height
	if spec.backing ~= false then
		localBlock(L, group, "Wall", ox, oz, yaw, 0, O[2] + H / 2, 0, { len, H, 1.4 }, pal.wall)
		localBlock(L, group, "Cap", ox, oz, yaw, 0, O[2] + H + 0.4, 0, { len + 1, 0.8, 2.2 }, pal.trim)
	end
	local hx, hz = rotatedHalf(len / 2, 1.5, yaw)
	zone(L, group, ox, oz, hx, hz)
	for i = 1, count do
		local lx = -len / 2 + spec.gap + spacing * (i - 0.5)
		local cy = O[2] + spec.frameY
		if spec.backing == false then
			-- free-standing board: two posts
			for side = -1, 1, 2 do
				localBlock(
					L,
					group,
					"Post",
					ox,
					oz,
					yaw,
					lx + side * (frameSize[1] / 2 - 0.5),
					O[2] + (cy - O[2]) / 2,
					0.6,
					{ 0.8, cy - O[2], 0.8 },
					pal.metal,
					"Metal"
				)
			end
		end
		localBlock(
			L,
			group,
			"Frame" .. i,
			ox,
			oz,
			yaw,
			lx,
			cy,
			-0.95,
			{ frameSize[1] + 1, frameSize[2] + 1, 0.5 },
			pal.gold
		)
		localBlock(
			L,
			group,
			"Panel" .. i,
			ox,
			oz,
			yaw,
			lx,
			cy,
			-1.25,
			{ frameSize[1], frameSize[2], 0.2 },
			pal.screen,
			nil,
			{ marker = marker, data = { index = i } }
		)
	end
	localBlock(
		L,
		group,
		"Title",
		ox,
		oz,
		yaw,
		0,
		O[2] + spec.titleY,
		-0.95,
		{ math.min(len * 0.6, 30), 2.8, 0.4 },
		pal.accent,
		nil,
		{ marker = "sign", data = { text = title } }
	)
end

local function buildPortal(L: Layout, cfg: any, p: any, pal: any, O: Vec)
	local x, z = O[1] + p.pos[1], O[3] + p.pos[3]
	local yaw = HubLayout.facingYaw(-p.pos[1], -p.pos[3]) -- face the plaza centre
	local w, H = cfg.portalSize[1], cfg.portalSize[2]
	local r = w / 2
	local y0 = O[2] + 0.3
	disc(L, "Portals", "Base", x, z, y0, r + 1.5, 0.4, pal.stoneDark)
	for side = -1, 1, 2 do
		localBlock(L, "Portals", "Pillar", x, z, yaw, side * r, y0 + H / 2, 0, { 1.6, H, 1.6 }, pal.trim)
	end
	local N = cfg.archSegments
	local prevX, prevY = -r, H
	for k = 1, N do
		local a = math.pi - math.pi * k / N
		local cx, cy = r * math.cos(a), H + r * math.sin(a)
		local mx, my = (prevX + cx) / 2, (prevY + cy) / 2
		local len = math.sqrt((cx - prevX) ^ 2 + (cy - prevY) ^ 2) + 0.35
		local roll = math.deg(math.atan2(cy - prevY, cx - prevX))
		local wx, wz = rotY(mx, 0, yaw)
		add(L, {
			group = "Portals",
			name = "Arch" .. k,
			pos = { x + wx, y0 + my, z + wz },
			size = { len, 1.1, 1.3 },
			rot = { 0, yaw, roll },
			color = p.color,
			material = "Neon",
		})
		prevX, prevY = cx, cy
	end
	local fieldH = H + r * 0.7
	localBlock(
		L,
		"Portals",
		"Field",
		x,
		z,
		yaw,
		0,
		y0 + fieldH / 2,
		0,
		{ w - 1.6, fieldH, 0.2 },
		p.color,
		"ForceField",
		{
			marker = "portal",
			collide = false,
			transparency = 0.15,
			data = { mode = p.mode, label = p.label, action = p.action },
			light = { kind = "Point", color = p.color, brightness = 1.4, range = 16 },
			tag = "SpruceHubLight",
		}
	)
	localBlock(
		L,
		"Portals",
		"Sign",
		x,
		z,
		yaw,
		0,
		y0 + H + r + 2.2,
		0,
		{ w, 2.6, 0.4 },
		pal.screen,
		nil,
		{ marker = "sign", data = { text = p.label, color = p.color } }
	)
	zone(L, "portal", x, z, r + 1.5, r + 1.5)
end

local function buildFountain(L: Layout, cfg: any, pal: any, O: Vec)
	local f = cfg.fountain
	local x, z, R = O[1] + f.pos[1], O[3] + f.pos[3], f.radius
	local g = O[2]
	disc(L, "Fountain", "Step", x, z, g + 0.6, R + 0.8, 0.6, pal.stoneDark)
	disc(L, "Fountain", "Basin", x, z, g + 2.2, R, 1.6, pal.stone)
	add(L, {
		group = "Fountain",
		name = "Water",
		shape = "Cylinder",
		pos = { x, g + 1.95, z },
		size = { 0.3, (R - 0.8) * 2, (R - 0.8) * 2 },
		rot = { 0, 0, 90 },
		color = pal.water,
		material = "Glass",
		transparency = 0.25,
		light = { kind = "Point", color = pal.water, brightness = 0.6, range = 12 },
		tag = "SpruceHubLight",
	})
	column(L, "Fountain", "Column", x, z, g + 2, g + 6, 1, pal.stone)
	disc(L, "Fountain", "Bowl", x, z, g + 6.4, 3.2, 0.8, pal.stone)
	add(L, {
		group = "Fountain",
		name = "BowlWater",
		shape = "Cylinder",
		pos = { x, g + 6.45, z },
		size = { 0.2, 5.4, 5.4 },
		rot = { 0, 0, 90 },
		color = pal.water,
		material = "Glass",
		transparency = 0.25,
	})
	ball(L, "Fountain", "Finial", { x, g + 7.3, z }, 1.6, pal.gold)
	add(L, {
		group = "Fountain",
		name = "Spray",
		pos = { x, g + 8, z },
		size = { 1, 1, 1 },
		color = pal.water,
		transparency = 1,
		collide = false,
		marker = "spray",
	})
	zone(L, "fountain", x, z, R + 0.8, R + 0.8)
end

local function buildBench(L: Layout, pal: any, x: number, z: number, yaw: number, g: number)
	localBlock(L, "Benches", "Seat", x, z, yaw, 0, g + 1.75, 0, { 6, 0.5, 2 }, pal.wood, "Wood")
	localBlock(L, "Benches", "Back", x, z, yaw, 0, g + 2.9, 0.85, { 6, 1.6, 0.4 }, pal.wood, "Wood")
	for side = -1, 1, 2 do
		localBlock(
			L,
			"Benches",
			"Leg",
			x,
			z,
			yaw,
			side * 2.4,
			g + 0.95,
			0,
			{ 0.5, 1.5, 1.8 },
			pal.metalDark,
			"Metal"
		)
	end
	local hx, hz = rotatedHalf(3, 1.2, yaw)
	zone(L, "bench", x, z, hx, hz)
end

local function buildPlanter(L: Layout, pal: any, x: number, z: number, g: number, i: number)
	add(L, {
		group = "Planters",
		name = "Box",
		pos = { x, g + 1.1, z },
		size = { 5, 1.8, 5 },
		color = pal.wood,
		material = "WoodPlanks",
	})
	add(L, {
		group = "Planters",
		name = "Soil",
		pos = { x, g + 2.05, z },
		size = { 4.4, 0.2, 4.4 },
		color = pal.soil,
	})
	ball(L, "Planters", "Leaf", { x - 0.6, g + 3.2, z - 0.4 }, 3.2, pal.leaf)
	ball(L, "Planters", "Leaf", { x + 0.9, g + 2.9, z + 0.7 }, 2.6, pal.leafLight)
	ball(L, "Planters", "Leaf", { x + 0.2, g + 4.3, z + 0.1 }, 2.2, pal.leaf)
	local flowers = { pal.flowerA, pal.flowerB, pal.flowerC }
	for k = 1, 3 do
		local a = rad(i * 40 + k * 120)
		ball(
			L,
			"Planters",
			"Flower",
			{ x + math.cos(a) * 1.7, g + 3.6 + (k % 2) * 0.6, z + math.sin(a) * 1.7 },
			0.8,
			flowers[(i + k) % 3 + 1]
		)
	end
	zone(L, "planter", x, z, 2.5, 2.5)
end

function HubLayout.hub(cfg: any): Layout
	local L = newLayout()
	local O: Vec = cfg.origin
	local pal = cfg.palette
	local g = O[2]
	-- ground, plaza and inlays
	disc(L, "Ground", "Lawn", O[1], O[3], g, cfg.groundRadius, 4, pal.grass, "Grass")
	disc(L, "Ground", "Plaza", O[1], O[3], g + 0.2, cfg.plazaRadius, 0.6, pal.stone, "Pavement")
	disc(L, "Ground", "PlazaEdge", O[1], O[3], g + 0.1, cfg.plazaRadius + 1.5, 0.4, pal.stoneDark, "Pavement")
	disc(
		L,
		"Ground",
		"InlayOuter",
		O[1] + cfg.fountain.pos[1],
		O[3] + cfg.fountain.pos[3],
		g + 0.24,
		cfg.inlayRadius,
		0.1,
		pal.stoneDark
	)
	disc(
		L,
		"Ground",
		"InlayInner",
		O[1] + cfg.fountain.pos[1],
		O[3] + cfg.fountain.pos[3],
		g + 0.27,
		cfg.inlayRadius - 1.5,
		0.1,
		pal.inlay
	)

	buildStage(L, cfg, pal, O)
	buildBillboard(L, cfg, pal, O)
	buildFountain(L, cfg, pal, O)
	buildWall(
		L,
		"Gallery",
		O,
		cfg.gallery,
		pal,
		cfg.gallery.frames,
		cfg.gallery.frameSize,
		"gallery",
		cfg.gallery.title
	)
	buildWall(
		L,
		"Leaderboards",
		O,
		cfg.leaderboards,
		pal,
		cfg.leaderboards.boards,
		cfg.leaderboards.size,
		"leaderboard",
		cfg.leaderboards.title
	)
	for _, p in cfg.portals do
		buildPortal(L, cfg, p, pal, O)
	end

	-- spawn pad
	local sp = cfg.spawn
	add(L, {
		group = "Ground",
		name = "Spawn",
		shape = "Cylinder",
		pos = { O[1] + sp.pos[1], g + 0.3, O[3] + sp.pos[3] },
		size = { 0.4, sp.radius * 2, sp.radius * 2 },
		rot = { 0, 0, 90 },
		color = pal.accentSoft,
		marker = "spawn",
	})
	zone(L, "spawn", O[1] + sp.pos[1], O[3] + sp.pos[3], sp.radius, sp.radius)

	-- benches around the fountain, facing it, skipping the spawn side
	local fx, fz = O[1] + cfg.fountain.pos[1], O[3] + cfg.fountain.pos[3]
	for _, a in cfg.benches.angles do
		local bx = fx + math.sin(rad(a)) * cfg.benches.radius
		local bz = fz + math.cos(rad(a)) * cfg.benches.radius
		buildBench(L, pal, bx, bz, HubLayout.facingYaw(fx - bx, fz - bz), g + 0.2)
	end

	-- planters on a ring
	local pc = cfg.planters
	for i, deg in pc.angles do
		local a = rad(deg)
		buildPlanter(L, pal, O[1] + math.sin(a) * pc.radius, O[3] + math.cos(a) * pc.radius, g + 0.2, i)
	end

	-- lamp posts + string lights between neighbours
	local lp = cfg.lampPosts
	local tops: { Vec } = {}
	for i = 1, lp.count do
		local a = rad(lp.offset + 360 / lp.count * (i - 1))
		local x, z = O[1] + math.sin(a) * lp.radius, O[3] + math.cos(a) * lp.radius
		add(L, {
			group = "Lamps",
			name = "Foot",
			pos = { x, g + 0.5, z },
			size = { 1, 0.6, 1 },
			color = pal.metalDark,
			material = "Metal",
		})
		column(L, "Lamps", "Pole", x, z, g + 0.2, g + lp.height, 0.22, pal.metalDark, "Metal")
		ball(L, "Lamps", "Bulb", { x, g + lp.height + 0.4, z }, 1.2, pal.bulb, {
			material = "Neon",
			light = {
				kind = "Point",
				color = pal.bulb,
				brightness = lp.lightBrightness,
				range = lp.lightRange,
			},
			tag = "SpruceHubLight",
		})
		zone(L, "lamp", x, z, 0.6, 0.6)
		table.insert(tops, { x, g + lp.height - 0.2, z })
	end
	local skipZones: { Zone } = {}
	for _, zn in L.zones do
		if zn.name == "stage" or zn.name == "billboardLeg" or zn.name == "rigpost" then
			table.insert(skipZones, zn)
		end
	end
	local bulbColors = { pal.bulb, pal.flowerA, pal.flowerB, pal.accentSoft }
	for i = 1, #tops do
		local a, b = tops[i], tops[i % #tops + 1]
		local mx, mz = (a[1] + b[1]) / 2, (a[3] + b[3]) / 2
		if not insideZones(skipZones, mx, mz, 4) then
			local prev = a
			local n = lp.bulbsPerStrand
			for k = 1, n + 1 do
				local t = k / (n + 1)
				local sag = 4 * lp.sag * t * (1 - t)
				local pt =
					{ a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t - sag, a[3] + (b[3] - a[3]) * t }
				rod(L, "StringLights", "Wire", prev, pt, 0.08, pal.wire)
				if k <= n then
					ball(
						L,
						"StringLights",
						"Bulb",
						{ pt[1], pt[2] - 0.3, pt[3] },
						0.5,
						bulbColors[(i + k) % #bulbColors + 1],
						{
							material = "Neon",
							collide = false,
						}
					)
				end
				prev = pt
			end
		end
	end

	-- a ring of soft round trees outside the plaza
	local tr = cfg.trees
	for i = 1, tr.count do
		local a = rad(i * 137.508)
		local r = tr.radius[1] + (tr.radius[2] - tr.radius[1]) * ((i * 0.618) % 1)
		local x, z = O[1] + math.sin(a) * r, O[3] + math.cos(a) * r
		local s = 0.8 + ((i * 0.37) % 1) * 0.5
		column(L, "Trees", "Trunk", x, z, g, g + 7 * s, 0.8 * s, pal.woodDark, "Wood")
		ball(L, "Trees", "Crown", { x, g + 9 * s, z }, 8 * s, if i % 2 == 0 then pal.leaf else pal.leafLight)
		ball(L, "Trees", "Crown", { x + 1.2 * s, g + 12 * s, z - 0.6 * s }, 5.5 * s, pal.leafLight)
		zone(L, "tree", x, z, 4 * s, 4 * s)
	end
	return L
end

-- --------------------------------------------------------------- plots

function HubLayout.plot(b: any, cfg: any): Layout
	local L = newLayout()
	local pal = cfg.palette
	local m, pw, bw = cfg.pathMargin, cfg.pathWidth, cfg.borderWidth
	local x0, x1, z0, z1 = b.minX - m, b.maxX + m, b.minZ - m, b.maxZ + m
	local cx, cz = (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2
	local top = cfg.groundTop -- below the room floor (floor top is y = 0)
	local e = pw + bw + 1.5 -- island edge beyond the inner rectangle
	local W, D = (x1 - x0) + 2 * e, (z1 - z0) + 2 * e
	add(L, {
		group = "Island",
		name = "Lawn",
		pos = { cx, top - 1, cz },
		size = { W, 2, D },
		color = pal.grass,
		material = "Grass",
	})
	add(L, {
		group = "Island",
		name = "Earth",
		pos = { cx, top - 4.5, cz },
		size = { W - 1, 5, D - 1 },
		color = pal.soil,
		material = "Ground",
	})
	-- path ring
	local py = top + 0.1
	local PW = (x1 - x0) + 2 * pw
	add(L, {
		group = "Path",
		name = "PathN",
		pos = { cx, py, z0 - pw / 2 },
		size = { PW, 0.2, pw },
		color = pal.path,
		material = "Pavement",
	})
	add(L, {
		group = "Path",
		name = "PathS",
		pos = { cx, py, z1 + pw / 2 },
		size = { PW, 0.2, pw },
		color = pal.path,
		material = "Pavement",
	})
	add(L, {
		group = "Path",
		name = "PathW",
		pos = { x0 - pw / 2, py, cz },
		size = { pw, 0.2, z1 - z0 },
		color = pal.path,
		material = "Pavement",
	})
	add(L, {
		group = "Path",
		name = "PathE",
		pos = { x1 + pw / 2, py, cz },
		size = { pw, 0.2, z1 - z0 },
		color = pal.path,
		material = "Pavement",
	})
	-- hedge border just outside the path, with a gap on the -Z side for the gate
	local hx0, hx1, hz0, hz1 = x0 - pw - bw / 2, x1 + pw + bw / 2, z0 - pw - bw / 2, z1 + pw + bw / 2
	local hh = cfg.hedgeHeight
	local hy = top + hh / 2
	local gap = cfg.gapWidth
	local hedgeW = hx1 - hx0 + bw
	local half = (hedgeW - gap) / 2
	add(L, {
		group = "Garden",
		name = "HedgeS",
		pos = { cx, hy, hz1 },
		size = { hedgeW, hh, bw * 0.6 },
		color = pal.leaf,
		material = "Grass",
	})
	add(L, {
		group = "Garden",
		name = "HedgeW",
		pos = { hx0, hy, cz },
		size = { bw * 0.6, hh, hz1 - hz0 },
		color = pal.leaf,
		material = "Grass",
	})
	add(L, {
		group = "Garden",
		name = "HedgeE",
		pos = { hx1, hy, cz },
		size = { bw * 0.6, hh, hz1 - hz0 },
		color = pal.leaf,
		material = "Grass",
	})
	for side = -1, 1, 2 do
		add(L, {
			group = "Garden",
			name = "HedgeN",
			pos = { cx + side * (gap / 2 + half / 2), hy, hz0 },
			size = { half, hh, bw * 0.6 },
			color = pal.leaf,
			material = "Grass",
		})
		-- gate posts with glowing caps
		local gx = cx + side * (gap / 2 + 0.6)
		add(L, {
			group = "Garden",
			name = "GatePost",
			pos = { gx, top + 2.2, hz0 },
			size = { 1.2, 4.4, 1.2 },
			color = pal.wood,
			material = "Wood",
		})
		ball(L, "Garden", "GateLamp", { gx, top + 4.9, hz0 }, 1, pal.bulb, { material = "Neon" })
	end
	-- flower clusters at the four corners of the hedge
	local flowers = { pal.flowerA, pal.flowerB, pal.flowerC }
	local corners = { { hx0, hz0 }, { hx1, hz0 }, { hx0, hz1 }, { hx1, hz1 } }
	for i, c in corners do
		for k = 1, 3 do
			local a = rad(k * 120 + i * 30)
			ball(
				L,
				"Garden",
				"Flower",
				{ c[1] + math.cos(a) * 0.9, top + hh + 0.3, c[2] + math.sin(a) * 0.9 },
				1,
				flowers[(i + k) % 3 + 1]
			)
		end
	end
	-- low fence at the island edge
	local fx0, fx1, fz0, fz1 = cx - W / 2 + 0.6, cx + W / 2 - 0.6, cz - D / 2 + 0.6, cz + D / 2 - 0.6
	local fh = cfg.fenceHeight
	local function postsAlong(ax: number, az: number, bx: number, bz: number, skipGap: boolean)
		local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
		local n = math.max(1, math.ceil(len / cfg.postSpacing))
		for k = 0, n - 1 do
			local t = k / n
			local px, pz = ax + (bx - ax) * t, az + (bz - az) * t
			if not (skipGap and math.abs(px - cx) < gap / 2) then
				add(L, {
					group = "Fence",
					name = "Post",
					pos = { px, top + fh / 2, pz },
					size = { 0.6, fh, 0.6 },
					color = pal.fence,
					material = "Wood",
				})
			end
		end
	end
	postsAlong(fx0, fz0, fx1, fz0, true)
	postsAlong(fx1, fz0, fx1, fz1, false)
	postsAlong(fx1, fz1, fx0, fz1, false)
	postsAlong(fx0, fz1, fx0, fz0, false)
	for _, ry in { fh * 0.45, fh * 0.85 } do
		local y = top + ry
		add(L, {
			group = "Fence",
			name = "RailS",
			pos = { cx, y, fz1 },
			size = { fx1 - fx0, 0.3, 0.25 },
			color = pal.fence,
			material = "Wood",
		})
		add(L, {
			group = "Fence",
			name = "RailW",
			pos = { fx0, y, cz },
			size = { 0.25, 0.3, fz1 - fz0 },
			color = pal.fence,
			material = "Wood",
		})
		add(L, {
			group = "Fence",
			name = "RailE",
			pos = { fx1, y, cz },
			size = { 0.25, 0.3, fz1 - fz0 },
			color = pal.fence,
			material = "Wood",
		})
		local seg = (fx1 - fx0 - gap) / 2
		for side = -1, 1, 2 do
			add(L, {
				group = "Fence",
				name = "RailN",
				pos = { cx + side * (gap / 2 + seg / 2), y, fz0 },
				size = { seg, 0.3, 0.25 },
				color = pal.fence,
				material = "Wood",
			})
		end
	end
	return L
end

-- --------------------------------------------------------------- tour stage

function HubLayout.tourStage(cfg: any): Layout
	local L = newLayout()
	local pal = cfg.palette
	local c = cfg.centerOffset
	local cx, cz = c[1], c[2]
	local S = cfg.size
	local top = cfg.groundTop
	add(L, {
		group = "Stage",
		name = "Floor",
		pos = { cx, top - 1, cz },
		size = { S, 2, S },
		color = pal.floor,
		material = "WoodPlanks",
	})
	local edge = S / 2
	for _, side in { { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } } do
		local horizontal = side[1] == 0
		add(L, {
			group = "Stage",
			name = "Trim",
			pos = { cx + side[1] * edge, top - 0.3, cz + side[2] * edge },
			size = if horizontal then { S, 0.4, 0.4 } else { 0.4, 0.4, S },
			color = pal.gold,
			material = "Neon",
			collide = false,
		})
	end
	-- curtains on four sides (folds alternate colour and depth)
	local Dist = cfg.curtainDistance
	local Hc = cfg.curtainHeight
	local F = cfg.folds
	local width = 2 * Dist
	local fw = width / F
	for s, side in { { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } } do
		local yaw = HubLayout.facingYaw(-side[1], -side[2]) -- face inwards
		local ox, oz = cx + side[1] * Dist, cz + side[2] * Dist
		for k = 1, F do
			local lx = -Dist + fw * (k - 0.5)
			localBlock(
				L,
				"Curtains",
				"Fold",
				ox,
				oz,
				yaw,
				lx,
				top + Hc / 2,
				if k % 2 == 0 then 0.5 else -0.3,
				{ fw + 0.4, Hc, 1 },
				if k % 2 == 0 then pal.curtainB else pal.curtainA,
				"Fabric"
			)
		end
		localBlock(
			L,
			"Curtains",
			"Valance" .. s,
			ox,
			oz,
			yaw,
			0,
			top + Hc - 2,
			-1.2,
			{ width, 4, 1 },
			pal.gold,
			"Fabric"
		)
	end
	-- spotlight towers at the corners, aimed at the room centre
	local tH = cfg.towerHeight
	local inset = Dist * 0.8
	for _, q in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		local x, z = cx + q[1] * inset, cz + q[2] * inset
		add(L, {
			group = "Lights",
			name = "Tower",
			pos = { x, top + tH / 2, z },
			size = { 1.2, tH, 1.2 },
			color = pal.metal,
			material = "Metal",
		})
		add(L, {
			group = "Lights",
			name = "Head",
			pos = { x, top + tH + 1, z },
			size = { 1.6, 1.6, 2.4 },
			look = { cx, top + 6, cz },
			color = pal.metal,
			material = "Metal",
			light = {
				kind = "Spot",
				color = pal.spot,
				brightness = cfg.spotBrightness,
				range = cfg.spotRange,
				angle = cfg.spotAngle,
				face = "Front",
			},
			tag = "SpruceHubLight",
		})
	end
	return L
end

-- --------------------------------------------------------------- geometry helpers

export type AABB = { min: Vec, max: Vec }

function HubLayout.bounds(pieces: { Piece }): AABB
	local mn = { math.huge, math.huge, math.huge }
	local mx = { -math.huge, -math.huge, -math.huge }
	for _, p in pieces do
		local rot = p.rot or { 0, 0, 0 }
		local ext: { number }
		if p.look == nil and rot[1] == 0 and rot[3] == 0 then
			-- yaw only: exact AABB of the rotated box
			local hx, hz = rotatedHalf(p.size[1] / 2, p.size[3] / 2, rot[2])
			ext = { hx, p.size[2] / 2, hz }
		elseif p.look == nil and rot[1] == 0 and rot[2] == 0 and math.abs(rot[3]) == 90 then
			-- vertical-axis cylinder / disc
			ext = { p.size[2] / 2, p.size[1] / 2, p.size[3] / 2 }
		else
			-- anything else: conservative, half the largest dimension every way
			local r = math.max(p.size[1], p.size[2], p.size[3]) / 2
			ext = { r, r, r }
		end
		for i = 1, 3 do
			mn[i] = math.min(mn[i], p.pos[i] - ext[i])
			mx[i] = math.max(mx[i], p.pos[i] + ext[i])
		end
	end
	return { min = mn, max = mx }
end

function HubLayout.overlaps(a: any, b: any): boolean
	if a.min and b.min then
		for i = 1, 3 do
			if a.max[i] < b.min[i] or b.max[i] < a.min[i] then
				return false
			end
		end
		return true
	end
	return not (a.maxX <= b.minX or b.maxX <= a.minX or a.maxZ <= b.minZ or b.maxZ <= a.minZ)
end

return HubLayout
