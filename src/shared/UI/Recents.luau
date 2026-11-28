--!strict
--[[
	UI/Recents — most-recently-used lists (recent items, recent colours) and
	favourite sets (pure). Lists are plain arrays so they serialise directly
	into the SaveSettings payload.
]]

local Recents = {}

-- Moves `value` to the front, removing duplicates, capped at `max`. Returns a new list.
function Recents.push(list: { string }, value: string, max: number): { string }
	local out = { value }
	for _, v in list do
		if v ~= value and #out < max then
			table.insert(out, v)
		end
	end
	return out
end

-- Normalises colour hex strings so "#ffaa00" and "#FFAA00" dedupe.
function Recents.pushColor(list: { string }, hex: string, max: number): { string }
	return Recents.push(list, string.upper(hex), max)
end

function Recents.has(list: { string }, value: string): boolean
	return table.find(list, value) ~= nil
end

-- Toggles membership. Adding to a full list is refused (returns ok=false).
function Recents.toggle(list: { string }, value: string, max: number): ({ string }, boolean)
	local i = table.find(list, value)
	local out = table.clone(list)
	if i then
		table.remove(out, i)
		return out, true
	end
	if #out >= max then
		return out, false
	end
	table.insert(out, value)
	return out, true
end

-- Drops entries that fail `keep` (e.g. items no longer in the catalog).
function Recents.filter(list: { string }, keep: (string) -> boolean): { string }
	local out = {}
	for _, v in list do
		if keep(v) then
			table.insert(out, v)
		end
	end
	return out
end

return Recents
