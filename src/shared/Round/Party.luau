--!strict
--[[
	Round/Party — the light party queue (pure).

	Friends on the same server are linked (the service checks
	Player:IsFriendsWith / FollowUserId and calls Party.link). Linked players
	form groups (connected components); Roster.lockIn keeps a group on the
	same side of the builder cap, duo pairing pairs friends first, and a
	friend of a builder who joins during Briefing may still build.

	Party.new() -> Party
	Party.link(p, a, b)            symmetric friend edge (self-links ignored)
	Party.areFriends(p, a, b) -> boolean   direct edge
	Party.group(p, id, present?) -> { UserId }   sorted component containing id
	                               (only ids for which present(id) is true, when given)
	Party.remove(p, id)            forget a player who left
]]

export type Party = { edges: { [number]: { [number]: boolean } } }

local Party = {}

function Party.new(): Party
	return { edges = {} }
end

function Party.link(p: Party, a: number, b: number)
	if a == b then
		return
	end
	p.edges[a] = p.edges[a] or {}
	p.edges[b] = p.edges[b] or {}
	p.edges[a][b] = true
	p.edges[b][a] = true
end

function Party.areFriends(p: Party, a: number, b: number): boolean
	local e = p.edges[a]
	return e ~= nil and e[b] == true
end

function Party.group(p: Party, id: number, present: ((number) -> boolean)?): { number }
	local seen: { [number]: boolean } = { [id] = true }
	local queue = { id }
	local out: { number } = {}
	while #queue > 0 do
		local cur = table.remove(queue, 1) :: number
		if present == nil or (present :: (number) -> boolean)(cur) then
			table.insert(out, cur)
		end
		for nb in p.edges[cur] or {} do
			if not seen[nb] then
				seen[nb] = true
				table.insert(queue, nb)
			end
		end
	end
	table.sort(out)
	return out
end

function Party.remove(p: Party, id: number)
	for nb in p.edges[id] or {} do
		if p.edges[nb] then
			p.edges[nb][id] = nil
		end
	end
	p.edges[id] = nil
end

return Party
