--!strict
--[[
	Leaderboard service — weekly top builders across servers.

	MemoryStore sorted map "<leaderboard.mapPrefix><week>" (weeks start
	Monday, same numbering as Quests.week). Key = tostring(userId), value =
	{ n = displayName, w = wins, r = rounds, s = scoreSum }, sortKey =
	wins * 10000 + round(avgScore * 10) so wins rank first, then average
	score. Entries expire after leaderboard.expirySeconds, which bounds the
	map; reads fetch only topSize entries.

	Failure tolerance: every MemoryStore call is pcall'd; after a failure
	writes pause for 30 s and reads serve the last cached list. A failure
	never affects a round.

	Leaderboard:recordRound(result)  (called by Economy:grantRoundRewards)
	Leaderboard:getTop() -> { week, entries }
	Remote: GetLeaderboard.
]]
local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(script.Parent.Parent.Net) :: any
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Quests = require(Shared:WaitForChild("Economy"):WaitForChild("Quests")) :: any

local Leaderboard = { Priority = 40 }

local cfg: any
local pausedUntil = 0
local cache: { week: number, at: number, entries: { any } }? = nil
local maps: { [number]: any } = {}
local recorded: { [string]: boolean } = {}
local recordedCount = 0

local function week(): number
	return Quests.week(Quests.day(os.time(), 0))
end

local function mapFor(w: number): any
	if maps[w] == nil then
		local ok, m = pcall(function()
			return MemoryStoreService:GetSortedMap(cfg.mapPrefix .. tostring(w))
		end)
		if not ok then
			return nil
		end
		maps[w] = m
	end
	return maps[w]
end

local function sortKeyFor(v: any): number
	local avg = if v.r > 0 then v.s / v.r else 0
	if v.r < (cfg.minRoundsForAvg or 1) then
		avg = avg * v.r / (cfg.minRoundsForAvg or 1) -- shrink tiny samples
	end
	return v.w * 10000 + math.floor(math.clamp(avg, 0, 100) * 10 + 0.5)
end

function Leaderboard:recordRound(result: any)
	if result == nil or result.mode ~= "Competitive" or os.clock() < pausedUntil then
		return
	end
	if recorded[result.roundId] then
		return
	end
	recordedCount += 1
	if recordedCount > 200 then
		table.clear(recorded)
		recordedCount = 1
	end
	recorded[result.roundId] = true
	local m = mapFor(week())
	if m == nil then
		return
	end
	for _, e in result.entries or {} do
		local player = Players:GetPlayerByUserId(e.ownerUserId)
		local name = if player then player.DisplayName else nil
		local score = if type(e.finalScore) == "number" and e.finalScore == e.finalScore
			then e.finalScore
			else 0
		local ok, err = pcall(function()
			m:UpdateAsync(tostring(e.ownerUserId), function(old: any, _oldSort: any)
				local v = if type(old) == "table" then old else { n = name or "Builder", w = 0, r = 0, s = 0 }
				if name then
					v.n = name
				end
				v.r += 1
				v.s += math.clamp(score, 0, 100)
				if e.rank == 1 then
					v.w += 1
				end
				return v, sortKeyFor(v)
			end, cfg.expirySeconds)
		end)
		if not ok then
			warn("[Leaderboard] write failed: " .. tostring(err))
			pausedUntil = os.clock() + 30
			return
		end
	end
	cache = nil
end

function Leaderboard:getTop(): { week: number, entries: { any } }
	local w = week()
	if cache and cache.week == w and os.clock() - cache.at < cfg.cacheSeconds then
		return { week = w, entries = cache.entries }
	end
	local m = mapFor(w)
	local ok, items = false, nil
	if m then
		ok, items = pcall(function()
			return m:GetRangeAsync(Enum.SortDirection.Descending, cfg.topSize)
		end)
	end
	if not ok or type(items) ~= "table" then
		return { week = w, entries = if cache and cache.week == w then cache.entries else {} }
	end
	local entries = {}
	for i, item in items do
		local v = item.value
		if type(v) == "table" then
			table.insert(entries, {
				rank = i,
				userId = tonumber(item.key),
				name = v.n,
				wins = v.w,
				rounds = v.r,
				avgScore = if v.r > 0 then math.floor(v.s / v.r * 10 + 0.5) / 10 else 0,
			})
		end
	end
	cache = { week = w, at = os.clock(), entries = entries }
	return { week = w, entries = entries }
end

function Leaderboard:Init()
	cfg = Config.get("economy").leaderboard
	Net.handle("GetLeaderboard", function(_player: Player, _payload: any)
		local top = self:getTop()
		return { ok = true, week = top.week, entries = top.entries }
	end)
end

return Leaderboard
