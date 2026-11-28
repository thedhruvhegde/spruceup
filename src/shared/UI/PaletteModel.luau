--!strict
--[[
	UI/PaletteModel — which catalog cards the palette shows (pure).

	Works on plain ItemDef-like tables so it runs without Shared/Catalog; when
	Catalog is available its `search` can be injected for better matching.
]]

export type ItemLike = {
	id: string,
	name: string,
	category: string,
	tags: { string }?,
	themeTags: { [string]: number }?,
}
export type Query = {
	tab: string, -- a Category id, "favorites" or "recents"
	text: string?, -- search box; when non-empty it searches across all categories
	favorites: { string },
	recents: { string },
	search: ((text: string) -> { ItemLike })?,
}

local PaletteModel = {}

function PaletteModel.normalise(s: string): string
	local t = string.lower(s)
	t = string.gsub(t, "[%c%p]", " ")
	t = string.gsub(t, "%s+", " ")
	t = string.gsub(t, "^ ", "")
	t = string.gsub(t, " $", "")
	return t
end

-- Every word in the query must appear in name, id, category or tags.
function PaletteModel.matches(item: ItemLike, text: string): boolean
	local q = PaletteModel.normalise(text)
	if q == "" then
		return true
	end
	local hay = {
		PaletteModel.normalise(item.name),
		PaletteModel.normalise(item.id),
		PaletteModel.normalise(item.category),
	}
	for _, t in item.tags or {} do
		table.insert(hay, PaletteModel.normalise(t))
	end
	for tag in item.themeTags or {} do
		table.insert(hay, PaletteModel.normalise(tag))
	end
	local joined = table.concat(hay, " ")
	for word in string.gmatch(q, "%S+") do
		if not string.find(joined, word, 1, true) then
			return false
		end
	end
	return true
end

local function byName(a: ItemLike, b: ItemLike): boolean
	if a.name ~= b.name then
		return a.name < b.name
	end
	return a.id < b.id
end

function PaletteModel.list(items: { [string]: ItemLike }, q: Query): { ItemLike }
	local text = q.text or ""
	local out: { ItemLike } = {}
	if PaletteModel.normalise(text) ~= "" then
		if q.search then
			out = q.search(text)
		else
			for _, it in items do
				if PaletteModel.matches(it, text) then
					table.insert(out, it)
				end
			end
			table.sort(out, byName)
		end
		return out
	end
	if q.tab == "favorites" or q.tab == "recents" then
		-- preserve list order (recents = most recent first)
		for _, id in if q.tab == "favorites" then q.favorites else q.recents do
			local it = items[id]
			if it then
				table.insert(out, it)
			end
		end
		return out
	end
	for _, it in items do
		if it.category == q.tab then
			table.insert(out, it)
		end
	end
	table.sort(out, byName)
	return out
end

-- Counts per category for tab badges / empty states.
function PaletteModel.counts(items: { [string]: ItemLike }): { [string]: number }
	local out: { [string]: number } = {}
	for _, it in items do
		out[it.category] = (out[it.category] or 0) + 1
	end
	return out
end

-- Two-letter initials for the fallback thumbnail tile.
function PaletteModel.initials(name: string): string
	local letters = {}
	for word in string.gmatch(name, "%a+") do
		table.insert(letters, string.upper(string.sub(word, 1, 1)))
		if #letters == 2 then
			break
		end
	end
	return table.concat(letters)
end

return PaletteModel
