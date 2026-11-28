--!strict
--[[
	Economy/Judge — Fair Judge stats and tiers kept on the profile (pure).

	Tiers come from data/scoring.json fairJudge.tiers (the single source):
	  { id, minRounds, minAvgMultiplier, reward? }
	Tier number = position - 1, so the first entry ("juror", 0 rounds) is
	tier 0 and the ItemDef unlock rule { type = "judge_tier", tier = n } means
	"reached the n-th tier after juror". Tiers need a minimum number of rounds
	AND a minimum average multiplier, so they reward consistent, thoughtful
	judging rather than volume. Tiers never go down (gentle); a flagged round
	counts as x1 toward the average.

	Judge.record(stats, multiplier, opts, cfg) -> TierReached?
	Judge.pushScoringHistory(stats, entry, max) -> boolean
	  Bounded (scoring.json peer.collusion.historyRounds), sanitised
	  per-round record Scoring uses for cross-round identical-pattern
	  detection. Server-only; never sent to clients.
]]
local Schema = require("../Data/Schema")

export type TierDef = { id: string, minRounds: number, minAvgMultiplier: number, reward: string? }
export type Cfg = { tiers: { TierDef }, patternHistory: number }
export type TierReached = { tier: number, id: string, reward: string? }

local Judge = {}

local MAX_VOTES = 24

function Judge.average(stats: Schema.FairJudgeStats): number
	if stats.rounds <= 0 then
		return 0
	end
	return stats.multiplierSum / stats.rounds
end

-- Highest tier number the stats qualify for (0 = first tier / none).
function Judge.tierFor(stats: Schema.FairJudgeStats, tiers: { TierDef }): number
	local avg = Judge.average(stats)
	local best = 0
	for i, t in tiers do
		if stats.rounds >= t.minRounds and avg >= t.minAvgMultiplier then
			best = math.max(best, i - 1)
		end
	end
	return best
end

function Judge.record(
	stats: Schema.FairJudgeStats,
	multiplier: number,
	opts: { trust: number?, flagged: boolean?, pattern: { number }? },
	cfg: Cfg
): TierReached?
	local m = if type(multiplier) == "number" and multiplier == multiplier then multiplier else 1
	stats.rounds += 1
	stats.multiplierSum += if opts.flagged then 1 else m
	stats.last = m
	stats.best = math.max(stats.best, m)
	if opts.flagged then
		stats.flags += 1
	end
	if type(opts.trust) == "number" and opts.trust == opts.trust then
		stats.trust = math.clamp(opts.trust, 0, 2)
	end
	if opts.pattern then
		local p: { number } = {}
		for i, s in opts.pattern do
			if i > MAX_VOTES then
				break
			end
			p[i] = math.clamp(math.floor(s), 0, 5)
		end
		Schema.pushBounded(stats.patterns, p, cfg.patternHistory, false)
	end
	local tier = Judge.tierFor(stats, cfg.tiers)
	if tier > stats.tier then
		stats.tier = tier
		local def = cfg.tiers[tier + 1]
		return { tier = tier, id = def.id, reward = def.reward }
	end
	return nil
end

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function keyOf(v: any): string?
	if type(v) == "string" and #v > 0 and #v <= 32 then
		return v
	elseif finite(v) then
		return tostring(v)
	end
	return nil
end

local function cleanMap(raw: any, lo: number, hi: number, integer: boolean): { [string]: number }
	local out: { [string]: number } = {}
	if type(raw) ~= "table" then
		return out
	end
	local n = 0
	for k, v in raw do
		local key = keyOf(k)
		if key and finite(v) then
			n += 1
			if n > MAX_VOTES then
				break
			end
			local x = math.clamp(v, lo, hi)
			out[key] = if integer then math.floor(x + 0.5) else x
		end
	end
	return out
end

-- entry: { roundId: string, ratings: { [ownerId]: stars }, consensus: { [ownerId]: number } }
-- Keeps the newest `max` rounds, oldest first (append order). One entry per
-- roundId (a replay replaces nothing and returns false).
function Judge.pushScoringHistory(stats: Schema.FairJudgeStats, entry: any, max: number): boolean
	if type(entry) ~= "table" or type(entry.roundId) ~= "string" or #entry.roundId == 0 then
		return false
	end
	local roundId = string.sub(entry.roundId, 1, 64)
	for _, e in stats.scoringHistory do
		if e.roundId == roundId then
			return false
		end
	end
	local ratings = cleanMap(entry.ratings, 1, 5, true)
	if next(ratings) == nil then
		return false
	end
	table.insert(stats.scoringHistory, {
		roundId = roundId,
		ratings = ratings,
		consensus = cleanMap(entry.consensus, -1e6, 1e6, false),
	})
	while #stats.scoringHistory > math.max(1, max) do
		table.remove(stats.scoringHistory, 1)
	end
	return true
end

return Judge
