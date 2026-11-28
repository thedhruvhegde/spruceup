--!strict
--[[
	Builder (Roblox-facing) — ItemDef (+ PlacedItem) -> Model.

	  Builder.build(def, placed?, opts?) -> Model   opts.detail = "low"|"med"|"high"
	    (wave 4 LOD; default Builder.setDefaultDetail(qualityTier), "med").
	    Previews, tours and photo mode should pass { detail = "high" }.
	    Every slot part carries attributes Role (material role) and Lod.
	    * Model.Name = def.id, attributes ItemId, Uid (0 when unplaced), Procedural.
	    * PrimaryPart "Root": an invisible collision/selection box sized
	      footprint x height whose PivotOffset puts the model pivot at the
	      BOTTOM CENTRE. Callers place items with model:PivotTo(cf).
	    * One child per colour slot named after the slot: the Part itself when the
	      slot has one part, otherwise a Model named after the slot whose parts
	      are also named after the slot. Every slot part carries attribute Slot.
	    * Attachments on Root: "LightAnchor" (lighting items; where Decor.Render
	      should parent the Light) and "Mount_<name>" per mount point.
	    * Approved uploaded mesh (def.asset.status == "approved" and meshAssetId)
	      is used when it can be found in ReplicatedStorage.ItemAssets[def.id] or,
	      on the server, loaded with InsertService (cached there). Any failure falls
	      back to the procedural spec from Catalog/Shapes.
	  Builder.applySlots(model, def, placed?) re-applies colours, materials and the
	    emissive (Neon) state in place, e.g. after SetSlot or SetLight.
	  Builder.isLightOn(def, placed?) -> boolean

	Geometry comes from the pure Catalog/Shapes spec, which is unit-tested.
]]

