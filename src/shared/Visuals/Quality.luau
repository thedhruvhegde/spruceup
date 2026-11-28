--!strict
--[[
	Visuals/Quality — picks a visual quality tier ("low" | "medium" | "high")
	and adapts it to the measured frame rate (pure). Config: visuals.quality
	and visuals.tiers.

	  Quality.select(hints, cfg) -> tier
	      hints = { savedQuality: number?   UserGameSettings.SavedQualityLevel
	                                        (0 = Automatic, 1..10 = manual),
	                isTouch: boolean?, isGamepad: boolean?,
	                override: string? }      e.g. a dev / settings override
	  Quality.step(state, fps, now, cfg) -> (tier, changed)
	      state = { tier, lastChange }        mutated in place. Steps DOWN one
	      tier when fps < fps.downBelow, UP one tier when fps > fps.upAbove,
	      never above state.ceiling, and never more often than cooldownSeconds.
	  Quality.tierCfg(cfg, tier) -> table     the visuals.tiers entry (fallback: low)
	  Quality.clamp(tier, ceiling) -> tier
]]

local Quality = {}

Quality.ORDER = { "low", "medium", "high" }

local function rank(tier: string?): number
	return table.find(Quality.ORDER, tier or "") or 1
end

function Quality.clamp(tier: string, ceiling: string?): string
	if ceiling == nil then
		return Quality.ORDER[rank(tier)]
	end
	return Quality.ORDER[math.min(rank(tier), rank(ceiling))]
end

function Quality.select(hints: any, cfg: any): string
	local q = cfg.quality or {}
	if type(hints.override) == "string" and table.find(Quality.ORDER, hints.override) then
		return hints.override
	end
	local saved = hints.savedQuality
	if type(saved) == "number" and saved >= 1 then
		if saved <= (q.lowMax or 3) then
			return "low"
		elseif saved <= (q.mediumMax or 6) then
			return "medium"
		end
		return "high"
	end
	local auto = q.auto or {}
	if hints.isTouch then
		return auto.touch or "medium"
	elseif hints.isGamepad then
		return auto.gamepad or "high"
	end
	return auto.desktop or "high"
end

export type StepState = { tier: string, lastChange: number, ceiling: string? }

function Quality.step(state: StepState, fps: number, now: number, cfg: any): (string, boolean)
	local f = (cfg.quality and cfg.quality.fps) or {}
	if now - state.lastChange < (f.cooldownSeconds or 20) then
		return state.tier, false
	end
	local r = rank(state.tier)
	local nextRank = r
	if fps < (f.downBelow or 26) then
		nextRank = math.max(1, r - 1)
	elseif fps > (f.upAbove or 55) then
		nextRank = math.min(rank(state.ceiling or "high"), r + 1)
	end
	if nextRank == r then
		return state.tier, false
	end
	state.tier = Quality.ORDER[nextRank]
	state.lastChange = now
	return state.tier, true
end

function Quality.tierCfg(cfg: any, tier: string): any
	local t = cfg.tiers or {}
	return t[tier] or t.low or {}
end

return Quality
