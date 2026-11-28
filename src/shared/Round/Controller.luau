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

	Wave 2
	c:voteVariant(participant, choice) -> boolean
	c:setHost(req) -> (ok, reason?, settings)     VIP host settings (caller is the owner)
	c:linkFriends(a, b, now)                      party queue edge (service detects friends)
	c:twistFor(userId) -> PublicCard?             the dealt twist, or that player's secret
	Variants (data/round.json `variants`): classic, speed, twist, duo, remix,
	secret, tournament. Chosen at Intermission end (host pin > series > config
	pin/sequence > player vote) and carried by the Machine state.
	  twist       a card is dealt at `dealAtFraction` of the build phase (TwistDealt)
	              and evaluated at Lockout (Twists.evaluate) -> entry.twistMet
	  secret      every room gets its own hidden card at Briefing (TwistDealt
	              to its builders only), shown on tour slots (slot.secret) and
	              evaluated at Lockout -> entry.twistMet, entry.secret
	  duo         builders are paired (friends first) and share one room
	              (hooks.createSharedRoom); the pair is one tour entry owned by
	              its lead and neither member can vote for it. Without the hook,
	              pairs fall back to solo rooms.
	  remix       one RemixSeed room is installed for every builder (hooks.seedRoom)
	  tournament  3 rounds; Series standings after each (SeriesStandings), final podium
	Results always list every room in the tour (leavers included, entry.left)
	and Practice rounds get entries too (hooks.practiceResults or per-room
	hooks.scoreRoom), never rewards.

	A participant is an opaque handle (a Player in Roblox, a table for bots and
	tests); deps.userIdOf maps it to its UserId.
]]

local Machine = require("./Machine")
local Roster = require("./Roster")
local Rng = require("./Rng")
local Schedule = require("./Schedule")
local ThemePicker = require("./ThemePicker")
local Variants = require("./Variants")
local Twists = require("./Twists")
local Pairs = require("./Pairs")
local Party = require("./Party")
local Series = require("./Series")
local HostSettings = require("./HostSettings")
local RemixSeed = require("./RemixSeed")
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
	variants: Variants.Config?,
	twist: { fallback: { any }? }?,
	hostSettings: { buildSeconds: { number }? }?,
	lateTour: { minPerRoom: number?, maxPerRoom: number? }?,
	practiceWeights: { themeMatch: number?, craft: number? }?,
	party: { enabled: boolean?, joinDuringBriefing: boolean? }?,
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
	variant: string,
	twist: Twists.Card?, -- the dealt twist card (variant "twist")
	secrets: { [number]: Twists.Card }, -- room owner -> hidden card (variant "secret")
	twistResults: { [number]: boolean }, -- room owner -> card met (filled at Lockout)
	pairs: { [number]: { number } }, -- duo: room owner (lead) -> members
	series: { id: string, round: number, of: number }?,
}

export type ResolvedToken = {
	ownerUserId: number,
	startsAt: number,
	endsAt: number,
	voteClosesAt: number,
	isOwn: boolean,
	isSpectator: boolean,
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
	-- duo: one room for all `players` (owner = players[1]); false/nil = unsupported
	createSharedRoom: ((
		players: { Participant },
		templateId: string,
		size: string,
		mode: RoundMode
	) -> boolean?)?,
	-- remix: replace a builder's fresh room with a copy of `room`
	seedRoom: ((p: Participant, room: Types.RoomState) -> boolean?)?,
	getRoom: ((userId: number) -> Types.RoomState?)?,
	practiceResults: ((ctx: RoundContext) -> RoundResult?)?,
	scoreRoom: ((ownerUserId: number, ctx: RoundContext) -> any)?, -- { roomName?, themeMatch?, craft?, submittedAt? }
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
	catalog: RemixSeed.CatalogLike?, -- twist evaluation and remix seeds
	limits: any?, -- data/limits.json (remix seeds)
	twists: { any }?, -- raw data/twists.json; falls back to cfg.twist.fallback
}

export type PlayerRole = "builder" | "spectator" | "freeplay"

-- PhaseInfo as sent to one player: adds that player's role.
export type PlayerPhaseInfo = PhaseInfo & {
	role: PlayerRole?,
	variant: string?,
	series: { round: number, of: number }?,
	partner: { userId: number, name: string? }?, -- duo partner, nil when solo
}

-- Results as sent to one player: no flagged voters, own reward only, plus
-- highlight snapshots (winner first, then runner-up).
export type PublicResult = RoundResult & { highlights: { Types.RoomSnapshot }, variant: string? }

