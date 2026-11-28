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
	glass: string?, -- resolved GlassType when material == "glass"
	reflectance: number?, -- glass only
	color: string?, -- glass only: fixed look colour (nil = keep the slot colour)
	useTint: boolean?, -- glass only: tint from the slot / finish colour
	saturate: number?, -- glass only: extra saturation for stained glass (0..1)
}

export type GlassLook = {
	label: string?,
	enum: string,
	transparency: number,
	reflectance: number,
	color: string?,
	useTint: boolean?,
	saturate: number?,
}

export type Config = {
	defaultMaterial: string,
	defaultWood: string,
	variantPrefix: string,
	materials: { [string]: { enum: string, label: string, transparency: number? } },
	woods: { [string]: { label: string, baseMaterial: string, variant: string, defaultColor: string } },
	glass: { [string]: GlassLook }?,
	defaultGlass: string?,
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
	if key == "glass" and cfg.glass then
		local g = if choice
				and choice.glass
				and cfg.glass[choice.glass :: string]
			then choice.glass :: string
			else (cfg.defaultGlass or "clear")
		local look = cfg.glass[g]
		if look then
			out.glass = g
			out.enum = look.enum
			out.transparency = look.transparency
			out.reflectance = look.reflectance
			out.color = look.color
			out.useTint = look.useTint
			out.saturate = look.saturate
		end
	end
	return out
end

-- The glass look for a GlassType (shared by item glass and window glass, Decor
-- reads it through here). Unknown types fall back to the default glass.
function MaterialMap.glassLook(cfg: Config, glass: string?): GlassLook?
	local g = cfg.glass
	if g == nil then
		return nil
	end
	return g[glass or ""] or g[cfg.defaultGlass or "clear"]
end

-- Final colour of a glass part: the look colour, or the slot / tint colour,
-- saturated for stained glass. Pure hex maths.
function MaterialMap.glassColor(r: Resolved, slotHex: string): string
	if r.color and not r.useTint then
		return r.color
	end
	local base = if r.useTint then slotHex else (r.color or slotHex)
	local sat = r.saturate or 0
	if sat <= 0 then
		return base
	end
	local rr = tonumber(string.sub(base, 2, 3), 16) or 0
	local gg = tonumber(string.sub(base, 4, 5), 16) or 0
	local bb = tonumber(string.sub(base, 6, 7), 16) or 0
	local mean = (rr + gg + bb) / 3
	local function push(c: number): number
		return math.clamp(math.round(c + (c - mean) * sat), 0, 255)
	end
	return string.format("#%02X%02X%02X", push(rr), push(gg), push(bb))
end

function MaterialMap.slotDefault(cfg: Config, def: Types.ItemDef, slot: string): Types.MaterialChoice
	local opts = def.materialOptions[slot]
	local first = if opts and opts[1] then opts[1] else cfg.defaultMaterial
	return { material = first :: any }
end

return MaterialMap
