--!strict
--[[
	Economy/Quests — daily/weekly quests and the login streak (pure).

	Selection is deterministic: the same (seed, period) always picks the same
	quests, so every server agrees without coordination. Day numbers are
	floor((unix + dayOffsetSeconds) / 86400); weeks start on Monday.

	Never punishing: quests only add rewards; a new day replaces unfinished
	dailies (nothing is taken away); the streak survives `graceDays` missed
	days and a broken streak restarts at 1 without touching rewards already
	earned.

	API
	  Quests.day(unix, offset) / Quests.week(day)
	  Quests.select(pool, period, seed, count) -> { QuestDef }
	  Quests.refresh(state, defs, now, cfg) -> boolean (changed)
	  Quests.progress(state, event, amount) -> { Completed }
	  Quests.find(defs, kind, id) -> QuestDef?
	  Quests.touchStreak(streak, today, cfg) -> (rewardCoins, advanced)
]]
local Schema = require("../Data/Schema")

export type QuestDef = {
	id: string,
	title: string,
	description: string?,
	event: string,
	target: number,
	reward: { coins: number, xp: number },
}

export type QuestDefs =
	{ daily: { QuestDef }, weekly: { QuestDef }, seed: number?, dayOffsetSeconds: number? }

export type Cfg = { seed: number, dayOffsetSeconds: number, dailyCount: number, weeklyCount: number }

export type Completed = { kind: "daily" | "weekly", period: number, id: string, key: string }

export type StreakCfg = { graceDays: number, rewards: { number } }

local Quests = {}

local DAY = 86400

function Quests.day(unix: number, offset: number?): number
	return math.floor((unix + (offset or 0)) / DAY)
end

-- 1970-01-01 (day 0) was a Thursday; +3 makes weeks begin on Monday.
function Quests.week(day: number): number
	return math.floor((day + 3) / 7)
end

-- 32-bit FNV-1a hash over the seed and period; deterministic everywhere.
local function hash(seed: number, period: number, salt: string): number
	local s = `{seed}:{period}:{salt}`
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		-- multiply by the FNV prime 16777619 modulo 2^32 without float loss
		h = (h * 403 + bit32.lshift(h, 24)) % 4294967296
	end
	return h
end

-- xorshift32 stream for the shuffle
local function nextRand(state: number): number
	local x = state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	return if x == 0 then 0x9E3779B9 else x
end

function Quests.select(pool: { QuestDef }, period: number, seed: number, count: number): { QuestDef }
	local idx: { number } = {}
	for i = 1, #pool do
		idx[i] = i
	end
	local state = hash(seed, period, "q")
	if state == 0 then
		state = 1
	end
	-- partial Fisher–Yates, and skip picks that duplicate an event already
	-- chosen when there are enough alternatives (variety over repetition)
	local out: { QuestDef } = {}
	local usedEvents: { [string]: boolean } = {}
	local n = #idx
	local deferred: { QuestDef } = {}
	while n > 0 and #out < count do
		state = nextRand(state)
		local j = (state % n) + 1
		local pick = pool[idx[j]]
		idx[j] = idx[n]
		n -= 1
		if usedEvents[pick.event] then
			table.insert(deferred, pick)
		else
			usedEvents[pick.event] = true
			table.insert(out, pick)
		end
	end
	for _, d in deferred do
		if #out >= count then
			break
		end
		table.insert(out, d)
	end
	return out
end

local function fillBucket(
	bucket: Schema.QuestBucket,
	pool: { QuestDef },
	period: number,
	seed: number,
	count: number
)
	bucket.period = period
	bucket.quests = {}
	for _, d in Quests.select(pool, period, seed, count) do
		table.insert(bucket.quests, { id = d.id, progress = 0, target = d.target, done = false })
	end
end

function Quests.refresh(state: Schema.QuestState, defs: QuestDefs, now: number, cfg: Cfg): boolean
	local today = Quests.day(now, cfg.dayOffsetSeconds)
	local week = Quests.week(today)
	local changed = false
	if state.daily.period ~= today then
		fillBucket(state.daily, defs.daily, today, cfg.seed, cfg.dailyCount)
		changed = true
	end
	if state.weekly.period ~= week then
		fillBucket(state.weekly, defs.weekly, week, cfg.seed + 1, cfg.weeklyCount)
		changed = true
	end
	return changed
end

function Quests.find(defs: QuestDefs, kind: "daily" | "weekly", id: string): QuestDef?
	for _, d in (if kind == "daily" then defs.daily else defs.weekly) do
		if d.id == id then
			return d
		end
	end
	return nil
end

function Quests.key(kind: "daily" | "weekly", period: number, id: string): string
	return `quest:{if kind == "daily" then "d" else "w"}:{period}:{id}`
end

-- Adds progress for an event; returns quests that completed with this call.
-- Needs the defs to map quest ids to their event.
function Quests.progress(
	state: Schema.QuestState,
	defs: QuestDefs,
	event: string,
	amount: number
): { Completed }
	local out: { Completed } = {}
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 then
		return out
	end
	local add = math.floor(amount)
	for _, kind: "daily" | "weekly" in { "daily", "weekly" } :: { "daily" | "weekly" } do
		local bucket = if kind == "daily" then state.daily else state.weekly
		for _, q in bucket.quests do
			local def = Quests.find(defs, kind, q.id)
			if def and def.event == event and not q.done then
				q.progress = math.min(q.target, q.progress + add)
				if q.progress >= q.target then
					q.done = true
					table.insert(out, {
						kind = kind,
						period = bucket.period,
						id = q.id,
						key = Quests.key(kind, bucket.period, q.id),
					})
				end
			end
		end
	end
	return out
end

-- Daily login streak. Returns (coins to grant, advanced?). Rewards cycle
-- through cfg.rewards (day 8 starts the week again at reward 1).
function Quests.touchStreak(streak: Schema.StreakState, today: number, cfg: StreakCfg): (number, boolean)
	if streak.lastDay == today then
		return 0, false
	end
	local gap = today - streak.lastDay
	if streak.lastDay >= 0 and gap > 0 and gap <= 1 + cfg.graceDays then
		streak.count += 1
	elseif gap < 0 and streak.lastDay >= 0 then
		return 0, false -- clock went backwards; do nothing
	else
		streak.count = 1
	end
	streak.lastDay = today
	streak.best = math.max(streak.best, streak.count)
	local n = #cfg.rewards
	if n == 0 then
		return 0, true
	end
	return cfg.rewards[((streak.count - 1) % n) + 1], true
end

return Quests
