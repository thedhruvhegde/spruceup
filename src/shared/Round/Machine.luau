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

	Variants (wave 2)
	  A round carries `variant` (Types.RoundVariant, default "classic") and an
	  optional `overrides` table of phase durations (same keys as `phases`:
	  variant timings from data/round.json `variants.defs.<v>.phases`, plus a
	  VIP host's build time). Both are chosen at Intermission end (ctx.variant,
	  ctx.overrides), then carried unchanged through the round, and reset at the
	  next Intermission. The phase sequence is the same for every variant; a
	  tournament is three ordinary rounds tied together by the Controller.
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
	variant: string, -- Types.RoundVariant
	overrides: Overrides?,
}

export type Overrides = { [string]: number }

export type Ctx = {
	now: number,
	builderCount: number?, -- read at Intermission end (mode decision) and during build phases (abort when 0)
	roomCount: number?, -- read at Lockout end (tour length, downgrade, skip when 0)
	canStart: boolean?, -- false at Intermission end => restart Intermission (e.g. no themes)
	force: boolean?, -- advance now even if the timer has not run out
	abort: boolean?, -- end the round now and go to the next Intermission
	leaveFreeplay: boolean?, -- leave a Freeplay state (back to Intermission)
	variant: string?, -- read at Intermission end
	overrides: Overrides?, -- read at Intermission end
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

local function positive(v: any): number?
	return if type(v) == "number" and v > 0 and v == v and v < math.huge then v else nil
end

function Machine.duration(phase: RoundPhase, cfg: Config, roomCount: number?, overrides: Overrides?): number
	local base = cfg.phases
	local p: PhaseDurations = base
	if overrides ~= nil then
		local o = overrides :: Overrides
		p = {
			Intermission = positive(o.Intermission) or base.Intermission,
			Briefing = positive(o.Briefing) or base.Briefing,
			Build = positive(o.Build) or base.Build,
			Lockout = positive(o.Lockout) or base.Lockout,
			TourPerRoom = positive(o.TourPerRoom) or base.TourPerRoom,
			FinalVoteWindow = positive(o.FinalVoteWindow) or base.FinalVoteWindow,
			Results = positive(o.Results) or base.Results,
		}
	end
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
	roundNumber: number,
	variant: string?,
	overrides: Overrides?
): State
	local v = variant or prev.variant or "classic"
	local o = if variant ~= nil then overrides else prev.overrides
	return {
		phase = phase,
		mode = mode,
		roundNumber = roundNumber,
		roundId = roundIdFor(prev.idPrefix, roundNumber),
		idPrefix = prev.idPrefix,
		startedAt = now,
		endsAt = now + Machine.duration(phase, cfg, roomCount, o),
		roomCount = roomCount,
		variant = v,
		overrides = o,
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
		variant = "classic",
		overrides = nil,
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
		variant = "classic",
		overrides = nil,
	}
end

local function nextIntermission(state: State, cfg: Config, now: number): State
	return enter(state, "Intermission", "Competitive", now, cfg, 0, state.roundNumber + 1, "classic", nil)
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
			return enter(state, "Intermission", "Competitive", now, cfg, 0, state.roundNumber, "classic", nil)
		end
		return enter(
			state,
			"Briefing",
			Machine.modeFor(builders, cfg),
			now,
			cfg,
			0,
			state.roundNumber,
			ctx.variant or "classic",
			ctx.overrides
		)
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

-- Every legal (from, to) phase pair, for property tests and telemetry checks.
function Machine.isLegal(from: string, to: string): boolean
	if from == to then
		return from == "Intermission" -- restart of an empty Intermission
	end
	if to == "Intermission" then
		return true -- abort / Results end / leaving Freeplay
	end
	if from == "Briefing" then
		return to == "Build" or to == "Practice"
	end
	return Machine.TRANSITIONS[from] == to
end

return Machine
