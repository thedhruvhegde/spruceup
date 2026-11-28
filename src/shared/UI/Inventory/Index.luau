--!strict
--[[
	UI/Inventory/Index — the inventory search index (pure).

	Index.build(items, opts?) -> Index
	  items: { [id]: ItemDef } or { ItemDef }. Every searchable field is
	  tokenised (Tokenize.tokens) into one vocabulary:
	    name 1.0, searchTerms 0.85 (synonyms), subcategory 0.75,
	    category 0.7, collection 0.7, family 0.6, styles 0.6,
	    tags 0.28, themeTags 0.28
	  Missing wave-3 metadata (subcategory, styles, searchTerms, collection)
	  simply contributes nothing.
	Index.query(index, text, opts?) -> { Hit }   Hit = { id, score, kind }
	  Each query word must match (AND). Per word the best match wins:
	    exact 100  >  prefix 70  >  fuzzy 40 - 5 * edits  (Tokenize.maxEdits)
	  times the field weight, so a tag-only hit ranks below a fuzzy name hit.
	  Bonuses: the whole query equals the name (+60) or starts it (+25).
	  Sorted by score desc, then name, then id. opts.limit caps the list.
	  Results are cached per query (32 entries): treat them as read-only.
	  Empty text returns every item with score 0 (callers sort/filter).
	Index.size(index) -> items, vocabulary size

	Fuzzy matching only scans vocabulary tokens of a similar length that
	share the first letter (or the second, for a swapped first pair), which
	keeps a query on ~1,000 items well under 2 ms.
]]

local Tokenize = require("./Tokenize")

export type Hit = { id: string, score: number, kind: string }

type Posting = { [number]: number } -- docIndex -> best field weight

export type Index = {
	ids: { string },
	names: { string }, -- normalised names, per doc
	vocab: { [string]: Posting },
	sorted: { string }, -- vocabulary, sorted (prefix search)
	byFirst: { [string]: { string } }, -- first letter -> tokens (fuzzy candidates)
	cache: { [string]: { Hit } },
	cacheOrder: { string },
}

local Index = {}

local WEIGHTS = {
	name = 1.0,
	searchTerms = 0.85,
	subcategory = 0.75,
	category = 0.7,
	collection = 0.7,
	family = 0.6,
	styles = 0.6,
	tags = 0.28,
	themeTags = 0.28,
}
Index.WEIGHTS = WEIGHTS

local CACHE_MAX = 32

-- Category, style, tag and theme-tag strings repeat across hundreds of
-- items: tokenise each distinct string once per build.
local memo: { [string]: { string } } = {}

local function add(vocab: { [string]: Posting }, text: string?, doc: number, w: number)
	if type(text) ~= "string" or text == "" then
		return
	end
	local toks = memo[text]
	if toks == nil then
		toks = Tokenize.tokens(text)
		memo[text] = toks
	end
	for _, t in toks do
		local p = vocab[t]
		if p == nil then
			p = {}
			vocab[t] = p
		end
		local cur = p[doc]
		if cur == nil or w > cur then
			p[doc] = w
		end
	end
end

local function addList(vocab: { [string]: Posting }, list: any, doc: number, w: number)
	if type(list) ~= "table" then
		return
	end
	for _, s in list do
		if type(s) == "string" then
			add(vocab, s, doc, w)
		end
	end
end

function Index.build(items: any, _opts: any?): Index
	memo = {}
	local defs: { any } = {}
	if type(items) == "table" then
		if #items > 0 then
			for _, d in items do
				table.insert(defs, d)
			end
		else
			for _, d in items do
				table.insert(defs, d)
			end
		end
	end
	table.sort(defs, function(a: any, b: any): boolean
		return tostring(a.id) < tostring(b.id)
	end)
	local ids: { string } = {}
	local names: { string } = {}
	local vocab: { [string]: Posting } = {}
	for i, d in defs do
		ids[i] = d.id
		names[i] = Tokenize.normalize(d.name or d.id)
		add(vocab, d.name or d.id, i, WEIGHTS.name)
		addList(vocab, d.searchTerms, i, WEIGHTS.searchTerms)
		add(vocab, d.subcategory, i, WEIGHTS.subcategory)
		add(vocab, d.category, i, WEIGHTS.category)
		add(vocab, d.collection, i, WEIGHTS.collection)
		add(vocab, d.family, i, WEIGHTS.family)
		addList(vocab, d.styles, i, WEIGHTS.styles)
		addList(vocab, d.tags, i, WEIGHTS.tags)
		if type(d.themeTags) == "table" then
			for tag in d.themeTags do
				if type(tag) == "string" then
					add(vocab, tag, i, WEIGHTS.themeTags)
				end
			end
		end
	end
	local sorted: { string } = {}
	local byFirst: { [string]: { string } } = {}
	for t in vocab do
		table.insert(sorted, t)
		local f = string.sub(t, 1, 1)
		local list = byFirst[f]
		if list == nil then
			list = {}
			byFirst[f] = list
		end
		table.insert(list, t)
	end
	table.sort(sorted)
	memo = {}
	return {
		ids = ids,
		names = names,
		vocab = vocab,
		sorted = sorted,
		byFirst = byFirst,
		cache = {},
		cacheOrder = {},
	}
