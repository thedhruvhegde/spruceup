--!strict
--[[
	Data/Lock — in-house session lock decisions (pure; D-004 fallback).

	Each DataStore key holds an Envelope:
	  { lock = { owner = sessionId, jobId = string, at = unixSeconds }?,
	    data = Profile?, meta = { saves = n, updatedAt = t } }

	The lock is taken, refreshed and released inside UpdateAsync transforms,
	so every decision here is atomic with respect to other servers.

	Rules
	  * free (no lock)                        -> acquire
	  * held by this same session             -> refresh (re-entrant)
	  * held by another session, stale        -> steal (owner stopped heart-beating)
	  * held by another session, fresh:
	      attempt < waitAttempts             -> wait (the owner is probably
	                                            saving on PlayerRemoving)
	      attempt >= waitAttempts            -> steal (a server that is still
	                                            alive loses ownership; its next
	                                            save sees `ownsLock == false`
	                                            and stops writing)
	  * a lock dated in the future (clock skew) counts as fresh.

	Every save goes through `Lock.commit`, which refuses to write unless the
	caller still owns the lock. That is what makes stealing safe.
]]

export type LockInfo = { owner: string, jobId: string, at: number }
export type Envelope =
	{ lock: LockInfo?, data: { [string]: any }?, meta: { saves: number, updatedAt: number } }
export type Decision = "acquire" | "refresh" | "steal" | "wait"
export type Cfg = { lockStaleSeconds: number, lockWaitAttempts: number }

local Lock = {}

function Lock.envelope(old: any): Envelope
	if type(old) == "table" and (old.meta ~= nil or old.lock ~= nil or old.data ~= nil) then
		local meta = if type(old.meta) == "table" then old.meta else { saves = 0, updatedAt = 0 }
		return { lock = old.lock, data = old.data, meta = meta }
	end
	-- Legacy / raw record (pre-envelope v0 data stored directly) or empty.
	return {
		lock = nil,
		data = if type(old) == "table" then old else nil,
		meta = { saves = 0, updatedAt = 0 },
	}
end

function Lock.isStale(lock: LockInfo, now: number, cfg: Cfg): boolean
	return now - lock.at > cfg.lockStaleSeconds
end

function Lock.decide(lock: LockInfo?, sessionId: string, now: number, attempt: number, cfg: Cfg): Decision
	if lock == nil or type(lock) ~= "table" or type(lock.owner) ~= "string" or type(lock.at) ~= "number" then
		return "acquire"
	end
	if lock.owner == sessionId then
		return "refresh"
	end
	if Lock.isStale(lock, now, cfg) then
		return "steal"
	end
	if attempt >= cfg.lockWaitAttempts then
		return "steal"
	end
	return "wait"
end

function Lock.ownsLock(env: Envelope, sessionId: string): boolean
	local l = env.lock
	return l ~= nil and l.owner == sessionId
end

-- Transform helper for loads. Returns the envelope to write (or nil to
-- cancel the write) plus the decision.
function Lock.acquire(
	old: any,
	sessionId: string,
	jobId: string,
	now: number,
	attempt: number,
	cfg: Cfg
): (Envelope?, Decision)
	local env = Lock.envelope(old)
	local d = Lock.decide(env.lock, sessionId, now, attempt, cfg)
	if d == "wait" then
		return nil, d
	end
	env.lock = { owner = sessionId, jobId = jobId, at = now }
	return env, d
end

-- Transform helper for saves. Writes `data` only while the caller owns the
-- lock. `release` clears the lock after writing. Returns (envelope?, reason?).
function Lock.commit(
	old: any,
	sessionId: string,
	data: { [string]: any },
	now: number,
	release: boolean
): (Envelope?, string?)
	local env = Lock.envelope(old)
	if not Lock.ownsLock(env, sessionId) then
		return nil, "session_lost"
	end
	env.data = data
	env.meta = { saves = (env.meta.saves or 0) + 1, updatedAt = now }
	if release then
		env.lock = nil
	else
		local l = env.lock :: LockInfo
		env.lock = { owner = l.owner, jobId = l.jobId, at = now }
	end
	return env, nil
end

return Lock
