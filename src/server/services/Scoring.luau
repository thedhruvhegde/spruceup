--!strict
--[[
	Scoring service — thin Roblox shell over Shared/Scoring (pure).

	Remotes
	  SubmitVote          { token, stars } -> OpResult   (phase/rate/schema already checked by Net)
	  RequestThemePreview {} -> ThemeMatchBreakdown       (bucketed unless themeMatch.previewNumeric)
	API
	  Scoring:beginRound(ctx)                 reset the vote book, load trust, start friend lookups
	  Scoring:computeResults(ctx) -> RoundResult
	      scores ctx.roomOwners (rooms that survived Lockout, incl. leavers >= 40%).
	      Sets ctx.trust = { [UserId]: trust } (Economy persists it via Judge.record)
	      and calls Economy:recordVotePattern(userId, stars) per voter.
	  Scoring:submitVoteAs(participant, { token, stars }) -> OpResult
	      same path as SubmitVote, for bots (participant = Player or { UserId, Name }).
	  Scoring:completeness(room) -> number    0..1 (Craft), for the 40% leave rule
	  Scoring:themeMatchFor(room, theme) -> ThemeMatchBreakdown
	  Scoring:judgeTips(userId) -> { string }   own Fair Judge tips (last round)

	Votes: one record per (voter, owner); a repeat vote on the same token
	overwrites. Dwell = server now − slot startsAt (D-003), computed here, never
	sent by the client. Votes after voteClosesAt or for the voter's own room are
	rejected. Cross-round pattern history is read from Economy:getScoringHistory
	and written with Economy:recordScoringHistory(userId, entry) when those exist
	(pcall), with a per-server memory cache as fallback. Flagged voters are
	reported to Moderation:noteFairJudgeFlag(userId).
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local ScoringFolder = Shared:WaitForChild("Scoring")
local PeerScore = require(ScoringFolder:WaitForChild("PeerScore")) :: any
local ThemeMatch = require(ScoringFolder:WaitForChild("ThemeMatch")) :: any
local Craft = require(ScoringFolder:WaitForChild("Craft")) :: any
local FairJudge = require(ScoringFolder:WaitForChild("FairJudge")) :: any
local Final = require(ScoringFolder:WaitForChild("Final")) :: any

local Scoring = { Priority = 30 }

local function optionalService(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

local function call(name: string, method: string, ...: any): any
	local svc = optionalService(name)
	if svc == nil or type(svc[method]) ~= "function" then
		return nil
	end
	local ok, res = pcall(svc[method], svc, ...)
	if not ok then
		warn(`[Scoring] {name}:{method} failed: {res}`)
		return nil
	end
	return res
end

local function userIdOf(p: any): number?
	if typeof(p) == "Instance" and p:IsA("Player") then
		return p.UserId
	end
	if type(p) == "table" and type(p.UserId) == "number" then
		return p.UserId
	end
	return nil
end

-- ------------------------------------------------------------ dependencies

local cfg: any = nil
local catalog: any = nil
local lighting: any = nil

local function getCatalog(): any
	if catalog then
		return catalog
	end
	local items = Config.items()
	local mod = Shared:FindFirstChild("Catalog")
	if mod then
		local ok, Catalog = pcall(require, mod)
		if ok and type(Catalog) == "table" and Catalog.new then
			local ok2, c = pcall(Catalog.new, items)
			if ok2 and c then
				catalog = c
				return c
			end
		end
	end
	local list = {}
	for _, d in items do
		table.insert(list, d)
	end
	catalog = {
		get = function(_: any, id: string): any
			return items[id]
		end,
		all = function(_: any): { any }
			return list
		end,
	}
	return catalog
end

local function moodOf(room: any): any
	if lighting == nil then
		local decor = Shared:FindFirstChild("Decor")
		local m = decor and decor:FindFirstChild("Lighting")
		if m then
			local ok, L = pcall(require, m)
			lighting = if ok then L else false
		else
			lighting = false
		end
	end
	if lighting and lighting.estimateMood then
		local ok, mood = pcall(lighting.estimateMood, room, getCatalog())
		if ok and type(mood) == "table" then
			return mood
		end
	end
	return { brightness = 0.5, warmth = 0.5 }
end

local function now(): number
	local r = call("Round", "now")
	if type(r) == "number" then
		return r
	end
	return workspace:GetServerTimeNow()
end

-- ------------------------------------------------------------ round state

type Book = { [number]: { [number]: any } } -- voter -> owner -> VoteRecord

local roundId = ""
local book: Book = {}
local spectatorSet: { [number]: boolean } = {}
local friendPairs: { [string]: boolean } = {}
local trustCache: { [number]: number } = {}
local historyCache: { [number]: any } = {}
local receivedSeq = 0
local lastVoterStats: { [number]: any } = {}

local function pairKey(a: number, b: number): string
	return if a < b then `{a}:{b}` else `{b}:{a}`
end

local function isParty(a: number, b: number): boolean
	return friendPairs[pairKey(a, b)] == true
end

local function loadTrust(p: any)
	local id = userIdOf(p)
	if id == nil or trustCache[id] ~= nil then
		return
	end
	if typeof(p) == "Instance" then
		local data = optionalService("Data")
		if data and type(data.getProfile) == "function" then
			local ok, profile = pcall(data.getProfile, data, p)
			if ok and profile and profile.fairJudge and type(profile.fairJudge.trust) == "number" then
				trustCache[id] = profile.fairJudge.trust
			end
		end
	end
end

function Scoring:beginRound(ctx: any)
	roundId = (ctx and ctx.roundId) or ""
	book = {}
	table.clear(spectatorSet)
	table.clear(friendPairs)
	local everyone = {}
	for _, p in (ctx and ctx.builders) or {} do
		table.insert(everyone, p)
	end
	for _, p in (ctx and ctx.spectators) or {} do
		local id = userIdOf(p)
		if id then
			spectatorSet[id] = true
		end
		table.insert(everyone, p)
	end
	for _, p in everyone do
		loadTrust(p)
	end
	-- Friend pairs get reduced mutual weight (brief §11.1 step 7). IsFriendsWith
	-- yields, so look them up in the background during Build.
	local real = {}
	for _, p in everyone do
		if typeof(p) == "Instance" and p:IsA("Player") then
			table.insert(real, p)
		end
	end
	local thisRound = roundId
	task.spawn(function()
		for i = 1, #real do
			for j = i + 1, #real do
				local ok, friends = pcall(function()
					return (real[i] :: Player):IsFriendsWith((real[j] :: Player).UserId)
				end)
				if thisRound ~= roundId then
					return
				end
				if ok and friends then
					friendPairs[pairKey(real[i].UserId, real[j].UserId)] = true
				end
			end
		end
	end)
end

-- ------------------------------------------------------------ voting

function Scoring:submitVoteAs(participant: any, payload: any): any
	local voterId = userIdOf(participant)
	if voterId == nil or type(payload) ~= "table" then
		return { ok = false, reason = "bad_payload" }
	end
	local stars = payload.stars
	if type(stars) ~= "number" or stars ~= math.floor(stars) or stars < 1 or stars > 5 then
		return { ok = false, reason = "bad_payload" }
	end
	local info = call("Round", "resolveToken", participant, payload.token)
	if info == nil then
		return { ok = false, reason = "bad_token" }
	end
	if info.isOwn or info.ownerUserId == voterId then
		return { ok = false, reason = "own_room" }
	end
	local t = now()
	if t < info.startsAt then
		return { ok = false, reason = "too_early" }
	end
	local closes = info.voteClosesAt or info.endsAt
	if closes and t > closes then
		return { ok = false, reason = "vote_closed" }
	end
	local dwell = math.min(t, info.endsAt or t) - info.startsAt
	local per = book[voterId]
	if per == nil then
		per = {}
		book[voterId] = per
	end
	receivedSeq += 1
	per[info.ownerUserId] = { -- overwrite: last vote per (voter, room) wins
		roundId = roundId,
		voterUserId = voterId,
		ownerUserId = info.ownerUserId,
		stars = stars,
		weight = if spectatorSet[voterId] or info.isSpectator then cfg.peer.spectatorWeight else 1,
		dwellSeconds = math.max(0, dwell),
		receivedAt = receivedSeq,
	}
	return { ok = true }
end

-- ------------------------------------------------------------ room scoring

local function templateFor(room: any): any
	return Config.templates()[room.templateId]
end

function Scoring:completeness(room: any): number
	if room == nil then
		return 0
	end
	local template = templateFor(room)
	if template == nil then
		return 0
	end
	local ok, b = pcall(Craft.compute, room, getCatalog(), template, cfg)
	return if ok then b.completeness else 0
end

function Scoring:themeMatchFor(room: any, theme: any): any
	return ThemeMatch.compute(room, theme, getCatalog(), cfg, moodOf(room))
end

local function emptyThemeMatch(): any
	return {
		total = 0,
		tagCoverage = 0,
		paletteFit = 0,
		moodFit = 0,
		offThemePenalty = 0,
		tagHits = {},
		notes = {},
	}
end

local function emptyCraft(): any
	return { total = 0, checks = {}, completeness = 0 }
end

-- One results entry: Theme Match (+ twist bonus), Craft and the peer score.
local function buildEntry(owner: number, ctx: any, theme: any, ps: any): any
	local room = call("Room", "getRoomByUserId", owner)
	local tm, craft = emptyThemeMatch(), emptyCraft()
	if room and theme then
		local ok1, b1 = pcall(ThemeMatch.compute, room, theme, getCatalog(), cfg, moodOf(room))
		if ok1 then
			tm = b1
		end
		local template = templateFor(room)
		if template then
			local ok2, b2 = pcall(Craft.compute, room, getCatalog(), template, cfg)
			if ok2 then
				craft = b2
			end
		end
	end
	-- Twist / secret cards: a met card adds a capped Theme Match bonus (data/scoring.json "twist").
	local variant = ctx.variant
	if
		(variant == "twist" or variant == "secret")
		and type(ctx.twistResults) == "table"
		and ctx.twistResults[owner] == true
	then
		local bonus = (cfg.twist and cfg.twist.bonusPoints) or 0
		tm = table.clone(tm)
		tm.total = math.min(100, tm.total + bonus)
		tm.notes = table.clone(tm.notes or {})
		table.insert(tm.notes, (cfg.twist and cfg.twist.note) or "twist")
	end
	local name = call("Moderation", "filteredRoomName", owner)
	ps = ps or { score = 50, count = 0 }
	call("Telemetry", "log", "theme_match", { roundId = ctx.roundId, userId = owner, total = tm.total })
	return {
		ownerUserId = owner,
		roomName = if type(name) == "string" and name ~= "" then name else "A Mystery Room",
		rank = 0,
		finalScore = 0,
		peerScore = ps.score,
		voteCount = ps.count,
		themeMatch = tm,
		craft = craft,
		submittedAt = (room and room.submittedAt) or 1e9,
	}
end

-- Practice rounds: entries ranked on Theme Match + Craft with a neutral peer
-- score. No trust updates, no history, no flags, no rewards (pure read).
function Scoring:practiceResults(ctx: any): any
	local theme = ctx.theme
	local owners: { number } = {}
	for _, id in ctx.roomOwners or {} do
		if type(id) == "number" then
			table.insert(owners, id)
		end
	end
	table.sort(owners)
	local entries = {}
	for _, owner in owners do
		table.insert(entries, buildEntry(owner, ctx, theme, nil))
	end
	return {
		roundId = ctx.roundId,
		themeId = if theme then theme.id else "",
		templateId = ctx.templateId or "",
		mode = ctx.mode or "Practice",
		entries = Final.rank(entries, cfg),
		voterRewards = {},
		flaggedVoters = {},
	}
end

function Scoring:computeResults(ctx: any): any
	local theme = ctx.theme
	local owners: { number } = {}
	for _, id in ctx.roomOwners or {} do
		if type(id) == "number" then
			table.insert(owners, id)
		end
	end
	table.sort(owners)

	local votes = {}
	for _, per in book do
		for _, v in per do
			table.insert(votes, v)
		end
	end
	local trustIn: { [number]: number } = table.clone(trustCache)
	-- Cross-round pattern history: Economy-persisted when available, else this server's memory.
	local historyIn: { [number]: any } = table.clone(historyCache)
	local economy = optionalService("Economy")
	if economy ~= nil and type(economy.getScoringHistory) == "function" then
		for voter in book do
			local ok, h = pcall(economy.getScoringHistory, economy, voter)
			if ok and type(h) == "table" and type(h.rounds) == "table" then
				historyIn[voter] = h
			end
		end
	end
	local okPeer, scores, newTrust, flags, extra = pcall(
		PeerScore.compute,
		votes,
		owners,
		trustIn,
		cfg,
		{ isParty = isParty, history = historyIn, roundId = ctx.roundId }
	)
	if not okPeer then
		warn("[Scoring] PeerScore failed: " .. tostring(scores))
		scores, newTrust, flags, extra = {}, trustIn, {}, { voterStats = {}, history = historyCache }
	end

	local entries = {}
	for _, owner in owners do
		table.insert(entries, buildEntry(owner, ctx, theme, scores[owner]))
	end
	local ranked = Final.rank(entries, cfg)

	-- Fair Judge rewards for everyone who could vote.
	local voterRewards = {}
	local seen: { [number]: boolean } = {}
	local function addVoter(id: number)
		if seen[id] then
			return
		end
		seen[id] = true
		local st = extra.voterStats[id]
			or {
				votes = 0,
				eligible = 0,
				dwellOk = 0,
				starCounts = { 0, 0, 0, 0, 0 },
				rho = nil,
				flagged = false,
			}
		local m, xp, coins = FairJudge.reward(st, cfg)
		table.insert(voterRewards, { userId = id, fairJudgeMultiplier = m, judgeXp = xp, coins = coins })
	end
	for _, p in ctx.builders or {} do
		local id = userIdOf(p)
		if id then
			addVoter(id)
		end
	end
	for _, p in ctx.spectators or {} do
		local id = userIdOf(p)
		if id then
			addVoter(id)
		end
	end
	for id in extra.voterStats do
		addVoter(id)
	end
	table.sort(voterRewards, function(a: any, b: any): boolean
		return a.userId < b.userId
	end)

	local flagged = {}
	for id in flags do
		table.insert(flagged, id)
	end
	table.sort(flagged)

	-- Persist through Economy (it writes trust + bounded star patterns to the profile).
	for id, t in newTrust do
		trustCache[id] = t
	end
	historyCache = extra.history or historyCache
	lastVoterStats = extra.voterStats or {}
	ctx.trust = table.clone(newTrust)
	for voter, per in book do
		local stars = {}
		local ownerIds = {}
		for owner in per do
			table.insert(ownerIds, owner)
		end
		table.sort(ownerIds)
		for _, owner in ownerIds do
			table.insert(stars, per[owner].stars)
		end
		call("Economy", "recordVotePattern", voter, stars)
	end
	if economy ~= nil and type(economy.recordScoringHistory) == "function" then
		for voter in book do
			local h = extra.history and extra.history[voter]
			local entry = h and h.rounds[#h.rounds]
			if entry then
				local ok, e = pcall(economy.recordScoringHistory, economy, voter, entry)
				if not ok then
					warn("[Scoring] recordScoringHistory failed: " .. tostring(e))
				end
			end
		end
	end
	for _, id in flagged do
		local reasons = table.concat(flags[id], ",")
		call("Telemetry", "log", "vote_flagged", { roundId = ctx.roundId, userId = id, reasons = reasons })
		call("Moderation", "noteFairJudgeFlag", id)
	end

	return {
		roundId = ctx.roundId,
		themeId = if theme then theme.id else "",
		templateId = ctx.templateId or "",
		mode = ctx.mode or "Competitive",
		entries = ranked,
		voterRewards = voterRewards,
		flaggedVoters = flagged,
	}
end

-- Own-judging tips for a player (never exposes others' votes).
-- Uses the stats of the last computed round.
function Scoring:judgeTips(userId: number): { string }
	local st = lastVoterStats[userId]
		or { votes = 0, eligible = 0, dwellOk = 0, starCounts = { 0, 0, 0, 0, 0 }, flagged = false }
	return FairJudge.explain(st, cfg)
end

-- ------------------------------------------------------------ lifecycle

function Scoring:Init()
	cfg = Config.get("scoring")
	Net.handle("SubmitVote", function(player: Player, payload: any): any
		return Scoring:submitVoteAs(player, payload)
	end)
	Net.handle("RequestThemePreview", function(player: Player, _payload: any): any
		local room = call("Room", "getRoom", player)
		local ctx = call("Round", "getContext")
		local theme = ctx and ctx.theme
		if room == nil then
			return { ok = false, reason = "no_room" }
		end
		if theme == nil then
			return { ok = false, reason = "no_theme" }
		end
		-- Success returns the plain ThemeMatchBreakdown (no ok field); errors are { ok = false, reason }.
		local ok, b = pcall(function(): any
			return ThemeMatch.preview(Scoring:themeMatchFor(room, theme), cfg, cfg.themeMatch.previewNumeric)
		end)
		if not ok then
			warn("[Scoring] theme preview failed: " .. tostring(b))
			return { ok = false, reason = "server_error" }
		end
		return b
	end)
end

return Scoring
