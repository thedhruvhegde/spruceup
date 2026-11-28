--!strict
--[[
	Round/Machine — the round phase state machine as a pure transition table.

	  Intermission → Briefing → Build|Practice → Lockout → Tour → Results → Intermission

	Modes
	  Competitive  normal scored round.
	  Practice     fewer than `minBuildersCompetitive` builders. The build phase
	               is named "Practice" (Definitions' build/preview remotes allow
	               it); Tour and Results still run but nothing is scored or
	               rewarded. A Competitive round whose surviving room count at
	               Lockout end drops below the minimum is downgraded to Practice.
	  Freeplay     no prompt, no timer: phase "Freeplay", endsAt = math.huge, and
	               `next` never leaves it unless ctx.leaveFreeplay is set.

	API
	  Machine.TRANSITIONS                      phase -> default next phase
	  Machine.initial(cfg, now, idPrefix)      -> State (Intermission, round 1)
	  Machine.freeplay(now, roundId)           -> State
	  Machine.duration(phase, cfg, roomCount)  -> seconds
	  Machine.modeFor(builderCount, cfg)       -> RoundMode
	  Machine.next(state, ctx)                 -> State (same table if nothing changes)
	  Machine.toPhaseInfo(state)               -> PhaseInfo (endsAt = 0 means "no timer")

	`cfg` is data/round.json (only `phases` and `minBuildersCompetitive` are read).
]]

local Types = require("../Types")

type RoundPhase = Types.RoundPhase
type RoundMode = Types.RoundMode
type PhaseInfo = Types.PhaseInfo

export type PhaseDurations = {
	Intermission: number,
	Briefing: number,
	Build: number,
	Lockout: number,
	TourPerRoom: number,
	FinalVoteWindow: number,
	Results: number,
}

export type Config = {
	phases: PhaseDurations,
	minBuildersCompetitive: number,
}

export type State = {
	phase: RoundPhase,
	mode: RoundMode,
	roundNumber: number,
	roundId: string,
	idPrefix: string,
	startedAt: number,
	endsAt: number,
	roomCount: number, -- rooms in this round's tour (set when the Tour starts)
}

export type Ctx = {
	now: number,
	builderCount: number?, -- read at Intermission end (mode decision) and during build phases (abort when 0)
	roomCount: number?, -- read at Lockout end (tour length, downgrade, skip when 0)
	canStart: boolean?, -- false at Intermission end => restart Intermission (e.g. no themes)
	force: boolean?, -- advance now even if the timer has not run out
	abort: boolean?, -- end the round now and go to the next Intermission
	leaveFreeplay: boolean?, -- leave a Freeplay state (back to Intermission)
}

local Machine = {}

Machine.TRANSITIONS = {
	Intermission = "Briefing",
	Briefing = "Build", -- or "Practice"
	Build = "Lockout",
	Practice = "Lockout",
	Lockout = "Tour",
	Tour = "Results",
	Results = "Intermission",
} :: { [string]: RoundPhase }

function Machine.modeFor(builderCount: number, cfg: Config): RoundMode
	return if builderCount >= cfg.minBuildersCompetitive then "Competitive" else "Practice"
end

function Machine.duration(phase: RoundPhase, cfg: Config, roomCount: number?): number
	local p = cfg.phases
	if phase == "Intermission" then
		return p.Intermission
	elseif phase == "Briefing" then
		return p.Briefing
	elseif phase == "Build" or phase == "Practice" then
		return p.Build
	elseif phase == "Lockout" then
		return p.Lockout
	elseif phase == "Tour" then
		return (roomCount or 0) * p.TourPerRoom + p.FinalVoteWindow
	elseif phase == "Results" then
		return p.Results
	end
	return math.huge -- Freeplay
end

local function roundIdFor(prefix: string, n: number): string
	return prefix .. "r" .. tostring(n)
end

local function enter(
	prev: State,
	phase: RoundPhase,
	mode: RoundMode,
	now: number,
	cfg: Config,
	roomCount: number,
	roundNumber: number
): State
	return {
		phase = phase,
		mode = mode,
		roundNumber = roundNumber,
		roundId = roundIdFor(prev.idPrefix, roundNumber),
		idPrefix = prev.idPrefix,
		startedAt = now,
		endsAt = now + Machine.duration(phase, cfg, roomCount),
		roomCount = roomCount,
	}
end

function Machine.initial(cfg: Config, now: number, idPrefix: string?): State
	local prefix = idPrefix or ""
	return {
		phase = "Intermission",
		mode = "Competitive",
		roundNumber = 1,
		roundId = roundIdFor(prefix, 1),
		idPrefix = prefix,
		startedAt = now,
		endsAt = now + cfg.phases.Intermission,
		roomCount = 0,
	}
end

function Machine.freeplay(now: number, roundId: string): State
	return {
		phase = "Freeplay",
		mode = "Freeplay",
		roundNumber = 0,
		roundId = roundId,
		idPrefix = "",
		startedAt = now,
		endsAt = math.huge,
		roomCount = 0,
	}
end

local function nextIntermission(state: State, cfg: Config, now: number): State
	return enter(state, "Intermission", "Competitive", now, cfg, 0, state.roundNumber + 1)
end

function Machine.next(state: State, ctx: Ctx, cfg: Config): State
	local now = ctx.now
	if state.phase == "Freeplay" then
		if ctx.leaveFreeplay then
			return Machine.initial(cfg, now, state.idPrefix)
		end
		return state
	end

	local building = state.phase == "Briefing" or state.phase == "Build" or state.phase == "Practice"
	if ctx.abort or (building and ctx.builderCount == 0) then
		return nextIntermission(state, cfg, now)
	end

	if now < state.endsAt and not ctx.force then
		return state
	end

	local phase = state.phase
	if phase == "Intermission" then
		local builders = ctx.builderCount or 0
		if builders <= 0 or ctx.canStart == false then
			-- Nobody to play with (or no themes): run another Intermission, same round.
			return enter(state, "Intermission", "Competitive", now, cfg, 0, state.roundNumber)
		end
		return enter(state, "Briefing", Machine.modeFor(builders, cfg), now, cfg, 0, state.roundNumber)
	elseif phase == "Briefing" then
		local buildPhase: RoundPhase = if state.mode == "Practice" then "Practice" else "Build"
		return enter(state, buildPhase, state.mode, now, cfg, 0, state.roundNumber)
	elseif phase == "Build" or phase == "Practice" then
		return enter(state, "Lockout", state.mode, now, cfg, 0, state.roundNumber)
	elseif phase == "Lockout" then
		local rooms = ctx.roomCount or 0
		if rooms <= 0 then
			return nextIntermission(state, cfg, now)
		end
		local mode = state.mode
		if mode == "Competitive" and rooms < cfg.minBuildersCompetitive then
			mode = "Practice"
		end
		return enter(state, "Tour", mode, now, cfg, rooms, state.roundNumber)
	elseif phase == "Tour" then
		return enter(state, "Results", state.mode, now, cfg, state.roomCount, state.roundNumber)
	else -- Results
		return nextIntermission(state, cfg, now)
	end
end

function Machine.isBuildPhase(phase: string): boolean
	return phase == "Build" or phase == "Practice" or phase == "Freeplay"
end

function Machine.toPhaseInfo(state: State): PhaseInfo
	return {
		roundId = state.roundId,
		phase = state.phase,
		mode = state.mode,
		startedAt = state.startedAt,
		endsAt = if state.endsAt == math.huge then 0 else state.endsAt,
	}
end

return Machine
