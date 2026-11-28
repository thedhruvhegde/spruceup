--!strict
--[[
	UI/Inventory/Filters — inventory filters and facets (pure).

	Filters.colorFamily(hex) -> "red" | "orange" | "yellow" | "green" | "teal"
	  | "blue" | "purple" | "pink" | "brown" | "white" | "grey" | "black"
	Filters.colorFamilies(def) -> { [family]: true }    from defaultColors
	Filters.sizeBucket(def) -> "small" | "medium" | "large"   footprint area
	  (studs²) <= 4 small, <= 12 medium, else large
	Filters.surfacesOf(def) -> { floor?, wall?, ceiling?, on_top? }  ("mount" = on top)
	Filters.access(def, ctx) -> Access
	  ctx = { owned: {[id]: true}?, level: number?, packs: {[key]: true}?,
	          passes: {[key]: true}?, judgeTier: number?, coins: number? }
	  state "owned" | "free" | "buy" | "locked"; `text` is the friendly line
	  ("Free", "120 coins", "Unlocks at level 5", "In the Neon pass")
	Filters.themeFit(def, theme) -> 0..1   overlap of the item's themeTags with
	  the theme's requiredTags + bonusTags, minus offThemeTags (Theme Match tags)
	Filters.match(def, f, ctx) -> boolean
	Filters.apply(defs, f, ctx) -> { def }
	Filters.facets(defs, ctx) -> { [facet]: { [value]: count } }
	Filters.activeCount(f) -> number   Filters.chips(f) -> { {key, value, label} }

	A Filter is { category?, subcategory?, style?, color?, access? ("owned" |
	"locked" | "free" | "buy" | "available"), maxPrice?, surface?, lightsOnly?,
	size?, collection?, fitsTheme? } plus ctx.theme for fitsTheme. Missing
	wave-3 metadata never matches a filter on that field, and never crashes.
]]

export type Access = { state: string, text: string, price: number?, level: number? }
export type Filter = {
	category: string?,
	subcategory: string?,
	style: string?,
	color: string?,
	access: string?,
	maxPrice: number?,
	surface: string?,
	lightsOnly: boolean?,
	size: string?,
	collection: string?,
	fitsTheme: boolean?,
}

local Filters = {}

Filters.FIT_THRESHOLD = 0.15

local function toRGB(hex: string): (number?, number?, number?)
	if type(hex) ~= "string" then
		return nil, nil, nil
	end
	local r, g, b = string.match(hex, "^#(%x%x)(%x%x)(%x%x)$")
	if not r then
		return nil, nil, nil
	end
	return tonumber(r, 16) :: number / 255, tonumber(g, 16) :: number / 255, tonumber(b, 16) :: number / 255
end

local function hsv(r: number, g: number, b: number): (number, number, number)
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == r then
			h = 60 * (((g - b) / d) % 6)
		elseif mx == g then
			h = 60 * ((b - r) / d + 2)
		else
			h = 60 * ((r - g) / d + 4)
		end
	end
	return h, (if mx > 0 then d / mx else 0), mx
end

function Filters.colorFamily(hex: string): string?
	local r, g, b = toRGB(hex)
	if r == nil then
		return nil
	end
	local h, s, v = hsv(r :: number, g :: number, b :: number)
	if v < 0.18 then
		return "black"
	end
	if s < 0.14 then
		return if v > 0.88 then "white" else "grey"
	end
	-- browns: dark-ish, low-mid saturation oranges and reds
	if (h < 45 or h >= 345) and v < 0.7 and s < 0.85 and not (h >= 345 and s > 0.6) then
		return "brown"
	end
	if h < 15 or h >= 345 then
		return "red"
	elseif h < 45 then
		return "orange"
	elseif h < 70 then
		return "yellow"
	elseif h < 160 then
		return "green"
	elseif h < 195 then
		return "teal"
	elseif h < 255 then
		return "blue"
	elseif h < 295 then
		return "purple"
	end
	return "pink"
end

