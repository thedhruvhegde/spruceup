--!strict
--[[
	Scoring/PeerScore — brief §11.1, pure and deterministic.

	PeerScore.compute(votes, rooms, trust, cfg, opts?)
	  -> scores   { [UserId]: { score: number (0..100), count: number } }
	  ,  newTrust { [UserId]: number }   (every voter in `trust` plus this round's voters)
	  ,  flags    { [UserId]: { string } } reasons: "mutual_high" | "favoritism" | "pattern"
	  ,  extra    { voterStats, history, roundMean }

	  votes  {VoteRecord}; weight is the eligibility weight the caller set
	         (1.0 builder, cfg.peer.spectatorWeight for spectators)
	  rooms  {UserId} owners whose rooms are scored this round
	  trust  persisted per-voter trust (missing => cfg.peer.trust.initial)
	  cfg    the whole data/scoring.json table (reads cfg.peer)
	  opts   { isParty: (a, b) -> boolean, history: {[UserId]: VoterHistory}, roundId }

	Pipeline (in this order; detection needs a preliminary consensus, so the
	collusion pass runs before weights are final, but uses the same weights):
	  1. eligibility   dedupe (last vote per voter+room wins), no self votes, room must
	                   be in `rooms`, dwell >= minDwellSeconds, stars integer 1..5
	  2. normalisation norm = (1-zBlend)*raw + zBlend*(globalMean + z*globalSd), clamped 1..5;
	                   flat voters (sd ~ 0 over >= flatVoterMinVotes) get flatVoterWeight
	  3. collusion     mutual-high + low-others; favoritism and identical patterns
	                   across rounds (history); party pairs get partyMutualWeight
	  4. trimmed mean  >= trimMinVotes: drop floor(n*trimFraction) each side
	  5. shrinkage     (W*m + k*M)/(W + k) toward the round mean M
	  6. trust         EMA toward target = min + (max-min)*clamp(rho/rhoForMax, 0, 1), rho the
	                   leave-one-out Spearman agreement (rho <= 0 => min)
	                   (consensus recomputed WITHOUT the voter); flagged => target = min
]]

local Types = require("../Types")
local Stats = require("./Stats")

type VoteRecord = Types.VoteRecord
type UserId = Types.UserId

export type HistoryRound = {
	roundId: string,
	ratings: { [string]: number }, -- tostring(ownerUserId) -> raw stars
	consensus: { [string]: number }, -- tostring(ownerUserId) -> leave-one-out consensus stars
}
export type VoterHistory = { rounds: { HistoryRound } }

export type Options = {
	isParty: ((a: UserId, b: UserId) -> boolean)?,
	history: { [UserId]: VoterHistory }?,
	roundId: string?,
}

export type VoterStat = {
	votes: number, -- distinct rooms voted (after dedupe, incl. ineligible)
	eligible: number,
	dwellOk: number,
	selfVotes: number,
	starCounts: { number }, -- [1..5] counts over eligible votes
	flat: boolean,
	rho: number?, -- leave-one-out Spearman agreement this round
	effectiveWeight: number, -- mean final weight of this voter's eligible votes
	flagged: boolean,
	trust: number, -- updated trust
}

export type RoomScore = { score: number, count: number }

export type Extra = {
	voterStats: { [UserId]: VoterStat },
	history: { [UserId]: VoterHistory },
	roundMean: number, -- stars
}

type Ballot = { owner: UserId, raw: number, norm: number, base: number, w: number }

local PeerScore = {}

local function starsTo100(s: number): number
	return Stats.clamp((s - 1) / 4 * 100, 0, 100)
end
PeerScore.starsTo100 = starsTo100

local function isValidStars(s: any): boolean
	return type(s) == "number" and s == math.floor(s) and s >= 1 and s <= 5
end

function PeerScore.compute(
	votes: { VoteRecord },
	rooms: { UserId },
	trust: { [UserId]: number },
	cfg: any,
	opts: Options?
): ({ [UserId]: RoomScore }, { [UserId]: number }, { [UserId]: { string } }, Extra)
	local pc = assert(cfg and cfg.peer, "PeerScore: cfg.peer missing (pass data/scoring.json)")
	local tc = pc.trust
	local cc = pc.collusion
	local o: Options = opts or {}
	local isParty: (UserId, UserId) -> boolean = o.isParty
		or function(_a: UserId, _b: UserId): boolean
			return false
		end
	local historyIn: { [UserId]: VoterHistory } = o.history or {}
	local roundId = o.roundId or (if votes[1] then votes[1].roundId else "round")

	local roomSet: { [UserId]: boolean } = {}
	for _, r in rooms do
		roomSet[r] = true
	end

	local function trustOf(v: UserId): number
		return Stats.clamp(trust[v] or tc.initial, tc.min, tc.max)
	end

	-- 1. Eligibility + dedupe ---------------------------------------------------
	local latest: { [UserId]: { [UserId]: VoteRecord } } = {}
	for _, vote in votes do
		local per = latest[vote.voterUserId]
		if per == nil then
			per = {}
			latest[vote.voterUserId] = per
		end
		local prev = per[vote.ownerUserId]
		if prev == nil or vote.receivedAt >= prev.receivedAt then
			per[vote.ownerUserId] = vote
		end
	end

	local voterStats: { [UserId]: VoterStat } = {}
	local ballots: { [UserId]: { Ballot } } = {}
	local voterIds = Stats.sortedKeys(latest)
	for _, v in voterIds do
		local st: VoterStat = {
			votes = 0,
			eligible = 0,
			dwellOk = 0,
			selfVotes = 0,
			starCounts = { 0, 0, 0, 0, 0 },
			flat = false,
			rho = nil,
			effectiveWeight = 0,
			flagged = false,
			trust = trustOf(v),
		}
		voterStats[v] = st
		local list: { Ballot } = {}
		for _, owner in Stats.sortedKeys(latest[v]) do
			local vote = latest[v][owner]
			st.votes += 1
			local dwellOk = vote.dwellSeconds >= pc.minDwellSeconds
			if dwellOk then
				st.dwellOk += 1
			end
			if owner == v then
				st.selfVotes += 1
			elseif roomSet[owner] and dwellOk and isValidStars(vote.stars) and vote.weight > 0 then
				local base = Stats.clamp(vote.weight, 0, 1)
				table.insert(
					list,
					{ owner = owner, raw = vote.stars, norm = vote.stars, base = base, w = base }
				)
				st.eligible += 1
				st.starCounts[vote.stars] += 1
			end
		end
		if #list > 0 then
			ballots[v] = list
		end
	end
	local activeVoters = Stats.sortedKeys(ballots)

	-- 2. Per-voter normalisation + flat down-weight -----------------------------
	local flatFactor: { [UserId]: number } = {}
	-- Per-voter mean/sd and flatness first, then the global scale weighted by
	-- eligibility x flat factor x trust (flat or distrusted voters barely move it).
	local voterMu: { [UserId]: number } = {}
	local voterSd: { [UserId]: number } = {}
	for _, v in activeVoters do
		local raws = {}
		for _, b in ballots[v] do
			table.insert(raws, b.raw)
		end
		voterMu[v], voterSd[v] = Stats.mean(raws), Stats.sd(raws)
		local flat = #raws >= pc.flatVoterMinVotes and voterSd[v] <= pc.flatVoterMaxSd
		voterStats[v].flat = flat
		flatFactor[v] = if flat then pc.flatVoterWeight else 1
	end
	local gw, gs, gss = 0, 0, 0
	for _, v in activeVoters do
		for _, b in ballots[v] do
			local w = b.base * flatFactor[v] * trustOf(v)
			gw += w
			gs += w * b.raw
			gss += w * b.raw * b.raw
		end
	end
	local gMean = if gw > 1e-9 then gs / gw else 3
	local gSd =
		math.max(if gw > 1e-9 then math.sqrt(math.max(0, gss / gw - gMean * gMean)) else 0, pc.minGlobalSd)
	for _, v in activeVoters do
		local mu, sd = voterMu[v], voterSd[v]
		for _, b in ballots[v] do
			local z = if sd > 1e-9 then (b.raw - mu) / sd else 0
			b.norm = Stats.clamp((1 - pc.zBlend) * b.raw + pc.zBlend * (gMean + z * gSd), 1, 5)
		end
	end

	local partners: { [UserId]: { [UserId]: boolean } } = {}

	local function applyWeights(flagged: { [UserId]: boolean })
		for _, v in activeVoters do
			local f = flatFactor[v] * trustOf(v) * (if flagged[v] then cc.flaggedWeight else 1)
			for _, b in ballots[v] do
				local party = if isParty(v, b.owner) then cc.partyMutualWeight else 1
				-- a flagged voter's vote for a mutual-high partner is down-weighted twice
				local mutual = if flagged[v]
						and partners[v]
						and (partners[v] :: { [UserId]: boolean })[b.owner]
					then cc.flaggedWeight
					else 1
				b.w = b.base * f * party * mutual
			end
		end
	end

	-- Per-room weighted sums, so leave-one-out consensus is O(1) per ballot.
	local sumW: { [UserId]: number } = {}
	local sumWN: { [UserId]: number } = {}
	local function rebuildSums()
		table.clear(sumW)
		table.clear(sumWN)
		for _, v in activeVoters do
			for _, b in ballots[v] do
				sumW[b.owner] = (sumW[b.owner] or 0) + b.w
				sumWN[b.owner] = (sumWN[b.owner] or 0) + b.w * b.norm
			end
		end
	end
	local function looConsensus(b: Ballot): number?
		local w = (sumW[b.owner] or 0) - b.w
		if w <= 1e-9 then
			return nil
		end
		return ((sumWN[b.owner] or 0) - b.w * b.norm) / w
	end

	-- 3. Collusion detection ----------------------------------------------------
	local flags: { [UserId]: { string } } = {}
	local flaggedSet: { [UserId]: boolean } = {}
	local function flag(v: UserId, reason: string)
		local f = flags[v]
		if f == nil then
			f = {}
			flags[v] = f
		end
		if not table.find(f, reason) then
			table.insert(f, reason)
		end
		flaggedSet[v] = true
	end

	applyWeights({})
	rebuildSums()

	local rating: { [UserId]: { [UserId]: number } } = {}
	for _, v in activeVoters do
		local m = {}
		for _, b in ballots[v] do
			m[b.owner] = b.raw
		end
		rating[v] = m
	end

	-- 3a. mutual high stars + low scores for everyone else
	for _, a in activeVoters do
		for owner, s in rating[a] do
			local back = rating[owner]
			if s >= cc.mutualHighStars and back and (back[a] or 0) >= cc.mutualHighStars then
				local ps = partners[a]
				if ps == nil then
					ps = {}
					partners[a] = ps
				end
				ps[owner] = true
			end
		end
	end
	for _, a in Stats.sortedKeys(partners) do
		local ps = partners[a]
		local others, cons = {}, {}
		for _, b in ballots[a] do
			if not ps[b.owner] then
				local c = looConsensus(b)
				if c then
					table.insert(others, b.raw)
					table.insert(cons, c)
				end
			end
		end
		if #others > 0 then
			local om = Stats.mean(others)
			if om <= cc.othersMaxMean and om <= Stats.mean(cons) - cc.othersBelowConsensus then
				flag(a, "mutual_high")
			end
		end
	end

	-- Current-round LOO consensus per voter (also stored into history).
	local currentCons: { [UserId]: { [UserId]: number } } = {}
	for _, v in activeVoters do
		local m = {}
		for _, b in ballots[v] do
			local c = looConsensus(b)
			if c then
				m[b.owner] = c
			end
		end
		currentCons[v] = m
	end

	-- 3b. favoritism: the same owner over-rated, relative to the voter's own
	-- average deviation from consensus, by >= favoritismMargin in
	-- >= minRoundsForPattern rounds AND in >= favoritismMinShare of the rounds
	-- where the voter rated that owner (history + this one).
	local function bias(ratings: { [string]: number }, consensus: { [string]: number }): number
		local d, n = 0, 0
		for key, sv in ratings do
			local cv = consensus[key]
			if cv then
				d += sv - cv
				n += 1
			end
		end
		return if n > 0 then d / n else 0
	end
	for _, v in activeVoters do
		local hist = historyIn[v]
		local curRatings, curCons = {}, {}
		for owner, sv in rating[v] do
			curRatings[tostring(owner)] = sv
			curCons[tostring(owner)] = currentCons[v][owner]
		end
		local curBias = bias(curRatings, curCons)
		for owner, sv in rating[v] do
			local c = currentCons[v][owner]
			if c and sv - c - curBias >= cc.favoritismMargin then
				local key = tostring(owner)
				local hits, seen = 1, 1
				if hist then
					for _, hr in hist.rounds do
						local hs, hc = hr.ratings[key], hr.consensus[key]
						if hr.roundId ~= roundId and hs and hc then
							seen += 1
							if hs - hc - bias(hr.ratings, hr.consensus) >= cc.favoritismMargin then
								hits += 1
							end
						end
					end
				end
				if hits >= cc.minRoundsForPattern and hits / seen >= cc.favoritismMinShare then
					flag(v, "favoritism")
				end
			end
		end
	end

	-- 3c. identical patterns across rounds: two voters whose ratings correlate
	-- >= patternCorrelation over shared (round, room) pairs, far more than either
	-- agrees with consensus.
	type Obs = { [string]: { s: number, c: number } }
	local function observations(v: UserId): (Obs, { [string]: string })
		local obs: Obs = {}
		local roundOf: { [string]: string } = {}
		local hist = historyIn[v]
		if hist then
			for _, hr in hist.rounds do
				if hr.roundId ~= roundId then
					for key, s in hr.ratings do
						local k = hr.roundId .. "|" .. key
						obs[k] = { s = s, c = hr.consensus[key] or s }
						roundOf[k] = hr.roundId
					end
				end
			end
		end
		if rating[v] then
			for owner, s in rating[v] do
				local k = roundId .. "|" .. tostring(owner)
				obs[k] = { s = s, c = currentCons[v][owner] or s }
				roundOf[k] = roundId
			end
		end
		return obs, roundOf
	end
	local obsCache: { [UserId]: Obs } = {}
	local roundCache: { [UserId]: { [string]: string } } = {}
	for _, v in activeVoters do
		obsCache[v], roundCache[v] = observations(v)
	end
	for i = 1, #activeVoters do
		local a = activeVoters[i]
		for j = i + 1, #activeVoters do
			local b = activeVoters[j]
			local oa, ob = obsCache[a], obsCache[b]
			local keys = {}
			for k in oa do
				if ob[k] then
					table.insert(keys, k)
				end
			end
			if #keys >= cc.patternMinSharedVotes then
				table.sort(keys)
				local roundsSeen: { [string]: boolean } = {}
				local nRounds = 0
				local xa, xb, ca, cb = {}, {}, {}, {}
				for _, k in keys do
					local r = roundCache[a][k]
					if not roundsSeen[r] then
						roundsSeen[r] = true
						nRounds += 1
					end
					table.insert(xa, oa[k].s)
					table.insert(xb, ob[k].s)
					table.insert(ca, oa[k].c)
					table.insert(cb, ob[k].c)
				end
				if nRounds >= cc.minRoundsForPattern then
					local pair = Stats.pearson(xa, xb)
					if pair and pair >= cc.patternCorrelation then
						local ra = Stats.pearson(xa, ca) or 0
						local rb = Stats.pearson(xb, cb) or 0
						if pair - math.max(ra, rb) >= cc.patternExcessOverConsensus then
							flag(a, "pattern")
							flag(b, "pattern")
						end
					end
				end
			end
		end
	end

	-- Final weights (flags + party) -------------------------------------------
	applyWeights(flaggedSet)
	rebuildSums()

	-- 4 + 5. Trimmed weighted mean, then Bayesian shrinkage ----------------------
	local roomBallots: { [UserId]: { Ballot } } = {}
	local totalW, totalWN = 0, 0
	for _, v in activeVoters do
		for _, b in ballots[v] do
			local l = roomBallots[b.owner]
			if l == nil then
				l = {}
				roomBallots[b.owner] = l
			end
			table.insert(l, b)
			totalW += b.w
			totalWN += b.w * b.norm
		end
	end
	local roundMean = if totalW > 1e-9 then totalWN / totalW else 3

	local scores: { [UserId]: RoomScore } = {}
	for _, owner in rooms do
		local l = roomBallots[owner] or {}
		local n = #l
		local kept: { Ballot } = l
		if n >= pc.trimMinVotes then
			local sorted = table.clone(l)
			table.sort(sorted, function(x: Ballot, y: Ballot): boolean
				if x.norm == y.norm then
					return x.w < y.w
				end
				return x.norm < y.norm
			end)
			local drop = math.floor(n * pc.trimFraction)
			kept = {}
			for i = drop + 1, n - drop do
				table.insert(kept, sorted[i])
			end
		end
		local w, wn = 0, 0
		for _, b in kept do
			w += b.w
			wn += b.w * b.norm
		end
		local k = pc.shrinkagePriorK
		local s = (wn + k * roundMean) / (w + k)
		scores[owner] = { score = starsTo100(s), count = n }
	end

	-- 6. Trust update from leave-one-out Spearman --------------------------------
	local newTrust: { [UserId]: number } = {}
	for v, t in trust do
		newTrust[v] = Stats.clamp(t, tc.min, tc.max)
	end
	for _, v in activeVoters do
		local st = voterStats[v]
		local xs, ys = {}, {}
		local wsum = 0
		for _, b in ballots[v] do
			wsum += b.w
			local c = looConsensus(b)
			if c then
				table.insert(xs, b.raw)
				table.insert(ys, c)
			end
		end
		st.effectiveWeight = wsum / #ballots[v]
		local rho: number? = nil
		if #xs >= tc.minVotesForUpdate then
			if st.flat then
				rho = tc.flatVoterRho
			else
				rho = Stats.spearman(xs, ys)
			end
		end
		st.rho = rho
		local old = trustOf(v)
		local target: number? = nil
		if flaggedSet[v] then
			target = tc.min
		elseif rho then
			target = tc.min + (tc.max - tc.min) * Stats.clamp(rho / tc.rhoForMax, 0, 1)
		end
		local nt = if target then old + tc.emaAlpha * (target - old) else old
		nt = Stats.clamp(nt, tc.min, tc.max)
		newTrust[v] = nt
		st.trust = nt
		st.flagged = flaggedSet[v] == true
	end

	-- History (persisted by the caller) ---------------------------------------
	local history: { [UserId]: VoterHistory } = table.clone(historyIn)
	for _, v in activeVoters do
		local prev = historyIn[v]
		local rounds: { HistoryRound } = {}
		if prev then
			for _, hr in prev.rounds do
				if hr.roundId ~= roundId then
					table.insert(rounds, hr)
				end
			end
		end
		local ratings, consensus = {}, {}
		for owner, s in rating[v] do
			ratings[tostring(owner)] = s
			local c = currentCons[v][owner]
			if c then
				consensus[tostring(owner)] = math.floor(c * 1000 + 0.5) / 1000
			end
		end
		table.insert(rounds, { roundId = roundId, ratings = ratings, consensus = consensus })
		while #rounds > cc.historyRounds do
			table.remove(rounds, 1)
		end
		history[v] = { rounds = rounds }
	end

	return scores, newTrust, flags, { voterStats = voterStats, history = history, roundMean = roundMean }
end

return PeerScore
