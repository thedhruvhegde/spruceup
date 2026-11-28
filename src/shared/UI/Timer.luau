--!strict
--[[
	UI/Timer — phase countdown math (pure). `now` is workspace:GetServerTimeNow()
	on the client; PhaseInfo.startedAt/endsAt are in the same clock.
]]

export type TimerCfg = { ringDots: number, warnSeconds: number, urgentSeconds: number }
export type Urgency = "calm" | "warn" | "urgent" | "done"

local Timer = {}

function Timer.remaining(endsAt: number, now: number): number
	return math.max(0, endsAt - now)
end

-- Fraction of the phase still remaining, 1 -> 0.
function Timer.fractionLeft(startedAt: number, endsAt: number, now: number): number
	local total = endsAt - startedAt
	if total <= 0 then
		return 0
	end
	return math.clamp((endsAt - now) / total, 0, 1)
end

function Timer.urgency(cfg: TimerCfg, remaining: number): Urgency
	if remaining <= 0 then
		return "done"
	elseif remaining <= cfg.urgentSeconds then
		return "urgent"
	elseif remaining <= cfg.warnSeconds then
		return "warn"
	end
	return "calm"
end

-- Number of lit dots on the ring (rounded up so a sliver of time still shows one).
function Timer.litDots(fraction: number, dots: number): number
	if fraction <= 0 then
		return 0
	end
	return math.clamp(math.ceil(fraction * dots), 0, dots)
end

-- Whole-second ticks for the last-N-seconds audio cue. Returns the integer
-- second to tick for, or nil if no new tick is due since lastTick.
function Timer.tickDue(remaining: number, urgentSeconds: number, lastTick: number?): number?
	if remaining <= 0 or remaining > urgentSeconds then
		return nil
	end
	local sec = math.ceil(remaining)
	if lastTick == nil or sec < lastTick then
		return sec
	end
	return nil
end

-- Phases with no timer (Freeplay) or a non-positive window show none.
function Timer.hasTimer(phase: string, startedAt: number, endsAt: number): boolean
	return phase ~= "Freeplay" and endsAt > startedAt
end

return Timer
