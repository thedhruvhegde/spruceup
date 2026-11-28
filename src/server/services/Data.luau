--!strict
--[[
	Data service — session-locked, versioned player profiles.

	ProfileStore can't be fetched in the build container, so this is the
	D-004 fallback: an in-house lock in an UpdateAsync envelope. All decision
	logic lives in pure modules (Shared/Data/Lock, Session, Migrations,
	Schema, Size) and is unit-tested under Lune; this file only wires Roblox.

	API
	  Data:getProfile(player) -> Profile?        (read-only view; mutate via update)
	  Data:update(player, fn(profile) -> any) -> (ok, errOrResult)
	      fn runs on a copy; returning false aborts. Rejected if the result
	      would exceed the soft size budget ("over_budget").
	  Data:updateFields(player, {fieldNames}, fn) -> (ok, errOrResult)
	      narrow copy-on-write for hot paths (fn may only touch those fields)
	  Data:saveNow(player) -> (ok, err?)         blocks until a save that
	      includes every prior update has committed (used by ProcessReceipt)
	  Data:waitForProfile(player, timeout) -> Profile?
	  Data:isMock() -> boolean
	  Data.ProfileLoaded: Signal(player, profile)
	  Data.ProfileReleasing: Signal(player, profile) (before the final save)

	Behaviour
	  * load: UpdateAsync acquire with retries + exponential backoff; waits
	    for another server's lock, steals stale or long-held locks.
	  * on failure the player is kicked with a gentle message; nothing is
	    written, so no data can be lost.
	  * autosave every profile.autosaveSeconds (also refreshes the lock).
	  * save + release on PlayerRemoving and on BindToClose.
	  * every request first checks GetRequestBudgetForRequestType.
	  * Studio without API access (or an unpublished place) -> in-memory mock.
]]
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local DataFolder = Shared:WaitForChild("Data")
local Schema = require(DataFolder:WaitForChild("Schema")) :: any
local Session = require(DataFolder:WaitForChild("Session")) :: any
local Size = require(DataFolder:WaitForChild("Size")) :: any

type Entry = {
	player: Player,
	key: string,
	sessionId: string,
	profile: any,
	dirty: boolean,
	saving: boolean,
	version: number, -- bumps on every update
	savedVersion: number, -- version included in the last committed save
	released: boolean,
	lost: boolean,
}

local Data = {
	Priority = 10,
	ProfileLoaded = Signal.new(),
	ProfileReleasing = Signal.new(),
}

local cfg: any = nil
local mock = false
local store: any = nil
local entries: { [Player]: Entry } = {}
local loading: { [Player]: boolean } = {}
local jobId = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)
local shuttingDown = false

local KICK_LOAD =
	"We couldn't open your save safely just now, so nothing was changed. Please rejoin in a moment!"
local KICK_FUTURE = "This server is a little out of date for your save. Please rejoin to hop on a newer one!"
local KICK_LOST = "Your save was opened on another server, so this one stepped aside. See you there!"

-- ---------------------------------------------------------------- stores

local function mockStore()
	local mem: { [string]: string } = {}
	return {
		update = function(_self: any, key: string, transform: (any) -> any): (boolean, any)
			return pcall(function()
				local old = if mem[key] then HttpService:JSONDecode(mem[key]) else nil
				local new = transform(old)
				if new ~= nil then
					mem[key] = HttpService:JSONEncode(new)
				end
				return new
			end)
		end,
	}
end

local function waitForBudget(requestType: Enum.DataStoreRequestType)
	local deadline = os.clock() + (cfg.budgetWaitSeconds or 10)
	while DataStoreService:GetRequestBudgetForRequestType(requestType) <= 0 and os.clock() < deadline do
		task.wait(0.5)
	end
end

local function robloxStore(ds: DataStore)
	return {
		update = function(_self: any, key: string, transform: (any) -> any): (boolean, any)
			waitForBudget(Enum.DataStoreRequestType.UpdateAsync)
			return pcall(function()
				return ds:UpdateAsync(key, function(old: any, _keyInfo: any)
					return transform(old)
				end)
			end)
		end,
	}
