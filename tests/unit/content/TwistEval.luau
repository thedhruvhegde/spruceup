--!strict
--[[
	Reference twist-card evaluator (Content agent, docs/twists.md).

	Pure and dependency-free so the lead can drop it into src/shared/Round/
	(or Scoring) unchanged. The content specs use it to prove that every card
	in data/twists.json can be met with free items.

	TwistEval.evaluate(twist, room, catalog) -> { ok: boolean, progress: number, target: number }
	  twist    one entry of data/twists.json `twists`
	  room     anything with `items: { [uid]: { itemId, colors? } }` (RoomState)
	  catalog  anything with :get(id) -> ItemDef?
	For "color_hue", progress and target are fractions (0..1) of item colour area.
]]

local TwistEval = {}

TwistEval.TAG_MIN_WEIGHT = 0.3 -- a themeTag counts at this weight or more
TwistEval.HUE_MIN_SAT = 0.2 -- greys and near-whites never count towards a hue
TwistEval.HUE_MIN_VALUE = 0.15

export type Result = { ok: boolean, progress: number, target: number }

local function sortedPlaced(room: any): { any }
	local list = {}
	for _, p in room.items do
		table.insert(list, p)
	end
	return list
end

local function hasTag(def: any, tag: string): boolean
	for _, t in def.tags or {} do
		if t == tag then
			return true
		end
	end
	return (def.themeTags and def.themeTags[tag] or 0) >= TwistEval.TAG_MIN_WEIGHT
end

function TwistEval.hexToHsv(hex: string): (number?, number, number)
	local r = tonumber(string.sub(hex, 2, 3), 16)
	local g = tonumber(string.sub(hex, 4, 5), 16)
	local b = tonumber(string.sub(hex, 6, 7), 16)
	if r == nil or g == nil or b == nil or #hex ~= 7 then
		return nil, 0, 0
	end
	local rf, gf, bf = r / 255, g / 255, b / 255
	local mx, mn = math.max(rf, gf, bf), math.min(rf, gf, bf)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == rf then
			h = 60 * (((gf - bf) / d) % 6)
		elseif mx == gf then
			h = 60 * ((bf - rf) / d + 2)
		else
			h = 60 * ((rf - gf) / d + 4)
		end
	end
	local s = if mx > 0 then d / mx else 0
	return h, s, mx
end

function TwistEval.inHue(h: number, from: number, to: number): boolean
	if from <= to then
		return h >= from and h <= to
	end
	return h >= from or h <= to -- wraps through 0 (e.g. 345..15 for red)
end

-- Share (0..1) of the room's item colour area whose hue is in [from, to].
-- Each item contributes w*d + 2(w+d)h, split evenly across its colour slots
-- (the same area model as Scoring/ThemeMatch).
function TwistEval.hueShare(room: any, catalog: any, from: number, to: number): number
	local total, hit = 0, 0
	for _, p in sortedPlaced(room) do
		local def = catalog:get(p.itemId)
		if def and #def.colorSlots > 0 then
			local w, d, h = def.footprint[1], def.footprint[2], def.height
			local per = (w * d + 2 * (w + d) * h) / #def.colorSlots
			for _, slot in def.colorSlots do
				local hex = (p.colors and p.colors[slot]) or def.defaultColors[slot]
				if hex then
					total += per
					local hue, s, v = TwistEval.hexToHsv(hex)
					if
						hue
						and s >= TwistEval.HUE_MIN_SAT
						and v >= TwistEval.HUE_MIN_VALUE
						and TwistEval.inHue(hue, from, to)
					then
						hit += per
					end
				end
			end
		end
	end
	return if total > 0 then hit / total else 0
end

function TwistEval.evaluate(twist: any, room: any, catalog: any): Result
	local c = twist.check
	if c.type == "color_hue" then
		local share = TwistEval.hueShare(room, catalog, c.hueFrom, c.hueTo)
		return { ok = share >= c.minArea, progress = share, target = c.minArea }
	end
	local n = 0
	for _, p in sortedPlaced(room) do
		local def = catalog:get(p.itemId)
		if def then
			local match = false
			if c.type == "tag" then
				match = hasTag(def, c.tag)
			elseif c.type == "category" then
				match = def.category == c.category
			elseif c.type == "count" then
				match = (c.itemId == nil or def.id == c.itemId)
					and (c.family == nil or def.family == c.family)
			end
			if match then
				n += 1
			end
		end
	end
	return { ok = n >= c.min, progress = n, target = c.min }
end

-- True when a single catalog item would count towards a non-colour card.
function TwistEval.itemCounts(twist: any, def: any): boolean
	local c = twist.check
	if c.type == "tag" then
		return hasTag(def, c.tag)
	elseif c.type == "category" then
		return def.category == c.category
	elseif c.type == "count" then
		return (c.itemId == nil or def.id == c.itemId) and (c.family == nil or def.family == c.family)
	end
	return false
end

return TwistEval