export type Resync = {
	phase: PlayerPhaseInfo,
	role: string?,
	themeChoices: { Types.ThemeChoice }?,
	variantChoices: any?,
	briefing: Types.BriefingPayload?,
	tour: { any }?,
	twist: any?,
	series: Series.SeriesPayload?,
	host: HostSettings.Settings?,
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
	variantChoices: { string },
	variantPinned: boolean,
	variantBallot: ThemePicker.Ballot,
	host: HostSettings.Settings,
	twistCards: { Twists.Card },
	twist: Twists.Card?,
	twistDealt: boolean,
	twistDealtAt: number?,
	secrets: { [number]: Twists.Card },
	twistResults: { [number]: boolean },
	pairLead: { [number]: number },
	pairMembers: { [number]: { number } },
	series: Series.Series?,
	seriesLast: Series.SeriesPayload?,
	party: Party.Party,
	usedTokens: { [string]: boolean },
	lateAfterLock: { [number]: boolean },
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
		variantChoices = { "classic" },
		variantPinned = true,
		variantBallot = {},
		host = {},
		twistCards = {},
		twist = nil,
		twistDealt = false,
		twistDealtAt = nil,
		secrets = {},
		twistResults = {},
		pairLead = {},
		pairMembers = {},
		series = nil,
		seriesLast = nil,
		party = Party.new(),
		usedTokens = {},
		lateAfterLock = {},
		PhaseChanged = Signal.new(),
		RoundEnded = Signal.new(),
	}
	local self = setmetatable(fields, Controller)
	local cards = Twists.normalize(deps.twists)
	if #cards == 0 and deps.cfg.twist and deps.cfg.twist.fallback then
		cards = Twists.normalize(deps.cfg.twist.fallback)
	end
	self.twistCards = cards
	self:_pickThemes()
	self:_pickVariants()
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
	local hostTheme = if self.host.themeId then self.deps.themes[self.host.themeId :: string] else nil
	if hostTheme ~= nil and ThemePicker.isAvailable(hostTheme, self.deps.today()) then
		self.choices = { hostTheme }
	else
		self.choices = ThemePicker.pick(self.deps.themes, {
			today = self.deps.today(),
			count = self.cfg.themeChoicesOffered,
			rng = self.deps.rng,
			recent = self.recent,
			recentWindow = self.cfg.themeRecentWindow or 0,
			lastTemplate = self.lastTemplate,
		})
	end
	self.ballot = {}
end

-- Players following the shared round (present, not in Freeplay).
function Controller._roundPlayerCount(self: Controller): number
	local n = 0
	for _, id in self.roster.order do
		if not self.roster.freeplay[id] then
			n += 1
		end
	end
	return n
end

function Controller._pickVariants(self: Controller)
	local forced: string? = nil
	if self.series ~= nil and not Series.done(self.series :: Series.Series) then
		forced = "tournament"
	elseif self.host.variant ~= nil then
		forced = self.host.variant
	end
	local count = math.min(self:_roundPlayerCount(), self.cfg.maxBuilders)
	self.variantChoices, self.variantPinned = Variants.choices(self.cfg.variants, {
		playerCount = count,
		rng = self.deps.rng,
		roundNumber = self.state.roundNumber,
		forced = forced,
	})
	self.variantBallot = {}
end

function Controller._seriesInfo(self: Controller): { id: string, round: number, of: number }?
	local s = self.series
	if s == nil then
		return nil
	end
	local ser = s :: Series.Series
	local inRound = self.state.phase ~= "Intermission" and self.state.variant == "tournament"
	return { id = ser.id, round = if inRound then ser.played + 1 else ser.played, of = ser.rounds }
end

function Controller._variantPayload(self: Controller): any
	return {
		roundId = self.state.roundId,
		choices = Variants.payload(
			self.cfg.variants,
			self.variantChoices,
			self.cfg.phases.Build,
			self.host.buildSeconds
		),
		pinned = self.variantPinned,
		series = self:_seriesInfo(),
	}
end

-- Rooms that will be (or are) in the tour: one per solo builder or duo pair,
-- including kept rooms of leavers, keyed by the room owner (pair lead).
function Controller._roomOwners(self: Controller): { number }
	local out = {}
	local seen: { [number]: boolean } = {}
	for _, id in Roster.roomOwners(self.roster) do
		local owner = self.pairLead[id] or id
		if not seen[owner] then
			seen[owner] = true
			local has = true
			if self.hooks.hasRoom then
				local ok, v = pcall(self.hooks.hasRoom, owner)
				has = not ok or v == true
			end
			if has then
				table.insert(out, owner)
			end
		end
	end
	table.sort(out)
	return out
