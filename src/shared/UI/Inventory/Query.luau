--!strict
--[[
	UI/Inventory/Query — one call that turns inventory state into the list
	the UI draws (pure): search -> source list -> filters -> sort -> page.

	Query.new(items) -> Catalog   { index, defs: {[id]: def}, list: {def} }
	Query.run(cat, state, ctx) -> Result
	  state = { text?, source? ("all" | "favorites" | "recents" | "hotbar" |
	            "collection"), folder?, filter: Filter?, sort?, page?, pageSize? }
	  ctx   = Filters ctx + { theme?, recents?, favorites?, hotbar? }
	  Result = { entries: { {def, score} }, total, pages, page, sort }
	  Sorting: an explicit state.sort wins; otherwise "relevance" while
	  searching, "recent" for recents and "name" elsewhere.
	Query.collection(cat, name, exceptId?) -> { def }   "more from this collection"
	Query.collections(cat) -> { {name, count} }   alphabetical
	Query.suggest(cat, text, n) -> { name }   "did you mean" for empty results
]]

local Index = require("./Index")
local Filters = require("./Filters")
local Sort = require("./Sort")
local Lists = require("./Lists")

export type Catalog = { index: Index.Index, defs: { [string]: any }, list: { any } }

local Query = {}

function Query.new(items: any): Catalog
	local defs: { [string]: any } = {}
	local list = {}
	for k, d in items or {} do
		if type(d) == "table" and type(d.id) == "string" then
			defs[d.id] = d
			table.insert(list, d)
		elseif type(d) == "table" and type(k) == "string" then
			defs[k] = d
			table.insert(list, d)
		end
	end
	table.sort(list, function(a: any, b: any): boolean
		return a.id < b.id
	end)
	return { index = Index.build(list), defs = defs, list = list }
end

local function sourceIds(cat: Catalog, state: any, ctx: any): { [string]: number }?
	local src = state.source or "all"
	if src == "all" then
		return nil
	end
	local out: { [string]: number } = {}
	if src == "favorites" and ctx.favorites then
		local fav = ctx.favorites
		for _, f in fav.folders do
			if state.folder == nil or state.folder == f.id then
				for i, id in f.items do
					out[id] = out[id] or i
				end
			end
		end
	elseif src == "recents" then
		for i, id in ctx.recents or {} do
			out[id] = out[id] or i
		end
	elseif src == "hotbar" then
		for i = 1, Lists.HOTBAR do
			local id = ctx.hotbar and ctx.hotbar[i]
			if id then
				out[id] = i
			end
		end
	elseif src == "collection" and state.collection then
		for _, d in cat.list do
			if d.collection == state.collection then
				out[d.id] = 1
			end
		end
	end
	return out
end

function Query.run(cat: Catalog, state: any, ctx: any?): any
	local c = ctx or {}
	local text = state.text or ""
	local hits = Index.query(cat.index, text)
	local only = sourceIds(cat, state, c)
	local f = state.filter or {}
	local entries = {}
	for _, h in hits do
		local def = cat.defs[h.id]
		if def and (only == nil or only[h.id]) and Filters.match(def, f, c) then
			table.insert(entries, { def = def, score = h.score })
		end
	end
	local searching = string.find(text, "%S") ~= nil
	local mode = state.sort
		or (if searching then "relevance" elseif state.source == "recents" then "recent" else "name")
	if mode == "relevance" and not searching then
		mode = "name"
	end
	entries = Sort.apply(entries, mode, c)
	local size = state.pageSize or 60
	local pages = math.max(1, math.ceil(#entries / size))
	local page = math.clamp(state.page or 1, 1, pages)
	local slice = {}
	for i = (page - 1) * size + 1, math.min(#entries, page * size) do
		table.insert(slice, entries[i])
	end
	return { entries = slice, total = #entries, pages = pages, page = page, sort = mode }
end

function Query.collection(cat: Catalog, name: string?, exceptId: string?): { any }
	local out = {}
	if type(name) ~= "string" then
		return out
	end
	for _, d in cat.list do
		if d.collection == name and d.id ~= exceptId then
			table.insert(out, d)
		end
	end
	table.sort(out, function(a: any, b: any): boolean
		return (a.name or a.id) < (b.name or b.id)
	end)
	return out
end

function Query.collections(cat: Catalog): { { name: string, count: number } }
	local counts: { [string]: number } = {}
	for _, d in cat.list do
		if type(d.collection) == "string" then
			counts[d.collection] = (counts[d.collection] or 0) + 1
		end
	end
	type Row = { name: string, count: number }
	local out: { Row } = {}
	for name, n in counts do
		table.insert(out, { name = name, count = n })
	end
	table.sort(out, function(a: Row, b: Row): boolean
		return a.name < b.name
	end)
	return out
end

-- Closest item names for a query that found nothing (fuzzy, looser bound).
function Query.suggest(cat: Catalog, text: string, n: number): { string }
	local Tokenize = require("./Tokenize")
	local words = Tokenize.tokens(text)
	if #words == 0 then
		return {}
	end
	local w = words[1]
	type Cand = { name: string, d: number }
	local cands: { Cand } = {}
	local seen: { [string]: boolean } = {}
	for _, def in cat.list do
		for _, nw in Tokenize.tokens(def.name) do
			if not seen[nw] then
				seen[nw] = true
				local d = Tokenize.distance(w, nw, 3)
				if d <= 3 then
					table.insert(cands, { name = nw, d = d })
				end
			end
		end
	end
	table.sort(cands, function(a: Cand, b: Cand): boolean
		if a.d ~= b.d then
			return a.d < b.d
		end
		return a.name < b.name
	end)
	local out = {}
	for i, cnd in cands do
		if i > n then
			break
		end
		table.insert(out, cnd.name)
	end
	return out
end

return Query
