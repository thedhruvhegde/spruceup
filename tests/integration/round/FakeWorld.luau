--!strict
--[[
	Test double for everything the Round Controller talks to: fake Room,
	Scoring, Economy, Telemetry and Net hooks, plus a tiny driver that steps the
	clock and makes fake players act (theme votes, star votes, leaves, joins).
	Not a spec; required by tests/**/round specs.
]]
local Controller = require("../../../src/shared/Round/Controller")
local Rng = require("../../../src/shared/Round/Rng")
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")
local State = require("../../../src/shared/Room/State")

local FakeWorld = {}

local function theme(id: string, difficulty: number, template: string): any
	return {
		id = id,
		title = "Theme " .. id,
		blurb = "blurb " .. id,
		family = "cozy",
		requiredTags = {},
		bonusTags = {},
		offThemeTags = {},
		palette = { hueRanges = {}, saturation = { 0, 1 } },
		mood = { brightness = { 0, 1 }, warmth = { 0, 1 } },
		difficulty = difficulty,
		template = template,
		moodBoard = { "candle_cluster" },
	}
end

function FakeWorld.themes(): { [string]: any }
	local out = {}
	local templates = { "square_small", "long_rect", "attic" }
	for i = 1, 10 do
		local id = "theme_" .. i
		out[id] = theme(id, (i - 1) % 5 + 1, templates[(i - 1) % 3 + 1])
	end
	return out
end

export type World = {
	controller: any,
	now: number,
	rng: Rng.Rng,
	players: { [number]: any },
	sent: { [number]: { { remote: string, payload: any } } },
	rooms: { [number]: { locked: boolean, completeness: number, mode: string } },
	logs: { { event: string, fields: { [string]: any } } },
	warnings: { string },
	votes: { { voter: number, owner: number, stars: number, dwell: number, roundId: string } },
	voted: { [string]: boolean },
	calls: { [string]: number },
	dropped: { number },
	results: { any },
	phases: { { roundId: string, phase: string, mode: string, startedAt: number, endsAt: number } },
	states: { [number]: any }, -- room owner -> RoomState
	shareOf: { [number]: number }, -- duo member -> room owner
	seeded: { [number]: any },
	catalog: any,
}

-- Round config with the variant pinned (default "classic"); variant = false keeps data/round.json as is.
function FakeWorld.cfg(variant: (string | boolean)?, patch: ((any) -> ())?): any
	local base = Config.get("round")
	local cfg = table.clone(base)
	cfg.variants = table.clone(base.variants)
	if variant ~= false then
		cfg.variants.pinned = if type(variant) == "string" then variant else "classic"
	end
	if patch then
		patch(cfg)
	end
	return cfg
end

