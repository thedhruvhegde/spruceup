--!strict
--[[
	Round/Series — tournament standings across a 3-round series (pure).

	Series.new(id, rounds, maxAttempts?) -> Series
	Series.record(s, result, opts) -> ()   add one round's ranked entries
	    opts = { pointsByRank: {number}, participationPoints: number?,
	             membersOf: ((owner) -> {UserId})? }   duo rooms credit every member
	    Practice results and results with no entries still count as a played round.
	Series.attempt(s)                      a round of the series started (Briefing)
	Series.done(s) -> boolean              played >= rounds, or attempts exhausted
	Series.standings(s) -> { Standing }    points desc, wins desc, best rank asc, userId asc
	Series.podium(s, n) -> { UserId }
	Series.payload(s, final) -> SeriesPayload     the SeriesStandings remote
]]

local Types = require("../Types")

export type Row = { userId: number, points: number, wins: number, best: number, roundsPlayed: number }

export type Series = {
	id: string,
	rounds: number,
	maxAttempts: number,
	played: number,
	attempts: number,
	rows: { [number]: Row },
}

export type Standing = Row & { rank: number }

export type SeriesPayload = {
	seriesId: string,
	round: number,
	of: number,
	final: boolean,
	standings: { Standing },
	podium: { number }?,
}

export type RecordOptions = {
	pointsByRank: { number },
	participationPoints: number?,
	membersOf: ((owner: number) -> { number })?,
}

local Series = {}

function Series.new(id: string, rounds: number, maxAttempts: number?): Series
	return {
		id = id,
		rounds = math.max(1, rounds),
		maxAttempts = math.max(rounds, maxAttempts or (rounds + 2)),
		played = 0,
		attempts = 0,
		rows = {},
	}
end

function Series.attempt(s: Series)
	s.attempts += 1
end

local function row(s: Series, id: number): Row
	local r = s.rows[id]
	if r == nil then
		r = { userId = id, points = 0, wins = 0, best = math.huge, roundsPlayed = 0 }
		s.rows[id] = r
	end
	return r
end

function Series.record(s: Series, result: Types.RoundResult, opts: RecordOptions)
	s.played += 1
	if result.mode ~= "Competitive" then
		return
	end
	local entries = table.clone(result.entries)
	table.sort(entries, function(a: Types.RoundEntry, b: Types.RoundEntry): boolean
		return a.rank < b.rank
	end)
	for i, e in entries do
		local members = if opts.membersOf then opts.membersOf(e.ownerUserId) else { e.ownerUserId }
		local pts = (opts.pointsByRank[i] or 0) + (opts.participationPoints or 0)
		for _, id in members do
			local r = row(s, id)
			r.points += pts
			r.roundsPlayed += 1
			r.best = math.min(r.best, i)
			if i == 1 then
				r.wins += 1
			end
		end
	end
end

function Series.done(s: Series): boolean
	return s.played >= s.rounds or s.attempts >= s.maxAttempts
end

function Series.standings(s: Series): { Standing }
	local list: { Standing } = {}
	for _, r in s.rows do
		table.insert(list, {
			userId = r.userId,
			points = r.points,
			wins = r.wins,
			best = r.best,
			roundsPlayed = r.roundsPlayed,
			rank = 0,
		})
	end
	table.sort(list, function(a: Standing, b: Standing): boolean
		if a.points ~= b.points then
			return a.points > b.points
		elseif a.wins ~= b.wins then
			return a.wins > b.wins
		elseif a.best ~= b.best then
			return a.best < b.best
		end
		return a.userId < b.userId
	end)
	for i, r in list do
		r.rank = i
		if r.best == math.huge then
			r.best = 0
		end
	end
	return list
end

function Series.podium(s: Series, n: number): { number }
	local out = {}
	for i, r in Series.standings(s) do
		if i > n then
			break
		end
		table.insert(out, r.userId)
	end
	return out
end

function Series.payload(s: Series, final: boolean): SeriesPayload
	return {
		seriesId = s.id,
		round = s.played,
		of = s.rounds,
		final = final,
		standings = Series.standings(s),
		podium = if final then Series.podium(s, 3) else nil,
	}
end

return Series
