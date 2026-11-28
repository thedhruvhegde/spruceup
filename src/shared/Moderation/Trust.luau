--!strict
--[[
	Trust — pure author/reporter trust scoring (brief §16).

	Trust.score(input, cfg) -> number in [0, 1]
	Trust.tier(score, cfg)  -> integer tier 0..#cfg.tierThresholds
	Trust.compute(input, cfg) -> (tier, score)

	Inputs are server-derived only (account age from Player.AccountAge,
	upheld reports from moderation records, Fair Judge collusion flags from
	Scoring, session anomaly flags from Telemetry). A low tier blurs that
	author's wall canvases for other viewers until tapped; it never affects
	scoring or rewards.
]]

export type Input = {
	accountAgeDays: number,
	upheldReports: number?,
	fairJudgeFlags: number?,
	anomalyFlags: number?,
}

export type Config = {
	baseline: number,
	accountAgeFullDays: number,
	accountAgeWeight: number,
	cleanHistoryBonus: number,
	upheldReportPenalty: number,
	fairJudgeFlagPenalty: number,
	anomalyFlagPenalty: number,
	tierThresholds: { number },
}

local Trust = {}

local function count(v: number?): number
	if type(v) ~= "number" or v ~= v or v < 0 then
		return 0
	end
	return math.min(v, 1000)
end

local function clamp01(x: number): number
	if x ~= x then
		return 0
	end
	return math.clamp(x, 0, 1)
end

function Trust.score(input: Input, cfg: Config): number
	local age = input.accountAgeDays
	if type(age) ~= "number" or age ~= age or age < 0 then
		age = 0
	end
	local ageFrac = math.min(age / math.max(cfg.accountAgeFullDays, 1), 1)
	local upheld = count(input.upheldReports)
	local judge = count(input.fairJudgeFlags)
	local anomalies = count(input.anomalyFlags)
	local s = cfg.baseline + ageFrac * cfg.accountAgeWeight
	if upheld == 0 and judge == 0 and anomalies == 0 then
		s += cfg.cleanHistoryBonus * ageFrac
	end
	s -= upheld * cfg.upheldReportPenalty
	s -= judge * cfg.fairJudgeFlagPenalty
	s -= anomalies * cfg.anomalyFlagPenalty
	return clamp01(s)
end

function Trust.tier(score: number, cfg: Config): number
	local t = 0
	for i, threshold in cfg.tierThresholds do
		if score >= threshold then
			t = i
		end
	end
	return t
end

function Trust.compute(input: Input, cfg: Config): (number, number)
	local s = Trust.score(input, cfg)
	return Trust.tier(s, cfg), s
end

return Trust
