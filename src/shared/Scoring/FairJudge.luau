--!strict
--[[
	Scoring/FairJudge — brief §12 Fair Judge multiplier, pure.

	FairJudge.compute(stats, cfg) -> multiplier in [1, cfg.fairJudge.maxMultiplier]
	  stats: FairJudge.Stats (PeerScore's voterStats entry satisfies it)
	  multiplier = 1 + (max - 1) * Σ component_c * weight_c, components in 0..1:
	    dwell      share of votes cast after the minimum dwell
	    scaleUse   0.5 * normalised entropy of the star distribution
	               + 0.5 * min(1, sd / scaleUseSdTarget)
	    agreement  min(1, rho / agreementTarget): plateaus, so matching the crowd
	               exactly earns nothing extra (brief: don't reward herding)
	    clean      1 unless flagged for collusion
	  A voter with no eligible votes gets exactly 1.0.

	FairJudge.explain(stats, cfg?) -> { string }  friendly tips about the
	  player's OWN judging only (never other players' votes).
	FairJudge.tier(rounds, avgMultiplier, cfg) -> (tierIndex, tierDef)
	FairJudge.components(stats, cfg) -> { dwell, scaleUse, agreement, clean }
]]

local Stats = require("./Stats")

export type Stats = {
	votes: number,
	eligible: number,
	dwellOk: number,
	starCounts: { number }, -- [1..5]
	rho: number?,
	flagged: boolean,
}

export type Components = { dwell: number, scaleUse: number, agreement: number, clean: number }

local FairJudge = {}

local function fj(cfg: any): any
	return assert(cfg and cfg.fairJudge, "FairJudge: cfg.fairJudge missing (pass data/scoring.json)")
end

function FairJudge.components(stats: Stats, cfg: any): Components
	local c = fj(cfg)
	local dwell = if stats.votes > 0 then stats.dwellOk / stats.votes else 0
	local n = 0
	for i = 1, 5 do
		n += stats.starCounts[i] or 0
	end
	local scaleUse = 0
	if n >= c.minVotesForScale then
		local h, sum, sumSq = 0, 0, 0
		for i = 1, 5 do
			local k = stats.starCounts[i] or 0
			if k > 0 then
				local p = k / n
				h -= p * math.log(p)
			end
			sum += i * k
			sumSq += i * i * k
		end
		local hMax = math.log(math.min(5, n))
		local ent = if hMax > 0 then h / hMax else 0
		local mean = sum / n
		local sd = math.sqrt(math.max(0, sumSq / n - mean * mean))
		scaleUse = 0.5 * ent + 0.5 * math.min(1, sd / c.scaleUseSdTarget)
	end
	local agreement = if stats.rho then Stats.clamp((stats.rho :: number) / c.agreementTarget, 0, 1) else 0.5
	if stats.eligible == 0 then
		agreement = 0
	end
	return {
		dwell = dwell,
		scaleUse = scaleUse,
		agreement = agreement,
		clean = if stats.flagged then 0 else 1,
	}
end

function FairJudge.compute(stats: Stats, cfg: any): number
	local c = fj(cfg)
	if stats.eligible <= 0 then
		return 1
	end
	local comp = FairJudge.components(stats, cfg)
	local w = c.components
	local s = comp.dwell * w.dwell
		+ comp.scaleUse * w.scaleUse
		+ comp.agreement * w.agreement
		+ comp.clean * w.clean
	local wsum = w.dwell + w.scaleUse + w.agreement + w.clean
	if wsum > 0 then
		s /= wsum
	end
	return Stats.clamp(1 + (c.maxMultiplier - 1) * s, 1, c.maxMultiplier)
end

function FairJudge.explain(stats: Stats, cfg: any): { string }
	local comp = FairJudge.components(stats, cfg)
	local tips = {}
	if stats.votes == 0 then
		table.insert(tips, "Rate the rooms during the tour to earn Judge rewards!")
		return tips
	end
	if comp.dwell < 0.9 then
		table.insert(tips, "Take a few seconds to look around each room before you rate it.")
	end
	if comp.scaleUse < 0.5 then
		table.insert(tips, "Use the whole star range: save 5 stars for the rooms that really wow you.")
	end
	if comp.agreement < 0.6 and stats.rho ~= nil then
		table.insert(tips, "Rate the room, not the builder: think about how well it fits the theme.")
	end
	if stats.flagged then
		table.insert(tips, "Some of your votes looked coordinated, so they counted for less this round.")
	end
	if #tips == 0 then
		table.insert(tips, "Great judging! Keep rating thoughtfully to climb the Fair Judge tiers.")
	end
	return tips
end

function FairJudge.tier(rounds: number, avgMultiplier: number, cfg: any): (number, any)
	local tiers = fj(cfg).tiers
	local best, def = 1, tiers[1]
	for i, t in tiers do
		if rounds >= t.minRounds and avgMultiplier >= t.minAvgMultiplier then
			best, def = i, t
		end
	end
	return best, def
end

-- Judge XP / coins for one round (0 when the player cast no eligible votes).
function FairJudge.reward(stats: Stats, cfg: any): (number, number, number)
	local c = fj(cfg)
	local m = FairJudge.compute(stats, cfg)
	if stats.eligible <= 0 then
		return m, 0, 0
	end
	return m, math.floor(c.baseJudgeXp * m + 0.5), math.floor(c.baseJudgeCoins * m + 0.5)
end

return FairJudge
