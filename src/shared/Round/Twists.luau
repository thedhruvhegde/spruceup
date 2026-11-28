--!strict
--[[
	Round/Twists — twist cards: load, deal and evaluate (pure).

	A card is { id, text, check } (data/twists.json, Content). Check types:
	  { type = "tag",       tag, min? }               items carrying the functional tag
	                                                  (def.tags) or a theme tag weighted >= 0.3
	  { type = "color_hue", hueFrom, hueTo, minArea } minArea = FRACTION (0..1) of item colour
	                                                  area in the hue band (degrees, wraps when
	                                                  from > to); walls and floor excluded
	  { type = "category",  category, min? }          items in the category
	  { type = "count",     itemId?, family?, min }   items matching id / family (any item if neither)
	`min` defaults to 1. Mounted children count like any other item.

	Twists.normalize(raw) -> { Card }        accepts an array, { cards = [...] } or { twists = [...] };
	                                         drops malformed cards
	Twists.deal(cards, rng, opts?) -> Card?  opts = { prefer: {id}?, exclude: {[id]: true}? }
	                                         prefers the theme's suggested ids when any exist
	Twists.evaluate(card, room, catalog) -> (met, progress, target)
	    Follows docs/twists.md exactly (reference tests/unit/content/TwistEval.luau):
	    each item adds w*d + 2(w+d)h studs² split across its colour slots; a slot
	    counts toward a hue only with s >= 0.2 and v >= 0.15. Pure, deterministic.
	Twists.public(card) -> { id, text }      what clients see
	Twists.hue(hex) -> (hue?, s, v)
]]

local Rng = require("./Rng")
local Types = require("../Types")

type RoomState = Types.RoomState
type ItemDef = Types.ItemDef

export type Check = {
	type: string,
	tag: string?,
	category: string?,
	itemId: string?,
	family: string?,
	min: number?,
	hueFrom: number?,
	hueTo: number?,
	minArea: number?,
}

export type Card = { id: string, text: string, check: Check }
export type PublicCard = { id: string, text: string }

export type CatalogLike = { get: (self: any, id: string) -> ItemDef? }

local Twists = {}

local TYPES = { tag = true, color_hue = true, category = true, count = true }

local function validCheck(c: any): boolean
	if type(c) ~= "table" or not TYPES[c.type] then
		return false
	end
	if c.min ~= nil and type(c.min) ~= "number" then
		return false
	end
	if c.type == "tag" then
		return type(c.tag) == "string"
	elseif c.type == "category" then
		return type(c.category) == "string"
	elseif c.type == "color_hue" then
		return type(c.hueFrom) == "number" and type(c.hueTo) == "number"
	end
	return (c.itemId == nil or type(c.itemId) == "string") and (c.family == nil or type(c.family) == "string")
end

function Twists.normalize(raw: any): { Card }
	local list: any = raw
	if type(raw) == "table" and raw[1] == nil then
		list = raw.cards or raw.twists or {}
	end
	local out: { Card } = {}
	local seen: { [string]: boolean } = {}
	if type(list) ~= "table" then
		return out
	end
	for _, c in list do
		if
			type(c) == "table"
			and type(c.id) == "string"
			and type(c.text) == "string"
			and validCheck(c.check)
			and not seen[c.id]
		then
			seen[c.id] = true
			table.insert(out, { id = c.id, text = c.text, check = c.check })
		end
	end
	table.sort(out, function(a: Card, b: Card): boolean
		return a.id < b.id
	end)
	return out
end

export type DealOptions = { prefer: { string }?, exclude: { [string]: boolean }? }

