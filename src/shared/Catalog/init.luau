--!strict
--[[
	Catalog — pure index over ItemDefs (no Roblox APIs).

	  local catalog = Catalog.new(Config.items())
	  catalog:get("sofa_modern")        -> ItemDef?
	  catalog:all()                     -> { ItemDef } sorted by id
	  catalog:byCategory("lighting")    -> { ItemDef } sorted by id
	  catalog:search("candle")          -> { ItemDef } ranked (name, then tag, then category)
	  Catalog.isFreeOrEarnable(def)     -> boolean (free / coins / level)

	Children: Lists (favorites/recents), Shapes (procedural geometry spec),
	MaterialMap (pure material resolution), Builder + Materials (Roblox).
]]

local Types = require("./Types")

type ItemDef = Types.ItemDef
type Category = Types.Category

export type Catalog = {
	get: (self: Catalog, id: string) -> ItemDef?,
	all: (self: Catalog) -> { ItemDef },
	byCategory: (self: Catalog, category: string) -> { ItemDef },
	search: (self: Catalog, query: string) -> { ItemDef },
	count: (self: Catalog) -> number,
	_byId: { [string]: ItemDef },
	_all: { ItemDef },
	_byCat: { [string]: { ItemDef } },
	_haystack: { [string]: { name: string, tags: string, category: string } },
}

local Catalog = {}

Catalog.CATEGORIES = {
	"seating",
	"beds",
	"tables",
	"storage",
	"lighting",
	"rugs",
	"wall_decor",
	"plants",
	"textiles",
	"kitchen_bath",
	"props",
	"structure",
} :: { Category }

local EARNABLE = { free = true, coins = true, level = true }

function Catalog.isFreeOrEarnable(def: ItemDef): boolean
	local u = (def.unlock :: any).type
	return EARNABLE[u] == true
end

function Catalog.isFree(def: ItemDef): boolean
	return (def.unlock :: any).type == "free"
end

local function norm(s: string): string
	-- lower-case; underscores and punctuation become spaces so "wall_decor" matches "wall decor"
	local lowered = string.lower(s)
	local spaced = string.gsub(lowered, "[^%w]+", " ")
	return spaced
end

local function get(self: Catalog, id: string): ItemDef?
	return self._byId[id]
end

local function all(self: Catalog): { ItemDef }
	return table.clone(self._all)
end

local function byCategory(self: Catalog, category: string): { ItemDef }
	local list = self._byCat[category]
	return if list then table.clone(list) else {}
end

local function count(self: Catalog): number
	return #self._all
end

local function search(self: Catalog, query: string): { ItemDef }
	local q = string.gsub(norm(query), "^%s+", "")
	q = string.gsub(q, "%s+$", "")
	if q == "" then
		return table.clone(self._all)
	end
	local words: { string } = {}
	for w in string.gmatch(q, "%S+") do
		table.insert(words, w)
	end
	local scored: { { def: ItemDef, score: number } } = {}
	for _, def in self._all do
		local hay = self._haystack[def.id]
		local score = 0
		local everyWord = true
		for _, w in words do
			local s = 0
			if string.find(hay.name, w, 1, true) then
				s = 3
			elseif string.find(hay.tags, w, 1, true) then
				s = 2
			elseif string.find(hay.category, w, 1, true) then
				s = 1
			end
			if s == 0 then
				everyWord = false
				break
			end
			score += s
		end
		if everyWord then
			table.insert(scored, { def = def, score = score })
		end
	end
	table.sort(
		scored,
		function(a: { def: ItemDef, score: number }, b: { def: ItemDef, score: number }): boolean
			if a.score ~= b.score then
				return a.score > b.score
			end
			return a.def.id < b.def.id
		end
	)
	local out: { ItemDef } = {}
	for i, s in scored do
		out[i] = s.def
	end
	return out
end

function Catalog.new(items: { [string]: ItemDef }): Catalog
	local byId: { [string]: ItemDef } = {}
	local list: { ItemDef } = {}
	local byCat: { [string]: { ItemDef } } = {}
	local haystack = {}
	for key, def in items do
		local id = def.id or key
		byId[id] = def
		table.insert(list, def)
	end
	table.sort(list, function(a: ItemDef, b: ItemDef): boolean
		return a.id < b.id
	end)
	for _, def in list do
		local cat = def.category :: string
		local bucket = byCat[cat]
		if bucket == nil then
			bucket = {}
			byCat[cat] = bucket
		end
		table.insert(bucket, def)
		local tagWords: { string } = {}
		for _, t in def.tags do
			table.insert(tagWords, t)
		end
		for t in def.themeTags do
			table.insert(tagWords, t)
		end
		table.insert(tagWords, def.family)
		table.sort(tagWords)
		haystack[def.id] = {
			name = norm(def.name),
			tags = " " .. norm(table.concat(tagWords, " ")) .. " ",
			category = norm(cat),
		}
	end
	local self: Catalog = {
		get = get,
		all = all,
		byCategory = byCategory,
		search = search,
		count = count,
		_byId = byId,
		_all = list,
		_byCat = byCat,
		_haystack = haystack,
	}
	return self
end

return Catalog
