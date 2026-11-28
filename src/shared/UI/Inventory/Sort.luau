--!strict
--[[
	UI/Inventory/Sort — inventory sort orders (pure).

	Sort.MODES = { "relevance", "theme", "newest", "name", "size", "recent" }
	Sort.LABELS[mode] -> friendly label
	Sort.apply(entries, mode, ctx?) -> { Entry }   new list, never mutates
	  Entry = { def, score? }   ctx = { theme?, recents?: {itemId} }
	  relevance  search score desc (ties: name)
	  theme      Filters.themeFit desc
	  newest     addedIn desc (missing = 1), then name
	  name       name asc (case-insensitive), then id
	  size       footprint area desc, then height desc
	  recent     position in recents (most recent first); the rest by name
	Every order ends with the id, so results are fully deterministic.
]]

local Filters = require("./Filters")

export type Entry = { def: any, score: number? }

local Sort = {}

Sort.MODES = { "relevance", "theme", "newest", "name", "size", "recent" }
Sort.LABELS = {
	relevance = "Best match",
	theme = "Fits the theme",
	newest = "Newest",
	name = "A–Z",
	size = "Biggest",
	recent = "Recently used",
}

local function nameOf(e: Entry): string
	return string.lower(e.def.name or e.def.id or "")
end

function Sort.apply(entries: { Entry }, mode: string, ctx: any?): { Entry }
	local list = table.clone(entries)
	local c = ctx or {}
	local key: { [Entry]: number } = {}
	if mode == "theme" then
		for _, e in list do
			key[e] = Filters.themeFit(e.def, c.theme)
		end
	elseif mode == "newest" then
		for _, e in list do
			key[e] = e.def.addedIn or 1
		end
	elseif mode == "size" then
		for _, e in list do
			key[e] = Filters.area(e.def) * 1000 + (e.def.height or 0)
		end
	elseif mode == "recent" then
		local pos: { [string]: number } = {}
		for i, id in c.recents or {} do
			if pos[id] == nil then
				pos[id] = i
			end
		end
		for _, e in list do
			local p = pos[e.def.id]
			key[e] = if p then -p else -math.huge
		end
	elseif mode == "relevance" then
		for _, e in list do
			key[e] = e.score or 0
		end
	end
	local byKey = mode ~= "name"
	table.sort(list, function(a: Entry, b: Entry): boolean
		if byKey then
			local ka, kb = key[a] or 0, key[b] or 0
			if ka ~= kb then
				return ka > kb
			end
		end
		local na, nb = nameOf(a), nameOf(b)
		if na ~= nb then
			return na < nb
		end
		return tostring(a.def.id) < tostring(b.def.id)
	end)
	return list
end

return Sort
