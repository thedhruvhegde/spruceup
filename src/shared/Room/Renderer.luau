--!strict
--[[
	Room/Renderer (Roblox) — builds a whole room as a Model.

	Renderer.render(room, parent, opts?) -> Model
	Renderer.update(model, room, changedUid?)          incremental: rebuild one item subtree
	                                                   (nil = rebuild shell + all items)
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
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RoomFolder = script.Parent
local Config = require(Shared:WaitForChild("Config")) :: any
local Geometry = require(RoomFolder:WaitForChild("Geometry")) :: any
local Grid = require(Shared:WaitForChild("Placement"):WaitForChild("Grid")) :: any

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

local function folderIn(parent: Instance, name: string): Folder
	local old = parent:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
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
	local wallCF = root
		* CFrame.fromMatrix(
			Vector3.new(wall.a.x * u, 0, wall.a.z * u),
			Vector3.new(wall.dir.x, 0, wall.dir.z),
			Vector3.yAxis
		)
	-- local frame: +X along the wall, +Y up, +Z into the room; thickness is outward (-Z)
	local cuts: { number } = { 0, wall.length }
	for _, o in wall.openings do
		table.insert(cuts, o.offset)
		table.insert(cuts, o.offset + o.width)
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
				if opening.kind == "window" then
					local glass = newPart(
						folder,
						"WindowGlass",
						Vector3.new((x1 - x0) * u, opening.height * u, 0.1),
						wallCF * CFrame.new(mid * u, (opening.sill + opening.height / 2) * u, -t / 2),
						Color3.fromRGB(200, 225, 240)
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
				newWedge(folder, "WallSlope" .. wall.index, Vector3.new(t, dh * u, (x1 - x0) * u), cf, color)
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
	local shell = folderIn(model, "Shell")
	local floorT = lim.floorThicknessStuds or 1
	local rects = Grid.mergeRects(renderCells(geo))
	if not decorFloor then
		local floorColor = hexColor(room.floor and room.floor.color, FLOOR_COLOR)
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
	for _, wall in geo.walls do
		local finish = room.walls and room.walls[wall.index]
		local color = hexColor(finish and finish.paint, WALL_COLOR)
		local fromHeight = if decorWalls then math.min(wall.height, wall.heightEnd) else 0
		buildWall(shell, root, geo, wall, u, fromHeight, color)
		local t = lim.wallThicknessStuds or 1
		-- corner post at the start vertex hides gaps between non-parallel walls
		local h = math.max(wall.height, 0)
		newPart(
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
	end
	-- ceiling
	local ceilT = 0.5
	for _, r in rects do
		local x0, z0, x1, z1 = r.x * u, r.z * u, (r.x + r.w) * u, (r.z + r.d) * u
		if geo.slant then
			local s = geo.slant
			local function pt(x: number, z: number): Vector3
				return Vector3.new(x, Geometry.ceilingHeightAt(geo, x / u, z / u) * u, z)
			end
			local lowEnd, highEnd, width
			if s.axis == "z" then
				lowEnd, highEnd, width = pt((x0 + x1) / 2, z0), pt((x0 + x1) / 2, z1), x1 - x0
			else
				lowEnd, highEnd, width = pt(x0, (z0 + z1) / 2), pt(x1, (z0 + z1) / 2), z1 - z0
			end
			local mid = (lowEnd + highEnd) / 2
			local length = (highEnd - lowEnd).Magnitude
			local cf = CFrame.lookAt(mid, highEnd) * CFrame.new(0, ceilT / 2, 0)
			newPart(shell, "Ceiling", Vector3.new(width, ceilT, length), root * cf, CEILING_COLOR)
		else
			newPart(
				shell,
				"Ceiling",
				Vector3.new(x1 - x0, ceilT, z1 - z0),
				root * CFrame.new((x0 + x1) / 2, geo.ceilingHeight * u + ceilT / 2, (z0 + z1) / 2),
				CEILING_COLOR
			)
		end
	end
	-- mezzanine, railings and stairs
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
		local stairs = m.stairs
		local gap: any = nil
		if stairs then
			local r = stairs.rect
			local steps = math.max(1, math.ceil(top))
			local rise = top / steps
			local axis = string.sub(stairs.ascend, 2, 2)
			local sign = if string.sub(stairs.ascend, 1, 1) == "-" then -1 else 1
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
				newPart(shell, "Step", size, root * CFrame.new(cx, h / 2, cz), FLOOR_COLOR)
			end
			gap = { axis = axis, r = r }
		end
		for i = 1, #m.polygon do
			local a, b = m.polygon[i], m.polygon[(i % #m.polygon) + 1]
			local mx, mz = (a.x + b.x) / 2, (a.z + b.z) / 2
			local onWall = false
			for _, w in geo.walls do
				if Grid.onSegment(mx, mz, w.a, w.b) then
					onWall = true
				end
			end
			if not onWall then
				local function rail(p: any, q: any)
					local dx, dz = (q.x - p.x) * u, (q.z - p.z) * u
					local l = math.sqrt(dx * dx + dz * dz)
					if l > 0.05 then
						local c = Vector3.new((p.x + q.x) / 2 * u, top + 1.5, (p.z + q.z) / 2 * u)
						local cf = CFrame.lookAt(c, c + Vector3.new(dx, 0, dz))
						newPart(
							shell,
							"Railing",
							Vector3.new(0.2, 3, l),
							root * cf,
							Color3.fromRGB(90, 62, 40)
						)
					end
				end
				-- leave an opening where the stairs arrive
				if gap and gap.axis == "z" and a.z == b.z then
					local g0, g1 = gap.r.x, gap.r.x + gap.r.w
					local lo, hi = math.min(a.x, b.x), math.max(a.x, b.x)
					rail({ x = lo, z = a.z }, { x = math.max(lo, math.min(g0, hi)), z = a.z })
					rail({ x = math.min(hi, math.max(g1, lo)), z = a.z }, { x = hi, z = a.z })
				elseif gap and gap.axis == "x" and a.x == b.x then
					local g0, g1 = gap.r.z, gap.r.z + gap.r.d
					local lo, hi = math.min(a.z, b.z), math.max(a.z, b.z)
					rail({ x = a.x, z = lo }, { x = a.x, z = math.max(lo, math.min(g0, hi)) })
					rail({ x = a.x, z = math.min(hi, math.max(g1, lo)) }, { x = a.x, z = hi })
				else
					rail(a, b)
				end
			end
		end
	end
	for _, d in shell:GetDescendants() do
		if d:IsA("BasePart") then
			d.CastShadow = d.Name == "Ceiling" or string.sub(d.Name, 1, 4) == "Wall"
		end
	end
end

-- ------------------------------------------------------------ items

function Renderer.buildItemModel(def: any, placed: any?): Model
	local B = Builder()
	if B and type(B.build) == "function" then
		local ok, m = pcall(B.build, def, placed)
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

local function quarter(r: number): CFrame
	return CFrame.Angles(0, (r % 4) * math.pi / 2, 0)
end

function Renderer.placementLocalCFrame(
	room: any,
	p: any,
	def: any,
	geo: any,
	defs: { [string]: any },
	u: number
): CFrame?
	if p.surface == "floor" or p.surface == "ceiling" then
		local w, d = Grid.footprint(def.footprint, p.rotation, u)
		local cx, cz = p.cell.x + w / 2, p.cell.z + d / 2
		local y = p.cell.y * u
		if p.surface == "ceiling" then
			y = Geometry.ceilingHeightAt(geo, cx, cz) * u - def.height
		end
		return CFrame.new(cx * u, y, cz * u) * quarter(p.rotation)
	elseif p.surface == "wall" then
		local wall = p.wallIndex and geo.walls[p.wallIndex]
		if wall == nil then
			return nil
		end
		local w = Grid.toGridCeil(def.footprint[1], u)
		local pt = Geometry.wallPoint(wall, p.cell.x + w / 2)
		local n = Vector3.new(wall.normal.x, 0, wall.normal.z)
		local pos = Vector3.new(pt.x * u, p.cell.y * u, pt.z * u) + n * (def.footprint[2] / 2)
		return CFrame.lookAt(pos, pos + n)
	elseif p.surface == "mount" then
		local parentCF = p.parentUid and Renderer.itemLocalCFrame(room, p.parentUid, geo, defs, u)
		local parent = p.parentUid and room.items[p.parentUid]
		local pdef = parent and defs[parent.itemId]
		if parentCF == nil or pdef == nil then
			return nil
		end
		for _, mp in pdef.mountPoints do
			if mp.name == p.mountPoint then
				local o = mp.offset
				return parentCF * CFrame.new(o[1], o[2], o[3]) * quarter(p.rotation)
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

local function buildItem(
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
	if def == nil then
		return
	end
	local cf = Renderer.itemLocalCFrame(room, uid, geo, defs, u)
	if cf == nil then
		return
	end
	local model = Renderer.buildItemModel(def, it)
	model.Name = tostring(uid)
	model:SetAttribute("Uid", uid)
	model:SetAttribute("ItemId", it.itemId)
	model:PivotTo(root * cf)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	model.Parent = itemsFolder
	if def.light then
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
end

local function rootOf(model: Model): CFrame
	return model:GetPivot()
end

local function buildItems(model: Model, room: any, geo: any)
	local folder = folderIn(model, "Items")
	local defs = defsTable()
	local u = limits().gridUnitStuds
	local root = rootOf(model)
	local uids = {}
	for uid in room.items do
		table.insert(uids, uid)
	end
	table.sort(uids)
	for _, uid in uids do
		buildItem(folder, room, uid, geo, root, defs, u)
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
	if
		opts.includeCanvases ~= false
		and wallsOk
		and type(panels) == "table"
		and type(D.canvas) == "function"
	then
		local u = limits().gridUnitStuds
		for _, canvas in room.canvases or {} do
			if not canvas.hidden then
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
		local decorWalls, decorFloor = buildDecor(model, room, geo, o)
		buildShell(model, room, geo, origin, decorWalls, decorFloor)
		buildItems(model, room, geo)
	else
		warn("[Room.Renderer] unknown template " .. tostring(room.templateId))
	end
	model.Parent = parent
	return model
end

function Renderer.update(model: Model, room: any, changedUid: number?)
	local geo = geometryFor(room)
	if geo == nil then
		return
	end
	if changedUid == nil then
		local opts = {
			includeCanvases = model:GetAttribute("IncludeCanvases") ~= false,
			blurCanvases = model:GetAttribute("BlurCanvases") == true,
		}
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
		buildShell(model, room, geo, rootOf(model), decorWalls, decorFloor)
		buildItems(model, room, geo)
		return
	end
	local folder = model:FindFirstChild("Items")
	if folder == nil then
		buildItems(model, room, geo)
		return
	end
	-- rebuild the changed item and every item mounted (directly or not) on it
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
		-- also drop stale models whose parent is affected but which were removed
		for _, child in folder:GetChildren() do
			local uid = tonumber(child.Name)
			if uid and not affected[uid] and room.items[uid] == nil then
				affected[uid] = true
				grew = true
			end
		end
	end
	for uid in affected do
		local old = folder:FindFirstChild(tostring(uid))
		if old then
			old:Destroy()
		end
	end
	local defs = defsTable()
	local u = limits().gridUnitStuds
	local root = rootOf(model)
	local order = {}
	for uid in affected do
		if room.items[uid] then
			table.insert(order, uid)
		end
	end
	table.sort(order) -- order is irrelevant: each CFrame is computed from room state, not from models
	for _, uid in order do
		buildItem(folder, room, uid, geo, root, defs, u)
	end
end

Renderer.geometryFor = geometryFor

return Renderer