function Filters.colorFamilies(def: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if type(def.defaultColors) == "table" then
		for _, hex in def.defaultColors do
			local f = Filters.colorFamily(hex)
			if f then
				out[f] = true
			end
		end
	end
	return out
end

function Filters.area(def: any): number
	local fp = def.footprint
	if type(fp) ~= "table" then
		return 0
	end
	return (fp[1] or 0) * (fp[2] or 0)
end

function Filters.sizeBucket(def: any): string
	local a = Filters.area(def)
	if a <= 4 then
		return "small"
	elseif a <= 12 then
		return "medium"
	end
	return "large"
end

function Filters.surfacesOf(def: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for _, s in def.surfaces or {} do
		out[if s == "mount" then "on_top" else s] = true
	end
	return out
end

function Filters.access(def: any, ctx: any?): Access
	local c = ctx or {}
	local u = def.unlock or { type = "free" }
	if c.owned and c.owned[def.id] then
		return { state = "owned", text = "Owned" }
	end
	local t = u.type
	if t == "free" then
		return { state = "free", text = "Free" }
	elseif t == "coins" then
		local price = u.coins or (def.cost and def.cost.coins) or 0
		return { state = "buy", text = `{price} coins`, price = price }
	elseif t == "level" then
		local need = u.level or 1
		if (c.level or 1) >= need then
			return { state = "free", text = "Free", level = need }
		end
		return { state = "locked", text = `Unlocks at level {need}`, level = need }
	elseif t == "gamepass" then
		if c.passes and c.passes[u.passKey] then
			return { state = "owned", text = "Owned" }
		end
		return { state = "locked", text = `In the {Filters.pretty(u.passKey or "pass")} pass` }
	elseif t == "product_pack" then
		if c.packs and c.packs[u.packKey] then
			return { state = "owned", text = "Owned" }
		end
		return { state = "locked", text = `In the {Filters.pretty(u.packKey or "item")} pack` }
	elseif t == "event" then
		return { state = "locked", text = "Event reward" }
	elseif t == "judge_tier" then
		if (c.judgeTier or 0) >= (u.tier or 1) then
			return { state = "free", text = "Free" }
		end
		return { state = "locked", text = `Fair Judge tier {u.tier or 1} reward` }
	end
	return { state = "locked", text = "Coming soon" }
end

function Filters.pretty(id: string): string
	local s = string.gsub(id, "_", " ")
	return (string.gsub(s, "^%l", string.upper))
end

function Filters.themeFit(def: any, theme: any?): number
	if type(theme) ~= "table" or type(def.themeTags) ~= "table" then
		return 0
	end
	local num, den = 0, 0
	for _, group in { theme.requiredTags, theme.bonusTags } do
		if type(group) == "table" then
			for tag, w in group do
				if type(w) == "number" and w > 0 then
					den += w
					local have = def.themeTags[tag]
					if type(have) == "number" then
						num += w * have
					end
				end
			end
		end
	end
	if type(theme.offThemeTags) == "table" then
		for tag, w in theme.offThemeTags do
			local have = def.themeTags[tag]
			if type(have) == "number" and type(w) == "number" then
				num -= math.abs(w) * have
			end
		end
	end
	if den <= 0 then
		return 0
	end
	return math.clamp(num / den, 0, 1)
end

local function has(list: any, v: string): boolean
	return type(list) == "table" and table.find(list, v) ~= nil
end

function Filters.match(def: any, f: Filter, ctx: any?): boolean
	if f.category and def.category ~= f.category then
		return false
	end
	if f.subcategory and def.subcategory ~= f.subcategory then
		return false
	end
	if f.style and not has(def.styles, f.style) then
		return false
	end
	if f.collection and def.collection ~= f.collection then
		return false
	end
	if f.color and not Filters.colorFamilies(def)[f.color] then
		return false
	end
	if f.surface and not Filters.surfacesOf(def)[f.surface] then
		return false
	end
	if f.lightsOnly and def.light == nil then
		return false
	end
	if f.size and Filters.sizeBucket(def) ~= f.size then
		return false
	end
	if f.access or f.maxPrice then
		local a = Filters.access(def, ctx)
		if f.access == "available" then
			if a.state == "locked" then
				return false
			end
		elseif f.access and a.state ~= f.access then
			return false
		end
		if f.maxPrice and a.state == "buy" and (a.price or 0) > f.maxPrice then
			return false
		end
	end
	if f.fitsTheme then
		local theme = ctx and ctx.theme
		if theme == nil or Filters.themeFit(def, theme) < Filters.FIT_THRESHOLD then
			return false
		end
	end
	return true
end

function Filters.apply(defs: { any }, f: Filter, ctx: any?): { any }
	local out = {}
	for _, d in defs do
		if Filters.match(d, f, ctx) then
			table.insert(out, d)
		end
	end
	return out
end

local function bump(t: { [string]: number }, k: string?)
	if k then
		t[k] = (t[k] or 0) + 1
	end
end

function Filters.facets(defs: { any }, ctx: any?): { [string]: { [string]: number } }
	local out: { [string]: { [string]: number } } = {
		category = {},
		subcategory = {},
		style = {},
		color = {},
		access = {},
		surface = {},
		size = {},
		collection = {},
	}
	for _, d in defs do
		bump(out.category, d.category)
		bump(out.subcategory, d.subcategory)
		bump(out.collection, d.collection)
		bump(out.size, Filters.sizeBucket(d))
		bump(out.access, Filters.access(d, ctx).state)
		for _, s in (if type(d.styles) == "table" then d.styles else {}) do
			bump(out.style, s)
		end
		for fam in Filters.colorFamilies(d) do
			bump(out.color, fam)
		end
		for s in Filters.surfacesOf(d) do
			bump(out.surface, s)
		end
	end
	return out
end

local ORDER = {
	"category",
	"subcategory",
	"style",
	"color",
	"access",
	"maxPrice",
	"surface",
	"lightsOnly",
	"size",
	"collection",
	"fitsTheme",
}

function Filters.chips(f: Filter): { { key: string, value: any, label: string } }
	local out = {}
	for _, k in ORDER do
		local v = (f :: any)[k]
		if v ~= nil and v ~= false then
			local label
			if k == "lightsOnly" then
				label = "Lights only"
			elseif k == "fitsTheme" then
				label = "Fits the theme"
			elseif k == "maxPrice" then
				label = `Up to {v} coins`
			elseif k == "collection" then
				label = tostring(v)
			else
				label = Filters.pretty(tostring(v))
			end
			table.insert(out, { key = k, value = v, label = label })
		end
	end
	return out
end

function Filters.activeCount(f: Filter): number
	return #Filters.chips(f)
end

return Filters
