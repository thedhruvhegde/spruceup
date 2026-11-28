--!strict
--[[
	Economy/Rewards — round rewards from a RoundResult (pure).

	Rewards.compute(result, econ, fairJudge) -> { [UserId]: RoundGrant }

	  builders (every RoundEntry): participation coins + placement coins by rank
	                               (economy.placementCoins[rank], 0 past the list)
	                               + xpPerRound + xpPlacementBonus[rank]
	  voters (result.voterRewards): judge coins/XP = base * Fair Judge multiplier,
	                               multiplier clamped to [1, maxMultiplier];
	                               flagged voters get the base (x1) only.
	  Practice / Freeplay rounds  -> no rewards (unless practiceRoundRewards).

	The client never supplies any of these numbers. The VoterReward coins/xp
	fields from Scoring are ignored; only the multiplier is used, so the
	economy owns the amounts (data/economy.json, scoring.json fairJudge).
	Per-round totals are capped by maxRoundCoins / maxRoundXp.
]]
local Types = require("../Types")

export type EconomyCfg = {
	placementCoins: { number },
	participationCoins: number,
	xpPerRound: number,
	xpPlacementBonus: { number },
	practiceRoundRewards: boolean?,
	maxRoundCoins: number?,
	maxRoundXp: number?,
}

export type FairJudgeCfg = { maxMultiplier: number, baseJudgeXp: number, baseJudgeCoins: number }

export type RoundGrant = {
	userId: number,
	key: string, -- idempotency key
	coins: number,
	xp: number,
	placementCoins: number,
	participationCoins: number,
	judgeCoins: number,
	judgeXp: number,
	multiplier: number,
	rank: number?,
	built: boolean,
	judged: boolean,
}

local Rewards = {}

local function finite(v: any, default: number): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return default
	end
	return v
end

function Rewards.key(roundId: string): string
	return "round:" .. roundId
end

local function blank(userId: number, roundId: string): RoundGrant
	return {
		userId = userId,
		key = Rewards.key(roundId),
		coins = 0,
		xp = 0,
		placementCoins = 0,
		participationCoins = 0,
		judgeCoins = 0,
		judgeXp = 0,
		multiplier = 1,
		rank = nil,
		built = false,
		judged = false,
	}
end

function Rewards.compute(
	result: Types.RoundResult,
	econ: EconomyCfg,
	fj: FairJudgeCfg
): { [number]: RoundGrant }
	local out: { [number]: RoundGrant } = {}
	if
		result.mode ~= "Competitive" and not (result.mode == "Practice" and econ.practiceRoundRewards == true)
	then
		return out
	end
	local flagged: { [number]: boolean } = {}
	for _, id in result.flaggedVoters or {} do
		flagged[id] = true
	end

	for _, e in result.entries do
		local g = out[e.ownerUserId] or blank(e.ownerUserId, result.roundId)
		local rank = math.floor(finite(e.rank, 0))
		g.rank = rank
		g.built = true
		g.participationCoins = econ.participationCoins
		g.placementCoins = if rank >= 1 then econ.placementCoins[rank] or 0 else 0
		g.xp += econ.xpPerRound + (if rank >= 1 then econ.xpPlacementBonus[rank] or 0 else 0)
		out[e.ownerUserId] = g
	end

	for _, v in result.voterRewards do
		local g = out[v.userId] or blank(v.userId, result.roundId)
		local m = math.clamp(finite(v.fairJudgeMultiplier, 1), 1, fj.maxMultiplier)
		if flagged[v.userId] then
			m = 1
		end
		g.multiplier = m
		g.judged = true
		g.judgeCoins = math.floor(fj.baseJudgeCoins * m + 0.5)
		g.judgeXp = math.floor(fj.baseJudgeXp * m + 0.5)
		g.xp += g.judgeXp
		out[v.userId] = g
	end

	for _, g in out do
		g.coins = g.participationCoins + g.placementCoins + g.judgeCoins
		if econ.maxRoundCoins then
			g.coins = math.min(g.coins, econ.maxRoundCoins)
		end
		if econ.maxRoundXp then
			g.xp = math.min(g.xp, econ.maxRoundXp)
		end
	end
	return out
end

return Rewards
