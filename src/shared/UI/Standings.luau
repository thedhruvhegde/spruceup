--!strict
--[[
	UI/Standings — tournament standings for the between-round table and the
	final podium (pure). The server sends cumulative totals; this module
	normalises loose payload shapes, sorts deterministically, assigns shared
	ranks for ties and works out movement since the previous round.

	Standings.normalize(payload) -> { Row }
	  accepts { rows = {...} } | { standings = {...} } | { ...rows } and row
	  fields total|points|score, userId|ownerUserId, name|roomName|displayName
	Standings.sort(rows) -> { Row }   new list, matching Round/Series:
	  total desc, wins desc, best placing asc, best single round desc,
	  last round rank asc, then userId asc (stable, deterministic)
	Standings.ranked(rows) -> { Ranked }   competition ranking (1, 2, 2, 4)
	Standings.movement(prev, now) -> { [userId]: delta }  +2 = up two places
	Standings.arrow(delta?) -> "▲2" | "▼1" | "•" | "new"
	Standings.podium(ranked, order) -> { { place, row } }
	Standings.find(ranked, userId) -> Ranked?
]]

export type Row = {
	userId: number,
	name: string,
	total: number,
	rounds: { number }, -- points per round so far
	wins: number,
	bestRank: number?, -- best single-round placing (Round/Series "best")
	lastRank: number?,
}

export type Ranked = Row & { rank: number, tied: boolean }

local Standings = {}

local function num(x: any): number?
	if type(x) == "number" and x == x and x > -math.huge and x < math.huge then
		return x
	end
	return nil
end

function Standings.normalize(payload: any): { Row }
	local list: any = payload
	if type(payload) == "table" then
		if type(payload.rows) == "table" then
			list = payload.rows
		elseif type(payload.standings) == "table" then
			list = payload.standings
		end
	end
	local out: { Row } = {}
	if type(list) ~= "table" then
		return out
	end
	for _, item in ipairs(list) do
		local r: any = item
		if type(r) == "table" then
			local uid = num(r.userId) or num(r.ownerUserId)
			if uid then
				local rounds: { number } = {}
				if type(r.rounds) == "table" then
					for _, p in ipairs(r.rounds) do
						table.insert(rounds, num(p) or 0)
					end
				end
				local total = num(r.total) or num(r.points) or num(r.score)
				if total == nil then
					total = 0
					for _, p in rounds do
						total += p
					end
				end
				local name = r.name or r.roomName or r.displayName
				table.insert(out, {
					userId = uid,
					name = if type(name) == "string" then name else "Builder",
					total = total :: number,
					rounds = rounds,
					wins = num(r.wins) or 0,
					bestRank = num(r.bestRank) or num(r.best),
					lastRank = num(r.lastRank) or num(r.rank),
				})
			end
		end
	end
	return out
end

local function best(r: Row): number
	local b = -math.huge
	for _, p in r.rounds do
		if p > b then
			b = p
		end
	end
	return b
end

local function before(a: Row, b: Row): boolean
	if a.total ~= b.total then
		return a.total > b.total
	end
	if a.wins ~= b.wins then
		return a.wins > b.wins
	end
	local ra, rb = a.bestRank or math.huge, b.bestRank or math.huge
	if ra ~= rb then
		return ra < rb
	end
	local ba, bb = best(a), best(b)
	if ba ~= bb then
		return ba > bb
	end
	local la, lb = a.lastRank or math.huge, b.lastRank or math.huge
	if la ~= lb then
		return la < lb
	end
	return a.userId < b.userId
end

function Standings.sort(rows: { Row }): { Row }
	local list = table.clone(rows)
	table.sort(list, before)
	return list
end

-- Ties share a rank only when total AND wins are equal (what players can see).
function Standings.ranked(rows: { Row }): { Ranked }
	local sorted = Standings.sort(rows)
	local out: { Ranked } = {}
	for i, r in sorted do
		local rank = i
		local prev = out[i - 1]
		if prev and prev.total == r.total and prev.wins == r.wins then
			rank = prev.rank
		end
		local entry: any = table.clone(r)
		entry.rank = rank
		entry.tied = false
		table.insert(out, entry)
	end
	for i, e in out do
		local p, n = out[i - 1], out[i + 1]
		e.tied = (p ~= nil and p.rank == e.rank) or (n ~= nil and n.rank == e.rank)
	end
	return out
end

function Standings.movement(prev: { Ranked }?, now: { Ranked }): { [number]: number }
	local was: { [number]: number } = {}
	for _, r in prev or {} do
		was[r.userId] = r.rank
	end
	local out: { [number]: number } = {}
	for _, r in now do
		local w = was[r.userId]
		if w then
			out[r.userId] = w - r.rank
		end
	end
	return out
end

function Standings.arrow(delta: number?): string
	if delta == nil then
		return "new"
	end
	if delta > 0 then
		return `▲{delta}`
	elseif delta < 0 then
		return `▼{-delta}`
	end
	return "•"
end

function Standings.podium(ranked: { Ranked }, order: { number }): { { place: number, row: Ranked } }
	local out = {}
	for _, place in order do
		local r = ranked[place]
		if r then
			table.insert(out, { place = place, row = r })
		end
	end
	return out
end

function Standings.find(ranked: { Ranked }, userId: number): Ranked?
	for _, r in ranked do
		if r.userId == userId then
			return r
		end
	end
	return nil
end

return Standings