function Twists.deal(cards: { Card }, rng: Rng.Rng, opts: DealOptions?): Card?
	local o: DealOptions = opts or {}
	local exclude = o.exclude or {}
	local preferred: { Card } = {}
	local rest: { Card } = {}
	local prefer: { [string]: boolean } = {}
	for _, id in o.prefer or {} do
		prefer[id] = true
	end
	for _, c in cards do
		if not exclude[c.id] then
			table.insert(if prefer[c.id] then preferred else rest, c)
		end
	end
	local pool = if #preferred > 0 then preferred else rest
	if #pool == 0 then
		-- everything excluded: allow repeats rather than dealing nothing
		pool = cards
	end
	if #pool == 0 then
		return nil
	end
	return pool[rng(1, #pool)]
end

function Twists.public(card: Card?): PublicCard?
	if card == nil then
		return nil
	end
	return { id = card.id, text = card.text }
end

function Twists.hue(hex: string?): (number?, number, number)
	if type(hex) ~= "string" or not string.match(hex, "^#%x%x%x%x%x%x$") then
		return nil, 0, 0
	end
	local r = (tonumber(string.sub(hex, 2, 3), 16) :: number) / 255
	local g = (tonumber(string.sub(hex, 4, 5), 16) :: number) / 255
	local b = (tonumber(string.sub(hex, 6, 7), 16) :: number) / 255
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local s = if mx > 0 then d / mx else 0
	if d == 0 then
		return nil, s, mx
	end
	local h: number
	if mx == r then
		h = ((g - b) / d) % 6
	elseif mx == g then
		h = (b - r) / d + 2
	else
		h = (r - g) / d + 4
	end
	return (h * 60) % 360, s, mx
end

local function inBand(h: number, from: number, to: number): boolean
	from, to = from % 360, to % 360
	if from <= to then
		return h >= from and h <= to
	end
	return h >= from or h <= to
end

-- Evaluation follows docs/twists.md (reference: tests/unit/content/TwistEval.luau).
Twists.TAG_MIN_WEIGHT = 0.3
Twists.HUE_MIN_SAT = 0.2
Twists.HUE_MIN_VALUE = 0.15

local function hasTag(def: ItemDef, tag: string): boolean
	if table.find(def.tags or {}, tag) then
		return true
	end
	local w = (def.themeTags or {})[tag]
	return type(w) == "number" and w >= Twists.TAG_MIN_WEIGHT
end

-- Share (0..1) of the room's ITEM colour area in the hue band. Each item adds
-- w*d + 2(w+d)h studs², split evenly across its colour slots (the Scoring/
-- ThemeMatch area model). Wall and floor finishes are excluded.
function Twists.hueShare(room: RoomState, catalog: CatalogLike, from: number, to: number): number
	local total, hit = 0, 0
	for _, it in room.items do
		local def = catalog:get(it.itemId)
		local slots = if def then def.colorSlots or {} else {}
		if def ~= nil and #slots > 0 then
			local fp = def.footprint or { 0, 0 }
			local w, d, h = fp[1] or 0, fp[2] or 0, def.height or 0
			local per = (w * d + 2 * (w + d) * h) / #slots
			for _, slot in slots do
				local hex = (it.colors or {})[slot] or (def.defaultColors or {})[slot]
				if hex ~= nil then
					total += per
					local hue, sat, val = Twists.hue(hex)
					if
						hue ~= nil
						and sat >= Twists.HUE_MIN_SAT
						and val >= Twists.HUE_MIN_VALUE
						and inBand(hue :: number, from, to)
					then
						hit += per
					end
				end
			end
		end
	end
	return if total > 0 then hit / total else 0
end

-- Returns (met, progress, target). For color_hue, progress and target are
-- fractions of item colour area; otherwise item counts.
function Twists.evaluate(card: Card?, room: RoomState?, catalog: CatalogLike): (boolean, number, number)
	if card == nil or room == nil or type(card.check) ~= "table" then
		return false, 0, 1
	end
	local c = card.check
	if c.type == "color_hue" then
		local target = c.minArea or 0
		local share = Twists.hueShare(room :: RoomState, catalog, c.hueFrom :: number, c.hueTo :: number)
		return share >= target, share, target
	end
	local need = c.min or 1
	local have = 0
	for _, it in (room :: RoomState).items do
		local def = catalog:get(it.itemId)
		if def ~= nil then
			local hit = false
			if c.type == "tag" then
				hit = hasTag(def, c.tag :: string)
			elseif c.type == "category" then
				hit = def.category == c.category
			elseif c.type == "count" then
				hit = (c.itemId == nil or def.id == c.itemId) and (c.family == nil or def.family == c.family)
			end
			if hit then
				have += 1
			end
		end
	end
	return have >= need, have, need
end

return Twists
