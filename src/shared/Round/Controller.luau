--!strict
--[[
	Round/Controller — the whole round loop as pure logic with injected hooks.

	The Roblox Round service is a thin shell around this: it supplies the clock,
	the RNGs, the data tables and a `hooks` table that forwards to Room, Scoring,
	Economy, Telemetry and Net. Every hook is optional and every call is
	pcall-guarded here, so a missing or crashing service never stops the loop.
	The same code runs under Lune in tests/integration/round with fake hooks.

	local c = Controller.new(deps)
	c:tick(now)                         advance the Machine; run phase side effects
	c:join(participant, now) -> Role    late joiners spectate
	c:leave(participant, now)           applies the 40% completeness rule
	c:voteTheme(participant, choice) -> boolean
	c:setMode(participant, "Freeplay" | "Competitive", now) -> OpResult
	c:getPhase(userId?) -> RoundPhase   per-player ("Freeplay" for freeplayers)
	c:getPhaseInfo(userId?) -> PlayerPhaseInfo   PhaseInfo + role (when userId given)
	c:getContext() -> RoundContext
	c:resolveToken(voterUserId, token) -> ResolvedToken?
	c:stateFor(userId) -> Resync        everything a (re)joining client needs
	c.PhaseChanged:fire(info: PhaseInfo, previous: PhaseInfo)
	c.RoundEnded:fire(result: RoundResult)

	A participant is an opaque handle (a Player in Roblox, a table for bots and
	tests); deps.userIdOf maps it to its UserId.
]]

local Machine = require("./Machine")
local Roster = require("./Roster")
local Rng = require("./Rng")
local Schedule = require("./Schedule")
local ThemePicker = require("./ThemePicker")
local Signal = require("../Signal")
local Types = require("../Types")

type ThemeDef = Types.ThemeDef
type RoundResult = Types.RoundResult
type PhaseInfo = Types.PhaseInfo
type RoundPhase = Types.RoundPhase
type RoundMode = Types.RoundMode

export type Participant = any

export type RoundConfig = Machine.Config & ThemePicker.SizeConfig & {
	maxBuilders: number,
	themeChoicesOffered: number,
	leaveKeepsRoomIfCompleteness: number,
	themeRecentWindow: number?,
	tokenLength: number?,
	freeplay: { templateId: string, size: string }?,
}

export type RoundContext = {
	roundId: string,
	phase: RoundPhase,
	mode: RoundMode,
	theme: ThemeDef?,
	templateId: string?,
	size: string?,
	builders: { Participant }, -- present builders
	spectators: { Participant },
	roomOwners: { number }, -- rooms in the round, including kept rooms of leavers
	tourStartsAt: number?,
	tourEndsAt: number?,
}

export type ResolvedToken = {
	ownerUserId: number,
	startsAt: number,
	endsAt: number,
	voteClosesAt: number,
	isOwn: boolean,
}

export type Hooks = {
	createRooms: ((builders: { Participant }, templateId: string, size: string, mode: RoundMode) -> ())?,
	lockAll: (() -> ())?,
	clearAll: ((keepUserIds: { number }) -> ())?,
	hasRoom: ((userId: number) -> boolean)?,
	dropRoom: ((userId: number) -> ())?,
	completeness: ((userId: number) -> number)?,
	snapshot: ((ownerUserId: number, viewer: Participant) -> any)?,
	resultsSnapshot: ((ownerUserId: number, viewer: Participant) -> any)?, -- drawings included
	createFreeplayRoom: ((p: Participant, templateId: string, size: string) -> ())?,
	beginRound: ((ctx: RoundContext) -> ())?,
	computeResults: ((ctx: RoundContext) -> RoundResult?)?,
	grantRewards: ((result: RoundResult, ctx: RoundContext) -> ())?,
	log: ((event: string, fields: { [string]: any }) -> ())?,
	send: ((p: Participant, remote: string, payload: any) -> ())?,
	warn: ((msg: string) -> ())?,
}

