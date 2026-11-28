--!strict
--[[
	Telemetry service (QA & Security). Brief §18.

	Telemetry:log(event, fields, player?)
	  * event must be in Shared/Moderation/TelemetrySchema.events; unknown events are dropped
	  * fields are sanitized to the event's typed whitelist (no free text, no ids, no PII)
	  * buffered; flushed every cfg.flushSeconds or at cfg.batchSize
	  * sink: AnalyticsService:LogCustomEvent(player, name, value, customFields)
	    when a player is attached (pcall); events without a player are
	    aggregated into counters and only printed in Studio
	Anomalies: Net.onAnomaly(player, remote, reason) feeds per-player windowed
	counters (Shared/Moderation/Anomaly). Room.Changed item-count growth feeds
	"placement_speed". Crossing a threshold logs anomaly_flag and tells
	Moderation (trust input). Nothing here kicks or punishes.
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local ModShared = Shared:WaitForChild("Moderation")
local Schema = require(ModShared:WaitForChild("TelemetrySchema")) :: any
local Anomaly = require(ModShared:WaitForChild("Anomaly")) :: any

local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any

local Telemetry = { Priority = 5 }

local cfg: any
local buffer: any
local detector: any
local analytics: any = nil
local isStudio = false
local aggregates: { [string]: number } = {}
local lastItemCount: { [number]: number } = {}
local sessionStart: { [Player]: number } = {}

local function tryService(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

function Telemetry:log(event: string, fields: { [string]: any }?, player: Player?)
	local ok, clean = Schema.sanitize(event, fields)
	if not ok then
		if isStudio then
			warn(`[Telemetry] dropped non-whitelisted event {tostring(event)}`)
		end
		return
	end
	buffer:push({ event = event, fields = clean, player = player })
	if buffer:size() >= cfg.batchSize then
		task.spawn(function()
			Telemetry:flush()
		end)
	end
end

local function sendOne(rec: any)
	local spec = Schema.events[rec.event]
	local value = if spec.value then rec.fields[spec.value] else nil
	if analytics and rec.player and rec.player.Parent == Players then
		local custom: { [any]: any } = {}
		local keys = {
			Enum.AnalyticsCustomFieldKeys.CustomField01,
			Enum.AnalyticsCustomFieldKeys.CustomField02,
			Enum.AnalyticsCustomFieldKeys.CustomField03,
		}
		for i, dim in spec.dims or {} do
			if i > 3 then
				break
			end
			local v = rec.fields[dim]
			if v ~= nil then
				custom[keys[i].Name] = `{dim}:{tostring(v)}`
			end
		end
		pcall(function()
			analytics:LogCustomEvent(rec.player, rec.event, value, custom)
		end)
	else
		aggregates[rec.event] = (aggregates[rec.event] or 0) + 1
	end
	if isStudio then
		local parts = {}
		for k, v in rec.fields do
			table.insert(parts, `{k}={tostring(v)}`)
		end
		table.sort(parts)
		print(`[Telemetry] {rec.event} {table.concat(parts, " ")}`)
	end
end

function Telemetry:flush()
	local batch = buffer:drain(cfg.batchSize * 4)
	for _, rec in batch do
		sendOne(rec)
	end
end

-- Counters of player-less events since start (debug / Studio inspection only).
function Telemetry:aggregates(): { [string]: number }
	return table.clone(aggregates)
end

local function flag(player: Player, kind: string, count: number)
	Telemetry:log("anomaly_flag", { kind = kind, count = count }, player)
	local Moderation = tryService("Moderation")
	if Moderation and Moderation.noteAnomalyFlag then
		pcall(Moderation.noteAnomalyFlag, Moderation, player.UserId)
	end
end

local function onAnomaly(player: Player, remote: string, reason: string, _detail: string?)
	-- _detail is a Guard message that can echo payload values: never logged.
	Telemetry:log("remote_rejected", { remote = remote, reason = reason }, player)
	local flagged, n = detector:record(player, reason, os.clock())
	if flagged then
		flag(player, reason, n)
	end
end

local function onRoomChanged(userId: any, room: any)
	if type(userId) ~= "number" or type(room) ~= "table" or type(room.itemCount) ~= "number" then
		return
	end
	local prev = lastItemCount[userId]
	lastItemCount[userId] = room.itemCount
	if prev == nil then
		return -- first sight (room created / loaded): baseline only
	end
	local grew = room.itemCount - prev
	-- One Changed event adds 1 item (place/duplicate) or a few (undo of a remove
	-- with mounted children). A larger jump is a server-side load, not a player op.
	if grew > 0 and grew <= 10 then
		local player = Players:GetPlayerByUserId(userId)
		if player then
			local flagged, n = detector:record(player, "placement_speed", os.clock(), grew)
			if flagged then
				flag(player, "placement_speed", n)
			end
		end
	end
end

function Telemetry:Init()
	local all = Config.get("moderation")
	cfg = all.telemetry
	buffer = Schema.newBuffer(cfg.maxBufferedEvents)
	detector = Anomaly.new(all.anomaly)
	isStudio = RunService:IsStudio()
	local ok, svc = pcall(function()
		return game:GetService("AnalyticsService")
	end)
	analytics = if ok then svc else nil
	Net.onAnomaly(onAnomaly)
end

function Telemetry:Start()
	local Room = tryService("Room")
	if Room and Room.Changed then
		Room.Changed:connect(onRoomChanged)
	end
	local Round = tryService("Round")
	if Round and Round.PhaseChanged then
		-- round_phase itself is logged by Round/Controller through its log hook.
		Round.PhaseChanged:connect(function(a: any)
			local ph = if type(a) == "string" then a elseif type(a) == "table" then a.phase else nil
			if ph == "Intermission" then
				table.clear(lastItemCount)
			end
		end)
	end
	local function joined(p: Player)
		sessionStart[p] = os.clock()
		Telemetry:log("session_start", { platform = "unknown" }, p)
	end
	for _, p in Players:GetPlayers() do
		joined(p)
	end
	Players.PlayerAdded:Connect(joined)
	Players.PlayerRemoving:Connect(function(p)
		local t0 = sessionStart[p]
		if t0 then
			Telemetry:log("session_length", { seconds = os.clock() - t0 }, p)
		end
		sessionStart[p] = nil
		lastItemCount[p.UserId] = nil
		detector:forget(p)
		-- flush now: the player object is still valid for LogCustomEvent
		Telemetry:flush()
	end)
	game:BindToClose(function()
		Telemetry:flush()
	end)
	while true do
		task.wait(cfg.flushSeconds)
		Telemetry:flush()
	end
end

return Telemetry