function FakeWorld.new(opts: {
	cfg: any?,
	hooks: any?,
	seed: number?,
	themes: any?,
	variant: string?,
	deps: any?,
}?): World
	local o: any = opts or {}
	local cfg = o.cfg or FakeWorld.cfg(o.variant)
	local world: World = {
		controller = nil,
		now = 1000,
		rng = Rng.seeded((o.seed or 1) + 17),
		players = {},
		sent = {},
		rooms = {},
		logs = {},
		warnings = {},
		votes = {},
		voted = {},
		calls = {},
		dropped = {},
		results = {},
		phases = {},
		states = {},
		shareOf = {},
		seeded = {},
		catalog = Catalog.new(Config.items()),
	}
	local templatesAll = Config.templates()
	local function newState(id: number, templateId: string, size: string): any
		return State.new(id, templateId, size, templatesAll[templateId])
	end
	local function count(name: string)
		world.calls[name] = (world.calls[name] or 0) + 1
	end
	local hooks = o.hooks
	if hooks == nil then
		hooks = {
			createRooms = function(builders, templateId, size, mode)
				count("createRooms")
				for _, p in builders do
					world.rooms[p.UserId] =
						{ locked = false, completeness = p.completeness or 0.8, mode = mode }
					world.states[p.UserId] = newState(p.UserId, templateId, size)
				end
			end,
			createSharedRoom = if o.noShared
				then nil
				else function(players, templateId, size, mode): boolean
					count("createSharedRoom")
					local lead = players[1].UserId
					world.rooms[lead] =
						{ locked = false, completeness = players[1].completeness or 0.8, mode = mode }
					world.states[lead] = newState(lead, templateId, size)
					for _, p in players do
						world.shareOf[p.UserId] = lead
					end
					return true
				end,
			seedRoom = function(p: any, room: any): boolean
				count("seedRoom")
				local copy = State.clone(room)
				copy.ownerUserId = p.UserId
				world.states[p.UserId] = copy
				world.seeded[p.UserId] = copy
				return true
			end,
			getRoom = function(id: number): any
				return world.states[id]
			end,
			scoreRoom = function(owner: number, _ctx: any): any
				count("scoreRoom")
				return {
					roomName = "room " .. owner,
					themeMatch = { total = 40 + owner % 7 },
					craft = { total = 30 },
				}
			end,
			lockAll = function()
				count("lockAll")
				for _, r in world.rooms do
					r.locked = true
				end
			end,
			clearAll = function(keep: { number })
				count("clearAll")
				for id in world.rooms do
					if table.find(keep, id) == nil then
						world.rooms[id] = nil
					end
				end
				for id in world.states do
					if world.rooms[id] == nil then
						world.states[id] = nil
					end
				end
				table.clear(world.shareOf)
			end,
			hasRoom = function(id: number): boolean
				return world.rooms[id] ~= nil
			end,
			dropRoom = function(id: number)
				count("dropRoom")
				table.insert(world.dropped, id)
				world.rooms[id] = nil
				world.states[id] = nil
			end,
			completeness = function(id: number): number
				local r = world.rooms[id]
				return if r then r.completeness else 0
			end,
			snapshot = function(owner: number, _viewer: any): any
				return {
					name = "room",
					themeId = "",
					moodBadge = "cozy",
					encoded = tostring(owner),
					blurCanvases = false,
				}
			end,
			resultsSnapshot = function(owner: number, _viewer: any): any
				return {
					name = "room",
					themeId = "",
					moodBadge = "cozy",
					encoded = "results:" .. owner,
					blurCanvases = false,
				}
			end,
			createFreeplayRoom = function(p: any, _t: string, _s: string)
				count("createFreeplayRoom")
				world.rooms[p.UserId] = { locked = false, completeness = 0, mode = "Freeplay" }
			end,
			beginRound = function(_ctx)
				count("beginRound")
			end,
			computeResults = function(ctx): any
				count("computeResults")
				local sums: { [number]: { n: number, s: number } } = {}
				for _, v in world.votes do
					if v.roundId == ctx.roundId then
						local e = sums[v.owner] or { n = 0, s = 0 }
						e.n += 1
						e.s += v.stars
						sums[v.owner] = e
					end
				end
				local entries = {}
				for _, owner in ctx.roomOwners do
					local e = sums[owner] or { n = 0, s = 0 }
					table.insert(entries, {
						ownerUserId = owner,
						roomName = "room",
						rank = 0,
						finalScore = if e.n > 0 then e.s / e.n * 20 else 0,
						peerScore = 0,
						voteCount = e.n,
						themeMatch = {},
						craft = {},
						submittedAt = 0,
					})
				end
				table.sort(entries, function(a: any, b: any): boolean
					return a.finalScore > b.finalScore
				end)
				local rewards = {}
				for i, e in entries do
					e.rank = i
				end
				for _, p in ctx.builders do
					table.insert(
						rewards,
						{ userId = p.UserId, fairJudgeMultiplier = 1, judgeXp = 1, coins = 1 }
					)
				end
				for _, p in ctx.spectators do
					table.insert(
						rewards,
						{ userId = p.UserId, fairJudgeMultiplier = 1, judgeXp = 1, coins = 1 }
					)
				end
				return {
					roundId = ctx.roundId,
					themeId = if ctx.theme then ctx.theme.id else "",
					templateId = ctx.templateId,
					mode = ctx.mode,
					entries = entries,
					voterRewards = rewards,
					flaggedVoters = { -999 },
				}
			end,
			grantRewards = function(_result, _ctx)
				count("grantRewards")
			end,
			log = function(event: string, fields: { [string]: any })
				table.insert(world.logs, { event = event, fields = fields })
			end,
			send = function(p: any, remote: string, payload: any)
				local box = world.sent[p.UserId]
				if box == nil then
					box = {}
					world.sent[p.UserId] = box
				end
				table.insert(box, { remote = remote, payload = payload })
			end,
			warn = function(msg: string)
				table.insert(world.warnings, msg)
			end,
		}
	end
	world.controller = Controller.new({
		cfg = cfg,
		themes = o.themes or FakeWorld.themes(),
		templates = Config.templates(),
		catalog = world.catalog,
		limits = Config.get("limits"),
		twists = o.twists,
		rng = Rng.seeded(o.seed or 1),
		tokenRng = Rng.seeded((o.seed or 1) * 31 + 7),
		idPrefix = "test",
		today = function()
			return "2026-11-28"
		end,
		userIdOf = function(p: any): number
			return p.UserId
		end,
		hooks = hooks,
		now = world.now,
	})
	world.controller.PhaseChanged:connect(function(info: any)
		table.insert(world.phases, info)
	end)
	world.controller.RoundEnded:connect(function(result: any)
		table.insert(world.results, result)
	end)
	return world
