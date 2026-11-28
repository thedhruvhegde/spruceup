--!strict
--[[
	UI/StampSearch — stamp browser categories, search and tiny previews
	(pure). `categories` is data/ui.json studio.stampCategories
	({ id, label, keywords }). Stamps are DecorTools:stamps() rows or
	data/stamps/*.json definitions: { id, name?, category?, tags?, rows?, key? }.

	StampSearch.normalize(s) -> lower-case words separated by single spaces
	StampSearch.categoryOf(stamp, categories) -> category id
	  an explicit valid `category` wins, else the first category whose keyword
	  appears in the id/name/tags, else "other"
	StampSearch.search(stamps, query, category?, categories) -> { stamp }
	  every query word must match; ranked exact name > name prefix > word
	  prefix > substring > tag; ties alphabetical by name then id
	StampSearch.counts(stamps, categories) -> { [categoryId]: n } ("all" included)
	StampSearch.preview(stamp, cells) -> { { number } }  downsampled palette
	  indices (0 = transparent) for a cells x cells thumbnail
]]

export type Category = { id: string, label: string?, keywords: { string }? }
export type StampLike = {
	id: string,
	name: string?,
	category: string?,
	tags: { string }?,
	rows: { string }?,
	key: { [string]: number }?,
	w: number?,
	h: number?,
}

local StampSearch = {}

function StampSearch.normalize(s: string?): string
	if type(s) ~= "string" then
		return ""
	end
	local t = string.lower(s)
	t = string.gsub(t, "[_%-]", " ")
	t = string.gsub(t, "[^%w%s]", "")
	t = string.gsub(t, "%s+", " ")
	t = string.gsub(t, "^%s+", "")
	t = string.gsub(t, "%s+$", "")
	return t
end

local function words(s: string): { string }
	local out = {}
	for w in string.gmatch(s, "%S+") do
		table.insert(out, w)
	end
	return out
end

local function haystack(stamp: StampLike): (string, string, { string })
	local name = StampSearch.normalize(stamp.name or stamp.id)
	local id = StampSearch.normalize(stamp.id)
	local tags = {}
	for _, t in stamp.tags or {} do
		table.insert(tags, StampSearch.normalize(t))
	end
	return name, id, tags
end

function StampSearch.categoryOf(stamp: StampLike, categories: { Category }): string
	if type(stamp.category) == "string" then
		for _, c in categories do
			if c.id == stamp.category and c.id ~= "all" then
				return c.id
			end
		end
	end
	local name, id, tags = haystack(stamp)
	local text = " " .. name .. " " .. id .. " " .. table.concat(tags, " ") .. " "
	for _, c in categories do
		if c.id ~= "all" then
			for _, kw in c.keywords or {} do
				local k = StampSearch.normalize(kw)
				if k ~= "" and string.find(text, k, 1, true) then
					return c.id
				end
			end
		end
	end
	return "other"
end

-- Score one query word against a stamp; 0 = no match.
local function wordScore(w: string, name: string, id: string, tags: { string }): number
	if name == w or id == w then
		return 100
	end
	if string.sub(name, 1, #w) == w then
		return 80
	end
	for _, nw in words(name) do
		if string.sub(nw, 1, #w) == w then
			return 60
		end
	end
	if string.find(name, w, 1, true) or string.find(id, w, 1, true) then
		return 40
	end
	for _, t in tags do
		if t == w or string.sub(t, 1, #w) == w then
			return 30
		end
	end
	return 0
end

function StampSearch.search(
	stamps: { StampLike },
	query: string?,
	category: string?,
	categories: { Category }
): { StampLike }
	local q = words(StampSearch.normalize(query))
	type Scored = { s: StampLike, score: number, name: string }
	local scored: { Scored } = {}
	for _, s in stamps do
		local inCat = category == nil
			or category == "all"
			or StampSearch.categoryOf(s, categories) == category
		if inCat then
			local name, id, tags = haystack(s)
			local total = 0
			local ok = true
			for _, w in q do
				local sc = wordScore(w, name, id, tags)
				if sc == 0 then
					ok = false
					break
				end
				total += sc
			end
			if ok then
				table.insert(scored, { s = s, score = total, name = name })
			end
		end
	end
	table.sort(scored, function(a: Scored, b: Scored): boolean
		if a.score ~= b.score then
			return a.score > b.score
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.s.id < b.s.id
	end)
	local out = {}
	for _, x in scored do
		table.insert(out, x.s)
	end
	return out
end

function StampSearch.counts(stamps: { StampLike }, categories: { Category }): { [string]: number }
	local out: { [string]: number } = { all = #stamps }
	for _, c in categories do
		if c.id ~= "all" then
			out[c.id] = 0
		end
	end
	for _, s in stamps do
		local c = StampSearch.categoryOf(s, categories)
		out[c] = (out[c] or 0) + 1
	end
	return out
end

-- Nearest-neighbour downsample of a rows/key stamp into a cells x cells grid,
-- keeping the aspect ratio (centred). Unknown characters and "." are 0.
function StampSearch.preview(stamp: StampLike, cells: number): { { number } }
	local rows = stamp.rows or {}
	local key = stamp.key or {}
	local h = #rows
	local w = 0
	for _, r in rows do
		w = math.max(w, #r)
	end
	local grid: { { number } } = {}
	for y = 1, cells do
		local line = {}
		for x = 1, cells do
			line[x] = 0
		end
		grid[y] = line
	end
	if w == 0 or h == 0 or cells <= 0 then
		return grid
	end
	local scale = math.max(w, h) / cells
	local offX = (cells - w / scale) / 2
	local offY = (cells - h / scale) / 2
	for y = 1, cells do
		for x = 1, cells do
			local sx = math.floor((x - 1 - offX + 0.5) * scale) + 1
			local sy = math.floor((y - 1 - offY + 0.5) * scale) + 1
			if sx >= 1 and sy >= 1 and sy <= h and sx <= #rows[sy] then
				local ch = string.sub(rows[sy], sx, sx)
				local v = key[ch]
				if type(v) == "number" then
					grid[y][x] = v
				end
			end
		end
	end
	return grid
end

return StampSearch
