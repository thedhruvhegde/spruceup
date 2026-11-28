--!strict
--[[
	Decor/Render — Roblox-facing renderer for decor (CONVENTIONS "Decor").
	Thin: all maths lives in the pure Decor modules.

	  Render.walls(room, geometry?, parent) -> { [wallIndex]: { BasePart } }
	  Render.floor(room, geometry?, parent) -> Folder
	  Render.canvas(canvas, wallPart, blurred?) -> BasePart?
	  Render.reveal(canvasPart)                      un-blur a blurred canvas (client)
	  Render.pipes(structure, parent) -> Folder
	  Render.lightFor(model, placed, def) -> Light?
	  Render.ambient(settings)                       sets game.Lighting (call on the CLIENT for the viewed room)
	  Render.setPatternTextures({ [pattern] = { texture = "rbxassetid://..", studsPerTile = n } })
	  Render.ANIM_TAG                                CollectionService tag on animated Lights
	  Render.windows(room, geometry?, parent, opts?) -> Folder   (wave 3) every window opening + skylight
	      opts = { wallThickness?: studs, out?: studs from the polygon edge to the wall centre plane }

	Wave 2: wall treatments (split / ombre / accent), the 8 new patterns and
	stencils come from the pure Decor/WallSpec: ONE SurfaceGui per wall panel
	(a panel = wall rect left after cutting doors/windows), shapes laid out in
	whole-wall space so they line up across panels, ombre as a single UIGradient
	Frame. Floors: the same patterns as one SurfaceGui per merged FloorBase band
	(Top face; GUI x = +X, y = +Z) replacing plank/tile detail parts, plus one
	FloorBorder part per polygon edge for an inlay border. Canvases honour
	canvas.size (32 | 64, else inferred from the runs) and canvas.palette.
	Animated lights get attributes Anim/AnimSpeed/AnimSeed/BaseBrightness and
	the ANIM_TAG tag; nothing here animates.

	Space: positions are room-local and multiplied by the parent's pivot
	(Model:GetPivot(), BasePart.CFrame, else identity). Grid (x, z) maps to
	studs (x * gridUnitStuds, z * gridUnitStuds); y is up, floor top at y = 0.

	`geometry` is a Decor/Walls Geometry (grid units). When nil, or when it does
	not have that shape, it is derived from the room's template with
	Walls.fromTemplate.

	Wall panels: one Part per wall rectangle left after cutting out doors and
	windows. Their Front face (-Z) faces into the room and their local +X
	points to the viewer's LEFT (so a Front-face SurfaceGui reads left-to-right).
	Attributes: DecorWallIndex, AlongStart and Bottom (studs from the wall's left
	end / the floor to the panel's left / bottom edge), DecorOwner.

	Performance (30 FPS low-end phones): one part per panel + at most three trim
	parts; patterns ≤ render.maxPatternFrames Frames per panel; floor detail
	≤ render.maxFloorParts (coarsened automatically); canvases use 2D-merged
	Frames; pipes ≤ 4 parts per segment with CastShadow off; shadow-casting
	lights capped by limits.shadowLightCap per room model.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LightingService = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorFolder = Shared:WaitForChild("Decor")
local Config = require(Shared:WaitForChild("Config")) :: any
local Canvas = require(DecorFolder:WaitForChild("Canvas")) :: any
local Color = require(DecorFolder:WaitForChild("Color")) :: any
local Finishes = require(DecorFolder:WaitForChild("Finishes")) :: any
local Lighting = require(DecorFolder:WaitForChild("Lighting")) :: any
local Pipes = require(DecorFolder:WaitForChild("Pipes")) :: any
local Walls = require(DecorFolder:WaitForChild("Walls")) :: any
local WallSpec = require(DecorFolder:WaitForChild("WallSpec")) :: any
local Windows = require(DecorFolder:WaitForChild("Windows")) :: any

local CollectionService = game:GetService("CollectionService")

local Render = {}

-- Tag on every Light with an animation; the client light loop (DecorTools) drives them.
Render.ANIM_TAG = "DecorAnimLight"

local stampCache: { [string]: any }? = nil
local function stampDefs(): { [string]: any }
	if stampCache == nil then
		local ok, loaded = pcall(function()
			local dc, lim = Config.get("decor"), Config.get("limits")
			return (Canvas.loadStamps(Config.stamps(), dc.canvas.stampMaxSize, lim.canvasPaletteSize))
		end)
		stampCache = if ok then loaded else {}
	end
	return stampCache :: { [string]: any }
end

local patternTextures: { [string]: { texture: string, studsPerTile: number } } = {}

function Render.setPatternTextures(map: { [string]: { texture: string, studsPerTile: number } })
	patternTextures = map
end

-- ------------------------------------------------------------ helpers

local function decorCfg(): any
	return Config.get("decor")
end
local function limits(): any
	return Config.get("limits")
end

local function enumMaterial(name: string, fallback: Enum.Material): Enum.Material
	local ok, m = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	if ok and typeof(m) == "EnumItem" then
		return m :: Enum.Material
	end
	return fallback
end

local MATERIAL_NAMES: { [string]: string } = {
	wood = "Wood",
	metal = "Metal",
	glass = "Glass",
	fabric = "Fabric",
	stone = "Slate",
	brick = "Brick",
	plaster = "Plaster",
	tile = "CeramicTiles",
	marble = "Marble",
	leather = "Leather",
	plastic = "SmoothPlastic",
	neon = "Neon",
}

local function materialFor(key: string?): Enum.Material
	return enumMaterial(MATERIAL_NAMES[key or ""] or "SmoothPlastic", Enum.Material.SmoothPlastic)
end

local catalogMaterials: any = false
local function applyChoice(part: BasePart, choice: any)
	part.Material = materialFor(choice and choice.material)
	-- Wood types are MaterialVariants owned by Catalog/Materials (if present).
	if catalogMaterials == false then
		local ok, m = pcall(function()
			local cat = Shared:FindFirstChild("Catalog")
			local mod = cat and cat:FindFirstChild("Materials")
			return if mod then require(mod :: ModuleScript) else nil
		end)
		catalogMaterials = if ok then m else nil
	end
	if catalogMaterials and choice and choice.wood then
		pcall(catalogMaterials.apply, part, choice)
	end
end

local function hex3(hex: string?, fallback: string): Color3
	local h = if hex and Color.isHex(hex) then hex else fallback
	return Color3.fromHex(h)
end

local function rootCF(parent: Instance): CFrame
	if parent:IsA("Model") then
		return parent:GetPivot()
	elseif parent:IsA("BasePart") then
		return parent.CFrame
	end
	return CFrame.identity
end

local function newPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.Parent = parent
	return p
end

local function replaceChild(parent: Instance, name: string, className: string): Instance
	local old = parent:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local f = Instance.new(className)
	f.Name = name
	f.Parent = parent
	return f
end

local function resolveGeometry(room: any, geometry: any): any
	local geo = Walls.resolve(room, geometry, Config.templates(), limits())
	assert(geo, "Decor.Render: unknown template " .. tostring(room.templateId))
	return geo
end

-- CFrame for a wall-aligned box: Front (-Z) faces inward, +X = viewer-left.
local function wallCF(root: CFrame, wall: any, gu: number, along: number, up: number, out: number): CFrame
	local ax, az = wall.a[1] * gu, wall.a[2] * gu
	local len = wall.length
	local ux, uz = (wall.b[1] - wall.a[1]) / len, (wall.b[2] - wall.a[2]) / len
	local nx, nz = wall.normal[1], wall.normal[2]
	local pos = Vector3.new(ax + ux * along + nx * out, up, az + uz * along + nz * out)
	local zAxis = Vector3.new(-nx, 0, -nz)
	local yAxis = Vector3.yAxis
	local xAxis = yAxis:Cross(zAxis)
	return root * CFrame.fromMatrix(pos, xAxis, yAxis, zAxis)
end

-- ------------------------------------------------------------ wall patterns

local function frame(parent: Instance, color: Color3, x: number, y: number, w: number, h: number): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(x, y)
	f.Size = UDim2.fromScale(w, h)
	f.Parent = parent
	return f
end

-- One SurfaceGui per face from a pure WallSpec.Spec: a Frame per shape
-- (UICorner for circles) plus at most one UIGradient Frame (ombre).
local function specGui(part: BasePart, face: Enum.NormalId, spec: any, rc: any, name: string)
	local old = part:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	if #spec.shapes == 0 and spec.gradient == nil then
		return
	end
	local gui = Instance.new("SurfaceGui")
	gui.Name = name
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = rc.patternPixelsPerStud
	gui.LightInfluence = 1
	gui.ClipsDescendants = true
	if spec.gradient then
		local g = frame(gui, Color3.new(1, 1, 1), 0.5, 0.5, 1, 1)
		g.ZIndex = 0
		local grad = Instance.new("UIGradient")
		grad.Rotation = 90 -- keypoint 0 at the top
		grad.Color =
			ColorSequence.new(hex3(spec.gradient.top, "#FFFFFF"), hex3(spec.gradient.bottom, "#FFFFFF"))
		grad.Parent = g
	end
	for _, sh in spec.shapes do
		local f = frame(gui, hex3(sh.color, "#FFFFFF"), sh.x, sh.y, sh.w, sh.h)
		f.ZIndex = 1 + (sh.z or 0)
		if sh.rotation then
			f.Rotation = sh.rotation
		end
		if sh.transparency then
			f.BackgroundTransparency = sh.transparency
		end
		if sh.kind == "circle" then
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = f
		end
	end
	gui.Parent = part
end

-- panelRect = { along, bottom, w, h } studs; W, H = whole wall face in studs.
local function applyPattern(panel: BasePart, finish: any, rc: any, W: number, H: number, panelRect: any)
	local tex = patternTextures[finish.pattern]
	if tex and finish.treatment == nil and finish.stencil == nil then
		local t = Instance.new("Texture")
		t.Texture = tex.texture
		t.Face = Enum.NormalId.Front
		t.StudsPerTileU = tex.studsPerTile * finish.patternScale
		t.StudsPerTileV = tex.studsPerTile * finish.patternScale
		t.Color3 = hex3(finish.patternColor, "#FFFFFF")
		t.Parent = panel
		return
	end
	local spec = WallSpec.wall(finish, W, H, panelRect, rc, stampDefs())
	specGui(panel, Enum.NormalId.Front, spec, rc, "Pattern")
end

-- ------------------------------------------------------------ walls

function Render.walls(room: any, geometry: any, parent: Instance): { [number]: { BasePart } }
	local dc, lim = decorCfg(), limits()
	local rc = dc.render
	local gu = lim.gridUnitStuds
	local geo = resolveGeometry(room, geometry)
	local root = rootCF(parent)
	local folder = replaceChild(parent, "DecorWalls", "Folder")
	local out: { [number]: { BasePart } } = {}
	local trim = hex3(rc.trimColor, "#FFFFFF")
	for _, wall in geo.walls do
		local finish = Finishes.wallFor(room, wall.index, dc.finishes)
		local paint = hex3(finish.paint, "#FFFFFF")
		local wainColor = finish.wainscotColor or Color.lerp(finish.paint, "#000000", rc.wainscotShade)
		local panels: { BasePart } = {}
		for _, r in Walls.panelRects(wall.length, wall.height, wall.openings) do
			local w, h = (r.x1 - r.x0) * gu, (r.y1 - r.y0) * gu
			local along, bottom = r.x0 * gu, r.y0 * gu
			local depth = rc.wallThickness
			local cf = wallCF(root, wall, gu, along + w / 2, bottom + h / 2, rc.wallInset + depth / 2)
			local panel = newPart(folder, "Wall" .. wall.index, Vector3.new(w, h, depth), cf, paint)
			panel.CanQuery = true
			panel:SetAttribute("DecorWallIndex", wall.index)
			panel:SetAttribute("AlongStart", along)
			panel:SetAttribute("Bottom", bottom)
			panel:SetAttribute("DecorOwner", room.ownerUserId)
			applyPattern(
				panel,
				finish,
				rc,
				wall.length * gu,
				wall.height * gu,
				{ along = along, bottom = bottom, w = w, h = h }
			)
			if finish.accent then
				panel:SetAttribute("DecorAccent", true)
			end
			table.insert(panels, panel)

			local function trimPart(name: string, y0: number, y1: number, d: number, color: Color3)
				local th = y1 - y0
				if th > 0.01 then
					local tcf = panel.CFrame
						* CFrame.new(0, -h / 2 + (y0 - bottom) + th / 2, -(depth / 2 + d / 2))
					local p = newPart(folder, name, Vector3.new(w, th, d), tcf, color)
					p.CastShadow = false
					p.CanQuery = false
				end
			end
			if finish.wainscoting and bottom < rc.wainscotHeight then
				trimPart(
					"Wainscot",
					bottom,
					math.min(bottom + h, rc.wainscotHeight),
					rc.wainscotDepth,
					hex3(wainColor, "#FFFFFF")
				)
			end
			if finish.baseboard and bottom < 1e-6 then
				trimPart(
					"Baseboard",
					0,
					math.min(h, rc.baseboardHeight),
					rc.baseboardDepth + rc.wainscotDepth,
					trim
				)
			end
			if finish.crownMolding and math.abs((bottom + h) - wall.height * gu) < 1e-6 then
				local top = bottom + h
				trimPart("Crown", top - math.min(h, rc.crownHeight), top, rc.crownDepth, trim)
			end
		end
		out[wall.index] = panels
	end
	return out
end

-- ------------------------------------------------------------ floor

-- Inside-spans of the polygon in horizontal bands of `band` studs, merged
-- vertically when consecutive bands have identical spans. Returns rects in studs.
local function bandRects(polyStuds: { { number } }, band: number): { { number } }
	local minZ, maxZ = math.huge, -math.huge
	for _, v in polyStuds do
		minZ = math.min(minZ, v[2])
		maxZ = math.max(maxZ, v[2])
	end
	local out: { { number } } = {}
	local prev: { { number } } = {}
	local z = minZ
	while z < maxZ - 1e-6 do
		local z1 = math.min(maxZ, z + band)
		local spans = Walls.scanSpans(polyStuds, (z + z1) / 2)
		local cur: { { number } } = {}
		for _, s in spans do
			local merged = false
			for _, p in prev do
				if
					math.abs(p[1] - s[1]) < 1e-6
					and math.abs(p[3] - s[2]) < 1e-6
					and math.abs(p[4] - z) < 1e-6
				then
					p[4] = z1
					table.insert(cur, p)
					merged = true
					break
				end
			end
			if not merged then
				local r = { s[1], z, s[2], z1 } -- x0, z0, x1, z1
				table.insert(out, r)
				table.insert(cur, r)
			end
		end
		prev = cur
		z = z1
	end
	return out
end

local function detailCells(polyStuds: { { number } }, cw: number, cd: number, stagger: number): { { number } }
	-- rows of cw × cd cells fully inside the polygon; row r offset by r*stagger
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, v in polyStuds do
		minX, maxX = math.min(minX, v[1]), math.max(maxX, v[1])
		minZ, maxZ = math.min(minZ, v[2]), math.max(maxZ, v[2])
	end
	local cells: { { number } } = {}
	local row = 0
	local z = minZ
	while z < maxZ - 1e-6 do
		local z1 = math.min(maxZ, z + cd)
		for _, s in Walls.scanSpans(polyStuds, (z + z1) / 2) do
			local x = s[1] - ((row * stagger) % cw)
			while x < s[2] - 1e-6 do
				local x0, x1 = math.max(x, s[1]), math.min(x + cw, s[2])
				if
					x1 - x0 > 0.05
					and Walls.pointInPolygon(polyStuds, x0 + 0.01, z + 0.01)
					and Walls.pointInPolygon(polyStuds, x1 - 0.01, z1 - 0.01)
				then
					table.insert(cells, { x0, z, x1, z1, row })
				end
				x += cw
			end
		end
		row += 1
		z = z1
	end
	return cells
end

function Render.floor(room: any, geometry: any, parent: Instance): Folder
	local dc, lim = decorCfg(), limits()
	local rc = dc.render
	local gu = lim.gridUnitStuds
	local geo = resolveGeometry(room, geometry)
	local root = rootCF(parent)
	local folder = replaceChild(parent, "DecorFloor", "Folder") :: Folder
	local finish = room.floor or Finishes.defaultFloor(dc.finishes)
	local style = finish.style
	local poly: { { number } } = {}
	for _, v in geo.polygon do
		table.insert(poly, { v[1] * gu, v[2] * gu })
	end
	local ft = rc.floorThickness
	local topY = 0.02

	local baseColor = finish.color
	if style == "tiles" or style == "stone" then
		baseColor = Color.lerp(finish.color, "#000000", 0.35) -- grout
	end
	local baseMat = materialFor(finish.material and finish.material.material)
	if style == "carpet" then
		baseMat = enumMaterial("Carpet", Enum.Material.Fabric)
	elseif style == "concrete" then
		baseMat = Enum.Material.Concrete
	elseif style == "planks" or style == "herringbone" then
		baseMat = enumMaterial("WoodPlanks", Enum.Material.Wood)
	end
	local hasPattern = finish.pattern ~= nil and finish.pattern ~= "none"
	if hasPattern then
		baseColor = finish.color -- the pattern replaces grout/plank detail
	end
	local bbox = { x0 = math.huge, z0 = math.huge, x1 = -math.huge, z1 = -math.huge }
	for _, v in poly do
		bbox.x0, bbox.x1 = math.min(bbox.x0, v[1]), math.max(bbox.x1, v[1])
		bbox.z0, bbox.z1 = math.min(bbox.z0, v[2]), math.max(bbox.z1, v[2])
	end
	for _, r in bandRects(poly, rc.floorBandStuds) do
		local w, d = r[3] - r[1], r[4] - r[2]
		local cf = root * CFrame.new((r[1] + r[3]) / 2, topY - ft / 2, (r[2] + r[4]) / 2)
		local p = newPart(folder, "FloorBase", Vector3.new(w, ft, d), cf, hex3(baseColor, "#888888"))
		p.Material = baseMat
		p.CanQuery = true
		p.CastShadow = false
		if hasPattern then
			-- one SurfaceGui per merged band part, aligned in room space
			local spec = WallSpec.floor(finish, bbox, { x0 = r[1], z0 = r[2], x1 = r[3], z1 = r[4] }, rc)
			specGui(p, Enum.NormalId.Top, spec, rc, "Pattern")
		end
	end
	if finish.border then
		local bh = rc.borderHeight or 0.03
		for _, strip in WallSpec.border(poly, finish.border) do
			local cf = root
				* CFrame.new(strip.cx, topY + 0.04 + bh / 2, strip.cz)
				* CFrame.Angles(0, strip.angle, 0)
			local p = newPart(
				folder,
				"FloorBorder",
				Vector3.new(strip.length, bh, strip.width),
				cf,
				hex3(finish.border.color, "#6B4A2F")
			)
			p.Material = materialFor(finish.material and finish.material.material)
			p.CastShadow = false
			p.CanQuery = false
		end
	end
	if hasPattern then
		return folder
	end

	-- detail layer (slightly above the base)
	local cw, cd, stagger, gap = 0, 0, 0, 0
	if style == "planks" then
		cw, cd, stagger = rc.plankLength, rc.plankWidth, rc.plankLength * 0.4
	elseif style == "herringbone" then
		cw, cd = rc.herringboneBlock[1] * 2, rc.herringboneBlock[1] * 2
	elseif style == "tiles" then
		cw, cd, gap = rc.tileSize, rc.tileSize, rc.groutWidth
	elseif style == "stone" then
		cw, cd, stagger, gap = rc.tileSize * 1.5, rc.tileSize, rc.tileSize * 0.75, rc.groutWidth * 1.5
	end
	if cw <= 0 then
		return folder
	end
	local perCell = if style == "herringbone" then 2 else 1
	local cells = detailCells(poly, cw, cd, stagger)
	while #cells * perCell > rc.maxFloorParts do
		cw *= 1.25
		cd *= 1.25
		stagger *= 1.25
		cells = detailCells(poly, cw, cd, stagger)
	end
	local detailMat = if style == "planks" or style == "herringbone"
		then Enum.Material.Wood
		else materialFor(finish.material and finish.material.material)
	local dt = 0.04
	local y = topY + dt / 2
	for i, c in cells do
		local x0, z0, x1, z1 = c[1] + gap / 2, c[2] + gap / 2, c[3] - gap / 2, c[4] - gap / 2
		if style == "herringbone" then
			-- axis-aligned approximation: each cell holds two blocks whose
			-- orientation alternates in a checker, giving the woven zig-zag look
			local col = math.floor((c[1] - poly[1][1]) / cw + 0.5)
			local horizontal = (col + c[5]) % 2 == 0
			for k = 0, 1 do
				local bx0, bz0, bx1, bz1
				if horizontal then
					local mid = (z0 + z1) / 2
					bx0, bx1 = x0, x1
					bz0, bz1 = if k == 0 then z0 else mid, if k == 0 then mid else z1
				else
					local mid = (x0 + x1) / 2
					bz0, bz1 = z0, z1
					bx0, bx1 = if k == 0 then x0 else mid, if k == 0 then mid else x1
				end
				local color = Color.jitter(finish.color, rc.colorJitter, i * 2 + k)
				local cf = root * CFrame.new((bx0 + bx1) / 2, y, (bz0 + bz1) / 2)
				local p = newPart(
					folder,
					"Floor",
					Vector3.new(bx1 - bx0 - 0.03, dt, bz1 - bz0 - 0.03),
					cf,
					hex3(color, "#888888")
				)
				p.Material = detailMat
				p.CastShadow = false
				p.CanQuery = false
			end
		else
			local color = Color.jitter(finish.color, rc.colorJitter, i)
			local cf = root * CFrame.new((x0 + x1) / 2, y, (z0 + z1) / 2)
			local trimW = if style == "planks" then 0.02 else 0
			local p = newPart(
				folder,
				"Floor",
				Vector3.new(x1 - x0 - trimW, dt, z1 - z0 - trimW),
				cf,
				hex3(color, "#888888")
			)
			p.Material = detailMat
			p.CastShadow = false
			p.CanQuery = false
		end
	end
	return folder
end

-- ------------------------------------------------------------ canvas

local function buildCanvasGui(part: BasePart, packed: string, blurred: boolean)
	local dc, lim = decorCfg(), limits()
	local palette: { string } = Canvas.paletteSet(dc.canvas, part:GetAttribute("CanvasPalette") :: string?)
	local size = (part:GetAttribute("CanvasSize") :: number?) or lim.canvasSize
	local old = part:FindFirstChild("CanvasGui")
	if old then
		old:Destroy()
	end
	local cd = part:FindFirstChildOfClass("ClickDetector")
	if cd then
		cd:Destroy()
	end
	local rle = Canvas.unpack(packed, size * size)
	local grid = rle and Canvas.decode(rle, size, lim.canvasPaletteSize)
	if not grid then
		return
	end
	local gui = Instance.new("SurfaceGui")
	gui.Name = "CanvasGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = dc.render.canvasPixelsPerStud
	gui.LightInfluence = 1
	gui.ClipsDescendants = true
	local n = grid.size
	if blurred then
		local avg = Canvas.averageColor(grid, palette)
		if avg then
			local f = Instance.new("Frame")
			f.BorderSizePixel = 0
			f.Size = UDim2.fromScale(1, 1)
			f.BackgroundColor3 = Color3.fromHex(avg)
			f.BackgroundTransparency = 0.1
			f.Parent = gui
			local label = Instance.new("TextLabel")
			label.BackgroundTransparency = 1
			label.Size = UDim2.fromScale(1, 0.3)
			label.Position = UDim2.fromScale(0, 0.35)
			label.Text = dc.render.blurHint
			label.TextScaled = true
			label.Font = Enum.Font.GothamBold
			label.TextColor3 = if Color.luminance(avg) > 0.55
				then Color3.new(0, 0, 0)
				else Color3.new(1, 1, 1)
			label.Parent = f
			local click = Instance.new("ClickDetector")
			click.MaxActivationDistance = 64
			click.Parent = part
			click.MouseClick:Connect(function()
				Render.reveal(part)
			end)
		end
	else
		for _, r in Canvas.toRects(grid) do
			local f = Instance.new("Frame")
			f.BorderSizePixel = 0
			f.BackgroundColor3 = Color3.fromHex(palette[r.index] or "#FF00FF")
			f.Position = UDim2.fromScale(r.x / n, r.y / n)
			-- +1 px hides hairline seams between neighbouring rects
			f.Size = UDim2.new(r.w / n, 1, r.h / n, 1)
			f.Parent = gui
		end
	end
	gui.Parent = part
	part:SetAttribute("Blurred", blurred)
end

function Render.canvas(canvas: any, wallPart: BasePart, blurred: boolean?): BasePart?
	local dc, lim = decorCfg(), limits()
	local gu = lim.gridUnitStuds
	local name = "Canvas" .. tostring(canvas.wallIndex)
	local host = wallPart.Parent or wallPart
	local existing = host:FindFirstChild(name)
	if existing then
		existing:Destroy()
	end
	if canvas.hidden then
		return nil
	end
	local cells = Canvas.sizeOf(canvas, dc.canvas.sizes or { lim.canvasSize }, lim.canvasSize)
	local side = cells * canvas.scale
	local alongStart = (wallPart:GetAttribute("AlongStart") :: number?) or 0
	local bottom = (wallPart:GetAttribute("Bottom") :: number?) or 0
	local A = canvas.origin[1] * gu + side / 2
	local U = canvas.origin[2] * gu + side / 2
	local size = wallPart.Size
	local depth = dc.render.canvasDepth
	local x = size.X / 2 - (A - alongStart)
	local y = -size.Y / 2 + (U - bottom)
	local z = -(size.Z / 2 + depth / 2 + 0.01)
	local part = newPart(
		host,
		name,
		Vector3.new(side, side, depth),
		wallPart.CFrame * CFrame.new(x, y, z),
		Color3.new(1, 1, 1)
	)
	part.Transparency = 1
	part.CastShadow = false
	part.CanQuery = true
	part:SetAttribute("DecorWallIndex", canvas.wallIndex)
	part:SetAttribute("CanvasSize", cells)
	part:SetAttribute("CanvasPalette", canvas.palette)
	local packed = Canvas.pack(canvas.pixels)
	part:SetAttribute("CanvasData", packed)
	buildCanvasGui(part, packed, blurred == true)
	return part
end

function Render.reveal(canvasPart: BasePart)
	local packed = canvasPart:GetAttribute("CanvasData")
	if type(packed) == "string" and canvasPart:GetAttribute("Blurred") then
		buildCanvasGui(canvasPart, packed, false)
	end
end

-- ------------------------------------------------------------ pipes

local function v3(t: any): Vector3
	return Vector3.new(t.x, t.y, t.z)
end

local function cylinder(
	parent: Instance,
	from: Vector3,
	to: Vector3,
	d: number,
	color: Color3,
	choice: any
): Part
	local axis = to - from
	local len = axis.Magnitude
	local dir = axis.Unit
	local up = if math.abs(dir.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
	local zAxis = dir:Cross(up).Unit
	local yAxis = zAxis:Cross(dir).Unit
	local p = newPart(
		parent,
		"Pipe",
		Vector3.new(len, d, d),
		CFrame.fromMatrix((from + to) / 2, dir, yAxis, zAxis),
		color
	)
	p.Shape = Enum.PartType.Cylinder
	p.CastShadow = false
	applyChoice(p, choice)
	return p
end

function Render.pipes(structure: any, parent: Instance): Folder
	local dc, lim = decorCfg(), limits()
	local rc = dc.render
	local u = lim.pipeGridUnitStuds
	local root = rootCF(parent)
	local folder = replaceChild(parent, "Pipes" .. tostring(structure.id), "Folder") :: Folder
	folder:SetAttribute("Anchored", structure.anchored)
	local color = hex3(structure.color, "#7C7F86")
	local choice = structure.finish
	local d = rc.pipeDiameter
	local function centre(c: any): Vector3
		return root:PointToWorldSpace(Vector3.new((c.x + 0.5) * u, (c.y + 0.5) * u, (c.z + 0.5) * u))
	end
	local function worldDir(dv: any): Vector3
		return root:VectorToWorldSpace(v3(dv))
	end
	for _, seg in structure.segments do
		local shape = Pipes.shape(seg)
		local first, last = shape.cells[1], shape.cells[#shape.cells]
		if seg.kind == "straight" then
			local a = centre(first) + worldDir(shape.ports[1].dir) * (u / 2)
			local b = centre(last) + worldDir(shape.ports[2].dir) * (u / 2)
			cylinder(folder, a, b, d, color, choice)
		elseif seg.kind == "board" then
			local long = worldDir(Pipes.rotate({ x = 1, y = 0, z = 0 }, seg.rotation))
			local normal = -worldDir(shape.ports[1].dir) -- board "up"
			local side = long:Cross(normal).Unit
			local mid = (centre(first) + centre(last)) / 2 - normal * (u / 2 - rc.boardThickness / 2)
			local L = #shape.cells * u
			local p = newPart(
				folder,
				"Board",
				Vector3.new(L, rc.boardThickness, rc.boardDepth),
				CFrame.fromMatrix(mid, long, normal, side),
				color
			)
			p.CastShadow = false
			applyChoice(p, choice)
		else
			local c = centre(first)
			local ports = shape.ports
			local straightThrough = #ports == 2
				and ports[1].dir.x == -ports[2].dir.x
				and ports[1].dir.y == -ports[2].dir.y
				and ports[1].dir.z == -ports[2].dir.z
			if straightThrough then
				cylinder(
					folder,
					c + worldDir(ports[1].dir) * (u / 2),
					c + worldDir(ports[2].dir) * (u / 2),
					d,
					color,
					choice
				)
			else
				for _, port in ports do
					cylinder(folder, c, c + worldDir(port.dir) * (u / 2), d, color, choice)
				end
			end
			if seg.kind == "elbow" or seg.kind == "tee" or seg.kind == "cross" then
				local ball = newPart(folder, "Joint", Vector3.one * d * 1.25, CFrame.new(c), color)
				ball.Shape = Enum.PartType.Ball
				ball.CastShadow = false
				applyChoice(ball, choice)
			elseif seg.kind == "valve" then
				local dir = worldDir(ports[1].dir)
				local up = if math.abs(dir.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
				cylinder(folder, c, c + up * (u * 0.45), d * 0.4, color, choice)
				cylinder(
					folder,
					c + up * (u * 0.4),
					c + up * (u * 0.5),
					d * 2,
					hex3("#B23A2E", "#B23A2E"),
					choice
				)
			elseif seg.kind == "end_cap" then
				local dir = worldDir(ports[1].dir)
				cylinder(folder, c - dir * (u * 0.15), c + dir * (u * 0.1), d * 1.3, color, choice)
			elseif seg.kind == "bracket" then
				local dir = worldDir(ports[1].dir)
				cylinder(folder, c - dir * (u / 2), c - dir * (u / 2 - 0.08), u * 0.7, color, choice)
			end
		end
	end
	if not structure.anchored then
		for _, p in folder:GetChildren() do
			if p:IsA("BasePart") then
				p.Transparency = rc.unanchoredTransparency
			end
		end
	end
	return folder
end

-- ------------------------------------------------------------ lights

local LIGHT_CLASS: { [string]: string } =
	{ point = "PointLight", spot = "SpotLight", surface = "SurfaceLight" }

local function lightHost(model: Instance): BasePart?
	for _, n in { "bulb", "flame", "shade", "light", "Bulb", "Flame", "Shade", "Light" } do
		local c = model:FindFirstChild(n, true)
		if c and c:IsA("BasePart") then
			return c
		end
	end
	if model:IsA("Model") and model.PrimaryPart then
		return model.PrimaryPart
	end
	return model:FindFirstChildWhichIsA("BasePart", true)
end

local function shadowCount(root: Instance, except: Instance?): number
	local n = 0
	for _, d in root:GetDescendants() do
		if d ~= except and d:IsA("Light") and d.Shadows then
			n += 1
		end
	end
	return n
end

function Render.lightFor(model: Instance, placed: any, def: any): Light?
	if def == nil or def.light == nil then
		return nil
	end
	local dc, lim = decorCfg(), limits()
	local host = lightHost(model)
	if not host then
		return nil
	end
	local className = LIGHT_CLASS[def.light.kind] or "PointLight"
	local light = host:FindFirstChild("DecorLight")
	if light and light.ClassName ~= className then
		light:Destroy()
		light = nil
	end
	if not light then
		light = Instance.new(className)
		light.Name = "DecorLight"
		light.Parent = host
	end
	local L = light :: Light
	local s = Lighting.clampSettings(placed.light or {
		color = def.light.defaultColor,
		brightness = def.light.defaultBrightness,
		range = def.light.defaultRange,
	}, lim)
	L.Color = Color3.fromHex(s.color)
	L.Brightness = s.brightness
	local face = if placed.surface == "wall" then Enum.NormalId.Front else Enum.NormalId.Bottom
	if L:IsA("PointLight") then
		L.Range = s.range
	elseif L:IsA("SpotLight") or L:IsA("SurfaceLight") then
		local directional = L :: any
		directional.Range = s.range
		directional.Angle = dc.lighting.spotAngle
		directional.Face = face
	end
	local roomRoot: Instance = model:FindFirstAncestorWhichIsA("Model") or model.Parent or model
	L.Shadows = def.light.castsShadows == true and shadowCount(roomRoot, L) < lim.shadowLightCap
	-- wave 2: animation is client-rendered; the light loop scales Brightness
	local anim = placed.light and placed.light.anim
	L:SetAttribute("BaseBrightness", s.brightness)
	if anim and anim ~= "none" then
		L:SetAttribute("Anim", anim)
		L:SetAttribute("AnimSpeed", placed.light.animSpeed or 1)
		L:SetAttribute("AnimSeed", placed.uid or 0)
		CollectionService:AddTag(L, Render.ANIM_TAG)
	else
		L:SetAttribute("Anim", nil)
		L:SetAttribute("AnimSpeed", nil)
		CollectionService:RemoveTag(L, Render.ANIM_TAG)
	end
	return L
end

-- ------------------------------------------------------------ ambient

function Render.ambient(settings: any)
	local dc, lim = decorCfg(), limits()
	LightingService.ClockTime = Lighting.clampTime(settings.timeOfDay or 14, lim)
	local preset = dc.lighting.presets[settings.preset] or dc.lighting.presets.custom
	local amb = preset.ambient or dc.lighting.presets.custom.ambient
	LightingService.Ambient = hex3(amb.ambient, "#464650")
	LightingService.OutdoorAmbient = hex3(amb.outdoorAmbient, "#7F7F88")
	LightingService.Brightness = amb.brightness
end

-- ------------------------------------------------------------ windows (wave 3)

local function windowPart(folder: Instance, base: CFrame, p: any, wallPaint: string): Part
	local cf = base * CFrame.new(-p.cx, p.cy, p.cz)
	if p.rotY then
		cf *= CFrame.Angles(0, -math.rad(p.rotY), 0)
	end
	if p.rotZ then
		cf *= CFrame.Angles(0, 0, math.rad(p.rotZ))
	end
	local size = Vector3.new(p.sx, p.sy, p.sz)
	if p.shape == "disc" then
		cf *= CFrame.Angles(0, math.rad(90), 0) -- cylinder axis (X) -> through the wall
		size = Vector3.new(p.sz, p.sy, p.sx)
	end
	local color = if p.wallColored then wallPaint else (p.color or "#FFFFFF")
	local part = newPart(folder, p.role, size, cf, hex3(color, "#FFFFFF"))
	if p.shape == "disc" or p.shape == "rod" then
		part.Shape = Enum.PartType.Cylinder
	end
	part.CastShadow = p.role ~= "glass" and p.role ~= "treatment"
	part.CanQuery = false
	if p.role == "glass" then
		part.Material = enumMaterial(p.enum or "Glass", Enum.Material.Glass)
		part.Transparency = p.transparency or 0.5
		part.Reflectance = p.reflectance or 0
		part:SetAttribute("GlassType", p.glass)
	elseif p.role == "treatment" then
		part.Material = Enum.Material.Fabric
	end
	return part
end

function Render.windows(room: any, geometry: any, parent: Instance, opts: any?): Folder
	local dc, lim = decorCfg(), limits()
	local rc = dc.render
	local wcfg = Config.get("windows")
	local matCfg = Config.get("materials")
	local gu = lim.gridUnitStuds
	local geo = resolveGeometry(room, geometry)
	local root = rootCF(parent)
	local o = opts or {}
	local thick = o.wallThickness or rc.wallThickness
	local out = o.out or (rc.wallInset + rc.wallThickness / 2)
	local folder = replaceChild(parent, "DecorWindows", "Folder") :: Folder
	local wallsByIndex: { [number]: any } = {}
	for _, w in geo.walls do
		wallsByIndex[w.index] = w
	end
	for _, info in Windows.slots(geo) do
		local finish = Windows.finishFor(room, info, wcfg)
		local op = info.opening
		local f = Instance.new("Folder")
		f.Name = "Window" .. info.slot
		f:SetAttribute("WindowSlot", info.slot)
		f:SetAttribute("WindowStyle", finish.style)
		f.Parent = folder
		if info.kind == "wall" then
			local wall = wallsByIndex[info.wallIndex]
			local base = wallCF(root, wall, gu, (op.along + op.width / 2) * gu, op.sill * gu, out)
			local spec = Windows.spec(
				finish,
				{ width = op.width * gu, height = op.height * gu, sill = op.sill * gu, wallThickness = thick },
				wcfg,
				matCfg
			)
			local paint = Finishes.wallFor(room, info.wallIndex, dc.finishes).paint
			for _, p in spec.parts do
				windowPart(f, base, p, paint)
			end
		else
			-- skylight: spec y runs along +Z, spec z (outward) is up
			local pos = Vector3.new((op.x + op.width / 2) * gu, op.height * gu, op.z * gu)
			local base = root * CFrame.fromMatrix(pos, Vector3.new(-1, 0, 0), Vector3.new(0, 0, 1))
			local spec = Windows.spec(
				finish,
				{ width = op.width * gu, height = op.depth * gu, wallThickness = thick },
				wcfg,
				matCfg
			)
			for _, p in spec.parts do
				windowPart(f, base, p, rc.trimColor)
			end
		end
	end
	return folder
end

return Render
