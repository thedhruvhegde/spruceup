--!strict
--[[
	Favorites / Recents — pure, immutable list ops over item ids.
	Every function returns a NEW list; inputs are never mutated, so these are
	safe inside Data:update(profile) callbacks and client UI state alike.

	  Lists.pushRecent(list, id, cap)          most-recent first, de-duplicated, capped
	  Lists.toggleFavorite(list, id, cap)      -> (newList, isNowFavorite); refuses to add past cap
	  Lists.addFavorite / removeFavorite
	  Lists.contains(list, id)
	  Lists.sanitize(list, isValid, cap)       drop unknown ids and duplicates (e.g. after a catalog change)
]]

local Lists = {}

Lists.DEFAULT_RECENTS_CAP = 24
Lists.DEFAULT_FAVORITES_CAP = 60

function Lists.contains(list: { string }, id: string): boolean
	return table.find(list, id) ~= nil
end

function Lists.pushRecent(list: { string }, id: string, cap: number?): { string }
	local limit = cap or Lists.DEFAULT_RECENTS_CAP
	local out: { string } = { id }
	for _, v in list do
		if #out >= limit then
			break
		end
		if v ~= id then
			table.insert(out, v)
		end
	end
	return out
end

function Lists.addFavorite(list: { string }, id: string, cap: number?): ({ string }, boolean)
	local limit = cap or Lists.DEFAULT_FAVORITES_CAP
	if table.find(list, id) then
		return table.clone(list), true
	end
	if #list >= limit then
		return table.clone(list), false
	end
	local out = table.clone(list)
	table.insert(out, id)
	return out, true
end

function Lists.removeFavorite(list: { string }, id: string): { string }
	local out: { string } = {}
	for _, v in list do
		if v ~= id then
			table.insert(out, v)
		end
	end
	return out
end

function Lists.toggleFavorite(list: { string }, id: string, cap: number?): ({ string }, boolean)
	if table.find(list, id) then
		return Lists.removeFavorite(list, id), false
	end
	return Lists.addFavorite(list, id, cap)
end

function Lists.sanitize(list: { string }, isValid: (id: string) -> boolean, cap: number): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, v in list do
		if #out >= cap then
			break
		end
		if type(v) == "string" and not seen[v] and isValid(v) then
			seen[v] = true
			table.insert(out, v)
		end
	end
	return out
end

return Lists