end

function Index.size(index: Index): (number, number)
	return #index.ids, #index.sorted
end

-- First position in `sorted` whose token is >= prefix.
local function lowerBound(sorted: { string }, prefix: string): number
	local lo, hi = 1, #sorted + 1
	while lo < hi do
		local mid = (lo + hi) // 2
		if sorted[mid] < prefix then
			lo = mid + 1
		else
			hi = mid
		end
	end
	return lo
end

local KIND_RANK: { [string]: number } = { exact = 3, prefix = 2, fuzzy = 1 }

-- Best score per doc for one query word.
local function matchWord(index: Index, w: string): ({ [number]: number }, { [number]: string })
	local best: { [number]: number } = {}
	local kinds: { [number]: string } = {}
	local function credit(token: string, base: number, kind: string)
		local p = index.vocab[token]
		if p == nil then
			return
		end
		for doc, weight in p do
			local s = base * weight
			local cur = best[doc]
			if cur == nil or s > cur then
				best[doc] = s
				kinds[doc] = kind
			end
		end
	end
	credit(w, 100, "exact")
	if #w >= 2 then
		local sorted = index.sorted
		local i = lowerBound(sorted, w)
		local n = #w
		while i <= #sorted do
			local t = sorted[i]
			if string.sub(t, 1, n) ~= w then
				break
			end
			if t ~= w then
				credit(t, 70, "prefix")
			end
			i += 1
		end
	end
	local max = Tokenize.maxEdits(#w)
	if max > 0 then
		local seen: { [string]: boolean } = {}
		local function scan(list: { string }?)
			if list == nil then
				return
			end
			for _, t in list do
				if not seen[t] and t ~= w and math.abs(#t - #w) <= max and string.sub(t, 1, #w) ~= w then
					seen[t] = true
					local d = Tokenize.distance(w, t, max)
					if d <= max then
						credit(t, 40 - 5 * d, "fuzzy")
					end
				end
			end
		end
		scan(index.byFirst[string.sub(w, 1, 1)])
		scan(index.byFirst[string.sub(w, 2, 2)]) -- swapped first pair: "almp" -> "lamp"
	end
	return best, kinds
end

function Index.query(index: Index, text: string?, opts: { limit: number? }?): { Hit }
	local norm = Tokenize.normalize(text)
	local limit = opts and opts.limit
	local key = norm .. "|" .. tostring(limit)
	local cached = index.cache[key]
	if cached then
		return cached
	end
	local out: { Hit } = {}
	local words = Tokenize.tokens(norm)
	if #words == 0 then
		for _, id in index.ids do
			table.insert(out, { id = id, score = 0, kind = "all" })
		end
	else
		local total: { [number]: number } = {}
		local kind: { [number]: string } = {}
		for wi, w in words do
			local best, kinds = matchWord(index, w)
			if wi == 1 then
				total, kind = best, kinds
			else
				local nextTotal: { [number]: number } = {}
				local nextKind: { [number]: string } = {}
				for doc, s in total do
					local b = best[doc]
					if b then
						nextTotal[doc] = s + b
						-- a hit is only as strong as its weakest word
						local ka, kb = kind[doc], kinds[doc]
						nextKind[doc] = if KIND_RANK[kb] < KIND_RANK[ka] then kb else ka
					end
				end
				total, kind = nextTotal, nextKind
			end
		end
		for doc, s in total do
			local name = index.names[doc]
			local bonus = 0
			if name == norm then
				bonus = 60
			elseif string.sub(name, 1, #norm) == norm then
				bonus = 25
			end
			table.insert(out, { id = index.ids[doc], score = s + bonus, kind = kind[doc], _doc = doc } :: any)
		end
		local names = index.names
		table.sort(out, function(a: any, b: any): boolean
			if a.score ~= b.score then
				return a.score > b.score
			end
			local na, nb = names[a._doc], names[b._doc]
			if na ~= nb then
				return na < nb
			end
			return a.id < b.id
		end)
	end
	if limit and #out > limit then
		local cut = table.move(out, 1, limit, 1, {})
		out = cut
	end
	index.cache[key] = out
	table.insert(index.cacheOrder, key)
	if #index.cacheOrder > CACHE_MAX then
		local old = table.remove(index.cacheOrder, 1)
		if old then
			index.cache[old] = nil
		end
	end
	return out
end

return Index
