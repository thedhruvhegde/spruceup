--!strict
--[[
	UI/Tutorial — the 45-second onboarding state machine (pure).

	Steps run in order (place -> recolor -> light -> rate). A step completes on
	its matching event; later events are remembered so a player who lights
	before recolouring doesn't get stuck. The whole tutorial ends at
	totalSeconds even if unfinished (it is a hint, never a gate), or on skip.
]]

export type Step = { id: string, text: string }
export type Cfg = { totalSeconds: number, steps: { Step } }
export type State = {
	index: number, -- current step (1-based); #steps + 1 when finished
	done: { [string]: boolean },
	startedAt: number,
	finished: boolean,
	outcome: ("done" | "skipped" | "timeout")?,
}

local Tutorial = {}

function Tutorial.start(now: number): State
	return { index = 1, done = {}, startedAt = now, finished = false, outcome = nil }
end

local function advance(cfg: Cfg, s: State)
	while s.index <= #cfg.steps and s.done[cfg.steps[s.index].id] do
		s.index += 1
	end
	if s.index > #cfg.steps and not s.finished then
		s.finished = true
		s.outcome = "done"
	end
end

-- Returns the new state and the list of step ids newly completed (for TutorialProgress).
function Tutorial.event(cfg: Cfg, state: State, eventId: string): (State, { string })
	local s = table.clone(state)
	s.done = table.clone(state.done)
	if s.finished then
		return s, {}
	end
	local known = false
	for _, st in cfg.steps do
		if st.id == eventId then
			known = true
		end
	end
	if not known or s.done[eventId] then
		return s, {}
	end
	s.done[eventId] = true
	local before = s.index
	advance(cfg, s)
	local newly = {}
	for i = before, math.min(s.index - 1, #cfg.steps) do
		table.insert(newly, cfg.steps[i].id)
	end
	return s, newly
end

function Tutorial.tick(cfg: Cfg, state: State, now: number): State
	if state.finished or now - state.startedAt < cfg.totalSeconds then
		return state
	end
	local s = table.clone(state)
	s.finished = true
	s.outcome = "timeout"
	return s
end

function Tutorial.skip(state: State): State
	local s = table.clone(state)
	if not s.finished then
		s.finished = true
		s.outcome = "skipped"
	end
	return s
end

function Tutorial.current(cfg: Cfg, state: State): Step?
	if state.finished then
		return nil
	end
	return cfg.steps[state.index]
end

function Tutorial.remaining(cfg: Cfg, state: State, now: number): number
	return math.max(0, cfg.totalSeconds - (now - state.startedAt))
end

-- Should the tutorial run? Only in a Practice round, only if never seen.
function Tutorial.shouldRun(phase: string, seen: boolean, alreadyRanThisSession: boolean): boolean
	return phase == "Practice" and not seen and not alreadyRanThisSession
end

return Tutorial
