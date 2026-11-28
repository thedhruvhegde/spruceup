--!strict
--[[
	Data/Session — load and save orchestration over an abstract key-value
	store (pure; no Roblox APIs). The Data service plugs in a DataStore
	adapter; tests plug in an in-memory fake that can fail or "crash".

	Store contract (mirrors pcall(DataStore.UpdateAsync)):
	  store:update(key, transform) -> (ok: boolean, resultOrError: any)
	  `transform(old)` returns the new value, or nil to cancel the write. It
	  may be called more than once and must not yield.

	Session.load(env, key, sessionId, jobId) -> (Profile?, errorCode?)
	  errors: "lock_unavailable" | "datastore_error" | "future_version" |
	          "missing_step" | "migration_failed: ..."
	Session.save(env, key, sessionId, profile, release) -> (ok, errorCode?)
	  errors: "session_lost" (another server owns the key now; stop writing)
	          "datastore_error" (retries exhausted) | "too_large" | "unserializable"
]]
local Lock = require("./Lock")
local Migrations = require("./Migrations")
local Size = require("./Size")

export type Store = {
	update: (self: any, key: string, transform: (old: any) -> any) -> (boolean, any),
}

export type Cfg = {
	lockStaleSeconds: number,
	lockWaitAttempts: number,
	retryAttempts: number,
	retryBaseSeconds: number,
	retryMaxSeconds: number,
	hardMaxBytes: number,
}

export type Env = {
	store: Store,
	now: () -> number,
	sleep: (seconds: number) -> (),
	cfg: Cfg,
	steps: { [number]: Migrations.Step }?,
	log: ((msg: string) -> ())?,
}

local Session = {}

function Session.backoff(attempt: number, cfg: Cfg): number
	return math.min(cfg.retryBaseSeconds * 2 ^ (attempt - 1), cfg.retryMaxSeconds)
end

local function log(env: Env, msg: string)
	if env.log then
		env.log(msg)
	end
end

function Session.load(env: Env, key: string, sessionId: string, jobId: string): ({ [string]: any }?, string?)
	local cfg = env.cfg
	local lockAttempt = 0
	local errorAttempt = 0
	while true do
		local now = env.now()
		local decision: Lock.Decision = "wait"
		local failure: string? = nil
		local loaded: { [string]: any }? = nil
		local ok, res = env.store:update(key, function(old: any): any
			decision = "wait"
			failure = nil
			loaded = nil
			local nextEnv, d = Lock.acquire(old, sessionId, jobId, now, lockAttempt + 1, cfg)
			decision = d
			if nextEnv == nil then
				return nil
			end
			local data, err = Migrations.run(nextEnv.data, now, env.steps)
			if data == nil then
				failure = err
				return nil
			end
			nextEnv.data = data
			loaded = data
			return nextEnv
		end)
		if not ok then
			errorAttempt += 1
			log(env, `load {key} failed ({tostring(res)}), attempt {errorAttempt}`)
			if errorAttempt >= cfg.retryAttempts then
				return nil, "datastore_error"
			end
			env.sleep(Session.backoff(errorAttempt, cfg))
		elseif failure ~= nil then
			return nil, failure
		elseif loaded ~= nil then
			if decision == "steal" then
				log(env, `load {key}: stole session lock`)
			end
			return loaded, nil
		else
			lockAttempt += 1
			log(env, `load {key}: locked by another session, attempt {lockAttempt}`)
			env.sleep(Session.backoff(lockAttempt, cfg))
		end
	end
end

function Session.save(
	env: Env,
	key: string,
	sessionId: string,
	profile: { [string]: any },
	release: boolean
): (boolean, string?)
	local cfg = env.cfg
	local okSize, _, sizeErr = Size.check(profile, cfg.hardMaxBytes)
	if not okSize then
		return false, if sizeErr == "over_budget" then "too_large" else sizeErr
	end
	local attempt = 0
	while true do
		local now = env.now()
		local lost = false
		local ok, res = env.store:update(key, function(old: any): any
			local nextEnv, reason = Lock.commit(old, sessionId, profile, now, release)
			lost = reason == "session_lost"
			return nextEnv
		end)
		if ok then
			if lost then
				return false, "session_lost"
			end
			return true, nil
		end
		attempt += 1
		log(env, `save {key} failed ({tostring(res)}), attempt {attempt}`)
		if attempt >= cfg.retryAttempts then
			return false, "datastore_error"
		end
		env.sleep(Session.backoff(attempt, cfg))
	end
end

return Session