end

function Controller._membersOf(self: Controller, owner: number): { number }
	return self.pairMembers[owner] or { owner }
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
	local si = if fp then nil else self:_seriesInfo()
	return {
		roundId = base.roundId,
		phase = base.phase,
		mode = base.mode,
		startedAt = base.startedAt,
		endsAt = base.endsAt,
		role = if userId ~= nil then self:roleOf(userId) else nil,
		variant = if fp then nil else self.state.variant,
		series = if si then { round = si.round, of = si.of } else nil,
		partner = if fp or userId == nil then nil else self:_partnerOf(userId),
	}
end

-- Duo partner (first other member of the player's pair), or nil when solo.
function Controller._partnerOf(self: Controller, userId: number): { userId: number, name: string? }?
	local lead = self.pairLead[userId] or userId
	for _, m in self.pairMembers[lead] or {} do
		if m ~= userId then
			local p: any = self.participants[m]
			local name = if p ~= nil then (p.DisplayName or p.Name) else nil
			return { userId = m, name = if type(name) == "string" then name else nil }
		end
	end
	return nil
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
		variant = self.state.variant,
		twist = if self.twistDealt then self.twist else nil,
		secrets = self.secrets,
		twistResults = self.twistResults,
		pairs = self.pairMembers,
		series = self:_seriesInfo(),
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
		isSpectator = Roster.role(self.roster, voterUserId) ~= "builder",
	}
end

-- Server-only: the full card (check included) behind twistFor.
function Controller.twistCardFor(self: Controller, userId: number): Twists.Card?
	if self.state.variant == "twist" and self.twistDealt then
		return self.twist
	elseif self.state.variant == "secret" and Roster.role(self.roster, userId) == "builder" then
		return self.secrets[self.pairLead[userId] or userId]
	end
	return nil
end

-- The card a player should see now: the dealt twist, or their room's secret.
function Controller.twistFor(self: Controller, userId: number): any
	if self.state.variant == "twist" and self.twistDealt and self.twist then
		return {
			roundId = self.state.roundId,
			card = Twists.public(self.twist),
			kind = "twist",
			dealtAt = self.twistDealtAt,
		}
	elseif self.state.variant == "secret" then
		local owner = self.pairLead[userId] or userId
		local card = self.secrets[owner]
		if card ~= nil and Roster.role(self.roster, userId) == "builder" then
			return {
				roundId = self.state.roundId,
				card = Twists.public(card),
				kind = "secret",
				dealtAt = self.state.startedAt,
			}
		end
	end
	return nil
end

function Controller.stateFor(self: Controller, userId: number): Resync
	local out: Resync = {
		phase = self:getPhaseInfo(userId),
		role = Roster.role(self.roster, userId),
		host = if next(self.host :: any) ~= nil then table.clone(self.host) else nil,
	}
	if self.freeplay[userId] then
		return out
	end
	local phase = self.state.phase
	if phase == "Intermission" then
		out.themeChoices = themeChoicePayload(self.choices)
		out.variantChoices = self:_variantPayload()
	else
		out.briefing = self.briefing
		out.twist = self:twistFor(userId)
	end
	out.series = self.seriesLast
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
		variant = (result :: any).variant,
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
		self.twist, self.twistDealt = nil, false
		self.secrets, self.twistResults = {}, {}
		self.pairLead, self.pairMembers = {}, {}
		self.usedTokens, self.lateAfterLock = {}, {}
		if self.series == nil then
			self.seriesLast = nil
		end
		local keep = {}
		for id in self.freeplay do
			table.insert(keep, id)
		end
		table.sort(keep)
		safe(self, "clearAll", keep)
		self:_pickThemes()
		self:_pickVariants()
	else
		if #self.choices == 0 then
			self:_pickThemes()
		end
		if next(self.variantBallot) == nil then
			self:_pickVariants()
		end
	end
	self:_sendAll("ThemeChoices", themeChoicePayload(self.choices))
	self:_sendAll("VariantChoices", self:_variantPayload())
end

