--!strict
--[[
	UI/Inventory/MatchColors — "match colours": recolour an item from the
	room's own palette (pure).

	MatchColors.roomPalette(room, catalogDefs?, max?) -> { hex }
	  Weighted colour frequency across wall paint, the floor and every placed
	  item's slot colours (stored colours, else the def's defaults). Near
	  duplicates (within a small RGB distance) merge. Most used first.
	MatchColors.assign(def, palette, current?) -> { [slot]: hex }
	  Slots ordered by their current lightness are paired with palette
	  colours ordered by lightness, so a light sofa body stays the lightest
	  colour and dark legs stay dark. Fewer palette colours than slots
	  cycle. An empty palette returns {}.
]]

local MatchColors = {}

local function rgb(hex: string): (number?, number?, number?)
	if type(hex) ~= "string" then
		return nil, nil, nil
	end
	local r, g, b = string.match(hex, "^#(%x%x)(%x%x)(%x%x)$")
	if not r then
		return nil, nil, nil
	end
	return tonumber(r, 16) :: number, tonumber(g, 16) :: number, tonumber(b, 16) :: number
end

function MatchColors.lightness(hex: string): number
	local r, g, b = rgb(hex)
	if r == nil then
		return 0
	end
	return 0.2126 * r + 0.7152 * (g :: number) + 0.0722 * (b :: number)
end

local MERGE = 24 -- RGB distance under which two colours count as one

function MatchColors.roomPalette(room: any, defs: { [string]: any }?, max: number?): { string }
	type Bucket = { hex: string, w: number, r: number, g: number, b: number }
	local buckets: { Bucket } = {}
	local function add(hex: any, w: number)
		local r, g, b = rgb(hex)
		if r == nil then
			return
		end
		local up = string.upper(hex)
		for _, bk in buckets do
			local d = math.abs(bk.r - r) + math.abs(bk.g - (g :: number)) + math.abs(bk.b - (b :: number))
			if d < MERGE then
				bk.w += w
				return
			end
		end
		table.insert(buckets, { hex = up, w = w, r = r, g = g :: number, b = b :: number })
	end
	if type(room) == "table" then
		for _, wf in room.walls or {} do
			if type(wf) == "table" then
				add(wf.paint, 3)
				add(wf.secondColor, 1.5)
			end
		end
		if type(room.floor) == "table" then
			add(room.floor.color, 3)
		end
		for _, it in room.items or {} do
			if type(it) == "table" then
				local def = defs and defs[it.itemId]
				local colors = it.colors or {}
				local slots = (def and def.colorSlots) or {}
				if #slots == 0 then
					for _, hex in colors do
						add(hex, 1)
					end
				else
					for _, slot in slots do
						add(colors[slot] or (def.defaultColors and def.defaultColors[slot]), 1)
					end
				end
			end
		end
	end
	table.sort(buckets, function(a: Bucket, b: Bucket): boolean
		if a.w ~= b.w then
			return a.w > b.w
		end
		return a.hex < b.hex
	end)
	local out = {}
	for i, bk in buckets do
		if i > (max or 6) then
			break
		end
		table.insert(out, bk.hex)
	end
	return out
end

function MatchColors.assign(
	def: any,
	palette: { string },
	current: { [string]: string }?
): { [string]: string }
	local out: { [string]: string } = {}
	local slots = if type(def.colorSlots) == "table" then table.clone(def.colorSlots) else {}
	if #palette == 0 or #slots == 0 then
		return out
	end
	local function cur(slot: string): string
		return (current and current[slot]) or (def.defaultColors and def.defaultColors[slot]) or "#808080"
	end
	table.sort(slots, function(a: string, b: string): boolean
		local la, lb = MatchColors.lightness(cur(a)), MatchColors.lightness(cur(b))
		if la ~= lb then
			return la > lb
		end
		return a < b
	end)
	local pal = table.clone(palette)
	table.sort(pal, function(a: string, b: string): boolean
		local la, lb = MatchColors.lightness(a), MatchColors.lightness(b)
		if la ~= lb then
			return la > lb
		end
		return a < b
	end)
	local n = #pal
	for i, slot in slots do
		-- spread slots across the palette's lightness range
		local idx = if #slots == 1 then 1 else math.floor((i - 1) * (n - 1) / (#slots - 1) + 0.5) + 1
		out[slot] = pal[math.clamp(idx, 1, n)]
	end
	return out
end

return MatchColors
