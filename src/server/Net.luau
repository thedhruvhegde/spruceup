--!strict
--[[
	Server Net — the ONLY server module that touches RemoteEvents/Functions.

	Net.handle(name, fn(player, payload) -> any)   -- register client->server handler
	Net.fire(name, player, payload)                 -- server->client to one
	Net.fireAll(name, payload)
	Net.fireList(name, players, payload)
	Net.setPhaseProvider(fn(player) -> string)      -- per-player phase (Freeplay players are always "Freeplay")
	Net.onAnomaly(fn(player, remote, reason, detail))  -- Telemetry hook

	Remotes are created from Shared/Remotes/Definitions under ReplicatedStorage.Remotes.
	Handlers for Functions return a value; errors inside handlers are caught and
	turned into { ok = false, reason = "server_error" }.
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Definitions = require(Shared:WaitForChild("Remotes"):WaitForChild("Definitions")) :: any
local NetGate = require(Shared:WaitForChild("NetGate")) :: any

local Net = {}

local gate = NetGate.new(Definitions)
local folder = Instance.new("Folder")
folder.Name = "Remotes"
local remotes: { [string]: Instance } = {}
local handlers: { [string]: (Player, any) -> any } = {}
local phaseProvider: (Player?) -> string = function(_player: Player?)
	return "Intermission"
end
local anomalyHook: ((Player, string, string, string?) -> ())? = nil

local function rejected(player: Player, name: string, reason: string, detail: string?)
	if anomalyHook and reason ~= "wrong_phase" then
		task.spawn(anomalyHook, player, name, reason, detail)
	end
end

for name, def in Definitions do
	local r: Instance
	if def.kind == "Function" then
		r = Instance.new("RemoteFunction")
	else
		r = Instance.new("RemoteEvent")
	end
	r.Name = name
	r.Parent = folder
	remotes[name] = r
	if def.direction == "ServerToClient" then
		-- Clients must never fire server->client remotes; count it as an anomaly.
		if def.kind == "Event" then
			(r :: RemoteEvent).OnServerEvent:Connect(function(player: Player)
				gate.anomalies[player] = (gate.anomalies[player] or 0) + 1
				rejected(player, name, "wrong_direction", nil)
			end)
		end
	elseif def.direction == "ClientToServer" then
		if def.kind == "Function" then
			(r :: RemoteFunction).OnServerInvoke = function(player: Player, payload: any)
				local ok, reason, detail =
					gate:check(player, name, payload, phaseProvider(player), os.clock())
				if not ok then
					rejected(player, name, reason, detail)
					return { ok = false, reason = reason }
				end
				local h = handlers[name]
				if not h then
					return { ok = false, reason = "not_implemented" }
				end
				local success, result = pcall(h, player, payload)
				if not success then
					warn(`[Net] {name} handler error: {result}`)
					return { ok = false, reason = "server_error" }
				end
				return result
			end
		else
			(r :: RemoteEvent).OnServerEvent:Connect(function(player: Player, payload: any)
				local ok, reason, detail =
					gate:check(player, name, payload, phaseProvider(player), os.clock())
				if not ok then
					rejected(player, name, reason, detail)
					return
				end
				local h = handlers[name]
				if h then
					local success, err = pcall(h, player, payload)
					if not success then
						warn(`[Net] {name} handler error: {err}`)
					end
				end
			end)
		end
	end
end
folder.Parent = ReplicatedStorage

Players.PlayerRemoving:Connect(function(player)
	gate:forgetPlayer(player)
end)

function Net.handle(name: string, fn: (Player, any) -> any)
	assert(
		Definitions[name] and Definitions[name].direction == "ClientToServer",
		"Net.handle: bad remote " .. name
	)
	assert(handlers[name] == nil, "Net.handle: duplicate handler " .. name)
	handlers[name] = fn
end

local function event(name: string): RemoteEvent
	local def = Definitions[name]
	assert(
		def and def.direction == "ServerToClient" and def.kind == "Event",
		"Net: bad server->client event " .. name
	)
	return remotes[name] :: RemoteEvent
end

function Net.fire(name: string, player: Player, payload: any)
	event(name):FireClient(player, payload)
end

function Net.fireAll(name: string, payload: any)
	event(name):FireAllClients(payload)
end

function Net.fireList(name: string, players: { Player }, payload: any)
	local e = event(name)
	for _, p in players do
		e:FireClient(p, payload)
	end
end

function Net.setPhaseProvider(fn: (Player?) -> string)
	phaseProvider = fn
end

function Net.onAnomaly(fn: (Player, string, string, string?) -> ())
	anomalyHook = fn
end

function Net.anomalyCount(player: Player): number
	return gate.anomalies[player] or 0
end

return Net
