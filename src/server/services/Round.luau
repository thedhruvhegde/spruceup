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
	  Round:getTourFor(userId) -> { TourSlot }?, Round:now() -> number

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

local function completenessOf(userId: number): number
	local room = roomOf(userId)
	if room == nil then
		return 0
	end
	local scoring = tryService("Scoring")
	if scoring and type(scoring.completeness) == "function" then
		return scoring:completeness(room)
	end
	-- Fallback: the pure Craft engine (interface: Craft.compute(...).completeness).
	local folder = Shared:FindFirstChild("Scoring")
	local craftModule = folder and folder:FindFirstChild("Craft")
	if craftModule == nil then
		return 0
	end
	local Craft = (require :: any)(craftModule)
	local items = Config.items()
	local catalog = {
		get = function(_: any, id: string): any
			return items[id]
		end,
	}
	local template = Config.templates()[room.templateId]
	return Craft.compute(room, catalog, template, Config.get("scoring")).completeness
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

-- ------------------------------------------------------------ lifecycle

function Round:Init()
	local cfg = Config.get("round")
	local orderRandom = Random.new()
	local tokenRandom = Random.new()
	local guid = string.gsub(HttpService:GenerateGUID(false), "-", "")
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
end

function Round:Start()
	for _, p in Players:GetPlayers() do
		Round:addParticipant(p)
	end
	Players.PlayerAdded:Connect(function(p: Player)
		Round:addParticipant(p)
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
