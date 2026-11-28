--!strict
--[[
	Economy service — wallet, XP/levels, round rewards, quests, streaks,
	season pass, coin purchases and the player's own profile view.

	API (docs/CONVENTIONS.md)
	  Economy:ownsItem(player, itemId) -> boolean
	  Economy:grantRoundRewards(result: RoundResult, ctx) -- idempotent per round
	  Economy:addCoins(player, amount, reasonKey, idempotencyKey) -> (ok, result)
	  Economy:getWallet(player) -> { coins, xp, level, xpIntoLevel, xpForNext }?
	Extra (for Room/Decor/Scoring; all optional to call)
	  Economy:questEvent(player, event, amount?)   e.g. "item_placed"
	  Economy:noteRecent(player, itemId)
	  Economy:recordVotePattern(userId, starsList) -- Scoring, server-only
	  Economy:recordScoringHistory(userId, entry) / getScoringHistory(userId) -> { rounds }
	  Economy:canUseMaterial(player, choice: MaterialChoice) -> boolean

	All math is in Shared/Economy (pure, tested). Coins only move through
	Ledger.apply with an idempotency key.
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local EconomyFolder = Shared:WaitForChild("Economy")
local DataFolder = Shared:WaitForChild("Data")
local Ledger = require(EconomyFolder:WaitForChild("Ledger")) :: any
local Levels = require(EconomyFolder:WaitForChild("Levels")) :: any
local Rewards = require(EconomyFolder:WaitForChild("Rewards")) :: any
local Quests = require(EconomyFolder:WaitForChild("Quests")) :: any
local SeasonPass = require(EconomyFolder:WaitForChild("SeasonPass")) :: any
local Unlocks = require(EconomyFolder:WaitForChild("Unlocks")) :: any
local Judge = require(EconomyFolder:WaitForChild("Judge")) :: any
local Schema = require(DataFolder:WaitForChild("Schema")) :: any
local GalleryRules = require(DataFolder:WaitForChild("Gallery")) :: any

local Economy = { Priority = 20 }

local econ: any
local profileCfg: any
local fairJudgeCfg: any
local judgeTierCfg: any
local scoringHistoryMax = 8
local questDefs: any
local questCfg: any

local function data(): any
	return Services.get("Data")
end

local function optional(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

local function ownedPasses(player: Player): { [string]: boolean }
	local store = optional("Store")
	if store and store.ownedPasses then
		local ok, res = pcall(store.ownedPasses, store, player)
		if ok and type(res) == "table" then
			return res
		end
	end
	return {}
end

local function walletOf(profile: any)
	local level, into, nextNeed = Levels.fromXp(profile.xp, econ.levelCurve)
	return { coins = profile.coins, xp = profile.xp, level = level, xpIntoLevel = into, xpForNext = nextNeed }
end

local function pushWallet(player: Player)
	local p = data():getProfile(player)
	if p then
		local w = walletOf(p)
		Net.fire("WalletChanged", player, { coins = w.coins, xp = w.xp, level = w.level })
	end
end

local function questView(p: any, completed: { any }?)
	local function bucket(kind: string, b: any)
		local out = {}
		for _, q in b.quests do
			local def = Quests.find(questDefs, kind, q.id)
			table.insert(out, {
				id = q.id,
				title = def and def.title or q.id,
				description = def and def.description,
				progress = q.progress,
				target = q.target,
				done = q.done,
				coins = def and def.reward.coins or 0,
			})
		end
		return out
	end
	return {
		daily = bucket("daily", p.quests.daily),
		weekly = bucket("weekly", p.quests.weekly),
		streak = { count = p.streak.count, best = p.streak.best },
		completed = completed,
	}
end

-- Telemetry:log(event, fields, player?): fields must match the whitelist in
-- Shared/Moderation/TelemetrySchema (no user ids in fields; pass the Player).
local function telemetry(event: string, fields: { [string]: any }, player: Player?)
	local t = optional("Telemetry")
	if t and t.log then
		pcall(t.log, t, event, fields, player)
	end
end

-- Inside a Data:update: add XP, level and season XP.
local function addXp(p: any, amount: number)
	if amount <= 0 then
		return
	end
	p.xp += math.floor(amount)
	p.level = (Levels.fromXp(p.xp, econ.levelCurve))
	SeasonPass.addXp(p.seasonPass, econ.seasonPass, amount)
end

-- Inside a Data:update: progress quests and pay completed ones (idempotent).
local function applyQuestEvent(p: any, event: string, amount: number, now: number, sink: { any })
	Quests.refresh(p.quests, questDefs, now, questCfg)
	for _, c in Quests.progress(p.quests, questDefs, event, amount) do
		local def = Quests.find(questDefs, c.kind, c.id)
		if def then
			local ok, res = Ledger.apply(p, def.reward.coins, "quest", c.key, now, profileCfg)
			if ok and res == "applied" then
				addXp(p, def.reward.xp)
				table.insert(sink, { id = c.id, coins = def.reward.coins, xp = def.reward.xp })
			end
		end
	end
end

-- ---------------------------------------------------------------- public API

function Economy:getWallet(player: Player): any
	local p = data():getProfile(player)
	return if p then walletOf(p) else nil
end

function Economy:ownsItem(player: Player, itemId: string): boolean
	local def = Config.items()[itemId]
	if def == nil then
		return false
	end
	local p = data():getProfile(player)
	if p == nil then
		-- profile not loaded yet: only free items are usable
		return def.unlock ~= nil and def.unlock.type == "free"
	end
	local ok = Unlocks.canUse(p, def, ownedPasses(player))
	return ok
end

-- Progression perks (data/economy.json "perks"): level-gated feature unlocks.
-- Unknown perk -> false. Profile not loaded -> only level-1 perks.
function Economy:hasPerk(player: Player, perk: string): boolean
	local perks = (Config.get("economy") :: any).perks or {}
	local def = perks[perk]
	if def == nil then
		return false
	end
	local p = data():getProfile(player)
	local level = if p then (p.level or 1) else 1
	return level >= (def.level or 1)
end

function Economy:addCoins(
	player: Player,
	amount: number,
	reasonKey: string,
	idempotencyKey: string
): (boolean, string)
	local status = "invalid"
	local ok = data():update(player, function(p)
		local applied, res = Ledger.apply(p, amount, reasonKey, idempotencyKey, os.time(), profileCfg)
		status = res
		if not applied or res == "duplicate" then
			return false
		end
		return true
	end)
	if ok then
		pushWallet(player)
		return true, status
	end
	return status == "duplicate", status
end

-- Fields a quest tick may touch (Data:updateFields copies only these).
local QUEST_FIELDS = { "quests", "coins", "grants", "ledger", "xp", "level", "seasonPass" }
local pendingQuest: { [Player]: { [string]: number } } = {}

local function flushQuests(player: Player)
	local batch = pendingQuest[player]
	pendingQuest[player] = nil
	if batch == nil then
		return
	end
	local completed = {}
	local ok = data():updateFields(player, QUEST_FIELDS, function(p)
		local now = os.time()
		for event, amount in batch do
			applyQuestEvent(p, event, amount, now, completed)
		end
		return true
	end)
	if ok and #completed > 0 then
		pushWallet(player)
		local p = data():getProfile(player)
		if p then
			Net.fire("QuestsChanged", player, questView(p, completed))
		end
	end
end

-- Cheap to call on every build op: events are summed per player and applied
-- in one narrow update every profile.questFlushSeconds (and before the
-- profile is released on leave).
function Economy:questEvent(player: Player, event: string, amount: number?)
	local n = amount or 1
	if type(event) ~= "string" or type(n) ~= "number" or n ~= n or n <= 0 then
		return
	end
	local batch = pendingQuest[player]
	if batch == nil then
		batch = {}
		pendingQuest[player] = batch
		task.delay(profileCfg.questFlushSeconds or 2, flushQuests, player)
	end
	batch[event] = math.min((batch[event] or 0) + n, 100_000)
end

function Economy:noteRecent(player: Player, itemId: string)
	data():update(player, function(p)
		if p.recents[1] == itemId then
			return false
		end
		Schema.pushBounded(p.recents, itemId, profileCfg.maxRecents, true)
		return true
	end)
end

-- Scoring's persisted cross-round history (shape agreed with Scoring):
-- entry = { roundId, ratings = { [ownerIdString] = stars }, consensus = { [ownerIdString] = number } }
function Economy:recordScoringHistory(userId: number, entry: any): boolean
	local player = Players:GetPlayerByUserId(userId)
	if player == nil then
		return false
	end
	local ok = data():updateFields(player, { "fairJudge" }, function(p)
		return Judge.pushScoringHistory(p.fairJudge, entry, scoringHistoryMax)
	end)
	return ok
end

function Economy:getScoringHistory(userId: number): { rounds: { any } }
	local player = Players:GetPlayerByUserId(userId)
	local p = player and data():getProfile(player)
	if p == nil then
		return { rounds = {} }
	end
	return { rounds = Schema.deepCopy(p.fairJudge.scoringHistory) }
end

-- Wood-finish / material unlocks (data/materials.json; entries without an
-- `unlock` rule are free). Called by Room and Decor.
function Economy:canUseMaterial(player: Player, choice: any): boolean
	local okCfg, materials = pcall(Config.get, "materials")
	if not okCfg then
		materials = nil
	end
	local p = data():getProfile(player)
	local view = p or { level = 1, owned = {}, packs = {}, fairJudge = { tier = 0 } } -- not loaded: free only
	local ok = Unlocks.canUseMaterial(view, choice, materials, if p then ownedPasses(player) else {})
	return ok
end

local pendingPatterns: { [number]: { number } } = {}
function Economy:recordVotePattern(userId: number, stars: { number })
	pendingPatterns[userId] = stars
end

function Economy:grantRoundRewards(result: any, ctx: any)
	local ok, grants = pcall(Rewards.compute, result, econ, fairJudgeCfg)
	if not ok then
		warn("[Economy] reward computation failed: " .. tostring(grants))
		return
	end
	local flagged = {}
	for _, id in result.flaggedVoters or {} do
		flagged[id] = true
	end
	local entriesByUser = {}
	for _, e in result.entries or {} do
		entriesByUser[e.ownerUserId] = e
	end
	local trustMap = ctx and ctx.trust or {}

	for userId, g in grants do
		local player = Players:GetPlayerByUserId(userId)
		if player then
			local now = os.time()
			local levelBefore = nil
			local completed = {}
			local applied = data():update(player, function(p)
				local okL, res = Ledger.apply(p, g.coins, "round", g.key, now, profileCfg)
				if not okL or res == "duplicate" then
					return false -- already granted this round
				end
				levelBefore = p.level
				addXp(p, g.xp)
				p.stats.roundsPlayed += 1
				local entry = entriesByUser[userId]
				if g.built then
					p.stats.roundsBuilt += 1
					applyQuestEvent(p, "round_built", 1, now, completed)
					if g.rank == 1 then
						p.stats.wins += 1
					end
					if g.rank and g.rank <= 3 then
						p.stats.podiums += 1
						applyQuestEvent(p, "podium", 1, now, completed)
					end
					if entry and entry.themeMatch and (entry.themeMatch.total or 0) >= 60 then
						applyQuestEvent(p, "theme_match_60", 1, now, completed)
					end
					if entry and entry.craft and (entry.craft.total or 0) >= 60 then
						applyQuestEvent(p, "craft_60", 1, now, completed)
					end
				end
				if g.judged then
					local tier = Judge.record(p.fairJudge, g.multiplier, {
						trust = trustMap[userId],
						flagged = flagged[userId] == true,
						pattern = pendingPatterns[userId],
					}, judgeTierCfg)
					if tier and tier.reward then
						p.flair[tier.reward] = true -- badge / emote / name-plate key
					end
					applyQuestEvent(p, "round_judged", 1, now, completed)
					if g.multiplier >= (econ.fairJudge.greatMultiplier or 1.5) then
						applyQuestEvent(p, "fair_judge_great", 1, now, completed)
					end
				end
				applyQuestEvent(p, "round_played", 1, now, completed)
				return true
			end)
			pendingPatterns[userId] = nil
			if applied then
				local p = data():getProfile(player)
				pushWallet(player)
				Net.fire("RoundRewardSummary", player, {
					roundId = result.roundId,
					coins = g.coins,
					xp = g.xp,
					placementCoins = g.placementCoins,
					participationCoins = g.participationCoins,
					judgeCoins = g.judgeCoins,
					judgeXp = g.judgeXp,
					multiplier = g.multiplier,
					rank = g.rank,
					levelUp = if p and levelBefore and p.level > levelBefore then p.level else nil,
				})
				if p then
					Net.fire("QuestsChanged", player, questView(p, if #completed > 0 then completed else nil))
				end
				telemetry("round_rewards", { coins = g.coins, xp = g.xp }, player)
			end
		end
	end
	table.clear(pendingPatterns)

	local lb = optional("Leaderboard")
	if lb and lb.recordRound then
		task.spawn(function()
			pcall(lb.recordRound, lb, result)
		end)
	end
end

-- ---------------------------------------------------------------- handlers

local function profileView(player: Player)
	local p = data():getProfile(player)
	if p == nil then
		return { ok = false, reason = "not_loaded" }
	end
	local owned = {}
	for id in p.owned do
		table.insert(owned, id)
	end
	local packs = {}
	for k in p.packs do
		table.insert(packs, k)
	end
	local flair = {}
	for k in p.flair do
		table.insert(flair, k)
	end
	local passes = ownedPasses(player)
	local passList = {}
	for k, v in passes do
		if v then
			table.insert(passList, k)
		end
	end
	local sp = p.seasonPass
	return {
		ok = true,
		wallet = walletOf(p),
		owned = owned,
		packs = packs,
		flair = flair,
		favourites = p.favourites,
		hotbar = p.hotbar,
		favouriteFolders = p.favouriteFolders,
		recents = p.recents,
		swatches = p.swatches,
		settings = p.settings,
		tutorialSeen = p.tutorialSeen,
		judge = {
			rounds = p.fairJudge.rounds,
			average = Judge.average(p.fairJudge),
			best = p.fairJudge.best,
			last = p.fairJudge.last,
			tier = p.fairJudge.tier,
		},
		quests = questView(p, nil),
		seasonPass = {
			seasonId = econ.seasonPass.seasonId,
			xp = if sp.seasonId == econ.seasonPass.seasonId then sp.xp else 0,
			tier = SeasonPass.tier(sp, econ.seasonPass),
			claimable = SeasonPass.claimable(sp, econ.seasonPass, passes[econ.seasonPass.passKey] == true),
		},
		gallery = {
			used = #p.gallery,
			cap = GalleryRules.slotCap(p, passes.expanded_gallery == true, econ.gallerySlots),
		},
		passes = passList,
		stats = p.stats,
	}
end

local function buyItem(player: Player, payload: any)
	local def = Config.items()[payload.itemId]
	if def == nil then
		return { ok = false, reason = "unknown_item" }
	end
	local p = data():getProfile(player)
	if p == nil then
		return { ok = false, reason = "not_loaded" }
	end
	local reason: string? = nil
	local ok = data():update(player, function(prof)
		local price, why = Unlocks.coinPrice(prof, def)
		if price == nil then
			reason = why
			return false
		end
		local applied, res = Ledger.apply(prof, -price, "buy_item", "buy:" .. def.id, os.time(), profileCfg)
		if not applied then
			reason = res
			return false
		end
		if res == "duplicate" then
			-- key already used but the item isn't owned: never grant for free (QA #18)
			reason = "already_purchased"
			return false
		end
		prof.owned[def.id] = true
		return true
	end)
	if not ok then
		return { ok = false, reason = reason or "not_saved" }
	end
	pushWallet(player)
	telemetry("coin_purchase", { itemId = def.id }, player)
	local after = data():getProfile(player)
	return { ok = true, coins = after and after.coins }
end

local function saveSettings(player: Player, payload: any)
	local ok, err = data():update(player, function(p)
		local merged = table.clone(p.settings)
		for k, v in payload do
			merged[k] = v
		end
		p.settings = Schema.sanitizeSettings(merged)
		return true
	end)
	return { ok = ok, reason = if ok then nil else err }
end

local function setFavourite(player: Player, payload: any)
	if Config.items()[payload.itemId] == nil then
		return { ok = false, reason = "unknown_item" }
	end
	local reason: string? = nil
	local ok = data():update(player, function(p)
		local idx = table.find(p.favourites, payload.itemId)
		if payload.on then
			if idx then
				return true
			end
			if #p.favourites >= profileCfg.maxFavourites then
				reason = "favourites_full"
				return false
			end
			table.insert(p.favourites, payload.itemId)
		elseif idx then
			table.remove(p.favourites, idx)
		end
		return true
	end)
	return { ok = ok, reason = reason }
end

local function saveInventoryLayout(player: Player, payload: any)
	local items = Config.items()
	local hotbar: { string } = {}
	for i = 1, 9 do
		local id = payload.hotbar[i]
		hotbar[i] = if type(id) == "string" and items[id] ~= nil then id else ""
	end
	local folders = {}
	for _, f in payload.folders do
		local list, seen = {}, {}
		for _, id in f.items do
			if items[id] ~= nil and not seen[id] then
				seen[id] = true
				table.insert(list, id)
			end
		end
		table.insert(folders, { name = f.name, items = list })
	end
	local ok = data():update(player, function(p)
		p.hotbar = hotbar
		p.favouriteFolders = folders
		return true
	end)
	return { ok = ok }
end

local function addSwatch(player: Player, payload: any)
	local color = string.upper(payload.color)
	local ok = data():update(player, function(p)
		Schema.pushBounded(p.swatches, color, profileCfg.maxSwatches, true)
		return true
	end)
	return { ok = ok }
end

local function claimSeason(player: Player, payload: any)
	local hasPaid = ownedPasses(player)[econ.seasonPass.passKey] == true
	local reward: any = nil
	local reason: string? = nil
	local ok = data():update(player, function(p)
		local r, err = SeasonPass.claim(p.seasonPass, econ.seasonPass, payload.tier, payload.track, hasPaid)
		if r == nil then
			reason = err
			return false
		end
		local key = SeasonPass.claimKey(econ.seasonPass, payload.tier, payload.track)
		if r.coins and r.coins > 0 then
			local applied = Ledger.apply(p, r.coins, "season", key, os.time(), profileCfg)
			if not applied then
				reason = "ledger"
				return false
			end
		else
			Ledger.claimKey(p, key, os.time())
		end
		if r.flair then
			p.flair[r.flair] = true
		end
		reward = r
		return true
	end)
	if ok then
		pushWallet(player)
	end
	return { ok = ok, reason = reason, reward = reward }
end

-- ---------------------------------------------------------------- lifecycle

function Economy:Init()
	econ = Config.get("economy")
	profileCfg = econ.profile
	local scoring = Config.get("scoring")
	fairJudgeCfg = scoring.fairJudge
	-- tiers: single source is scoring.json fairJudge.tiers
	judgeTierCfg = { tiers = fairJudgeCfg.tiers or {}, patternHistory = econ.fairJudge.patternHistory or 10 }
	local collusion = scoring.peer and scoring.peer.collusion
	scoringHistoryMax = collusion and collusion.historyRounds or 8
	questDefs = Config.get("quests")
	questCfg = {
		seed = questDefs.seed or 1,
		dayOffsetSeconds = questDefs.dayOffsetSeconds or 0,
		dailyCount = econ.dailyQuestCount,
		weeklyCount = econ.weeklyQuestCount,
	}
	Net.handle("GetProfileView", profileView)
	Net.handle("BuyItemWithCoins", buyItem)
	Net.handle("SaveSettings", saveSettings)
	Net.handle("SetFavourite", setFavourite)
	Net.handle("SaveInventoryLayout", saveInventoryLayout)
	Net.handle("AddSwatch", addSwatch)
	Net.handle("ClaimSeasonReward", claimSeason)
end

function Economy:Start()
	local function onLoaded(player: Player)
		local now = os.time()
		local streakCoins = 0
		data():update(player, function(p)
			Quests.refresh(p.quests, questDefs, now, questCfg)
			SeasonPass.sync(p.seasonPass, econ.seasonPass)
			p.level = (Levels.fromXp(p.xp, econ.levelCurve))
			local today = Quests.day(now, questCfg.dayOffsetSeconds)
			local coins, advanced = Quests.touchStreak(p.streak, today, econ.loginStreak)
			if advanced and coins > 0 then
				local okL, res = Ledger.apply(p, coins, "streak", "streak:" .. today, now, profileCfg)
				if okL and res == "applied" then
					streakCoins = coins
				end
			end
			return true
		end)
		pushWallet(player)
		local p = data():getProfile(player)
		if p then
			Net.fire("QuestsChanged", player, questView(p, nil))
		end
		if streakCoins > 0 then
			Net.fire(
				"Notice",
				player,
				{ code = "streak_reward", args = { coins = streakCoins, day = p and p.streak.count } }
			)
		end
	end
	data().ProfileLoaded:connect(function(player: Player, _profile: any)
		onLoaded(player)
	end)
	-- apply batched quest ticks before the final save on leave / shutdown
	data().ProfileReleasing:connect(function(player: Player, _profile: any)
		flushQuests(player)
	end)
	-- profiles that finished loading before this connection (mock mode)
	for _, player in Players:GetPlayers() do
		if data():getProfile(player) then
			task.spawn(onLoaded, player)
		end
	end
	-- the Tutorial flag lives on the profile; TutorialProgress is a base remote
	-- that may already be handled by the UI domain, so register defensively.
	pcall(Net.handle, "TutorialProgress", function(player: Player, payload: any)
		if payload.step == "done" or payload.step == "skipped" then
			data():update(player, function(p)
				if p.tutorialSeen then
					return false
				end
				p.tutorialSeen = true
				return true
			end)
		end
		return nil
	end)
end

return Economy
