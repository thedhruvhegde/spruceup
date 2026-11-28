--!strict
--[[
	Materials (Roblox-facing) — applies a MaterialChoice to a BasePart and owns
	the wood MaterialVariant registry under MaterialService (D-006, K-3, K-4).

	  Materials.apply(part, choice)      Enum.Material + MaterialVariant (wood) + glass alpha
	  Materials.ensureVariants() -> number   creates SpruceUp_Wood_* variants (idempotent)
	  Materials.defaultColor(wood) -> string?  "#RRGGBB" suggested tint for a wood type
	  Materials.resolve(choice)          pure MaterialMap.resolve with the live config

	No texture uploads exist yet, so a variant is only ASSIGNED to parts once its
	colorMap is set in data/materials.json: an empty MaterialVariant would replace
	the base material's built-in grain with a flat surface. Until then wood types
	differ by base material (Wood / WoodPlanks / SmoothPlastic for painted) and by
	the suggested tint. ColorMap/NormalMap/RoughnessMap hooks are wired below.
]]

local MaterialService = game:GetService("MaterialService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local MaterialMap = require(script.Parent:WaitForChild("MaterialMap"))

local Materials = {}

local ready: { [string]: boolean } = {}
local ensured = false

local function cfg(): MaterialMap.Config
	return Config.get("materials")
end

local function enumOf(name: string): Enum.Material
	local ok, value = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	if ok and value then
		return value
	end
	return Enum.Material.SmoothPlastic
end

local function assetUri(id: any): string?
	if type(id) == "number" then
		return "rbxassetid://" .. tostring(id)
	elseif type(id) == "string" and id ~= "" then
		return id
	end
	return nil
end

function Materials.resolve(choice: any): MaterialMap.Resolved
	return MaterialMap.resolve(cfg(), choice)
end

function Materials.defaultColor(wood: string): string?
	local w = cfg().woods[wood]
	return if w then w.defaultColor else nil
end

function Materials.ensureVariants(): number
	local c = cfg()
	local created = 0
	for wood, w in c.woods :: { [string]: any } do
		local name = MaterialMap.variantName(c, wood)
		local existing = MaterialService:FindFirstChild(name)
		local variant: MaterialVariant? = if existing and existing:IsA("MaterialVariant")
			then existing
			else nil
		if variant == nil then
			local ok, made = pcall(function()
				local v = Instance.new("MaterialVariant")
				v.Name = name
				v.BaseMaterial = enumOf(w.baseMaterial)
				v.StudsPerTile = w.studsPerTile or 4
				v.Parent = MaterialService
				return v
			end)
			if ok then
				variant = made
				created += 1
			else
				warn("[Catalog.Materials] could not create variant " .. name .. ": " .. tostring(made))
			end
		end
		if variant then
			local colorMap = assetUri(w.colorMap)
			if colorMap then
				pcall(function()
					(variant :: any).ColorMap = colorMap
					local normal = assetUri(w.normalMap)
					if normal then
						(variant :: any).NormalMap = normal
					end
					local rough = assetUri(w.roughnessMap)
					if rough then
						(variant :: any).RoughnessMap = rough
					end
				end)
			end
			ready[name] = colorMap ~= nil
			variant:SetAttribute("SpruceUpReady", ready[name])
		end
	end
	ensured = true
	return created
end

-- Applies material, variant, transparency and reflectance. Returns the resolved
-- choice so callers can colour glass with MaterialMap.glassColor (wave 3: the
-- MaterialChoice.glass look from data/materials.json "glass").
function Materials.apply(part: BasePart, choice: any): MaterialMap.Resolved
	if not ensured then
		Materials.ensureVariants()
	end
	local r = MaterialMap.resolve(cfg(), choice)
	part.Material = enumOf(r.enum)
	if r.variant and ready[r.variant] then
		part.MaterialVariant = r.variant
	else
		part.MaterialVariant = ""
	end
	local base = part:GetAttribute("BaseTransparency")
	local baseAlpha = if type(base) == "number" then base else 0
	if r.glass and choice and choice.glass then
		part.Transparency = r.transparency -- an explicit glass look wins (mirror is opaque)
	else
		part.Transparency = math.max(baseAlpha, r.transparency)
	end
	if r.glass then
		part.Reflectance = r.reflectance or 0
		part:SetAttribute("Glass", r.glass)
	else
		part.Reflectance = if r.material == "metal" then 0.08 else 0
		part:SetAttribute("Glass", nil)
	end
	return r
end

return Materials
