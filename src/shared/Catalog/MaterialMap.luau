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
	materials: {
		[string]: {
			enum: string,
			label: string,
			transparency: number?,
			pbr: string?,
			variant: string?,
			defaultColor: string?,
		},
	},
	woods: { [string]: { label: string, baseMaterial: string, variant: string, defaultColor: string } },
	glass: { [string]: GlassLook }?,
	defaultGlass: string?,
	roles: { [string]: { enum: string, base: string, label: string?, pbr: string? } }?,
	pbr: { [string]: PbrSet }?,
}

export type PbrSet = {
	label: string?,
	baseMaterial: string,
	variant: string,
	studsPerTile: number,
	appliesTo: string?,
	files: { [string]: string }?,
	assetIds: { color: number, normal: number?, roughness: number? },
}

export type VariantPlan = {
	name: string,
	base: string, -- Enum.Material name
	studsPerTile: number,
	colorMap: string,
	normalMap: string?,
	roughnessMap: string?,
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
	if key ~= "wood" and m.pbr then
		local v = MaterialMap.pbrVariant(cfg, m.pbr)
		if v then
			out.variant = v
			out.variantBase = m.enum
		end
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

-- ------------------------------------------------------------------ wave 4: roles, PBR variants

local function uri(id: any): string?
	if type(id) == "number" and id > 0 then
		return "rbxassetid://" .. tostring(id)
	elseif type(id) == "string" and id ~= "" then
		return id
	end
	return nil
end

-- The MaterialVariants to create: only sets whose colour map has an uploaded
-- asset id (PBR library) and woods with a colorMap. Empty until a human uploads.
function MaterialMap.variantPlan(cfg: Config): { VariantPlan }
	local out: { VariantPlan } = {}
	local seen: { [string]: boolean } = {}
	for wood, w in cfg.woods :: { [string]: any } do
		local set = if w.pbr and cfg.pbr then cfg.pbr[w.pbr] else nil
		local color = uri(w.colorMap) or (set and uri(set.assetIds.color))
		if color then
			local name = MaterialMap.variantName(cfg, wood)
			seen[name] = true
			table.insert(out, {
				name = name,
				base = w.baseMaterial,
				studsPerTile = w.studsPerTile or (set and set.studsPerTile) or 4,
				colorMap = color,
				normalMap = uri(w.normalMap) or (set and uri(set.assetIds.normal)),
				roughnessMap = uri(w.roughnessMap) or (set and uri(set.assetIds.roughness)),
			})
		end
	end
	for _, set in (cfg.pbr or {}) :: { [string]: PbrSet } do
		local color = uri(set.assetIds.color)
		if color and not seen[set.variant] then
			table.insert(out, {
				name = set.variant,
				base = set.baseMaterial,
				studsPerTile = set.studsPerTile,
				colorMap = color,
				normalMap = uri(set.assetIds.normal),
				roughnessMap = uri(set.assetIds.roughness),
			})
		end
	end
	table.sort(out, function(a: VariantPlan, b: VariantPlan): boolean
		return a.name < b.name
	end)
	return out
end

-- PBR variant name for a non-wood material or role, when its set is uploaded.
function MaterialMap.pbrVariant(cfg: Config, pbrId: string?): string?
	local set = if pbrId and cfg.pbr then cfg.pbr[pbrId] else nil
	if set and uri(set.assetIds.color) then
		return set.variant
	end
	return nil
end

-- Default material for a slot that the player has not chosen. The item's first
-- material option (Content) wins; the shape's material role refines it when
-- the role is a texture of that same base (fabric -> carpet / knit / velvet,
-- wood -> planks, stone -> pebble ...), upgrades a plain-plastic default when
-- the role's base is among the options, and decides alone when the slot has
-- no options. Returns the MaterialChoice and the textured Enum.Material name
-- to use instead of the base material's enum (nil = the base's enum).
function MaterialMap.roleChoice(
	cfg: Config,
	def: Types.ItemDef,
	slot: string,
	role: string?
): (Types.MaterialChoice, string?)
	local opts = def.materialOptions[slot]
	local first = if opts and opts[1] then opts[1] :: string else nil
	local r = if role and cfg.roles then cfg.roles[role] else nil
	local base = if r then r.base else role
	if base == nil or cfg.materials[base] == nil then
		return { material = (first or cfg.defaultMaterial) :: any }, nil
	end
	local allowed = first == nil
		or first == base
		or (first == "plastic" and table.find(opts :: any, base) ~= nil)
	if allowed then
		return { material = base :: any }, if r then r.enum else nil
	end
	return { material = first :: any }, nil
end

function MaterialMap.slotDefault(cfg: Config, def: Types.ItemDef, slot: string): Types.MaterialChoice
	local opts = def.materialOptions[slot]
	local first = if opts and opts[1] then opts[1] else cfg.defaultMaterial
	return { material = first :: any }
end

return MaterialMap
