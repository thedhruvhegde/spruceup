--!strict
--[[
	MaterialMap — pure resolution of a MaterialChoice against data/materials.json.
	The Roblox-facing Catalog/Materials turns the result into Enum.Material /
	MaterialVariant assignments. The config table is passed in (pure-module rule).

	  MaterialMap.resolve(cfg, choice) -> Resolved
	  MaterialMap.slotDefault(cfg, def, slot) -> MaterialChoice (first material option)
	  MaterialMap.variantName(cfg, wood) -> string
]]

local Types = require("../Types")

export type Resolved = {
	material: string, -- MaterialKey actually used
	enum: string, -- Enum.Material item name
	wood: string?, -- resolved WoodType when material == "wood"
	variant: string?, -- MaterialVariant name (wood only)
	variantBase: string?, -- Enum.Material name the variant is registered under
	defaultColor: string?, -- suggested tint for this wood type
	transparency: number,
}

export type Config = {
	defaultMaterial: string,
	defaultWood: string,
	variantPrefix: string,
	materials: { [string]: { enum: string, label: string, transparency: number? } },
	woods: { [string]: { label: string, baseMaterial: string, variant: string, defaultColor: string } },
}

local MaterialMap = {}

function MaterialMap.variantName(cfg: Config, wood: string): string
	local w = cfg.woods[wood] or cfg.woods[cfg.defaultWood]
	return cfg.variantPrefix .. w.variant
end

function MaterialMap.resolve(cfg: Config, choice: Types.MaterialChoice?): Resolved
	local key = if choice then choice.material :: string else cfg.defaultMaterial
	local m = cfg.materials[key]
	if m == nil then
		key = cfg.defaultMaterial
		m = cfg.materials[key]
	end
	local out: Resolved = {
		material = key,
		enum = m.enum,
		transparency = m.transparency or 0,
	}
	if key == "wood" then
		local wood = if choice
				and choice.wood
				and cfg.woods[choice.wood :: string]
			then choice.wood :: string
			else cfg.defaultWood
		local w = cfg.woods[wood]
		out.wood = wood
		out.enum = w.baseMaterial
		out.variant = cfg.variantPrefix .. w.variant
		out.variantBase = w.baseMaterial
		out.defaultColor = w.defaultColor
	end
	return out
end

function MaterialMap.slotDefault(cfg: Config, def: Types.ItemDef, slot: string): Types.MaterialChoice
	local opts = def.materialOptions[slot]
	local first = if opts and opts[1] then opts[1] else cfg.defaultMaterial
	return { material = first :: any }
end

return MaterialMap