end

local function sessionEnv()
	return {
		store = store,
		now = os.time,
		sleep = task.wait,
		cfg = cfg,
		log = function(msg: string)
			warn("[Data] " .. msg)
		end,
	}
end

-- ---------------------------------------------------------------- saving

local function saveEntry(e: Entry, release: boolean): (boolean, string?)
	-- serialise saves per player; each save writes the newest profile
	while e.saving do
		task.wait(0.1)
	end
	if e.lost then
		return false, "session_lost"
	end
	if e.released then
		return true, nil
	end
	e.saving = true
	local version = e.version
	local snapshot = e.profile
	snapshot.lastSeen = os.time()
	local ok, err = Session.save(sessionEnv(), e.key, e.sessionId, snapshot, release)
	e.saving = false
	if ok then
		e.savedVersion = math.max(e.savedVersion, version)
		if e.version == version then
			e.dirty = false
		end
		if release then
			e.released = true
		end
	elseif err == "session_lost" then
		e.lost = true
		if e.player.Parent == Players then
			e.player:Kick(KICK_LOST)
		end
	else
		warn(`[Data] save failed for {e.key}: {err}`)
	end
	return ok, err
end

local function releaseEntry(player: Player)
	local e = entries[player]
	if e == nil then
		return
	end
	pcall(function()
		Data.ProfileReleasing:fire(player, e.profile)
	end)
	local ok, err = saveEntry(e, true)
	if not ok and err ~= "session_lost" then
		-- one more try after a pause before giving up (QA #15); the lock goes
		-- stale on its own if this also fails, and the last autosave stands
		task.wait(cfg.retryMaxSeconds or 16)
		saveEntry(e, true)
	end
	if entries[player] == e then
		entries[player] = nil
	end
end

-- ---------------------------------------------------------------- loading

local function loadPlayer(player: Player)
	if loading[player] or entries[player] then
		return
	end
	loading[player] = true
	local key = (cfg.keyPrefix or "u_") .. tostring(player.UserId)
	local sessionId = jobId .. ":" .. HttpService:GenerateGUID(false)
	local profile, err = Session.load(sessionEnv(), key, sessionId, jobId)
	loading[player] = nil
	if profile == nil then
		warn(`[Data] load failed for {key}: {err}`)
		if player.Parent == Players then
			player:Kick(if err == "future_version" then KICK_FUTURE else KICK_LOAD)
		end
		return
	end
	local e: Entry = {
		player = player,
		key = key,
		sessionId = sessionId,
		profile = profile,
		dirty = false,
		saving = false,
		version = 0,
		savedVersion = 0,
		released = false,
		lost = false,
	}
	entries[player] = e
	if player.Parent ~= Players then
		-- left while loading: release the lock right away
		releaseEntry(player)
		return
	end
	Data.ProfileLoaded:fire(player, profile)
end

-- ---------------------------------------------------------------- API

function Data:getProfile(player: Player): any
	local e = entries[player]
	return if e and not e.lost then e.profile else nil
end

function Data:waitForProfile(player: Player, timeout: number?): any
	local deadline = os.clock() + (timeout or 10)
	while os.clock() < deadline and player.Parent == Players do
		local p = self:getProfile(player)
		if p then
			return p
		end
		if not loading[player] and entries[player] == nil then
			return nil
		end
		task.wait(0.1)
	end
	return self:getProfile(player)
end

local function commit(player: Player, fields: { string }?, fn: (any) -> any): (boolean, any)
	local e = entries[player]
	if e == nil or e.lost or e.released then
		return false, "not_loaded"
	end
	local base = e.profile
	local startVersion = e.version
	local copy = if fields then Schema.cloneFields(base, fields) else Schema.deepCopy(base)
	local ok, result = pcall(fn, copy)
	if not ok then
		warn(`[Data] update error for {e.key}: {result}`)
		return false, "update_error"
	end
	if result == false then
		return false, "aborted"
	end
	if e.version ~= startVersion or e.profile ~= base or entries[player] ~= e then
		-- fn yielded and another update landed meanwhile: refuse rather than
		-- silently overwrite it (QA #14). Callers may retry.
		return false, "conflict"
	end
	if fields == nil then
		local fits, _, sizeErr = Size.check(copy, cfg.softMaxBytes)
		if not fits then
			return false, sizeErr
		end
	end
	e.profile = copy -- copy-on-write: in-flight saves keep their snapshot
	e.version += 1
	e.dirty = true
	return true, result
end

function Data:update(player: Player, fn: (any) -> any): (boolean, any)
	return commit(player, nil, fn)
end

-- Narrow update for hot paths (quest ticks, Fair Judge history): only the
-- named top-level fields are copied, and fn MUST NOT touch any other field
-- (they are shared with the previous snapshot). Skips the full size check,
-- so only use it for fields with their own bounds.
function Data:updateFields(player: Player, fields: { string }, fn: (any) -> any): (boolean, any)
	return commit(player, fields, fn)
end

function Data:saveNow(player: Player): (boolean, string?)
	local e = entries[player]
	if e == nil then
		return false, "not_loaded"
	end
	local target = e.version
	if e.savedVersion >= target then
		return true, nil
	end
	local ok, err = saveEntry(e, false)
	if ok and e.savedVersion >= target then
		return true, nil
	end
	return false, err or "not_saved"
end

function Data:isMock(): boolean
	return mock
end

-- ---------------------------------------------------------------- lifecycle

local dataStore: DataStore? = nil

function Data:Init()
	cfg = Config.get("economy").profile
	local okDs, res = pcall(function()
		return DataStoreService:GetDataStore(cfg.storeName)
	end)
	if okDs then
		dataStore = res
	end
	if RunService:IsStudio() and (game.GameId == 0 or dataStore == nil) then
		mock = true
	elseif dataStore == nil then
		error("[Data] DataStoreService unavailable: " .. tostring(res))
	end
	store = if mock then mockStore() else robloxStore(dataStore :: DataStore)
end

-- Studio with a published place but "Enable Studio Access to API Services"
-- off: the first request errors. Probe once (yields, so it runs in Start).
local function probeStudioAccess()
	if mock or not RunService:IsStudio() then
		return
	end
	local okProbe = pcall(function()
		(dataStore :: DataStore):GetAsync("__probe")
	end)
	if not okProbe then
		mock = true
		store = mockStore()
	end
end

function Data:Start()
	probeStudioAccess()
	if mock then
		warn("[Data] Studio without DataStore access: using in-memory profiles (nothing persists)")
	end
	Players.PlayerAdded:Connect(function(p)
		loadPlayer(p)
	end)
	for _, p in Players:GetPlayers() do
		task.spawn(loadPlayer, p)
	end
	Players.PlayerRemoving:Connect(function(p)
		-- wait for an in-flight load so its lock gets released too
		while loading[p] do
			task.wait(0.1)
		end
		releaseEntry(p)
	end)

	game:BindToClose(function()
		shuttingDown = true
		local pending = 0
		for p in entries do
			pending += 1
			task.spawn(function()
				releaseEntry(p)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 25 -- BindToClose gives ~30 s total
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)

	task.spawn(function()
		while not shuttingDown do
			task.wait(cfg.autosaveSeconds)
			if shuttingDown then
				break
			end
			local list = {}
			for _, e in entries do
				table.insert(list, e)
			end
			-- stagger across the interval; also refreshes the lock heartbeat
			local gap = if #list > 0 then math.min(1, cfg.autosaveSeconds / (#list * 2)) else 0
			for _, e in list do
				if entries[e.player] == e and not e.released then
					task.spawn(saveEntry, e, false)
					task.wait(gap)
				end
			end
		end
	end)
end

return Data
