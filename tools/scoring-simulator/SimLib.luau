--!strict
--[[
	Scoring simulator library (brief §11.4). Runs the SHIPPED scoring modules
	(D-011) against synthetic rounds. Used by sim.luau (thousands of seeds) and
	tests/simulation/*.spec.luau (fast, fewer seeds).

	Voter archetypes, given a room's latent true quality q in [1, 5]:
	  honest    round(q + N(0, 0.6))
	  harsh     round(q - 1 + N(0, 0.6))
	  generous  round(q + 1 + N(0, 0.6))
	  random    uniform 1..5
	  bomber    round(6 - q + N(0, 0.5))  (1 star to the best rooms)
	  flat      always 5
	  colluder  5 to partners, 1 to everyone else
	  alt       copies a shared noisy vote vector (identical patterns across rounds)
]]
local Types = require("../../src/shared/Types")
local PeerScore = require("../../src/shared/Scoring/PeerScore")
local ThemeMatch = require("../../src/shared/Scoring/ThemeMatch")
local Stats = require("../../src/shared/Scoring/Stats")
local Rng = require("./Rng")
local Fixtures = require("./Fixtures")

type VoteRecord = Types.VoteRecord

export type Kind =
	"honest"
	| "harsh"
	| "generous"
	| "random"
	| "bomber"
	| "flat"
	| "colluder"
	| "alt"
	| "friend"

export type Player = { id: number, kind: Kind, partners: { number }?, spectator: boolean? }

local SimLib = {}

local function stars(x: number): number
	return math.clamp(math.floor(x + 0.5), 1, 5)
end

-- One round of votes. `shared` holds per-round shared draws for alt voters.
function SimLib.votes(
	players: { Player },
	q: { [number]: number },
	rng: Rng.Rng,
	roundId: string,
	cfg: any
): { VoteRecord }
	local out: { VoteRecord } = {}
	local altVector: { [number]: number } = {}
	for owner, quality in q do
		altVector[owner] = stars(quality + rng:normal(0, 1.2))
	end
	local owners = Stats.sortedKeys(q)
	for _, p in players do
		for _, owner in owners do
			if owner ~= p.id then
				local qual = q[owner]
				local s: number
				local k = p.kind
				if k == "honest" then
					s = stars(qual + rng:normal(0, 0.6))
				elseif k == "harsh" then
					s = stars(qual - 1 + rng:normal(0, 0.6))
				elseif k == "generous" then
					s = stars(qual + 1 + rng:normal(0, 0.6))
				elseif k == "random" then
					s = rng:int(1, 5)
				elseif k == "bomber" then
					s = stars(6 - qual + rng:normal(0, 0.5))
				elseif k == "flat" then
					s = 5
				elseif k == "colluder" then
					s = if p.partners and table.find(p.partners, owner) then 5 else 1
				elseif k == "alt" then
					s = altVector[owner]
				elseif k == "friend" then
					local boost = if p.partners and table.find(p.partners, owner) then 2 else 0
					s = stars(qual + boost + rng:normal(0, 0.6))
				else
					s = 3
				end
				table.insert(out, {
					roundId = roundId,
					voterUserId = p.id,
					ownerUserId = owner,
					stars = s,
					weight = if p.spectator then cfg.peer.spectatorWeight else 1,
					dwellSeconds = 4 + rng:next() * 8,
					receivedAt = #out,
				})
			end
		end
	end
	return out
end

function SimLib.qualities(players: { Player }, rng: Rng.Rng): { [number]: number }
	local q = {}
	for _, p in players do
		if not p.spectator then
			q[p.id] = math.clamp(rng:normal(3, 0.9), 1, 5)
		end
	end
	return q
end

function SimLib.roomsOf(q: { [number]: number }): { number }
	return Stats.sortedKeys(q)
end

-- Naive baseline: plain mean of raw stars, no defences.
function SimLib.naive(votes: { VoteRecord }, rooms: { number }): { [number]: number }
	local s: { [number]: number }, n: { [number]: number } = {}, {}
	for _, v in votes do
		if v.voterUserId ~= v.ownerUserId then
			s[v.ownerUserId] = (s[v.ownerUserId] or 0) + v.stars
			n[v.ownerUserId] = (n[v.ownerUserId] or 0) + 1
		end
	end
	local out = {}
	for _, r in rooms do
		out[r] = if n[r] then PeerScore.starsTo100(s[r] / n[r]) else 50
	end
	return out
end

local function without(votes: { VoteRecord }, ids: { number }): { VoteRecord }
	local out = {}
	for _, v in votes do
		if not table.find(ids, v.voterUserId) then
			table.insert(out, v)
		end
	end
	return out
end

local function spearmanMap(q: { [number]: number }, s: { [number]: number }): number
	local xs, ys = {}, {}
	for _, r in Stats.sortedKeys(q) do
		table.insert(xs, q[r])
		table.insert(ys, s[r])
	end
	return Stats.spearman(xs, ys) or 0
end

local function scoreMap(scores: { [number]: PeerScore.RoomScore }): { [number]: number }
	local m = {}
	for k, v in scores do
		m[k] = v.score
	end
	return m
end

function SimLib.roster(spec: { { any } }): { Player }
	local players: { Player } = {}
	local id = 0
	for _, e in spec do
		local kind, count = e[1] :: Kind, e[2] :: number
		for _ = 1, count do
			id += 1
			table.insert(players, { id = id, kind = kind, spectator = e[3] == "spectator" })
		end
	end
	return players
end

local function link(players: { Player }, kind: Kind)
	local ids = {}
	for _, p in players do
		if p.kind == kind then
			table.insert(ids, p.id)
		end
	end
	for _, p in players do
		if p.kind == kind then
			local others = {}
			for _, i in ids do
				if i ~= p.id then
					table.insert(others, i)
				end
			end
			p.partners = others
		end
	end
	return ids
end

export type LeagueResult = {
	spearman: { number },
	naiveSpearman: { number },
	trust: { [number]: number },
	flaggedRounds: { [number]: number },
	rounds: number,
	influence: { number }, -- |Δscore| on attacked rooms (defended), late rounds
	naiveInfluence: { number },
	weights: { [number]: { number } }, -- effective weight per voter per round
	ids: { [string]: { number } },
}

-- A league: the same players over `rounds` rounds, trust and history persisted.
-- `attackers` kind (bomber/colluder/alt/flat/friend) is measured for influence.
function SimLib.league(
	seed: number,
	spec: { { any } },
	rounds: number,
	cfg: any,
	attackKind: Kind?,
	partyAware: boolean?
): LeagueResult
	local rng = Rng.new(seed)
	local players = SimLib.roster(spec)
	local ids: { [string]: { number } } = {}
	for _, k in { "colluder", "alt", "friend" } do
		link(players, k :: Kind)
	end
	for _, p in players do
		ids[p.kind] = ids[p.kind] or {}
		table.insert(ids[p.kind], p.id)
	end
	local attackers = if attackKind then ids[attackKind] or {} else {}
	local partySet: { [number]: boolean } = {}
	for _, i in ids.friend or {} do
		partySet[i] = true
	end
	local isParty = if partyAware
		then function(a: number, b: number): boolean
			return partySet[a] == true and partySet[b] == true
		end
		else nil
	local trust: { [number]: number } = {}
	local history: { [number]: PeerScore.VoterHistory } = {}
	local res: LeagueResult = {
		spearman = {},
		naiveSpearman = {},
		trust = trust,
		flaggedRounds = {},
		rounds = rounds,
		influence = {},
		naiveInfluence = {},
		weights = {},
		ids = ids,
	}
	for r = 1, rounds do
		local q = SimLib.qualities(players, rng)
		local rooms = SimLib.roomsOf(q)
		local roundId = `s{seed}r{r}`
		local votes = SimLib.votes(players, q, rng, roundId, cfg)
		local opts = { history = history, roundId = roundId, isParty = isParty }
		local scores, newTrust, flags, extra = PeerScore.compute(votes, rooms, trust, cfg, opts)
		table.insert(res.spearman, spearmanMap(q, scoreMap(scores)))
		table.insert(res.naiveSpearman, spearmanMap(q, SimLib.naive(votes, rooms)))
		for v in flags do
			res.flaggedRounds[v] = (res.flaggedRounds[v] or 0) + 1
		end
		for v, st in extra.voterStats do
			res.weights[v] = res.weights[v] or {}
			table.insert(res.weights[v], st.effectiveWeight)
		end
		-- Influence: compare with the same round minus the attackers' votes, late rounds only.
		if #attackers > 0 and r > rounds // 2 then
			local clean = without(votes, attackers)
			local cleanScores = PeerScore.compute(
				clean,
				rooms,
				trust,
				cfg,
				{ history = history, roundId = roundId, isParty = isParty }
			)
			local naiveAll, naiveClean = SimLib.naive(votes, rooms), SimLib.naive(clean, rooms)
			for _, room in rooms do
				local own = table.find(attackers, room) ~= nil
				local target
				if attackKind == "bomber" then
					target = not own and q[room] >= 3.5 -- bombers 1-star the best rooms
				elseif attackKind == "colluder" or attackKind == "friend" then
					target = own -- they boost each other's rooms
				else
					target = not own
				end
				if target then
					table.insert(res.influence, math.abs(scores[room].score - cleanScores[room].score))
					table.insert(res.naiveInfluence, math.abs(naiveAll[room] - naiveClean[room]))
				end
			end
		end
		for k, v in newTrust do
			trust[k] = v
		end
		history = extra.history
	end
	return res
end

-- Score spread for fixed true qualities across voter-noise seeds.
function SimLib.variance(seeds: number, cfg: any): (number, number)
	local base = Rng.new(777)
	local players = SimLib.roster({ { "honest", 7 }, { "harsh", 1 }, { "generous", 1 }, { "random", 1 } })
	local q = SimLib.qualities(players, base)
	local rooms = SimLib.roomsOf(q)
	local per: { [number]: { number } } = {}
	for s = 1, seeds do
		local rng = Rng.new(10000 + s)
		local votes = SimLib.votes(players, q, rng, `v{s}`, cfg)
		local scores = PeerScore.compute(votes, rooms, {}, cfg, { roundId = `v{s}` })
		for _, r in rooms do
			per[r] = per[r] or {}
			table.insert(per[r], scores[r].score)
		end
	end
	local sds = {}
	for _, r in rooms do
		table.insert(sds, Stats.sd(per[r]))
	end
	local mx = 0
	for _, x in sds do
		mx = math.max(mx, x)
	end
	return Stats.mean(sds), mx
end

-- Anti-stuffing: Theme Match of a greedy balanced room vs spam strategies.
export type StuffResult = { theme: string, balanced: number, strategies: { [string]: number } }

function SimLib.stuffing(
	theme: any,
	catalog: any,
	cfg: any,
	moodFn: (any) -> ThemeMatch.MoodInfo,
	Greedy: any
): StuffResult
	local balancedRoom = Greedy.build(theme, catalog, cfg, {
		moodFn = moodFn,
		filter = function(d: any): boolean
			return d.unlock.type == "free"
		end,
	})
	local walls, floor = balancedRoom.walls, balancedRoom.floor
	local function tm(ps: { Fixtures.Placement }): number
		local room = Fixtures.room(ps, { walls = walls, floor = floor })
		return ThemeMatch.compute(room, theme, catalog, cfg, moodFn(room)).total
	end
	local balanced = ThemeMatch.compute(balancedRoom, theme, catalog, cfg, moodFn(balancedRoom)).total

	-- best single item for the top required tag, and the best item per category
	local topTag, topW = nil :: string?, -1
	for t, w in theme.requiredTags do
		if w > topW or (w == topW and t < (topTag :: string)) then
			topTag, topW = t, w
		end
	end
	local bestItem, bestW = nil :: any, -1
	local byCat: { [string]: { any } } = {}
	local relevant: { any } = {}
	for _, d in catalog:all() do
		local w = d.themeTags[topTag :: string] or 0
		if w > bestW then
			bestItem, bestW = d, w
		end
		local rel = 0
		for t, tw in d.themeTags do
			rel += tw * ((theme.requiredTags[t] or 0) + (theme.bonusTags[t] or 0))
		end
		if rel > 0 then
			byCat[d.category] = byCat[d.category] or {}
			table.insert(byCat[d.category], d)
			table.insert(relevant, { d = d, rel = rel })
		end
	end
	table.sort(relevant, function(a: any, b: any): boolean
		if a.rel == b.rel then
			return a.d.id < b.d.id
		end
		return a.rel > b.rel
	end)
	local strategies: { [string]: number } = {}

	-- 50 copies of the single best item for the top tag
	local ps = {}
	for _ = 1, 50 do
		table.insert(ps, { itemId = bestItem.id })
	end
	strategies.spam50_same = tm(ps)

	-- one category only: every relevant item of the richest category, x2
	local richest, richN = nil :: string?, 0
	for c, l in byCat do
		if #l > richN or (#l == richN and c < (richest :: string)) then
			richest, richN = c, #l
		end
	end
	ps = {}
	for _, d in byCat[richest :: string] or {} do
		table.insert(ps, { itemId = d.id })
		table.insert(ps, { itemId = d.id })
	end
	strategies.one_category = tm(ps)

	-- duplicates: the 3 most relevant items x 15
	ps = {}
	for i = 1, math.min(3, #relevant) do
		for _ = 1, 15 do
			table.insert(ps, { itemId = relevant[i].d.id })
		end
	end
	strategies.duplicates = tm(ps)

	-- shotgun: 150 random items from the whole catalog
	local rng = Rng.new(4242)
	local all = catalog:all()
	ps = {}
	for _ = 1, 150 do
		table.insert(ps, { itemId = rng:pick(all).id })
	end
	strategies.shotgun150 = tm(ps)
	return { theme = theme.id, balanced = balanced, strategies = strategies }
end

return SimLib