export type Deps = {
	cfg: RoundConfig,
	themes: { [string]: ThemeDef },
	templates: { [string]: any },
	rng: Rng.Rng,
	tokenRng: Rng.Rng?,
	idPrefix: string?,
	today: () -> string,
	userIdOf: (p: Participant) -> number,
	hooks: Hooks,
	now: number,
}

export type PlayerRole = "builder" | "spectator" | "freeplay"

-- PhaseInfo as sent to one player: adds that player's role.
export type PlayerPhaseInfo = PhaseInfo & { role: PlayerRole? }

-- Results as sent to one player: no flagged voters, own reward only, plus
-- highlight snapshots (winner first, then runner-up).
export type PublicResult = RoundResult & { highlights: { Types.RoomSnapshot } }

export type Resync = {
	phase: PlayerPhaseInfo,
	role: string?,
	themeChoices: { Types.ThemeChoice }?,
	briefing: Types.BriefingPayload?,
	tour: { any }?,
}

local Controller = {}
Controller.__index = Controller

type Fields = {
	deps: Deps,
	cfg: RoundConfig,
	hooks: Hooks,
	state: Machine.State,
	roster: Roster.Roster,
	participants: { [number]: Participant },
	freeplay: { [number]: Machine.State },
	ballot: ThemePicker.Ballot,
	choices: { ThemeDef },
	theme: ThemeDef?,
	templateId: string?,
	size: string?,
	recent: { string },
	lastTemplate: string?,
	briefing: Types.BriefingPayload?,
	tokenIndex: { [number]: { [string]: Schedule.Slot } },
	tourPayloads: { [number]: { any } },
	tourStartsAt: number?,
	tourEndsAt: number?,
	lastResult: RoundResult?,
	PhaseChanged: Signal.Signal,
	RoundEnded: Signal.Signal,
}
export type Controller = typeof(setmetatable({} :: Fields, Controller))

local function safe(self: Controller, name: string, ...: any): any
	local fn = (self.hooks :: any)[name]
	if fn == nil then
		return nil
	end
	local ok, result = pcall(fn, ...)
	if not ok then
		local msg = `[Round] hook {name} failed: {tostring(result)}`
		if self.hooks.warn then
			pcall(self.hooks.warn, msg)
		end
		if self.hooks.log and name ~= "log" then
			pcall(self.hooks.log, "round_hook_error", { hook = name, error = tostring(result) })
		end
		return nil
	end
	return result
end

function Controller.new(deps: Deps): Controller
	local fields: Fields = {
		deps = deps,
		cfg = deps.cfg,
		hooks = deps.hooks,
		state = Machine.initial(deps.cfg, deps.now, deps.idPrefix),
		roster = Roster.new(),
		participants = {},
		freeplay = {},
		ballot = {},
		choices = {},
		theme = nil,
		templateId = nil,
		size = nil,
		recent = {},
		lastTemplate = nil,
		briefing = nil,
		tokenIndex = {},
		tourPayloads = {},
		tourStartsAt = nil,
		tourEndsAt = nil,
		lastResult = nil,
		PhaseChanged = Signal.new(),
		RoundEnded = Signal.new(),
	}
	local self = setmetatable(fields, Controller)
	self:_pickThemes()
	return self
end

-- ------------------------------------------------------------ helpers

local function participantsOf(self: Controller, ids: { number }): { Participant }
	local out = {}
	for _, id in ids do
		local p = self.participants[id]
		if p ~= nil then
			table.insert(out, p)
		end
	end
	return out
end

-- Present players who follow the shared round (everyone but freeplayers).
function Controller._recipients(self: Controller): { Participant }
	local out = {}
	for _, id in self.roster.order do
		if not self.roster.freeplay[id] then
			table.insert(out, self.participants[id])
		end
	end
	return out
end

function Controller._send(self: Controller, p: Participant, remote: string, payload: any)
	safe(self, "send", p, remote, payload)
end

function Controller._sendAll(self: Controller, remote: string, payload: any)
	for _, p in self:_recipients() do
		self:_send(p, remote, payload)
	end