end

function FakeWorld.join(world: World, id: number, completeness: number?): any
	local p = { UserId = id, Name = "P" .. id, completeness = completeness }
	world.players[id] = p
	world.controller:join(p, world.now)
	return p
end

function FakeWorld.leave(world: World, id: number)
	local p = world.players[id]
	world.players[id] = nil
	world.controller:leave(p, world.now)
end

function FakeWorld.lastSent(world: World, id: number, remote: string): any
	local box = world.sent[id] or {}
	for i = #box, 1, -1 do
		if box[i].remote == remote then
			return box[i].payload
		end
	end
	return nil
end

-- Fake players act for the current instant.
local function act(world: World)
	local c = world.controller
	local phase = c.state.phase
	if phase == "Intermission" then
		for id, p in world.players do
			if world.rng(1, 20) == 1 then
				c:voteTheme(p, world.rng(1, 3))
			end
			if not c.variantPinned and world.rng(1, 20) == 1 then
				c:voteVariant(p, world.rng(1, #c.variantChoices))
			end
			local _ = id
		end
	elseif phase == "Tour" then
		for id in world.players do
			local slots = FakeWorld.lastSent(world, id, "TourSchedule")
			if slots and c:getPhase(id) == "Tour" then
				for _, s in slots do
					local key = c.state.roundId .. ":" .. s.token
					if not world.voted[key] and world.now >= s.startsAt + 4 and world.now < s.endsAt then
						world.voted[key] = true
						local r = c:resolveToken(id, s.token)
						assert(r ~= nil, "token from own schedule must resolve")
						if not r.isOwn then
							table.insert(world.votes, {
								voter = id,
								owner = r.ownerUserId,
								stars = world.rng(1, 5),
								dwell = world.now - r.startsAt,
								roundId = c.state.roundId,
							})
						end
					end
				end
			end
		end
	end
end

-- Step the clock by dt seconds at a time, `steps` times, calling onStep first.
function FakeWorld.run(world: World, seconds: number, dt: number, onStep: ((World) -> ())?)
	local stop = world.now + seconds
	while world.now < stop do
		if onStep then
			onStep(world)
		end
		act(world)
		world.controller:tick(world.now)
		world.now += dt
	end
end

-- Run until `n` more rounds have ended (results fired) and the next Intermission began.
function FakeWorld.runRounds(world: World, n: number, dt: number, onStep: ((World) -> ())?, limit: number?)
	local target = #world.results + n
	local guard = 0
	while #world.results < target or world.controller.state.phase ~= "Intermission" do
		if onStep then
			onStep(world)
		end
		act(world)
		world.controller:tick(world.now)
		world.now += dt
		guard += 1
		assert(guard < (limit or 200000), "simulation did not finish")
	end
end

return FakeWorld