-- Variant for the round about to start (Intermission end).
function Controller._decideVariant(self: Controller, builderCount: number): (string, Machine.Overrides?)
	local choices = self.variantChoices
	local v = choices[1] or "classic"
	if #choices > 1 then
		local idx = ThemePicker.tally(self.variantBallot, #choices, self.deps.rng)
		v = choices[idx] or choices[1]
	end
	if not Variants.allowedFor(self.cfg.variants, v, builderCount) then
		v = "classic"
	end
	if self.series ~= nil and v ~= "tournament" then
		self:_finishSeries() -- not enough players to continue the series
	end
	return v, Variants.overrides(self.cfg.variants, v, self.host.buildSeconds)
end

function Controller._finishSeries(self: Controller)
	local s = self.series
	if s == nil then
		return
	end
	self.series = nil
	local payload = Series.payload(s :: Series.Series, true)
	self.seriesLast = payload
	self:_sendAll("SeriesStandings", payload)
	self:_log("series_end", { seriesId = payload.seriesId, rounds = payload.round })
end

function Controller._groupOf(self: Controller): ((number) -> { number })?
	local p = self.cfg.party
	if p ~= nil and p.enabled == false then
		return nil
	end
	return function(id: number): { number }
		return Party.group(self.party, id, function(m: number): boolean
			return self.roster.present[m] == true
		end)
	end
end

function Controller._cards(self: Controller): { Twists.Card }
	return self.twistCards
end

function Controller._setupDuo(self: Controller, builders: { number })
	local areFriends = function(a: number, b: number): boolean
		return Party.areFriends(self.party, a, b)
	end
	local pairs, solos = Pairs.make(builders, areFriends, self.deps.rng)
	local kept: { Pairs.Pair } = {}
	for _, pair in pairs do
		local ok = safe(
			self,
			"createSharedRoom",
			participantsOf(self, pair),
			self.templateId :: string,
			self.size :: string,
			self.state.mode
		)
		if ok == true then
			table.insert(kept, pair)
		else
			for _, id in pair do
				table.insert(solos, id)
			end
		end
	end
	table.sort(solos)
	self.pairLead = Pairs.index(kept)
	self.pairMembers = Pairs.members(kept)
	if #solos > 0 then
		safe(
			self,
			"createRooms",
			participantsOf(self, solos),
			self.templateId :: string,
			self.size :: string,
			self.state.mode
		)
	end
	self:_log("duo_pairs", { roundId = self.state.roundId, pairs = #kept, solos = #solos })
end

function Controller._setupRemix(self: Controller, builders: { number })
	local catalog = self.deps.catalog
	local template = self.deps.templates[self.templateId :: string]
	if catalog == nil or template == nil or self.theme == nil or self.deps.limits == nil then
		return
	end
	local d = Variants.def(self.cfg.variants, "remix")
	local ok, seed = pcall(RemixSeed.generate, {
		theme = self.theme :: ThemeDef,
		catalog = catalog :: RemixSeed.CatalogLike,
		template = template,
		templateId = self.templateId :: string,
		size = self.size :: string,
		limits = self.deps.limits,
		rng = self.deps.rng,
		count = d.seedItems,
		tries = d.seedTries,
	})
	if not ok then
		self:_log("round_hook_error", { hook = "remixSeed", error = tostring(seed) })
		return
	end
	for _, id in builders do
		local p = self.participants[id]
		if p ~= nil then
			safe(self, "seedRoom", p, seed)
		end
	end
	self:_log("remix_seed", { roundId = self.state.roundId, items = seed.itemCount })
end

function Controller._dealSecrets(self: Controller, owners: { number })
	local used: { [string]: boolean } = {}
	for _, owner in owners do
		local card = Twists.deal(self:_cards(), self.deps.rng, {
			prefer = if self.theme then self.theme.twists else nil,
			exclude = used,
		})
		if card ~= nil then
			used[card.id] = true
			self.secrets[owner] = card
			for _, member in self:_membersOf(owner) do
				local p = self.participants[member]
				if p ~= nil then
					self:_send(p, "TwistDealt", {
						roundId = self.state.roundId,
						card = Twists.public(card),
						kind = "secret",
						dealtAt = self.state.startedAt,
					})
				end
			end
		end
	end
end

function Controller._dealTwist(self: Controller, now: number)
	self.twistDealt = true
	self.twistDealtAt = now
	self.twist = Twists.deal(self:_cards(), self.deps.rng, {
		prefer = if self.theme then self.theme.twists else nil,
	})
	if self.twist == nil then
		return
	end
	local card = self.twist :: Twists.Card
	self:_sendAll("TwistDealt", {
		roundId = self.state.roundId,
		card = Twists.public(card),
		kind = "twist",
		dealtAt = now,
	})
	self:_log("twist_dealt", { roundId = self.state.roundId, twistId = card.id })
end

function Controller._evaluateTwists(self: Controller)
	local variant = self.state.variant
	if variant ~= "twist" and variant ~= "secret" then
		return
	end
	local catalog = self.deps.catalog
	for _, owner in self:_roomOwners() do
		local card = if variant == "twist" then self.twist else self.secrets[owner]
		local met = false
		if card ~= nil and catalog ~= nil then
			local room = safe(self, "getRoom", owner)
			if room ~= nil then
				local ok, m = pcall(Twists.evaluate, card, room, catalog :: any)
				met = ok and m == true
			end
		end
		self.twistResults[owner] = met
	end
end

function Controller._enterBriefing(self: Controller)
	local hostTheme = if self.host.themeId then self.deps.themes[self.host.themeId :: string] else nil
	local theme: ThemeDef
	if hostTheme ~= nil and ThemePicker.isAvailable(hostTheme, self.deps.today()) then
		theme = hostTheme
	else
		local winner = ThemePicker.tally(self.ballot, #self.choices, self.deps.rng)
		theme = self.choices[winner] or self.choices[1]
	end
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

	local variant = self.state.variant
	if variant == "tournament" then
		if self.series == nil then
			local d = Variants.def(self.cfg.variants, "tournament")
			self.series = Series.new("s" .. self.state.roundId, d.rounds or 3, d.maxAttempts)
		end
		Series.attempt(self.series :: Series.Series)
	end

	local builders, spectators = Roster.lockIn(self.roster, self.cfg.maxBuilders, self:_groupOf())
	for _, id in builders do
		self:_log("round_join", { roundId = self.state.roundId, userId = id, role = "builder" })
	end
	for _, id in spectators do
		self:_log("round_join", { roundId = self.state.roundId, userId = id, role = "spectator" })
	end
	if variant == "duo" then
		self:_setupDuo(builders)
	else
		safe(
			self,
			"createRooms",
			participantsOf(self, builders),
			self.templateId :: string,
			self.size :: string,
			self.state.mode
		)
		if variant == "remix" then
			self:_setupRemix(builders)
		end
	end
	if variant == "secret" then
		self:_dealSecrets(self:_roomOwners())
	end
	if self.state.mode == "Competitive" then
		safe(self, "beginRound", self:getContext())
	end
	local briefing: any = {
		theme = theme,
		templateId = self.templateId :: string,
		size = self.size :: string,
		moodBoard = theme.moodBoard or {},
		variant = variant,
		buildSeconds = Machine.duration("Build", self.cfg, 0, self.state.overrides),
		series = self:_seriesInfo(),
	}
	self.briefing = briefing
	self:_sendAll("Briefing", self.briefing)
	self:_log("round_variant", { roundId = self.state.roundId, variant = variant, mode = self.state.mode })
end

local function phaseValue(self: Controller, key: string): number
	local o = self.state.overrides
	local v = if o then (o :: Machine.Overrides)[key] else nil
	if type(v) == "number" and v > 0 then
		return v
	end
	return (self.cfg.phases :: any)[key]
end

local function placeholderSnapshot(themeId: string): Types.RoomSnapshot
	return { name = "", themeId = themeId, moodBadge = "", encoded = "", blurCanvases = true }
end

function Controller._slotPayload(self: Controller, s: Schedule.Slot, p: Participant): any
	local themeId = if self.theme then self.theme.id else ""
	local snap = safe(self, "snapshot", s.ownerUserId, p) or placeholderSnapshot(themeId)
	local secret = if self.state.variant == "secret" then Twists.public(self.secrets[s.ownerUserId]) else nil
	return {
		token = s.token,
		startsAt = s.startsAt,
		endsAt = s.endsAt,
		room = snap,
		isOwn = s.isOwn,
		secret = secret,
	}
end

function Controller._enterTour(self: Controller, now: number)
	local owners = self:_roomOwners()
	local voters = Roster.voters(self.roster)
	local perRoom = phaseValue(self, "TourPerRoom")
	local finalWindow = phaseValue(self, "FinalVoteWindow")
	local schedules = Schedule.build(voters, owners, now, perRoom, self.deps.rng, {
		tokenLength = self.cfg.tokenLength,
		finalWindow = finalWindow,
		tokenRng = self.deps.tokenRng,
		ownerOf = self.pairLead,
		used = self.usedTokens,
	})
	self.tokenIndex = Schedule.index(schedules)
	self.tourStartsAt = now
	self.tourEndsAt = Schedule.endsAt(#owners, now, perRoom, finalWindow)
	self.tourPayloads = {}
	for voter, slots in schedules do
		local p = self.participants[voter]
		local payload = {}
		for _, s in slots do
			table.insert(payload, self:_slotPayload(s, p))
		end
		self.tourPayloads[voter] = payload
		if p ~= nil then
			self:_send(p, "TourSchedule", payload)
		end
	end
	self:_log("tour_start", { roundId = self.state.roundId, rooms = #owners, voters = #voters })
end

-- A spectator who arrives mid-Tour gets a compressed schedule of their own.
function Controller._lateTour(self: Controller, id: number, now: number)
	if self.tourEndsAt == nil then
		return
	end
	local existing = self.tourPayloads[id]
	local p = self.participants[id]
	if existing ~= nil then
		self:_send(p, "TourSchedule", existing) -- rejoined: same tokens
		return
	end
	local lt: any = self.cfg.lateTour or {}
	local perRoom = phaseValue(self, "TourPerRoom")
	local slots = Schedule.late(id, self:_roomOwners(), now, self.tourEndsAt :: number, {
		perRoom = math.min(perRoom, lt.maxPerRoom or perRoom),
		minPerRoom = lt.minPerRoom or 5,
		rng = self.deps.rng,
		tokenLength = self.cfg.tokenLength,
		tokenRng = self.deps.tokenRng,
		ownerOf = self.pairLead,
		used = self.usedTokens,
	})
	local m: { [string]: Schedule.Slot } = {}
	local payload = {}
	for _, s in slots do
		m[s.token] = s
		table.insert(payload, self:_slotPayload(s, p))
	end
	self.tokenIndex[id] = m
	self.tourPayloads[id] = payload
	self:_send(p, "TourSchedule", payload)
	self:_log("tour_late_join", { roundId = self.state.roundId, userId = id, rooms = #slots })
end

local function emptyBreakdowns(): (any, any)
	return {
		total = 0,
		tagCoverage = 0,
		paletteFit = 0,
		moodFit = 0,
		offThemePenalty = 0,
		tagHits = {},
		notes = {},
	}, { total = 0, checks = {}, completeness = 0 }
end

-- An entry for a room the scorer did not rank (Practice, or a missing entry).
function Controller._fallbackEntry(self: Controller, owner: number, ctx: RoundContext): any
	local info = safe(self, "scoreRoom", owner, ctx)
	local tm, craft = emptyBreakdowns()
	local name = "A Mystery Room"
	local submittedAt = 1e9
	if type(info) == "table" then
		tm = info.themeMatch or tm
		craft = info.craft or craft
		if type(info.roomName) == "string" and info.roomName ~= "" then
			name = info.roomName
		end
		submittedAt = info.submittedAt or submittedAt
	end
	local w: any = self.cfg.practiceWeights or {}
	local wt, wc = w.themeMatch or 0.625, w.craft or 0.375
	local score = ((tm.total or 0) * wt + (craft.total or 0) * wc) / math.max(wt + wc, 1e-9)
	return {
		ownerUserId = owner,
		roomName = name,
		rank = 0,
		finalScore = math.floor(score * 10 + 0.5) / 10,
		peerScore = 0,
		voteCount = 0,
		themeMatch = tm,
		craft = craft,
		submittedAt = submittedAt,
	}
end

-- Every toured room gets an entry (leavers included), annotated with variant info.
function Controller._finalizeEntries(
	self: Controller,
	result: RoundResult,
	ctx: RoundContext,
	rerankAll: boolean
)
	local have: { [number]: boolean } = {}
	for _, e in result.entries do
		have[e.ownerUserId] = true
	end
	local extra = {}
	for _, owner in ctx.roomOwners do
		if not have[owner] then
			table.insert(extra, self:_fallbackEntry(owner, ctx))
		end
	end
	table.sort(extra, function(a: any, b: any): boolean
		if a.finalScore ~= b.finalScore then
			return a.finalScore > b.finalScore
		end
		return a.ownerUserId < b.ownerUserId
	end)
	local entries = table.clone(result.entries)
	table.sort(entries, function(a: Types.RoundEntry, b: Types.RoundEntry): boolean
		return a.rank < b.rank
	end)
	for _, e in extra do
		table.insert(entries, e)
	end
	if rerankAll then
		table.sort(entries, function(a: any, b: any): boolean
			if a.finalScore ~= b.finalScore then
				return a.finalScore > b.finalScore
			end
			return a.ownerUserId < b.ownerUserId
		end)
	end
	local variant = self.state.variant
	for i, e in entries do
		local x: any = e
		x.rank = i
		local members = self:_membersOf(e.ownerUserId)
		x.members = table.clone(members)
		local left = true
		for _, m in members do
			if self.roster.present[m] then
				left = false
			end
		end
		x.left = left
		if variant == "twist" or variant == "secret" then
			x.twistMet = self.twistResults[e.ownerUserId] == true
		end
		if variant == "secret" then
			x.secret = Twists.public(self.secrets[e.ownerUserId])
		end
	end
	result.entries = entries
	local r: any = result
	r.variant = variant
	r.twist = if variant == "twist" then Twists.public(self.twist) else nil
end

function Controller._enterResults(self: Controller)
	local ctx = self:getContext()
	local result: RoundResult? = nil
	local practice = self.state.mode ~= "Competitive"
	if not practice then
		result = safe(self, "computeResults", ctx)
	else
		result = safe(self, "practiceResults", ctx)
		if result ~= nil then
			(result :: RoundResult).voterRewards = {} -- never rewards in Practice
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
	self:_finalizeEntries(final, ctx, practice and result == nil)
	if not practice and result ~= nil then
		safe(self, "grantRewards", final, ctx)
	end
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
	self:_log("round_end", {
		roundId = final.roundId,
		mode = final.mode,
		entries = #final.entries,
		variant = self.state.variant,
	})
	if self.state.variant == "tournament" and self.series ~= nil then
		local s = self.series :: Series.Series
		local d = Variants.def(self.cfg.variants, "tournament")
		Series.record(s, final, {
			pointsByRank = d.pointsByRank or { 10, 8, 6, 5, 4, 3, 2, 1 },
			participationPoints = d.participationPoints,
			membersOf = function(owner: number): { number }
				return self:_membersOf(owner)
			end,
		})
		if Series.done(s) then
			self:_finishSeries()
		else
			self.seriesLast = Series.payload(s, false)
			self:_sendAll("SeriesStandings", self.seriesLast)
		end
	end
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
		variant = new.variant,
		builders = Roster.eligibleCount(self.roster, self.cfg.maxBuilders),
	})
	local phase = new.phase
	if phase == "Intermission" then
		self:_enterIntermission(restart)
	elseif phase == "Briefing" then
		self:_enterBriefing()
	elseif phase == "Lockout" then
		safe(self, "lockAll")
		self:_evaluateTwists()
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
	local variant: string? = nil
	local overrides: Machine.Overrides? = nil
	if s.phase == "Intermission" then
		builderCount = Roster.eligibleCount(self.roster, self.cfg.maxBuilders)
		if now >= s.endsAt and builderCount > 0 and #self.choices > 0 then
			variant, overrides = self:_decideVariant(builderCount)
		end
	else
		builderCount = #Roster.roomOwners(self.roster)
	end
	local nextState = Machine.next(s, {
		now = now,
		builderCount = builderCount,
		roomCount = if s.phase == "Lockout" then #self:_roomOwners() else nil,
		canStart = #self.choices > 0,
		variant = variant,
		overrides = overrides,
	}, self.cfg)
	if nextState ~= s then
		self:_transition(s, nextState, now)
	end
	local cur = self.state
	if
		cur.variant == "twist"
		and not self.twistDealt
		and (cur.phase == "Build" or cur.phase == "Practice")
	then
		local frac = Variants.def(self.cfg.variants, "twist").dealAtFraction or 0.4
		if now >= cur.startedAt + frac * (cur.endsAt - cur.startedAt) then
			self:_dealTwist(now)
		end
	end
end

function Controller.join(self: Controller, p: Participant, now: number): Roster.Role
	local id = self.deps.userIdOf(p)
	self.participants[id] = p
	local role = Roster.join(self.roster, id)
	if self.roster.locked and role == "spectator" then
		self.lateAfterLock[id] = true
	end
	self:_log(
		"round_presence",
		{ roundId = self.state.roundId, userId = id, role = role, phase = self.state.phase }
	)
	self:_send(p, "PhaseChanged", self:getPhaseInfo(id))
	if role ~= "freeplay" then
		if self.state.phase == "Intermission" then
			if next(self.variantBallot) == nil then
				self:_pickVariants() -- more players can unlock duo / tournament
				self:_sendAll("VariantChoices", self:_variantPayload())
			else
				self:_send(p, "VariantChoices", self:_variantPayload())
			end
			self:_send(p, "ThemeChoices", themeChoicePayload(self.choices))
		elseif self.briefing then
			self:_send(p, "Briefing", self.briefing)
			local tw = self:twistFor(id)
			if tw ~= nil then
				self:_send(p, "TwistDealt", tw)
			end
		end
		if self.seriesLast ~= nil then
			self:_send(p, "SeriesStandings", self.seriesLast)
		end
		if self.state.phase == "Tour" and role == "spectator" then
			self:_lateTour(id, now)
		end
	end
	return role
end

-- Party queue: a and b are friends on this server. A late friend of a builder
-- who arrives during Briefing (solo variants only) still gets to build.
function Controller.linkFriends(self: Controller, a: number, b: number, _now: number)
	if a == b or type(a) ~= "number" or type(b) ~= "number" then
		return
	end
	Party.link(self.party, a, b)
	local pc: any = self.cfg.party or {}
	if pc.enabled == false or pc.joinDuringBriefing == false or self.state.phase ~= "Briefing" then
		return
	end
	if self.state.variant == "duo" or self.state.variant == "remix" then
		return
	end
	for _, pair in { { a, b }, { b, a } } do
		local newcomer, friend = pair[1], pair[2]
		if
			self.lateAfterLock[newcomer]
			and Roster.role(self.roster, friend) == "builder"
			and #Roster.list(self.roster, "builder") < self.cfg.maxBuilders
			and Roster.promote(self.roster, newcomer)
		then
			self.lateAfterLock[newcomer] = nil
			local p = self.participants[newcomer]
			safe(self, "createRooms", { p }, self.templateId :: string, self.size :: string, self.state.mode)
			if self.state.variant == "secret" then
				self:_dealSecrets({ newcomer })
			end
			self:_send(p, "PhaseChanged", self:getPhaseInfo(newcomer))
			self:_log("party_join", { roundId = self.state.roundId, userId = newcomer, friend = friend })
		end
	end
end

function Controller.leave(self: Controller, p: Participant, _now: number)
	local id = self.deps.userIdOf(p)
	local wasFreeplay = self.freeplay[id] ~= nil
	local res = Roster.leave(self.roster, id, self.state.phase, function(): number
		local c = safe(self, "completeness", self.pairLead[id] or id)
		return if type(c) == "number" then c else 0
	end, self.cfg)
	local lead = self.pairLead[id]
	if lead ~= nil then
		-- duo: the shared room stays while any member is still building
		local partnerBuilding = false
		for _, m in self.pairMembers[lead] or {} do
			if m ~= id and self.roster.builders[m] then
				partnerBuilding = true
			end
		end
		if res.keepRoom then
			self.roster.keptRooms[id] = true
		elseif res.wasBuilder and not partnerBuilding then
			local anyKept = false
			for _, m in self.pairMembers[lead] or {} do
				if self.roster.keptRooms[m] then
					anyKept = true
				end
			end
			if not anyKept then
				safe(self, "dropRoom", lead)
			end
		end
	elseif (res.wasBuilder and not res.keepRoom) or wasFreeplay then
		safe(self, "dropRoom", id)
	end
	self.freeplay[id] = nil
	self.ballot[id] = nil
	self.variantBallot[id] = nil
	self.participants[id] = nil
	self.lateAfterLock[id] = nil
	Party.remove(self.party, id)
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
	if #self.choices <= 1 then
		return false -- host-picked theme: nothing to vote on
	end
	return ThemePicker.vote(self.ballot, id, choice, #self.choices)
end

function Controller.voteVariant(self: Controller, p: Participant, choice: number): boolean
	local id = self.deps.userIdOf(p)
	if self.state.phase ~= "Intermission" or self.freeplay[id] or not self.roster.present[id] then
		return false
	end
	if self.variantPinned then
		return false
	end
	return ThemePicker.vote(self.variantBallot, id, choice, #self.variantChoices)
end

-- VIP host settings. The caller has already checked the private server owner.
function Controller.setHost(
	self: Controller,
	req: HostSettings.Request
): (boolean, string?, HostSettings.Settings)
	local hs: any = self.cfg.hostSettings or {}
	local ok, reason, settings = HostSettings.apply(self.host, req, {
		buildRange = hs.buildSeconds or { 60, 600 },
		themes = self.deps.themes,
		today = self.deps.today(),
		isAvailable = ThemePicker.isAvailable,
		isVariant = Variants.isVariant,
	})
	if not ok then
		return false, reason, settings
	end
	self.host = settings
	self:_log("host_settings", {
		buildSeconds = settings.buildSeconds,
		variant = settings.variant,
		themeId = settings.themeId,
	})
	if self.state.phase == "Intermission" then
		self:_pickThemes()
		if self.series == nil then
			self:_pickVariants()
		end
		self:_sendAll("ThemeChoices", themeChoicePayload(self.choices))
		self:_sendAll("VariantChoices", self:_variantPayload())
	end
	return true, nil, settings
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
