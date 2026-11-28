--!strict
--[[
	Round service — thin Roblox shell around Shared/Round/Controller (pure).

	Interface (docs/CONVENTIONS.md):
	  Round:getPhase(player?) -> RoundPhase      also Net's phase provider
	  Round:getContext() -> { roundId, phase, mode, theme, templateId, size,
	                          builders: {Player}, spectators: {Player},
	                          roomOwners: {UserId}, tourStartsAt, tourEndsAt }
	  Round:resolveToken(voter: Player, token) -> { ownerUserId, startsAt, endsAt,
	                          voteClosesAt, isOwn }?
	  Round.PhaseChanged (info: PhaseInfo, previous: PhaseInfo)
	  Round.RoundEnded (result: RoundResult)        server copy, flaggedVoters intact
	Extra (bots / tooling):
	  Round:addParticipant(p), Round:removeParticipant(p), Round:voteTheme(p, choice),
	  Round:voteVariant(p, choice), Round:getTwistFor(userId) -> { roundId, card, kind }?,
	  Round:getTourFor(userId) -> { TourSlot }?, Round:now() -> number,
	  Round:getVariant() -> RoundVariant, Round:linkFriends(a, b)
	Wave 2 remotes: VoteVariantChoice, HostSettings (VIP owner only); server->client
	VariantChoices, TwistDealt, SeriesStandings (fired by the Controller).
	Party queue: on join, FollowUserId and Player:IsFriendsWith (background,
	pcall'd) link friends so they land in the same round group.

	Every call into Room / Scoring / Economy / Moderation / Telemetry is made
	through `call`, which tolerates a missing service or method; the Controller
	additionally pcalls every hook, so no other service can stop the loop.
]]
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controller = require(Shared:WaitForChild("Round"):WaitForChild("Controller")) :: any
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Net = require(script.Parent.Parent:WaitForChild("Net")) :: any
local Services = require(script.Parent.Parent:WaitForChild("Services")) :: any

local Round = { Priority = 50 }
Round.PhaseChanged = Signal.new()
Round.RoundEnded = Signal.new()

local controller: any = nil

local function now(): number
	return workspace:GetServerTimeNow()
end

local function tryService(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

-- Calls svc:method(...) if both exist; returns nil otherwise. Errors propagate
-- to the Controller, which pcalls every hook and logs round_hook_error.
local function call(name: string, method: string, ...: any): any
	local svc = tryService(name)
	if svc == nil then
		return nil
	end
	local fn = svc[method]
	if type(fn) ~= "function" then
		return nil
	end
	return fn(svc, ...)
end

local function isPlayer(p: any): boolean
	return typeof(p) == "Instance" and p:IsA("Player")
end

local function today(): string
	local t = os.date("!*t") :: any
	return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

local function roomOf(userId: number): any
	return call("Room", "getRoomByUserId", userId)
end

local catalogCache: any = nil
local function catalog(): any
	if catalogCache == nil then
		local CatalogModule = require(Shared:WaitForChild("Catalog")) :: any
		catalogCache = CatalogModule.new(Config.items())
	end
	return catalogCache
end

-- The pure Craft engine (interface: Craft.compute(...) -> CraftBreakdown), or nil.
local function craftOf(room: any): any
	local folder = Shared:FindFirstChild("Scoring")
	local craftModule = folder and folder:FindFirstChild("Craft")
	local template = Config.templates()[room.templateId]
	if craftModule == nil or template == nil then
		return nil
	end
	local Craft = (require :: any)(craftModule)
	return Craft.compute(room, catalog(), template, Config.get("scoring"))
end

local function completenessOf(userId: number): number
	local room = roomOf(userId)
	if room == nil then
		return 0
	end
	local scoring = tryService("Scoring")
	if scoring and type(scoring.completeness) == "function" then
		return scoring:completeness(room)
	end
	local craft = craftOf(room)
	return if craft then craft.completeness else 0
end

-- Practice / missing-entry scoring for one room (no votes, no persistence).
local function scoreRoom(ownerUserId: number, ctx: any): any
	local room = roomOf(ownerUserId)
	if room == nil then
		return nil
	end
	local out: any = { submittedAt = room.submittedAt }
	local scoring = tryService("Scoring")
	if scoring and type(scoring.themeMatchFor) == "function" and ctx.theme ~= nil then
		local ok, tm = pcall(scoring.themeMatchFor, scoring, room, ctx.theme)
		if ok then
			out.themeMatch = tm
		end
	end
	local okC, craft = pcall(craftOf, room)
	if okC then
		out.craft = craft
	end
	local okN, name = pcall(call, "Moderation", "filteredRoomName", ownerUserId)
	if okN and type(name) == "string" then
		out.roomName = name
	end
	return out
end

-- Remix fallback until Room:seedRoom exists: one non-undoable command through
-- Room:apply, so the seeded room keeps competitive lock semantics.
local function seedViaApply(roomSvc: any, p: any, seed: any): boolean
	local function copy(v: any): any
		if type(v) ~= "table" then
			return v
		end
		local t = {}
		for k, x in v do
			t[k] = copy(x)
		end
		return t
	end
	local res = roomSvc:apply(p, {
		name = "remix_seed",
		apply = function(state: any): (boolean, string?, number?)
			if state.templateId ~= seed.templateId or state.size ~= seed.size then
				return false, "template_mismatch", nil
			end
			state.items = copy(seed.items)
			state.nextUid = math.max(state.nextUid or 1, seed.nextUid or 1)
			state.itemCount = seed.itemCount
			state.lightCount = seed.lightCount
			return true, nil, nil
		end,
		revert = function(_state: any) end, -- the seed is the starting point: undo stops here
	})
	return type(res) == "table" and res.ok == true
end

-- Room:snapshot / Room:resultsSnapshot take the viewer (Player or bot table)
-- and cache per viewer themselves; resultsSnapshot includes drawings.
local function snapshotFor(ownerUserId: number, viewer: any): any
	return call("Room", "snapshot", ownerUserId, viewer)
end

local function resultsSnapshotFor(ownerUserId: number, viewer: any): any
	local room = tryService("Room")
	if room ~= nil and type(room.resultsSnapshot) == "function" then
		return room:resultsSnapshot(ownerUserId, viewer)
	end
	return snapshotFor(ownerUserId, viewer)
end

local hooks = {
	createRooms = function(builders: { any }, templateId: string, size: string, mode: string)
		call("Room", "createRooms", builders, templateId, size, mode)
	end,
	lockAll = function()
		call("Room", "lockAll")
	end,
	clearAll = function(keepUserIds: { number })
		call("Room", "clearAll", keepUserIds)
	end,
	hasRoom = function(userId: number): boolean
		local room = tryService("Room")
		if room == nil or type(room.getRoomByUserId) ~= "function" then
			return true -- no Room service: keep the loop observable with placeholder rooms
		end
		return room:getRoomByUserId(userId) ~= nil
	end,
	dropRoom = function(userId: number)
		call("Room", "dropRoom", userId)
	end,
	completeness = completenessOf,
	scoreRoom = scoreRoom,
	getRoom = roomOf,
	createSharedRoom = function(players: { any }, templateId: string, size: string, mode: string): boolean
		local room = tryService("Room")
		if room == nil or type(room.createSharedRoom) ~= "function" then
			return false -- interface request: Room:createSharedRoom; pairs fall back to solo rooms
		end
		local res = room:createSharedRoom(players, templateId, size, mode)
		return res ~= false
	end,
	seedRoom = function(p: any, seed: any): boolean
		local room = tryService("Room")
		if room == nil then
			return false
		end
		if type(room.seedRoom) == "function" then
			return room:seedRoom(p.UserId, seed) ~= false
		end
		if type(room.apply) == "function" then
			return seedViaApply(room, p, seed)
		end
		return false
	end,
	practiceResults = function(ctx: any): any
		return call("Scoring", "practiceResults", ctx)
	end,
	snapshot = snapshotFor,
	resultsSnapshot = resultsSnapshotFor,
	createFreeplayRoom = function(p: any, templateId: string, size: string)
		local room = tryService("Room")
		if room == nil then
			return
		end
		if type(room.createFreeplayRoom) == "function" then
			room:createFreeplayRoom(p, templateId, size)
		elseif type(room.createRooms) == "function" then
			room:createRooms({ p }, templateId, size, "Freeplay")
		end
	end,
	beginRound = function(ctx: any)
		call("Scoring", "beginRound", ctx)
	end,
	computeResults = function(ctx: any): any
		return call("Scoring", "computeResults", ctx)
	end,
	grantRewards = function(result: any, ctx: any)
		call("Economy", "grantRoundRewards", result, ctx)
	end,
	log = function(event: string, fields: { [string]: any })
		local uid = fields.userId
		local player = if type(uid) == "number" and uid > 0 then Players:GetPlayerByUserId(uid) else nil
		call("Telemetry", "log", event, fields, player)
	end,
	send = function(p: any, remote: string, payload: any)
		if isPlayer(p) and p.Parent ~= nil then
			Net.fire(remote, p, payload)
		end
	end,
	warn = function(msg: string)
		warn(msg)
	end,
}

local function guarded(label: string, fn: (...any) -> ...any, ...: any): any
	local ok, result = pcall(fn, ...)
	if not ok then
		warn(`[Round] {label} failed: {result}`)
		return nil
	end
	return result
end

-- ------------------------------------------------------------ interface

function Round:getPhase(player: any?): string
	if controller == nil then
		return "Intermission"
	end
	return controller:getPhase(if player ~= nil then player.UserId else nil)
end

function Round:getContext(): any
	return controller:getContext()
end

function Round:resolveToken(voter: any, token: string): any
	if controller == nil or voter == nil or type(token) ~= "string" then
		return nil
	end
	return controller:resolveToken(voter.UserId, token)
end

function Round:now(): number
	return now()
end

function Round:addParticipant(p: any): string?
	return guarded("join", controller.join, controller, p, now())
end

function Round:removeParticipant(p: any)
	guarded("leave", controller.leave, controller, p, now())
end

function Round:voteTheme(p: any, choice: number): boolean
	return controller:voteTheme(p, choice)
end

function Round:getTourFor(userId: number): { any }?
	return controller.tourPayloads[userId]
end

function Round:voteVariant(p: any, choice: number): boolean
	return controller:voteVariant(p, choice)
end

function Round:getTwistFor(userId: number): any
	return controller:twistFor(userId)
end

-- Full card (with its check) for server-side tools such as Bots. Never send this.
function Round:getTwistCardFor(userId: number): any
	return controller:twistCardFor(userId)
end

function Round:getVariant(): string
	return if controller then controller.state.variant else "classic"
end

function Round:linkFriends(a: number, b: number)
	guarded("linkFriends", controller.linkFriends, controller, a, b, now())
end

local function isHost(player: Player): boolean
	local owner = game.PrivateServerOwnerId
	return game.PrivateServerId ~= "" and owner ~= 0 and player.UserId == owner
end

-- Party queue (light): FollowUserId now, IsFriendsWith in the background.
local function detectFriends(player: Player)
	local follow = player.FollowUserId
	if type(follow) == "number" and follow > 0 and Players:GetPlayerByUserId(follow) then
		Round:linkFriends(player.UserId, follow)
	end
	task.spawn(function()
		for _, other in Players:GetPlayers() do
			if other ~= player and player.Parent ~= nil then
				local ok, friends = pcall(player.IsFriendsWith, player, other.UserId)
				if ok and friends then
					Round:linkFriends(player.UserId, other.UserId)
				end
			end
		end
	end)
end

-- ------------------------------------------------------------ lifecycle

function Round:Init()
	local cfg = Config.get("round")
	-- Studio bot tests: workspace attribute SpruceUpBotsVariant pins a variant.
	local pin = workspace:GetAttribute("SpruceUpBotsVariant")
	if
		game:GetService("RunService"):IsStudio()
		and type(pin) == "string"
		and type(cfg.variants) == "table"
	then
		cfg = table.clone(cfg)
		cfg.variants = table.clone(cfg.variants)
		cfg.variants.pinned = pin
		warn("[Round] Studio: variant pinned to " .. pin)
	end
	local orderRandom = Random.new()
	local tokenRandom = Random.new()
	local guid = string.gsub(HttpService:GenerateGUID(false), "-", "")
	local okTw, twists = pcall(Config.get, "twists") -- data/twists.json (Content); fallback in round.json
	local okLim, limits = pcall(Config.get, "limits")
	controller = Controller.new({
		cfg = cfg,
		themes = Config.themes(),
		templates = Config.templates(),
		rng = function(a: number, b: number): number
			return orderRandom:NextInteger(a, b)
		end,
		tokenRng = function(a: number, b: number): number
			return tokenRandom:NextInteger(a, b)
		end,
		idPrefix = string.sub(guid, 1, 8),
		today = today,
		userIdOf = function(p: any): number
			return p.UserId
		end,
		hooks = hooks,
		now = now(),
		catalog = catalog(),
		limits = if okLim then limits else nil,
		twists = if okTw then twists else nil,
	})
	controller.PhaseChanged:connect(function(info: any, previous: any)
		Round.PhaseChanged:fire(info, previous)
	end)
	controller.RoundEnded:connect(function(result: any)
		Round.RoundEnded:fire(result)
	end)

	-- Net currently calls the provider with no argument (global phase). If it
	-- passes the player, freeplayers get "Freeplay" (interface request).
	Net.setPhaseProvider(function(player: Player?): string
		return Round:getPhase(player)
	end)

	Net.handle("VoteThemeChoice", function(player: Player, payload: any)
		controller:voteTheme(player, payload.choice)
	end)
	Net.handle("SetMode", function(player: Player, payload: any): any
		return controller:setMode(player, payload.mode, now())
	end)
	Net.handle("GetRoundState", function(player: Player): any
		return controller:stateFor(player.UserId)
	end)
	Net.handle("VoteVariantChoice", function(player: Player, payload: any)
		controller:voteVariant(player, payload.choice)
	end)
	Net.handle("HostSettings", function(player: Player, payload: any): any
		if not isHost(player) then
			return { ok = false, reason = "not_host" }
		end
		local ok, reason, settings = controller:setHost(payload)
		return { ok = ok, reason = reason, settings = settings }
	end)
end

function Round:Start()
	for _, p in Players:GetPlayers() do
		Round:addParticipant(p)
		detectFriends(p)
	end
	Players.PlayerAdded:Connect(function(p: Player)
		Round:addParticipant(p)
		detectFriends(p)
	end)
	Players.PlayerRemoving:Connect(function(p: Player)
		Round:removeParticipant(p)
	end)

	local tickSeconds = Config.get("round").tickSeconds or 0.25
	while true do
		guarded("tick", controller.tick, controller, now())
		task.wait(tickSeconds)
	end
end

return Round