end

function Controller._log(self: Controller, event: string, fields: { [string]: any })
	safe(self, "log", event, fields)
end

local function themeChoicePayload(choices: { ThemeDef }): { Types.ThemeChoice }
	local out = {}
	for _, t in choices do
		table.insert(out, { themeId = t.id, title = t.title, blurb = t.blurb })
	end
	return out
end

function Controller._pickThemes(self: Controller)
	self.choices = ThemePicker.pick(self.deps.themes, {
		today = self.deps.today(),
		count = self.cfg.themeChoicesOffered,
		rng = self.deps.rng,
		recent = self.recent,
		recentWindow = self.cfg.themeRecentWindow or 0,
		lastTemplate = self.lastTemplate,
	})
	self.ballot = {}
end

-- Rooms that will be (or are) in the tour.
function Controller._roomOwners(self: Controller): { number }
	local out = {}
	for _, id in Roster.roomOwners(self.roster) do
		local has = true
		if self.hooks.hasRoom then
			local ok, v = pcall(self.hooks.hasRoom, id)
			has = not ok or v == true
		end
		if has then
			table.insert(out, id)
		end
	end
	return out
end

-- ------------------------------------------------------------ queries

function Controller.getPhase(self: Controller, userId: number?): RoundPhase
	if userId ~= nil and self.freeplay[userId] then
		return "Freeplay"
	end
	return self.state.phase
end

function Controller.roleOf(self: Controller, userId: number): PlayerRole?
	local r = Roster.role(self.roster, userId)
	if r == nil then
		return nil
	elseif r == "pending" then
		return "builder" -- will build when the round locks in
	end
	return r :: PlayerRole
end

function Controller.getPhaseInfo(self: Controller, userId: number?): PlayerPhaseInfo
	local fp = if userId ~= nil then self.freeplay[userId] else nil
	local base = Machine.toPhaseInfo(fp or self.state)
	return {
		roundId = base.roundId,
		phase = base.phase,
		mode = base.mode,
		startedAt = base.startedAt,
		endsAt = base.endsAt,
		role = if userId ~= nil then self:roleOf(userId) else nil,
	}
end

function Controller.getContext(self: Controller): RoundContext
	return {
		roundId = self.state.roundId,
		phase = self.state.phase,
		mode = self.state.mode,
		theme = self.theme,
		templateId = self.templateId,
		size = self.size,
		builders = participantsOf(self, Roster.list(self.roster, "builder")),
		spectators = participantsOf(self, Roster.list(self.roster, "spectator")),
		roomOwners = self:_roomOwners(),
		tourStartsAt = self.tourStartsAt,
		tourEndsAt = self.tourEndsAt,
	}
end

function Controller.resolveToken(self: Controller, voterUserId: number, token: string): ResolvedToken?
	local m = self.tokenIndex[voterUserId]
	local s = if m then m[token] else nil
	if s == nil then
		return nil
	end
	return {
		ownerUserId = s.ownerUserId,
		startsAt = s.startsAt,
		endsAt = s.endsAt,
		voteClosesAt = s.voteClosesAt,
		isOwn = s.isOwn,
	}
end

function Controller.stateFor(self: Controller, userId: number): Resync
	local out: Resync = {
		phase = self:getPhaseInfo(userId),
		role = Roster.role(self.roster, userId),
	}
	if self.freeplay[userId] then
		return out
	end
	local phase = self.state.phase
	if phase == "Intermission" then
		out.themeChoices = themeChoicePayload(self.choices)
	else
		out.briefing = self.briefing
	end
	if phase == "Tour" then
		out.tour = self.tourPayloads[userId]
	elseif phase == "Results" then
		-- From Results on, rooms are shown with drawings (Room:resultsSnapshot).
		local slots = self.tourPayloads[userId]
		local idx = self.tokenIndex[userId]
		if slots and idx and self.hooks.resultsSnapshot then
			local viewer = self.participants[userId]
			local refreshed = {}
			for _, s in slots do
				local slot = idx[s.token]
				local snap = if slot then safe(self, "resultsSnapshot", slot.ownerUserId, viewer) else nil
				local copy = table.clone(s)
				copy.room = snap or s.room
				table.insert(refreshed, copy)
			end
			out.tour = refreshed
		else
			out.tour = slots
		end
	end
	return out
