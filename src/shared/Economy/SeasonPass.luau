--!strict
--[[
	Economy/SeasonPass — free + paid reward tracks (pure).

	Season XP accrues from normal play (same XP as levels). Every
	`xpPerTier` XP unlocks one tier. Each tier has a free reward, which every
	player can claim, and a paid reward, which needs the season pass game
	pass (cosmetic coins/flair only; nothing affects scoring).

	A new seasonId resets progress and claims (rewards already granted stay).
	Claim keys are tostring(tier) so the state stays DataStore-safe.

	API
	  SeasonPass.sync(state, cfg)                  reset on season change
	  SeasonPass.addXp(state, cfg, amount)
	  SeasonPass.tier(state, cfg) -> number
	  SeasonPass.claimable(state, cfg, hasPaid) -> { {tier, track} }
	  SeasonPass.claim(state, cfg, tier, track, hasPaid) -> (Reward?, err?)
]]
local Schema = require("../Data/Schema")

export type Reward = { coins: number?, flair: string? }
export type TierDef = { tier: number, free: Reward, paid: Reward }
export type Cfg = { seasonId: string, xpPerTier: number, passKey: string, tiers: { TierDef } }
export type Track = "free" | "paid"

local SeasonPass = {}

function SeasonPass.sync(state: Schema.SeasonPassState, cfg: Cfg): boolean
	if state.seasonId ~= cfg.seasonId then
		state.seasonId = cfg.seasonId
		state.xp = 0
		state.claimedFree = {}
		state.claimedPaid = {}
		return true
	end
	return false
end

function SeasonPass.addXp(state: Schema.SeasonPassState, cfg: Cfg, amount: number)
	SeasonPass.sync(state, cfg)
	if type(amount) == "number" and amount > 0 and amount == amount then
		state.xp += math.floor(amount)
	end
end

function SeasonPass.tier(state: Schema.SeasonPassState, cfg: Cfg): number
	if state.seasonId ~= cfg.seasonId then
		return 0
	end
	return math.min(#cfg.tiers, math.floor(state.xp / cfg.xpPerTier))
end

local function def(cfg: Cfg, tier: number): TierDef?
	for _, t in cfg.tiers do
		if t.tier == tier then
			return t
		end
	end
	return nil
end

function SeasonPass.claimable(
	state: Schema.SeasonPassState,
	cfg: Cfg,
	hasPaid: boolean
): { { tier: number, track: Track } }
	local out: { { tier: number, track: Track } } = {}
	local reached = SeasonPass.tier(state, cfg)
	for _, t in cfg.tiers do
		if t.tier <= reached then
			if not state.claimedFree[tostring(t.tier)] then
				table.insert(out, { tier = t.tier, track = "free" :: Track })
			end
			if hasPaid and not state.claimedPaid[tostring(t.tier)] then
				table.insert(out, { tier = t.tier, track = "paid" :: Track })
			end
		end
	end
	return out
end

function SeasonPass.claim(
	state: Schema.SeasonPassState,
	cfg: Cfg,
	tier: number,
	track: Track,
	hasPaid: boolean
): (Reward?, string?)
	SeasonPass.sync(state, cfg)
	local t = def(cfg, tier)
	if t == nil then
		return nil, "unknown_tier"
	end
	if tier > SeasonPass.tier(state, cfg) then
		return nil, "not_reached"
	end
	if track == "paid" and not hasPaid then
		return nil, "needs_pass"
	end
	local claimed = if track == "paid" then state.claimedPaid else state.claimedFree
	local k = tostring(tier)
	if claimed[k] then
		return nil, "already_claimed"
	end
	claimed[k] = true
	return if track == "paid" then t.paid else t.free, nil
end

function SeasonPass.claimKey(cfg: Cfg, tier: number, track: Track): string
	return `season:{cfg.seasonId}:{tier}:{track}`
end

return SeasonPass