local InsertService = game:GetService("InsertService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Shapes = require(script.Parent:WaitForChild("Shapes"))
local MaterialMap = require(script.Parent:WaitForChild("MaterialMap"))
local Materials = require(script.Parent:WaitForChild("Materials"))
local Patterns = require(script.Parent:WaitForChild("Patterns"))

local Builder = {}

local NEUTRAL = "#D8D8D8"
local ASSET_FOLDER = "ItemAssets"

local specCache: { [string]: any } = {}

local function color(hex: string?): Color3
	if type(hex) == "string" then
		local ok, c = pcall(Color3.fromHex, hex)
		if ok then
			return c
		end
	end
	return Color3.fromHex(NEUTRAL)
end

local function isSmallDecor(def: any): boolean
	return def.height <= 2 and math.max(def.footprint[1], def.footprint[2]) <= 2
end

function Builder.isLightOn(def: any, placed: any?): boolean
	if def.light == nil then
		return false
	end
	if placed and placed.light then
		return (placed.light.brightness or 0) > 0
	end
	return true
end

-- Wave 4 detail levels. The client sets the default from its quality tier
-- (Visuals/Quality: low / medium / high) with Builder.setDefaultDetail; item
-- previews, tours and photo mode pass opts.detail = "high".
local defaultDetail = "med"

function Builder.detailForTier(tier: string?): string
	if tier == "low" then
		return "low"
	elseif tier == "high" then
		return "high"
	end
	return "med"
end

function Builder.setDefaultDetail(tierOrDetail: string?)
	if tierOrDetail == "low" or tierOrDetail == "med" or tierOrDetail == "high" then
		defaultDetail = tierOrDetail
	else
		defaultDetail = Builder.detailForTier(tierOrDetail)
	end
end

function Builder.getDefaultDetail(): string
	return defaultDetail
end

local function specFor(def: any, detail: string?): any
	local level = detail or defaultDetail
	local key = def.id
		.. "|"
		.. def.footprint[1]
		.. "x"
		.. def.footprint[2]
		.. "x"
		.. def.height
		.. "|"
		.. def.asset.fallback
		.. "|"
		.. level
	local s = specCache[key]
	if s == nil then
		s = Shapes.build(def, nil, { detail = level :: any })
		specCache[key] = s
	end
	return s
end

local function makePart(p: any, small: boolean): BasePart
	local part: BasePart
	local sx, sy, sz = p.size[1], p.size[2], p.size[3]
	local cf = CFrame.new(p.pos[1], p.pos[2], p.pos[3])
	if p.shape == "wedge" then
		part = Instance.new("WedgePart")
		local f = p.facing or 0
		part.Size = if f % 2 == 1 then Vector3.new(sz, sy, sx) else Vector3.new(sx, sy, sz)
		cf *= CFrame.Angles(0, f * math.pi / 2, 0)
	else
		local pp = Instance.new("Part")
		if p.shape == "ball" then
			pp.Shape = Enum.PartType.Ball
			pp.Size = Vector3.new(sx, sy, sz)
		elseif p.shape == "cylinder" then
			pp.Shape = Enum.PartType.Cylinder -- Roblox cylinders run along local X
			if p.axis == "y" then
				pp.Size = Vector3.new(sy, sx, sz)
				cf *= CFrame.Angles(0, 0, math.pi / 2)
			elseif p.axis == "z" then
				pp.Size = Vector3.new(sz, sy, sx)
				cf *= CFrame.Angles(0, math.pi / 2, 0)
			else
				pp.Size = Vector3.new(sx, sy, sz)
			end
		else
			pp.Size = Vector3.new(sx, sy, sz)
		end
		part = pp
	end
	part.CFrame = cf
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CastShadow = not (small or p.emissive or math.max(sx, sy, sz) < 1)
	part:SetAttribute("Slot", p.slot)
	if p.fixedColor then
		part:SetAttribute("FixedColor", p.fixedColor)
	end
	if p.emissive then
		part:SetAttribute("Emissive", true)
		if p.softGlow then
			part:SetAttribute("SoftGlow", true)
		end
	end
	if p.material then
		part:SetAttribute("PartMaterial", p.material)
	end
	if p.transparency then
		part:SetAttribute("BaseTransparency", p.transparency)
	end
	return part
end

-- Groups a list of parts under the model as one child per slot.
local function parentBySlot(model: Model, def: any, partsBySlot: { [string]: { Instance } })
	for _, slot in def.colorSlots do
		local list = partsBySlot[slot]
		if list and #list > 0 then
			if #list == 1 then
				list[1].Name = slot
				list[1].Parent = model
			else
				local group = Instance.new("Model")
				group.Name = slot
				for _, inst in list do
					inst.Name = slot
					inst.Parent = group
				end
				group.Parent = model
			end
		end
	end
	-- parts whose slot is not declared (data drift) still render, under the first slot
	for slot, list in partsBySlot do
		if not table.find(def.colorSlots, slot) then
			local host = model:FindFirstChild(def.colorSlots[1] or "") or model
			for _, inst in list do
				inst.Parent = host
			end
		end
	end
end

local function buildProcedural(model: Model, def: any, detail: string?)
	local spec = specFor(def, detail)
	local small = isSmallDecor(def)
	local bySlot: { [string]: { Instance } } = {}
	for _, p in spec.parts do
		local part = makePart(p, small)
		local role = spec.roles and spec.roles[p.slot]
		if role then
			part:SetAttribute("Role", role)
		end
		part:SetAttribute("Lod", p.lod or 1)
		local list = bySlot[p.slot]
		if list == nil then
			list = {}
			bySlot[p.slot] = list
		end
		table.insert(list, part)
	end
	parentBySlot(model, def, bySlot)
	return spec
end

local function findAsset(def: any): Instance?
	local folder = ReplicatedStorage:FindFirstChild(ASSET_FOLDER)
	local cached = folder and folder:FindFirstChild(def.id)
	if cached then
		return cached
	end
	if not RunService:IsServer() then
		return nil
	end
	local ok, loaded = pcall(InsertService.LoadAsset, InsertService, def.asset.meshAssetId)
	if not ok or loaded == nil then
		return nil
	end
	if folder == nil then
		local f = Instance.new("Folder")
		f.Name = ASSET_FOLDER
		f.Parent = ReplicatedStorage
		folder = f
	end
	local inner = (loaded :: Instance):FindFirstChildWhichIsA("Model") or loaded
	inner.Name = def.id
	inner.Parent = folder
	return inner
end

-- Uploaded meshes: a Model whose pivot is the item's bottom centre, with one
-- descendant per colour slot named after the slot (MeshPart or Model of MeshParts).
local function buildMesh(model: Model, def: any): boolean
	local src = findAsset(def)
	if src == nil or not src:IsA("Model") then
		return false
	end
	-- same as Model:GetPivot(), spelled with properties
	local srcModel = src :: Model
	local pp = srcModel.PrimaryPart
	local origin = if pp then pp.CFrame * pp.PivotOffset else srcModel.WorldPivot
	local small = isSmallDecor(def)
	local made: { Instance } = {}
	for _, slot in def.colorSlots do
		local piece = src:FindFirstChild(slot, true)
		if piece == nil or not (piece:IsA("BasePart") or piece:IsA("Model")) then
			for _, m in made do
				m:Destroy()
			end
			return false
		end
		local c = piece:Clone()
		local parts: { BasePart } = {}
		if c:IsA("BasePart") then
			table.insert(parts, c)
		end
		for _, d in c:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(parts, d)
			end
		end
		for _, bp in parts do
			bp.CFrame = origin:ToObjectSpace(bp.CFrame)
			bp.Anchored = true
			bp.CanCollide = false
			bp.CanTouch = false
			bp.CanQuery = false
			bp.CastShadow = not small
			bp:SetAttribute("Slot", slot)
			bp.Name = slot
		end
		c.Name = slot
		c.Parent = model
		table.insert(made, c)
	end
	return true
end

local function slotParts(model: Model): { BasePart }
	local out = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Slot") ~= nil then
			table.insert(out, d)
		end
	end
	return out
end

local PATTERN_FACES =
	{ Enum.NormalId.Top, Enum.NormalId.Front, Enum.NormalId.Back, Enum.NormalId.Left, Enum.NormalId.Right }

local function patternConfig(): any
	local ok, cfg = pcall(Config.get, "patterns")
	return if ok then cfg else nil
end

-- Slot prints (wave 3). With an uploaded print: one Texture per visible face.
-- Without one (assetId 0): the cheap fallback from Catalog/Patterns, a tint
-- shift of the slot colour plus attributes. Returns the colour to use.
local function applyPattern(part: BasePart, sp: any, hex: string, cfg: any): string
	for _, c in part:GetChildren() do
		if c:IsA("Texture") and c.Name == "SlotPattern" then
			c:Destroy()
		end
	end
	local plan = if cfg and sp then Patterns.plan(cfg, sp, hex) else nil
	part:SetAttribute("Pattern", if plan then plan.id else nil)
	part:SetAttribute("PatternColor", if plan then sp.color else nil)
	part:SetAttribute("PatternScale", if plan then plan.scale else nil)
	if plan == nil then
		return hex
	end
	if plan.mode == "texture" and plan.texture then
		for _, face in PATTERN_FACES do
			local t = Instance.new("Texture")
			t.Name = "SlotPattern"
			t.Texture = plan.texture
			t.Face = face
			t.StudsPerTileU = plan.studsPerTile
			t.StudsPerTileV = plan.studsPerTile
			t.Color3 = color(plan.color)
			t.Parent = part
		end
		return hex
	end
	return plan.color
end

function Builder.applySlots(model: Model, def: any, placed: any?)
	local cfg = Config.get("materials")
	local pcfg = if placed and placed.patterns then patternConfig() else nil
	local lightOn = Builder.isLightOn(def, placed)
	local lightColor = if placed and placed.light
		then placed.light.color
		else (def.light and def.light.defaultColor)
	for _, part in slotParts(model) do
		local slot = part:GetAttribute("Slot") :: string
		local chosen = placed and placed.materials and placed.materials[slot]
		local choice = chosen
		local roleEnum: string? = nil
		if choice == nil then
			local override = part:GetAttribute("PartMaterial")
			if type(override) == "string" then
				choice = { material = override }
			else
				-- wave 4: the shape's material role gives a textured default
				local role = part:GetAttribute("Role")
				choice, roleEnum =
					MaterialMap.roleChoice(cfg, def, slot, if type(role) == "string" then role else nil)
			end
		end
		if part:GetAttribute("Emissive") and not lightOn and (choice :: any).material == "neon" then
			choice = { material = "plastic" } -- unlit flames and glow tubes stop glowing
		end
		local resolved = Materials.apply(part, choice, roleEnum)
		local fixed = part:GetAttribute("FixedColor")
		local hex = if type(fixed) == "string"
			then fixed
			else (placed and placed.colors and placed.colors[slot]) or def.defaultColors[slot] or NEUTRAL
		if resolved.glass and type(fixed) ~= "string" then
			hex = MaterialMap.glassColor(resolved, hex)
		end
		local emissive = part:GetAttribute("Emissive")
		if emissive then
			part:SetAttribute("Lit", lightOn)
			if lightOn then
				-- glass bulbs take the light colour; flames and styled glow keep theirs
				if type(fixed) ~= "string" and (choice :: any).material == "glass" and lightColor then
					hex = lightColor
				end
				if part:GetAttribute("SoftGlow") then
					-- big glowing faces: a bright matte surface (Neon would blow out to white)
					part.Material = Enum.Material.SmoothPlastic
					part.MaterialVariant = ""
					hex = Patterns.mix(hex, "#FFFFFF", 0.3)
				else
					part.Material = Enum.Material.Neon
					part.MaterialVariant = ""
				end
			end
		elseif pcfg and placed.patterns[slot] then
			hex = applyPattern(part, placed.patterns[slot], hex, pcfg)
		elseif part:GetAttribute("Pattern") then
			applyPattern(part, nil, hex, nil)
		end
		part.Color = color(hex)
	end
end

-- opts.detail = "low" | "med" | "high" (default: Builder.setDefaultDetail, "med")
function Builder.build(def: any, placed: any?, opts: any?): Model
	local detail = (opts and opts.detail) or defaultDetail
	local w, d, h = def.footprint[1], def.footprint[2], def.height
	local model = Instance.new("Model")
	model.Name = def.id
	model:SetAttribute("ItemId", def.id)
	model:SetAttribute("Uid", if placed then placed.uid else 0)

	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(w, h, d)
	root.CFrame = CFrame.new(0, h / 2, 0)
	root.PivotOffset = CFrame.new(0, -h / 2, 0)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = true
	root.CanQuery = true
	root.CanTouch = false
	root.CastShadow = false
	root.Parent = model
	model.PrimaryPart = root

	local usedMesh = false
	if def.asset.status == "approved" and def.asset.meshAssetId then
		local ok, result = pcall(buildMesh, model, def)
		if not ok then
			warn("[Catalog.Builder] mesh error: " .. tostring(result))
		end
		usedMesh = ok and result == true
		if not usedMesh then
			for _, child in model:GetChildren() do
				if child ~= root then
					child:Destroy()
				end
			end
			warn("[Catalog.Builder] mesh for " .. def.id .. " unavailable, using procedural fallback")
		end
	end
	local spec = nil
	if not usedMesh then
		spec = buildProcedural(model, def, detail)
		model:SetAttribute("Detail", detail)
	end
	model:SetAttribute("Procedural", not usedMesh)

	local anchor = spec and spec.lightAnchor or (def.light and { 0, h / 2, 0 })
	if anchor then
		local a = Instance.new("Attachment")
		a.Name = "LightAnchor"
		a.Position = Vector3.new(anchor[1], anchor[2] - h / 2, anchor[3])
		a.Parent = root
	end
	for _, mp in def.mountPoints do
		local a = Instance.new("Attachment")
		a.Name = "Mount_" .. mp.name
		a.Position = Vector3.new(mp.offset[1], mp.offset[2] - h / 2, mp.offset[3])
		a.Parent = root
	end

	Builder.applySlots(model, def, placed)
	return model
end

return Builder