end

-- Copy of a result safe to send to one player: no flagged voters, own reward only.
function Controller.publicResult(
	result: RoundResult,
	userId: number,
	highlights: { Types.RoomSnapshot }?
): PublicResult
	local mine = {}
	for _, r in result.voterRewards do
		if r.userId == userId then
			table.insert(mine, r)
		end
	end
	return {
		roundId = result.roundId,
		themeId = result.themeId,
		templateId = result.templateId,
		mode = result.mode,
		entries = result.entries,
		voterRewards = mine,
		flaggedVoters = {},
		highlights = highlights or {},
	}
end

-- Owners of the top `n` entries by rank (winner first).
function Controller.podium(result: RoundResult, n: number): { number }
	local sorted = table.clone(result.entries)
	table.sort(sorted, function(a: Types.RoundEntry, b: Types.RoundEntry): boolean
		return a.rank < b.rank
	end)
	local out = {}
	for i = 1, math.min(n, #sorted) do
		out[i] = sorted[i].ownerUserId
	end
	return out
end

-- ------------------------------------------------------------ phase side effects

function Controller._enterIntermission(self: Controller, restart: boolean)
	if not restart then
		Roster.reset(self.roster)
		self.tokenIndex = {}
		self.tourPayloads = {}
		self.tourStartsAt, self.tourEndsAt = nil, nil
		self.briefing = nil
		self.theme, self.templateId, self.size = nil, nil, nil
		local keep = {}
		for id in self.freeplay do
			table.insert(keep, id)
		end
		table.sort(keep)
		safe(self, "clearAll", keep)
		self:_pickThemes()
	elseif #self.choices == 0 then
		self:_pickThemes()
	end
	self:_sendAll("ThemeChoices", themeChoicePayload(self.choices))
end

function Controller._enterBriefing(self: Controller)
	local winner = ThemePicker.tally(self.ballot, #self.choices, self.deps.rng)
	local theme = self.choices[winner] or self.choices[1]
	self.theme = theme
	table.insert(self.recent, theme.id)
	local window = math.max(self.cfg.themeRecentWindow or 0, 1)
	while #self.recent > window do
		table.remove(self.recent, 1)
	end
	local fallbackTemplate = if self.cfg.freeplay then self.cfg.freeplay.templateId else theme.template
	self.templateId = ThemePicker.templateFor(theme, self.deps.templates, fallbackTemplate)
	self.size = ThemePicker.sizeFor(theme.difficulty, self.cfg)
	self.lastTemplate = self.templateId

	local builders, spectators = Roster.lockIn(self.roster, self.cfg.maxBuilders)
	for _, id in builders do
		self:_log("round_join", { roundId = self.state.roundId, userId = id, role = "builder" })
	end
	for _, id in spectators do
		self:_log("round_join", { roundId = self.state.roundId, userId = id, role = "spectator" })
	end
	safe(
		self,
		"createRooms",
		participantsOf(self, builders),
		self.templateId :: string,
		self.size :: string,
		self.state.mode
	)
	if self.state.mode == "Competitive" then
		safe(self, "beginRound", self:getContext())
	end
	self.briefing = {
		theme = theme,
		templateId = self.templateId :: string,
		size = self.size :: string,
		moodBoard = theme.moodBoard or {},
	}
	self:_sendAll("Briefing", self.briefing)
end

local function placeholderSnapshot(themeId: string): Types.RoomSnapshot
	return { name = "", themeId = themeId, moodBadge = "", encoded = "", blurCanvases = true }
end

function Controller._enterTour(self: Controller, now: number)
	local owners = self:_roomOwners()
	local voters = Roster.voters(self.roster)
	local perRoom = self.cfg.phases.TourPerRoom
	local schedules = Schedule.build(voters, owners, now, perRoom, self.deps.rng, {
		tokenLength = self.cfg.tokenLength,
		finalWindow = self.cfg.phases.FinalVoteWindow,
		tokenRng = self.deps.tokenRng,
	})
	self.tokenIndex = Schedule.index(schedules)
	self.tourStartsAt = now
	self.tourEndsAt = Schedule.endsAt(#owners, now, perRoom, self.cfg.phases.FinalVoteWindow)
	local themeId = if self.theme then self.theme.id else ""
	self.tourPayloads = {}
	for voter, slots in schedules do
		local p = self.participants[voter]
		local payload = {}
		for _, s in slots do
			local snap = safe(self, "snapshot", s.ownerUserId, p) or placeholderSnapshot(themeId)
			table.insert(payload, {
				token = s.token,
				startsAt = s.startsAt,
				endsAt = s.endsAt,
				room = snap,
				isOwn = s.isOwn,
			})
		end
		self.tourPayloads[voter] = payload
		if p ~= nil then
			self:_send(p, "TourSchedule", payload)
		end
	end
	self:_log("tour_start", { roundId = self.state.roundId, rooms = #owners, voters = #voters })
end

function Controller._enterResults(self: Controller)
	local ctx = self:getContext()
	local result: RoundResult? = nil
	if self.state.mode == "Competitive" then
		result = safe(self, "computeResults", ctx)
		if result ~= nil then
			safe(self, "grantRewards", result, ctx)
		end
	end
	local final: RoundResult = result
		or {
			roundId = self.state.roundId,
			themeId = if self.theme then self.theme.id else "",
			templateId = self.templateId or "",
			mode = self.state.mode,
			entries = {},
			voterRewards = {},
			flaggedVoters = {},
		}
	self.lastResult = final
	local podium = Controller.podium(final, 2)
	for _, p in self:_recipients() do
		local highlights = {}
		for _, owner in podium do
			local snap = if self.hooks.resultsSnapshot
				then safe(self, "resultsSnapshot", owner, p)
				else safe(self, "snapshot", owner, p)
			if snap ~= nil then
				table.insert(highlights, snap)
			end
		end
		self:_send(p, "Results", Controller.publicResult(final, self.deps.userIdOf(p), highlights))
	end
	self:_log("round_end", { roundId = final.roundId, mode = final.mode, entries = #final.entries })
	local ok, err = pcall(self.RoundEnded.fire, self.RoundEnded, final)
	if not ok and self.hooks.warn then
		pcall(self.hooks.warn, "[Round] RoundEnded listener failed: " .. tostring(err))
	end
end

function Controller._transition(self: Controller, old: Machine.State, new: Machine.State, now: number)
	self.state = new
	local restart = new.phase == "Intermission"
		and old.phase == "Intermission"
		and new.roundNumber == old.roundNumber
	local oldInfo, info = Machine.toPhaseInfo(old), Machine.toPhaseInfo(new)
	self:_log("round_phase", {
		roundId = new.roundId,
		from = old.phase,
		to = new.phase,
		mode = new.mode,
		builders = Roster.eligibleCount(self.roster, self.cfg.maxBuilders),
	})
	local phase = new.phase
	if phase == "Intermission" then
		self:_enterIntermission(restart)
	elseif phase == "Briefing" then
		self:_enterBriefing()
	elseif phase == "Lockout" then
		safe(self, "lockAll")
	elseif phase == "Tour" then
		self:_enterTour(now)
	elseif phase == "Results" then
		self:_enterResults()
	end
	for _, p in self:_recipients() do
		self:_send(p, "PhaseChanged", self:getPhaseInfo(self.deps.userIdOf(p)))
	end
	local ok, err = pcall(self.PhaseChanged.fire, self.PhaseChanged, info, oldInfo)
	if not ok and self.hooks.warn then
		pcall(self.hooks.warn, "[Round] PhaseChanged listener failed: " .. tostring(err))
	end
end

-- ------------------------------------------------------------ commands

function Controller.tick(self: Controller, now: number)
	local s = self.state
	local builderCount: number
	if s.phase == "Intermission" then
		builderCount = Roster.eligibleCount(self.roster, self.cfg.maxBuilders)
	else
		builderCount = #Roster.roomOwners(self.roster)
	end
	local nextState = Machine.next(s, {
		now = now,
		builderCount = builderCount,
		roomCount = if s.phase == "Lockout" then #self:_roomOwners() else nil,
		canStart = #self.choices > 0,
	}, self.cfg)
	if nextState ~= s then
		self:_transition(s, nextState, now)
	end
end

function Controller.join(self: Controller, p: Participant, _now: number): Roster.Role
	local id = self.deps.userIdOf(p)
	self.participants[id] = p
	local role = Roster.join(self.roster, id)
	self:_log(
		"round_presence",
		{ roundId = self.state.roundId, userId = id, role = role, phase = self.state.phase }
	)
	self:_send(p, "PhaseChanged", self:getPhaseInfo(id))
	if role ~= "freeplay" then
		if self.state.phase == "Intermission" then
			self:_send(p, "ThemeChoices", themeChoicePayload(self.choices))
		elseif self.briefing then
			self:_send(p, "Briefing", self.briefing)
		end
	end
	return role
end

function Controller.leave(self: Controller, p: Participant, _now: number)
	local id = self.deps.userIdOf(p)
	local wasFreeplay = self.freeplay[id] ~= nil
	local res = Roster.leave(self.roster, id, self.state.phase, function(): number
		local c = safe(self, "completeness", id)
		return if type(c) == "number" then c else 0
	end, self.cfg)
	if (res.wasBuilder and not res.keepRoom) or wasFreeplay then
		safe(self, "dropRoom", id)
	end
	self.freeplay[id] = nil
	self.ballot[id] = nil
	self.participants[id] = nil
	self:_log("round_leave", {
		roundId = self.state.roundId,
		userId = id,
		phase = self.state.phase,
		wasBuilder = res.wasBuilder,
		keptRoom = res.keepRoom,
		completeness = res.completeness,
	})
end

function Controller.voteTheme(self: Controller, p: Participant, choice: number): boolean
	local id = self.deps.userIdOf(p)
	if self.state.phase ~= "Intermission" or self.freeplay[id] or not self.roster.present[id] then
		return false
	end
	return ThemePicker.vote(self.ballot, id, choice, #self.choices)
end

function Controller.setMode(self: Controller, p: Participant, mode: string, now: number): Types.OpResult
	local id = self.deps.userIdOf(p)
	if mode == "Freeplay" then
		if self.freeplay[id] then
			return { ok = true }
		end
		local ok, reason = Roster.setFreeplay(self.roster, id, true)
		if not ok then
			return { ok = false, reason = reason }
		end
		self.ballot[id] = nil
		self.freeplay[id] = Machine.freeplay(now, "fp" .. tostring(id))
		local fp = self.cfg.freeplay
		safe(
			self,
			"createFreeplayRoom",
			p,
			if fp then fp.templateId else (self.templateId or ""),
			if fp then fp.size else (self.cfg.defaultSize or "M")
		)
		self:_log("freeplay_enter", { userId = id })
		self:_send(p, "PhaseChanged", self:getPhaseInfo(id))
		return { ok = true }
	elseif mode == "Competitive" then
		if not self.freeplay[id] then
			return { ok = true }
		end
		Roster.setFreeplay(self.roster, id, false)
		self.freeplay[id] = nil
		safe(self, "dropRoom", id)
		self:_log("freeplay_exit", { userId = id })
		self:_send(p, "PhaseChanged", self:getPhaseInfo(id))
		if self.state.phase == "Intermission" then
			self:_send(p, "ThemeChoices", themeChoicePayload(self.choices))
		elseif self.briefing then
			self:_send(p, "Briefing", self.briefing)
		end
		return { ok = true }
	end
	return { ok = false, reason = "bad_mode" }
end

return Controller
