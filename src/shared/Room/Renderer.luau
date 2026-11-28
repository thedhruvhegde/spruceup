--!strict
--[[
	Room/Renderer (Roblox) — builds a whole room as a Model.

	Renderer.render(room, parent, opts?) -> Model
	Renderer.update(model, room, changedUid?)          incremental: re-sync one item subtree
	                                                   (nil = re-sync everything; the shell and
	                                                   decor are rebuilt only when their key changed)
	Renderer.sync(model, room)                         same as update(model, room, nil)
	Renderer.itemLocalCFrame(room, uid, geo, defs, gridUnit) -> CFrame?   pivot, room-local
	Renderer.placementLocalCFrame(room, placement, def, geo, defs, gridUnit) -> CFrame?
	Renderer.buildItemModel(def, placed?) -> Model     Catalog.Builder or grey-box fallback

	opts = {
	  origin: CFrame?,           room-local (0,0,0) in the world (default identity)
	  blurCanvases: boolean?,
	  includeCanvases: boolean?, default true; the server passes false while building
	                             so canvases never replicate before Results
	  name: string?,
	}

	Model layout: PrimaryPart "Origin" (invisible) at opts.origin; children
	"Shell" (floor, walls, ceiling, mezzanine, stairs), "Items" (one Model per
	uid, named tostring(uid), attributes Uid/ItemId), Decor folders
	(DecorWalls, DecorFloor, Pipes*). Attributes: TemplateId,
	GridUnit (no owner id: names and attributes stay opaque). Room-local axes: grid (x, z) * gridUnit studs, y up, floor top y=0.

	Catalog.Builder and Decor.Render are pcall-required; when absent the room
	still renders with grey boxes and plain painted walls.

	Wave 2:
	  * items honour PlacedItem.angle (free yaw), .fine (1/8-grid nudge; along /
	    up on walls) and .scale (Model:ScaleTo about the pivot; mount offsets of a
	    scaled parent scale with it). Positions come from Placement/Validate's
	    shapes, so what you see is what collides.
	  * incremental: item models are reused. Each carries attributes Sig (look
	    signature) and Scale; a sync re-pivots moved items, re-applies colours
	    through Builder.applySlots when only colours/materials changed, and
	    rebuilds only items whose id or light changed. The shell keeps a ShellKey
	    attribute and is rebuilt only when geometry or finishes change.
	  * shell: vaulted (barrel / gable) and dome ceilings built from tilted
	    panels, slanted ceilings, open-air rooms (no ceiling), half walls with a
	    cap rail and roof posts, glass walls and glass ceilings, solid platforms
	    (split level) with generic stairs and railings, mezzanines.
	  * wave 4: ShellDetail specs (doors, window apron / casing, wall caps,
	    exterior cladding, ceiling beams / ribs / coffers / rafters, stair nosing,
	    level edging) in Shell/Detail; small details (switch, outlets, radiator /
	    vent) in ShellSmall, rebuilt only when a wall or ground item changes;
	    ceiling roses on ceiling lights. Level: opts.detail ("low"|"med"|"high"),
	    else Renderer.setDetail(level), else limits.shellDetailDefault ("med");
	    Renderer.setModelDetail(model, room, level) switches a live room.
	  * wave 3: Decor.Render.windows(room, geometry, model) draws every window
	    (pcall; on failure or absence the renderer's plain glass is the
	    fallback). room.windows is part of the ShellKey.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RoomFolder = script.Parent
local Config = require(Shared:WaitForChild("Config")) :: any
local Geometry = require(RoomFolder:WaitForChild("Geometry")) :: any
local ShellDetail = require(RoomFolder:WaitForChild("ShellDetail")) :: any
local Grid = require(Shared:WaitForChild("Placement"):WaitForChild("Grid")) :: any
local Validate = require(Shared:WaitForChild("Placement"):WaitForChild("Validate")) :: any

local Renderer = {}

-- ------------------------------------------------------------ optional deps

local function tryRequire(parentName: string, childName: string?): any
	local ok, mod = pcall(function()
		local folder = Shared:FindFirstChild(parentName)
		if folder == nil then
			return nil
		end
		local target = if childName then folder:FindFirstChild(childName) else folder
		if target == nil or not target:IsA("ModuleScript") then
			return nil
		end
		return (require :: any)(target)
	end)
	return if ok then mod else nil
end

local builderCache: any = false
local function Builder(): any
	if builderCache == false then
		builderCache = tryRequire("Catalog", "Builder")
	end
	return builderCache
end

local decorCache: any = false
local function DecorRender(): any
	if decorCache == false then
		decorCache = tryRequire("Decor", "Render")
	end
	return decorCache
end

-- ------------------------------------------------------------ helpers

local WALL_COLOR = Color3.fromRGB(239, 230, 216)
local FLOOR_COLOR = Color3.fromRGB(196, 154, 108)
local CEILING_COLOR = Color3.fromRGB(245, 240, 232)
local BOX_COLOR = Color3.fromRGB(170, 170, 170)

local function hexColor(hex: string?, fallback: Color3): Color3
	if type(hex) ~= "string" or not string.match(hex, "^#%x%x%x%x%x%x$") then
		return fallback
	end
	local ok, c = pcall(Color3.fromHex, string.sub(hex, 2))
	return if ok then c else fallback
end

local function limits(): any
	return Config.get("limits")
end

local function defsTable(): { [string]: any }
	return Config.items()
end

local function newPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Parent = parent
	return p
end

local function newWedge(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): WedgePart
	local p = Instance.new("WedgePart")
	p.Name = name
	p.Anchored = true
	p.Material = Enum.Material.SmoothPlastic
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Parent = parent
	return p
end

-- false while Decor.Render.windows has filled the openings (wave 3)
local drawWindowGlass = true

local GLASS_COLOR = Color3.fromRGB(200, 228, 240)

local function glassify(p: BasePart)
	p.Material = Enum.Material.Glass
	p.Transparency = 0.6
	p.Color = GLASS_COLOR
	p.CastShadow = false
end

local function geometryFor(room: any): any
	local template = Config.templates()[room.templateId]
	if template == nil then
		return nil
	end
	local geo = Geometry.cached(template, room.size, room.tweaks, limits())
	if geo == nil then
		-- invalid tweaks must never break a round: fall back to the plain template
		geo = Geometry.cached(template, room.size, nil, limits())
	end
	return geo
end

-- ------------------------------------------------------------ shell

local function wallFrameCF(root: CFrame, wall: any, u: number): CFrame
	-- local frame: +X along the wall, +Y up, +Z into the room; thickness is outward (-Z)
	return root
		* CFrame.fromMatrix(
			Vector3.new(wall.a.x * u, 0, wall.a.z * u),
			Vector3.new(wall.dir.x, 0, wall.dir.z),
			Vector3.yAxis
		)
end

-- Builds the solid parts of one wall from `fromHeight` (grid) upward.
local function buildWall(
	folder: Instance,
	root: CFrame,
	geo: any,
	wall: any,
	u: number,
	fromHeight: number,
	color: Color3
)
	local t = limits().wallThicknessStuds or 1
	local wallCF = wallFrameCF(root, wall, u)
	local cuts: { number } = { 0, wall.length }
	for _, o in wall.openings do
		table.insert(cuts, o.offset)
		table.insert(cuts, o.offset + o.width)
	end
	if Geometry.wallCurved(geo, wall) then
		-- curved top (vault gable ends): approximate with 2-grid strips
		local step = 2
		local x = step
		while x < wall.length - 1e-3 do
			table.insert(cuts, x)
			x += step
		end
		if geo.vault and geo.vault.shape == "gable" then
			-- exact ridge cut
			local v = geo.vault
			local mid = (v.min + v.max) / 2
			local c0 = if v.axis == "x" then wall.a.z else wall.a.x
			local c1 = if v.axis == "x" then wall.b.z else wall.b.x
			if math.abs(c1 - c0) > 1e-6 then
				table.insert(cuts, (mid - c0) / (c1 - c0) * wall.length)
			end
		end
	end
	table.sort(cuts)
	local function rect(x0: number, x1: number, y0: number, y1: number)
		if x1 - x0 < 1e-3 or y1 - y0 < 1e-3 then
			return
		end
		local size = Vector3.new((x1 - x0) * u, (y1 - y0) * u, t)
		local cf = wallCF * CFrame.new((x0 + x1) / 2 * u, (y0 + y1) / 2 * u, -t / 2)
		local p = newPart(folder, "Wall" .. wall.index, size, cf, color)
		p:SetAttribute("WallIndex", wall.index)
		if wall.glass then
			glassify(p)
		end
	end
	for i = 1, #cuts - 1 do
		local x0, x1 = cuts[i], cuts[i + 1]
		if x1 - x0 > 1e-3 then
			local h0 = Geometry.wallHeightAt(geo, wall, x0)
			local h1 = Geometry.wallHeightAt(geo, wall, x1)
			local hs = math.min(h0, h1)
			local mid = (x0 + x1) / 2
			local opening: any = nil
			for _, o in wall.openings do
				if mid > o.offset and mid < o.offset + o.width then
					opening = o
				end
			end
			if opening then
				rect(x0, x1, math.max(0, fromHeight), math.min(opening.sill, hs))
				rect(x0, x1, math.max(opening.sill + opening.height, fromHeight), hs)
				if opening.kind == "window" and not wall.glass and drawWindowGlass then
					local glass = newPart(
						folder,
						"WindowGlass",
						Vector3.new((x1 - x0) * u, opening.height * u, 0.1),
						wallCF * CFrame.new(mid * u, (opening.sill + opening.height / 2) * u, -t / 2),
						GLASS_COLOR
					)
					glass.Material = Enum.Material.Glass
					glass.Transparency = 0.6
					glass.CanCollide = false
				end
			else
				rect(x0, x1, math.max(0, fromHeight), hs)
			end
			local dh = math.abs(h1 - h0)
			if dh > 1e-3 then
				-- triangle on top of the strip. WedgePart: slope faces -Z, tall side at +Z
				-- (verify in Studio). Map wedge Z to the direction in which the wall rises.
				local rising = if h1 > h0 then 1 else -1
				local alongDir = wallCF:VectorToWorldSpace(Vector3.new(rising, 0, 0))
				local up = Vector3.yAxis
				local centre = wallCF:PointToWorldSpace(Vector3.new(mid * u, (hs + dh / 2) * u, -t / 2))
				local cf = CFrame.fromMatrix(centre, up:Cross(alongDir), up)
				local w = newWedge(
					folder,
					"WallSlope" .. wall.index,
					Vector3.new(t, dh * u, (x1 - x0) * u),
					cf,
					color
				)
				if wall.glass then
					glassify(w)
				end
			end
			if
				geo.halfWall
				and not geo.tallWalls[wall.index]
				and not (opening and opening.kind == "door")
			then
				-- cap rail on half walls
				local cap = newPart(
					folder,
					"WallCap",
					Vector3.new((x1 - x0) * u, 0.3, t + 0.3),
					wallCF * CFrame.new(mid * u, hs * u + 0.15, -t / 2),
					Color3.fromRGB(120, 92, 66)
				)
				cap.CastShadow = false
			end
		end
	end
end

local function renderCells(geo: any): { [number]: boolean }
	-- floor cells whose centre is inside (covers stair-steps under diagonal walls)
	local set: { [number]: boolean } = {}
	local b = geo.bounds
	for x = math.floor(b.minX), math.ceil(b.maxX) - 1 do
		for z = math.floor(b.minZ), math.ceil(b.maxZ) - 1 do
			if Grid.pointInPolygon(x + 0.5, z + 0.5, geo.polygon, true) then
				set[Grid.key(x, z)] = true
			end
		end
	end
	return set
end

-- A flat panel between two points p0 -> p1 (studs), `width` wide across, lifted by half its thickness.
local function panel(
	folder: Instance,
	name: string,
	root: CFrame,
	p0: Vector3,
	p1: Vector3,
	width: number,
	th: number,
	glass: boolean
)
	local length = (p1 - p0).Magnitude
	if length < 1e-3 or width < 1e-3 then
		return
	end
	local mid = (p0 + p1) / 2
	local cf = CFrame.lookAt(mid, p1) * CFrame.new(0, th / 2, 0)
	local p = newPart(folder, name, Vector3.new(width, th, length + 0.02), root * cf, CEILING_COLOR)
	if glass then
		glassify(p)
	end
end

local function buildCeiling(shell: Instance, geo: any, root: CFrame, rects: { any }, u: number)
	if geo.openAir then
		return
	end
	local ceilT = 0.5
	local glass = geo.glassCeiling == true
	if geo.dome then
		-- polygonal dome: rings of panels shrinking toward the centre (gauge rings)
		local d = geo.dome
		local H, rise = geo.ceilingHeight, d.rise
		local rings = 6
		local n = #geo.polygon
		local function ringPoint(v: any, k: number): Vector3
			local phi = (k / rings) * math.pi / 2
			local s = math.cos(phi)
			local x = d.cx + (v.x - d.cx) * s
			local z = d.cz + (v.z - d.cz) * s
			return Vector3.new(x * u, (H + rise * math.sin(phi)) * u, z * u)
		end
		for k = 0, rings - 1 do
			for i = 1, n do
				local a, b = geo.polygon[i], geo.polygon[(i % n) + 1]
				local oa, ob = ringPoint(a, k), ringPoint(b, k)
				local ia, ib = ringPoint(a, k + 1), ringPoint(b, k + 1)
				local outerMid, innerMid = (oa + ob) / 2, (ia + ib) / 2
				local width = ((oa - ob).Magnitude + (ia - ib).Magnitude) / 2 * 1.08
				panel(shell, "Ceiling", root, outerMid, innerMid, math.max(width, 0.2), ceilT, glass)
			end
		end
		return
	end
	for _, r in rects do
		local x0, z0, x1, z1 = r.x * u, r.z * u, (r.x + r.w) * u, (r.z + r.d) * u
		if geo.vault then
			local v = geo.vault
			local segments = 8
			local function h(x: number, z: number): number
				return Geometry.ceilingHeightAt(geo, x / u, z / u) * u
			end
			local acrossLo = if v.axis == "x" then z0 else x0
			local acrossHi = if v.axis == "x" then z1 else x1
			for sIdx = 0, segments - 1 do
				local c0 = (v.min + (v.max - v.min) * sIdx / segments) * u
				local c1 = (v.min + (v.max - v.min) * (sIdx + 1) / segments) * u
				local lo, hi = math.max(c0, acrossLo), math.min(c1, acrossHi)
				if hi - lo > 1e-3 then
					if v.axis == "x" then
						local cx = (x0 + x1) / 2
						panel(
							shell,
							"Ceiling",
							root,
							Vector3.new(cx, h(cx, lo), lo),
							Vector3.new(cx, h(cx, hi), hi),
							x1 - x0,
							ceilT,
							glass
						)
					else
						local cz = (z0 + z1) / 2
						panel(
							shell,
							"Ceiling",
							root,
							Vector3.new(lo, h(lo, cz), cz),
							Vector3.new(hi, h(hi, cz), cz),
							z1 - z0,
							ceilT,
							glass
						)
					end
				end
			end
		elseif geo.slant then
			local s = geo.slant
			local function pt(x: number, z: number): Vector3
				return Vector3.new(x, Geometry.ceilingHeightAt(geo, x / u, z / u) * u, z)
			end
			if s.axis == "z" then
				panel(
					shell,
					"Ceiling",
					root,
					pt((x0 + x1) / 2, z0),
					pt((x0 + x1) / 2, z1),
					x1 - x0,
					ceilT,
					glass
				)
			else
				panel(
					shell,
					"Ceiling",
					root,
					pt(x0, (z0 + z1) / 2),
					pt(x1, (z0 + z1) / 2),
					z1 - z0,
					ceilT,
					glass
				)
			end
		else
			local p = newPart(
				shell,
				"Ceiling",
				Vector3.new(x1 - x0, ceilT, z1 - z0),
				root * CFrame.new((x0 + x1) / 2, geo.ceilingHeight * u + ceilT / 2, (z0 + z1) / 2),
				CEILING_COLOR
			)
			if glass then
				glassify(p)
			end
		end
	end
end

local RAIL_COLOR = Color3.fromRGB(90, 62, 40)

-- Railings along a raised level's edges that are not walls, open where a flight arrives.
local function buildRailings(
	shell: Instance,
	geo: any,
	root: CFrame,
	poly: { any },
	topGrid: number,
	flights: { any },
	u: number
)
	local top = topGrid * u
	local function rail(p: any, q: any)
		local dx, dz = (q.x - p.x) * u, (q.z - p.z) * u
		local l = math.sqrt(dx * dx + dz * dz)
		if l > 0.05 then
			local c = Vector3.new((p.x + q.x) / 2 * u, top + 1.5, (p.z + q.z) / 2 * u)
			local cf = CFrame.lookAt(c, c + Vector3.new(dx, 0, dz))
			newPart(shell, "Railing", Vector3.new(0.2, 3, l), root * cf, RAIL_COLOR)
		end
	end
	for i = 1, #poly do
		local a, b = poly[i], poly[(i % #poly) + 1]
		local mx, mz = (a.x + b.x) / 2, (a.z + b.z) / 2
		local onWall = false
		for _, w in geo.walls do
			if Grid.onSegment(mx, mz, w.a, w.b) then
				onWall = true
			end
		end
		if not onWall then
			-- collect gaps of flights arriving on this edge
			local gaps: { { number } } = {}
			local horizontal = a.z == b.z
			local vertical = a.x == b.x
			for _, st in flights do
				local r = st.rect
				local axis = string.sub(st.ascend, 2, 2)
				local sign = string.sub(st.ascend, 1, 1)
				if axis == "z" and horizontal then
					local arrive = if sign == "+" then r.z + r.d else r.z
					if arrive == a.z then
						table.insert(gaps, { r.x, r.x + r.w })
					end
				elseif axis == "x" and vertical then
					local arrive = if sign == "+" then r.x + r.w else r.x
					if arrive == a.x then
						table.insert(gaps, { r.z, r.z + r.d })
					end
				end
			end
			if #gaps == 0 or not (horizontal or vertical) then
				rail(a, b)
			else
				local lo = if horizontal then math.min(a.x, b.x) else math.min(a.z, b.z)
				local hi = if horizontal then math.max(a.x, b.x) else math.max(a.z, b.z)
				table.sort(gaps, function(p: { number }, q: { number }): boolean
					return p[1] < q[1]
				end)
				local cur = lo
				local function seg(s0: number, s1: number)
					if s1 - s0 > 1e-6 then
						if horizontal then
							rail({ x = s0, z = a.z }, { x = s1, z = a.z })
						else
							rail({ x = a.x, z = s0 }, { x = a.x, z = s1 })
						end
					end
				end
				for _, g in gaps do
					seg(cur, math.clamp(g[1], lo, hi))
					cur = math.max(cur, math.clamp(g[2], lo, hi))
				end
				seg(cur, hi)
			end
		end
	end
end

local function buildStairs(shell: Instance, root: CFrame, st: any, u: number)
	local r = st.rect
	local bottom, top = st.from * u, st.to * u
	local steps = math.max(1, math.ceil(top - bottom))
	local rise = (top - bottom) / steps
	local axis = string.sub(st.ascend, 2, 2)
	local sign = if string.sub(st.ascend, 1, 1) == "-" then -1 else 1
	local runLen = (if axis == "x" then r.w else r.d) * u
	local across = (if axis == "x" then r.d else r.w) * u
	local run = runLen / steps
	for i = 1, steps do
		local h = rise * i
		local along = (i - 0.5) * run
		local startAlong = if sign == 1 then along else runLen - along
		local cx, cz
		if axis == "x" then
			cx, cz = r.x * u + startAlong, (r.z + r.d / 2) * u
		else
			cx, cz = (r.x + r.w / 2) * u, r.z * u + startAlong
		end
		local size = if axis == "x" then Vector3.new(run, h, across) else Vector3.new(across, h, run)
		newPart(shell, "Step", size, root * CFrame.new(cx, bottom + h / 2, cz), FLOOR_COLOR)
	end
end

-- ------------------------------------------------------------ shell detail (wave 4)

-- "low" | "med" | "high"; opts.detail per render, else Renderer.setDetail(), else limits.shellDetailDefault
local defaultDetail: string? = nil
local currentDetail = "med"

function Renderer.setDetail(level: string)
	if level == "medium" then
		level = "med"
	end
	if level == "low" or level == "med" or level == "high" then
		defaultDetail = level
	end
end

local function detailFor(model: Model, opts: any?): string
	local d = (opts and opts.detail)
		or model:GetAttribute("Detail")
		or defaultDetail
		or limits().shellDetailDefault
	if d == "medium" then
		d = "med"
	end
	return if d == "low" or d == "high" then d else "med"
end

-- Sets the level for this render pass and hands it to Decor's Render, whose
-- walls/floor/windows/lights default to Render.setDetail when no per-call
-- opts.detail is given.
local function setCurrentDetail(model: any, opts: any)
	currentDetail = detailFor(model, opts)
	local D = DecorRender()
	if D and type(D.setDetail) == "function" then
		pcall(D.setDetail, currentDetail)
	end
end

local function materialOf(name: string): Enum.Material
	local ok, m = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	return if ok and m then m else Enum.Material.SmoothPlastic
end

-- One Part per ShellDetail spec, room-local `root`.
local function buildSpecs(folder: Instance, specs: { any }, root: CFrame)
	for _, sp in specs do
		local p = Instance.new("Part")
		p.Name = sp.name
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		if sp.shape == "cylinder" then
			p.Shape = Enum.PartType.Cylinder
		end
		p.Size = Vector3.new(sp.size.x, sp.size.y, sp.size.z)
		p.CFrame = root
			* CFrame.fromMatrix(
				Vector3.new(sp.pos.x, sp.pos.y, sp.pos.z),
				Vector3.new(sp.xAxis.x, sp.xAxis.y, sp.xAxis.z),
				Vector3.new(sp.yAxis.x, sp.yAxis.y, sp.yAxis.z)
			)
		p.Color = hexColor(sp.color, BOX_COLOR)
		p.Material = materialOf(sp.material)
		if sp.transparency then
			p.Transparency = sp.transparency
		end
		p.CastShadow = sp.lod == 1 and sp.material ~= "Glass" and sp.material ~= "Neon"
		if sp.wallIndex then
			p:SetAttribute("WallIndex", sp.wallIndex)
		end
		p.Parent = folder
	end
end

local function templateOf(room: any): any
	return Config.templates()[room.templateId]
end

local function buildShell(
	model: Model,
	room: any,
	geo: any,
	root: CFrame,
	decorWalls: boolean,
	decorFloor: boolean
)
	local lim = limits()
	local u = lim.gridUnitStuds
	local old = model:FindFirstChild("Shell")
	if old then
		old:Destroy()
	end
	local shell = Instance.new("Folder")
	shell.Name = "Shell"
	local floorT = lim.floorThicknessStuds or 1
	local rects = Grid.mergeRects(renderCells(geo))
	local floorColor = hexColor(room.floor and room.floor.color, FLOOR_COLOR)
	if not decorFloor then
		for _, r in rects do
			newPart(
				shell,
				"Floor",
				Vector3.new(r.w * u, floorT, r.d * u),
				root * CFrame.new((r.x + r.w / 2) * u, -floorT / 2, (r.z + r.d / 2) * u),
				floorColor
			)
		end
	end
	-- walls (Decor builds the rectangle up to the lowest wall height; we add the rest)
	local t = lim.wallThicknessStuds or 1
	for _, wall in geo.walls do
		local finish = room.walls and room.walls[wall.index]
		local color = hexColor(finish and finish.paint, WALL_COLOR)
		local fromHeight = if decorWalls then math.min(wall.height, wall.heightEnd) else 0
		buildWall(shell, root, geo, wall, u, fromHeight, color)
		-- corner post at the start vertex hides gaps between non-parallel walls; with a
		-- half wall under a roof the posts carry the roof up to the spring line
		local h = math.max(wall.height, 0)
		if geo.halfWall and not geo.openAir then
			h = geo.ceilingHeight
		end
		local post = newPart(
			shell,
			"Corner",
			Vector3.new(t, h * u, t),
			root
				* CFrame.new(
					wall.a.x * u - wall.normal.x * t / 2,
					h * u / 2,
					wall.a.z * u - wall.normal.z * t / 2
				),
			color
		)
		if wall.glass then
			post.Color = Color3.fromRGB(70, 90, 70) -- greenhouse frame
		end
	end
	buildCeiling(shell, geo, root, rects, u)
	-- platforms (solid raised floors)
	for _, p in geo.platforms or {} do
		local top = p.height * u
		for _, r in Grid.mergeRects(p.cells) do
			newPart(
				shell,
				"Platform",
				Vector3.new(r.w * u, top, r.d * u),
				root * CFrame.new((r.x + r.w / 2) * u, top / 2, (r.z + r.d / 2) * u),
				floorColor
			)
		end
		buildRailings(shell, geo, root, p.polygon, p.height, if p.stairs then { p.stairs } else {}, u)
	end
	-- mezzanine
	local m = geo.mezzanine
	if m then
		local top, th = m.height * u, m.thickness * u
		for _, r in Geometry.mezzanineRects(geo) do
			newPart(
				shell,
				"Mezzanine",
				Vector3.new(r.w * u, th, r.d * u),
				root * CFrame.new((r.x + r.w / 2) * u, top - th / 2, (r.z + r.d / 2) * u),
				FLOOR_COLOR
			)
		end
		buildRailings(shell, geo, root, m.polygon, m.height, if m.stairs then { m.stairs } else {}, u)
	end
	for _, st in geo.stairs or {} do
		buildStairs(shell, root, st, u)
	end
	-- wave 4 detail: doors, trims, caps, exterior, beams, nosing, edging
	local okSpecs, specs = pcall(
		ShellDetail.shell,
		geo,
		ShellDetail.style(templateOf(room)),
		lim,
		currentDetail,
		{ windowSills = drawWindowGlass }
	)
	if okSpecs then
		local detailFolder = Instance.new("Folder")
		detailFolder.Name = "Detail"
		detailFolder.Parent = shell
		buildSpecs(detailFolder, specs, root)
	else
		warn("[Room.Renderer] shell detail failed: " .. tostring(specs))
	end
	for _, d in shell:GetDescendants() do
		if d:IsA("BasePart") and d.Material ~= Enum.Material.Glass then
			d.CastShadow = d.Name == "Ceiling" or string.sub(d.Name, 1, 4) == "Wall"
		end
	end
	shell.Parent = model -- parent once: one replication / render batch
end

-- ------------------------------------------------------------ items

function Renderer.buildItemModel(def: any, placed: any?): Model
	local B = Builder()
	if B and type(B.build) == "function" then
		-- items follow the same detail level as the room shell (setCurrentDetail)
		local ok, m = pcall(B.build, def, placed, { detail = currentDetail })
		if ok and typeof(m) == "Instance" and m:IsA("Model") then
			return m
		end
	end
	local u = limits().gridUnitStuds
	local model = Instance.new("Model")
	model.Name = def.id
	local w, d = def.footprint[1], def.footprint[2]
	local h = math.max(def.height, u)
	local part = Instance.new("Part")
	part.Name = (def.colorSlots and def.colorSlots[1]) or "Body"
	part.Anchored = true
	part.Size = Vector3.new(w, h, d)
	part.CFrame = CFrame.new(0, h / 2, 0)
	part.PivotOffset = CFrame.new(0, -h / 2, 0)
	part.Material = Enum.Material.SmoothPlastic
	local slot = def.colorSlots and def.colorSlots[1]
	local hex = (placed and slot and placed.colors and placed.colors[slot])
		or (slot and def.defaultColors[slot])
	part.Color = hexColor(hex, BOX_COLOR)
	part.Parent = model
	model.PrimaryPart = part
	model:SetAttribute("ItemId", def.id)
	if placed then
		model:SetAttribute("Uid", placed.uid)
	end
	return model
end

--- Studs between the wall line and the visible wall surface (Decor's finish
--- panel depth when Decor renders the walls, else 0).
function Renderer.wallSurfaceOffset(): number
	if DecorRender() == nil then
		return 0
	end
	local ok, cfg = pcall(Config.get, "decor")
	local rc = ok and type(cfg) == "table" and cfg.render
	if type(rc) ~= "table" then
		return 0
	end
	return (tonumber(rc.wallInset) or 0) + (tonumber(rc.wallThickness) or 0)
end

local function yaw(deg: number): CFrame
	return CFrame.Angles(0, math.rad(deg), 0)
end

function Renderer.placementLocalCFrame(
	room: any,
	p: any,
	def: any,
	geo: any,
	defs: { [string]: any },
	u: number
): CFrame?
	local lim = limits()
	local s = if type(p.scale) == "number" then p.scale else 1
	if p.surface == "floor" or p.surface == "ceiling" then
		local sh = Validate.shapeOf(p, def, lim)
		local y = p.cell.y * u
		if p.surface == "ceiling" then
			y = Geometry.ceilingHeightAt(geo, sh.cx, sh.cz) * u - def.height * s
		end
		return CFrame.new(sh.cx * u, y, sh.cz * u) * yaw(Grid.yawDegrees(p.rotation, p.angle))
	elseif p.surface == "wall" then
		local wall = p.wallIndex and geo.walls[p.wallIndex]
		if wall == nil then
			return nil
		end
		local span = Validate.wallSpanOf(p, def, lim)
		local pt = Geometry.wallPoint(wall, (span.x0 + span.x1) / 2)
		local n = Vector3.new(wall.normal.x, 0, wall.normal.z)
		-- sit on the visible wall surface: Decor's finish panels stand proud of the
		-- wall line by wallInset + wallThickness (data/decor.json render)
		local pos = Vector3.new(pt.x * u, span.y0 * u, pt.z * u)
			+ n * (def.footprint[2] * s / 2 + Renderer.wallSurfaceOffset())
		return CFrame.lookAt(pos, pos + n)
	elseif p.surface == "mount" then
		local parentCF = p.parentUid and Renderer.itemLocalCFrame(room, p.parentUid, geo, defs, u)
		local parent = p.parentUid and room.items[p.parentUid]
		local pdef = parent and defs[parent.itemId]
		if parentCF == nil or pdef == nil then
			return nil
		end
		local ps = if type(parent.scale) == "number" then parent.scale else 1
		for _, mp in pdef.mountPoints do
			if mp.name == p.mountPoint then
				local o = mp.offset
				return parentCF
					* CFrame.new(o[1] * ps, o[2] * ps, o[3] * ps)
					* yaw(Grid.yawDegrees(p.rotation, p.angle))
			end
		end
		return parentCF
	end
	return nil
end

function Renderer.itemLocalCFrame(
	room: any,
	uid: number,
	geo: any,
	defs: { [string]: any },
	u: number
): CFrame?
	local it = room.items[uid]
	local def = it and defs[it.itemId]
	if def == nil then
		return nil
	end
	return Renderer.placementLocalCFrame(room, it, def, geo, defs, u)
end

local function sortedPairsString(t: { [string]: any }?, fn: (any) -> string): string
	if t == nil then
		return ""
	end
	local ks: { string } = {}
	for k in t do
		table.insert(ks, k)
	end
	table.sort(ks)
	local parts: { string } = {}
	for _, k in ks do
		table.insert(parts, k .. "=" .. fn(t[k]))
	end
	return table.concat(parts, ",")
end

-- Look signature (colours + materials) and structure signature (id + light).
local function lookSig(it: any): string
	return sortedPairsString(it.colors, tostring)
		.. ";"
		.. sortedPairsString(it.materials, function(m: any): string
			return tostring(m.material) .. "/" .. tostring(m.wood)
		end)
end

local function structSig(it: any): string
	local l = it.light
	local ls = if l then `{l.color}|{l.brightness}|{l.range}|{l.anim}|{l.animSpeed}` else ""
	return it.itemId .. "#" .. ls
end

local function addLight(model: Model, it: any, def: any)
	if not def.light then
		return
	end
	local D = DecorRender()
	local done = false
	if D and type(D.lightFor) == "function" then
		done = pcall(D.lightFor, model, it, def)
	end
	if not done and model.PrimaryPart then
		local l = Instance.new("PointLight")
		local s = it.light or {}
		l.Color = hexColor(s.color or def.light.defaultColor, Color3.new(1, 1, 1))
		l.Brightness = s.brightness or def.light.defaultBrightness
		l.Range = s.range or def.light.defaultRange
		l.Shadows = false
		l.Parent = model.PrimaryPart
	end
end

local function applyScale(model: Model, s: number)
	local cur = model:GetAttribute("Scale")
	if cur == s or (cur == nil and s == 1) then
		return
	end
	local ok = pcall(function()
		model:ScaleTo(s)
	end)
	if ok then
		model:SetAttribute("Scale", s)
	end
end

-- Creates or updates the model for `uid` (reusing the existing instance when possible).
local function syncItem(
	itemsFolder: Instance,
	room: any,
	uid: number,
	geo: any,
	root: CFrame,
	defs: any,
	u: number
)
	local it = room.items[uid]
	local def = it and defs[it.itemId]
	local existing = itemsFolder:FindFirstChild(tostring(uid))
	if def == nil then
		if existing then
			existing:Destroy()
		end
		return
	end
	local cf = Renderer.itemLocalCFrame(room, uid, geo, defs, u)
	if cf == nil then
		if existing then
			existing:Destroy()
		end
		return
	end
	local scale = if type(it.scale) == "number" then it.scale else 1
	local ss, ls = structSig(it), lookSig(it)
	local model: Model? = nil
	if existing and existing:IsA("Model") and existing:GetAttribute("StructSig") == ss then
		model = existing :: Model
		if existing:GetAttribute("LookSig") ~= ls then
			local B = Builder()
			local okApply = B ~= nil
				and type(B.applySlots) == "function"
				and pcall(B.applySlots, existing, def, it)
			if okApply then
				existing:SetAttribute("LookSig", ls)
			else
				model = nil -- fall back to a rebuild
			end
		end
	end
	if model == nil then
		if existing then
			existing:Destroy()
		end
		local m = Renderer.buildItemModel(def, it)
		m.Name = tostring(uid)
		m:SetAttribute("Uid", uid)
		m:SetAttribute("ItemId", it.itemId)
		m:SetAttribute("StructSig", ss)
		m:SetAttribute("LookSig", ls)
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
		applyScale(m, scale)
		m:PivotTo(root * cf)
		addLight(m, it, def)
		if it.surface == "ceiling" and def.light then
			local okRose, rose = pcall(ShellDetail.ceilingRose, def.height * scale, currentDetail)
			if okRose then
				buildSpecs(m, rose, m:GetPivot())
			end
		end
		m.Parent = itemsFolder
		return
	end
	local mm = model :: Model
	applyScale(mm, scale)
	local target = root * cf
	if not mm:GetPivot():FuzzyEq(target, 1e-4) then
		mm:PivotTo(target)
	end
end

local function rootOf(model: Model): CFrame
	return model:GetPivot()
end

local function itemsFolderOf(model: Model): Instance
	local folder = model:FindFirstChild("Items")
	if folder == nil then
		local f = Instance.new("Folder")
		f.Name = "Items"
		f.Parent = model
		folder = f
	end
	return folder :: Instance
end

-- Reconciles every item model with room.items (removes stale, reuses the rest).
local function syncAllItems(model: Model, room: any, geo: any)
	local folder = itemsFolderOf(model)
	local defs = defsTable()
	local u = limits().gridUnitStuds
	local root = rootOf(model)
	for _, child in folder:GetChildren() do
		local uid = tonumber(child.Name)
		if uid == nil or room.items[uid] == nil then
			child:Destroy()
		end
	end
	local uids = {}
	for uid in room.items do
		table.insert(uids, uid)
	end
	table.sort(uids)
	for _, uid in uids do
		syncItem(folder, room, uid, geo, root, defs, u)
	end
end

local function buildDecor(model: Model, room: any, geo: any, opts: any): (boolean, boolean)
	local D = DecorRender()
	if D == nil then
		return false, false
	end
	local wallsOk, panels = false, nil
	if type(D.walls) == "function" then
		wallsOk, panels = pcall(D.walls, room, geo, model)
		if not wallsOk then
			warn("[Room.Renderer] Decor walls failed: " .. tostring(panels))
		end
	end
	local floorOk = false
	if type(D.floor) == "function" then
		local ok, err = pcall(D.floor, room, geo, model)
		floorOk = ok
		if not ok then
			warn("[Room.Renderer] Decor floor failed: " .. tostring(err))
		end
	end
	if type(D.pipes) == "function" then
		for _, structure in room.pipes or {} do
			pcall(D.pipes, structure, model)
		end
	end
	-- tag Decor's trims (baseboard / wainscot / crown) with their wall so the
	-- camera cutaway can fade them with the wall: CollectionService tag
	-- "SpruceWallTrim" + attribute WallIndex (the panel's DecorWallIndex)
	local trimFolder = model:FindFirstChild("DecorWalls")
	if trimFolder and wallsOk and type(panels) == "table" then
		for _, p in trimFolder:GetDescendants() do
			if p:IsA("BasePart") and (p.Name == "Baseboard" or p.Name == "Wainscot" or p.Name == "Crown") then
				local best, bestZ = nil, math.huge
				for wi, list in panels do
					for _, panelPart in list do
						if panelPart.CFrame.LookVector:Dot(p.CFrame.LookVector) > 0.99 then
							local l = panelPart.CFrame:PointToObjectSpace(p.Position)
							local sz = panelPart.Size
							if math.abs(l.X) <= sz.X / 2 + 0.01 and math.abs(l.Y) <= sz.Y / 2 + 0.01 then
								if math.abs(l.Z) < bestZ then
									best, bestZ = wi, math.abs(l.Z)
								end
							end
						end
					end
				end
				if best then
					p:SetAttribute("WallIndex", best)
					CollectionService:AddTag(p, "SpruceWallTrim")
				end
			end
		end
	end
	-- glass walls stay glass whatever finish Decor painted
	local decorFolder = model:FindFirstChild("DecorWalls")
	if decorFolder then
		for _, p in decorFolder:GetDescendants() do
			local wi = p:GetAttribute("DecorWallIndex")
			if p:IsA("BasePart") and type(wi) == "number" and geo.walls[wi] and geo.walls[wi].glass then
				glassify(p)
				for _, c in p:GetChildren() do
					if c:IsA("Texture") or c:IsA("Decal") or c:IsA("SurfaceGui") then
						c:Destroy()
					end
				end
			end
		end
	end
	if
		opts.includeCanvases ~= false
		and wallsOk
		and type(panels) == "table"
		and type(D.canvas) == "function"
	then
		local u = limits().gridUnitStuds
		for _, canvas in room.canvases or {} do
			local wall = geo.walls[canvas.wallIndex]
			if not canvas.hidden and not (wall and wall.glass) then
				local list = panels[canvas.wallIndex]
				local host: BasePart? = nil
				if list then
					for _, p in list do
						local along = (p:GetAttribute("AlongStart") :: number?) or 0
						local x = canvas.origin[1] * u
						if x >= along and x <= along + p.Size.X then
							host = p
						end
					end
					host = host or list[1]
				end
				if host then
					pcall(D.canvas, canvas, host, opts.blurCanvases == true)
				end
			end
		end
	end
	return wallsOk, floorOk
end

-- Everything the shell + decor depend on, as one string.
local function shellKey(room: any): string
	local parts: { string } = { tostring(room.templateId), tostring(room.size) }
	local t = room.tweaks or {}
	table.insert(parts, sortedPairsString(t.wallLengthDeltas, tostring))
	table.insert(parts, tostring(t.ceilingHeight) .. "/" .. tostring(t.doorOffset))
	for _, w in t.windows or {} do
		table.insert(parts, `{w.wallIndex},{w.offset},{w.width},{w.height},{w.sill}`)
	end
	local wks = {}
	for k in room.walls or {} do
		table.insert(wks, k)
	end
	table.sort(wks)
	for _, k in wks do
		local f = room.walls[k]
		table.insert(
			parts,
			`{k}:{f.paint}{f.pattern}{f.patternColor}{f.patternScale}{f.wainscoting}{f.wainscotColor}{f.baseboard}{f.crownMolding}`
		)
	end
	local fl = room.floor
	if fl then
		table.insert(
			parts,
			`{fl.style}{fl.color}{fl.material and fl.material.material}{fl.material and fl.material.wood}`
		)
	end
	for _, c in room.canvases or {} do
		local runs: { string } = {}
		for _, r in c.pixels do
			table.insert(runs, `{r[1]}.{r[2]}`)
		end
		table.insert(
			parts,
			`C{c.wallIndex}@{c.origin[1]},{c.origin[2]}x{c.scale}{c.hidden}:` .. table.concat(runs, " ")
		)
	end
	local wins = room.windows or {}
	local winKeys = {}
	for k in wins do
		table.insert(winKeys, k)
	end
	table.sort(winKeys)
	for _, k in winKeys do
		local f = wins[k]
		table.insert(parts, `W{k}:{f.style}{f.glass}{f.frameColor}{f.tint}{f.treatment}{f.treatmentColor}`)
	end
	for _, p in room.pipes or {} do
		local segs: { string } = {}
		for _, sg in p.segments do
			table.insert(
				segs,
				`{sg.uid}{sg.kind}{sg.cell.x},{sg.cell.y},{sg.cell.z}r{table.concat(sg.rotation, ",")}l{sg.length}`
			)
		end
		table.insert(
			parts,
			`P{p.id}{p.color}{p.finish.material}{p.finish.wood}{p.anchored}:` .. table.concat(segs, " ")
		)
	end
	return table.concat(parts, "|")
end

local function rebuildShell(model: Model, room: any, geo: any, opts: any)
	setCurrentDetail(model, opts)
	model:SetAttribute("Detail", currentDetail)
	for _, name in { "DecorWalls", "DecorFloor" } do
		local f = model:FindFirstChild(name)
		if f then
			f:Destroy()
		end
	end
	for _, c in model:GetChildren() do
		if string.sub(c.Name, 1, 5) == "Pipes" then
			c:Destroy()
		end
	end
	local decorWalls, decorFloor = buildDecor(model, room, geo, opts)
	-- wave 3: Decor draws every window (style, glass, treatments, skylights);
	-- our own plain glass is only the fallback
	local D = DecorRender()
	local windowsOk = false
	if D and type(D.windows) == "function" then
		-- match our wall shell: walls run from the inner face outward by wallThicknessStuds
		local t = limits().wallThicknessStuds or 1
		local ok, err = pcall(D.windows, room, geo, model, { wallThickness = t, out = t / 2 })
		windowsOk = ok
		if not ok then
			warn("[Room.Renderer] Decor windows failed: " .. tostring(err))
		end
	end
	drawWindowGlass = not windowsOk
	buildShell(model, room, geo, rootOf(model), decorWalls, decorFloor)
	drawWindowGlass = true
	model:SetAttribute("ShellKey", shellKey(room) .. "|" .. currentDetail)
end

-- Small details (switch, outlets, radiator / vent) yield to items: rebuilt
-- only when the shell, the detail level or a wall / ground-floor item changes.
local function smallKey(model: Model, room: any): string
	local parts: { string } = { tostring(model:GetAttribute("ShellKey")) }
	local uids = {}
	for uid, it in room.items do
		if it.surface == "wall" or (it.surface == "floor" and it.cell.y == 0) then
			table.insert(uids, uid)
		end
	end
	table.sort(uids)
	for _, uid in uids do
		local it = room.items[uid]
		local f = it.fine or {}
		table.insert(
			parts,
			`{uid}:{it.itemId}:{it.surface}:{it.wallIndex}:{it.cell.x},{it.cell.y},{it.cell.z}:{it.rotation}:{it.angle}:{f[1]},{f[2]}:{it.scale}`
		)
	end
	return table.concat(parts, ";")
end

local function syncSmall(model: Model, room: any, geo: any)
	local key = smallKey(model, room)
	local old = model:FindFirstChild("ShellSmall")
	if old and model:GetAttribute("SmallKey") == key then
		return
	end
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "ShellSmall"
	local ok, specs = pcall(ShellDetail.small, geo, ShellDetail.style(templateOf(room)), room, {
		get = function(_: any, id: string): any
			return defsTable()[id]
		end,
	}, limits(), detailFor(model, nil))
	if ok then
		buildSpecs(folder, specs, rootOf(model))
	else
		warn("[Room.Renderer] small details failed: " .. tostring(specs))
	end
	folder.Parent = model
	model:SetAttribute("SmallKey", key)
end

-- ------------------------------------------------------------ public

function Renderer.render(room: any, parent: Instance, opts: any?): Model
	local o = opts or {}
	local origin: CFrame = o.origin or CFrame.identity
	local model = Instance.new("Model")
	model.Name = o.name or "Room" -- opaque: never derive instance names from the owner
	local originPart = Instance.new("Part")
	originPart.Name = "Origin"
	originPart.Anchored = true
	originPart.CanCollide = false
	originPart.CanQuery = false
	originPart.CanTouch = false
	originPart.Transparency = 1
	originPart.Size = Vector3.new(1, 1, 1)
	originPart.CFrame = origin
	originPart.Parent = model
	model.PrimaryPart = originPart
	model:SetAttribute("TemplateId", room.templateId)
	model:SetAttribute("GridUnit", limits().gridUnitStuds)
	model:SetAttribute("IncludeCanvases", o.includeCanvases ~= false)
	model:SetAttribute("BlurCanvases", o.blurCanvases == true)

	local geo = geometryFor(room)
	if geo then
		rebuildShell(model, room, geo, o)
		syncAllItems(model, room, geo)
		syncSmall(model, room, geo)
	else
		warn("[Room.Renderer] unknown template " .. tostring(room.templateId))
	end
	model.Parent = parent -- built off-world, parented once
	return model
end

function Renderer.sync(model: Model, room: any)
	local geo = geometryFor(room)
	if geo == nil then
		return
	end
	if model:GetAttribute("ShellKey") ~= shellKey(room) .. "|" .. detailFor(model, nil) then
		rebuildShell(model, room, geo, {
			includeCanvases = model:GetAttribute("IncludeCanvases") ~= false,
			blurCanvases = model:GetAttribute("BlurCanvases") == true,
		})
	end
	setCurrentDetail(model, nil)
	syncAllItems(model, room, geo)
	syncSmall(model, room, geo)
end

function Renderer.update(model: Model, room: any, changedUid: number?)
	if changedUid == nil then
		Renderer.sync(model, room)
		return
	end
	local geo = geometryFor(room)
	if geo == nil then
		return
	end
	local folder = itemsFolderOf(model)
	-- re-sync the changed item and every item mounted (directly or not) on it,
	-- and drop models whose item is gone
	local affected: { [number]: boolean } = { [changedUid] = true }
	local grew = true
	while grew do
		grew = false
		for uid, it in room.items do
			if not affected[uid] and it.parentUid and affected[it.parentUid] then
				affected[uid] = true
				grew = true
			end
		end
	end
	for _, child in folder:GetChildren() do
		local uid = tonumber(child.Name)
		if uid and room.items[uid] == nil then
			child:Destroy()
		end
	end
	local defs = defsTable()
	local u = limits().gridUnitStuds
	local root = rootOf(model)
	local order = {}
	for uid in affected do
		table.insert(order, uid)
	end
	table.sort(order)
	setCurrentDetail(model, nil)
	for _, uid in order do
		syncItem(folder, room, uid, geo, root, defs, u)
	end
	syncSmall(model, room, geo)
end

--- Changes the shell detail level of a rendered room ("low" | "med" | "high")
--- and rebuilds the shell, small details and ceiling roses.
function Renderer.setModelDetail(model: Model, room: any, level: string)
	model:SetAttribute("Detail", if level == "medium" then "med" else level)
	local items = model:FindFirstChild("Items")
	if items then
		items:ClearAllChildren() -- ceiling roses follow the level: rebuild item models
	end
	Renderer.sync(model, room)
end

Renderer.geometryFor = geometryFor
Renderer.shellKey = shellKey

return Renderer
