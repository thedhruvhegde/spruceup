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

function Materials.resolve(choice: any): MaterialMap.Resolved
	return MaterialMap.resolve(cfg(), choice)
end

function Materials.defaultColor(wood: string): string?
	local w = cfg().woods[wood]
	return if w then w.defaultColor else nil
end

-- Creates the MaterialVariants whose maps have been uploaded (MaterialMap.variantPlan:
-- PBR sets and woods with a colour-map asset id). With every assetId still 0 this
-- creates nothing, so parts keep the built-in textured materials.
function Materials.ensureVariants(): number
	local c = cfg()
	local created = 0
	for _, plan in MaterialMap.variantPlan(c) do
		local existing = MaterialService:FindFirstChild(plan.name)
		local variant: MaterialVariant? = if existing and existing:IsA("MaterialVariant")
			then existing
			else nil
		if variant == nil then
			local ok, made = pcall(function()
				local v = Instance.new("MaterialVariant")
				v.Name = plan.name
				v.BaseMaterial = enumOf(plan.base)
				v.StudsPerTile = plan.studsPerTile
				v.ColorMap = plan.colorMap
				if plan.normalMap then
					v.NormalMap = plan.normalMap
				end
				if plan.roughnessMap then
					v.RoughnessMap = plan.roughnessMap
				end
				v.Parent = MaterialService
				return v
			end)
			if ok then
				variant = made
				created += 1
			else
				warn("[Catalog.Materials] could not create variant " .. plan.name .. ": " .. tostring(made))
			end
		end
		if variant then
			ready[plan.name] = true
			variant:SetAttribute("SpruceUpReady", true)
		end
	end
	ensured = true
	return created
end

-- Applies material, variant, transparency and reflectance. Returns the resolved
-- choice so callers can colour glass with MaterialMap.glassColor (wave 3: the
-- MaterialChoice.glass look from data/materials.json "glass").
-- enumOverride (wave 4): the textured Enum.Material of the slot's material role
-- (MaterialMap.roleChoice), e.g. Carpet for a rug's field, WoodPlanks for a deck.
function Materials.apply(part: BasePart, choice: any, enumOverride: string?): MaterialMap.Resolved
	if not ensured then
		Materials.ensureVariants()
	end
	local r = MaterialMap.resolve(cfg(), choice)
	part.Material = enumOf(enumOverride or r.enum)
	if r.variant and ready[r.variant] and enumOverride == nil then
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
