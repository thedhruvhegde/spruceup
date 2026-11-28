--!strict
--[[
	Data/Schema — player profile v1 (pure).

	Everything a player keeps between sessions lives in one Profile table that
	is stored (inside a session-lock envelope, see Data/Lock) under one
	DataStore key. Rules for DataStore-safe shapes:
	  * arrays are dense 1..n; dictionaries have STRING keys only (no sparse
	    numeric keys, which don't survive JSON),
	  * no functions, no metatables, no Roblox types.

	API
	  Schema.VERSION
	  Schema.new(now) -> Profile                   fresh default profile
	  Schema.reconcile(profile, now) -> Profile    fill missing fields (in place)
	  Schema.sanitizeSettings(raw) -> Settings      clamp/normalise UI settings
	  Schema.pushBounded(list, value, max, unique)  MRU list helper
	  Schema.deepCopy(value)
	  Schema.pruneReceipts(profile, now, cfg)       time + count bounded ledger
	  Schema.cloneFields(profile, fields)           narrow copy-on-write
]]

local Schema = {}

Schema.VERSION = 1

export type Settings = {
	textScale: number, -- 0.8..1.5
	reducedMotion: boolean,
	colorblind: boolean,
	musicVolume: number, -- 0..1
	sfxVolume: number, -- 0..1
}

export type FairJudgeStats = {
	rounds: number, -- rounds judged
	multiplierSum: number, -- sum of per-round Fair Judge multipliers
	best: number,
	last: number,
	tier: number, -- 0 = none yet
	trust: number, -- last trust weight reported by Scoring (0.4..1.2)
	flags: number, -- collusion flags received (never shown to others)
	patterns: { { number } }, -- bounded history of per-round star patterns
	scoringHistory: { ScoringHistoryEntry }, -- bounded; Scoring's cross-round collusion input
}

-- One judged round as Scoring sees it (server-only, never sent to clients).
-- Shape agreed with Scoring: owner ids are STRING keys (DataStore-safe).
export type ScoringHistoryEntry = {
	roundId: string,
	ratings: { [string]: number }, -- ownerUserId -> stars 1..5
	consensus: { [string]: number }, -- ownerUserId -> consensus rank/score
}

-- Owned by QA/Moderation (src/server/services/Moderation.luau): persisted
-- personal hides as "kind|g:<code>" slot strings.
export type ModerationState = { hidden: { string } }

export type SavedRoom = {
	id: string, -- slot id, unique per profile ("r1", "r2", ...)
	name: string, -- raw name (filtered at display time)
	encoded: string, -- Room/Codec output, opaque here
	themeId: string?,
	savedAt: number,
	shareCode: string?,
	likes: number,
}

export type QuestProgress = { id: string, progress: number, target: number, done: boolean }
export type QuestBucket = { period: number, quests: { QuestProgress } }
export type QuestState = { daily: QuestBucket, weekly: QuestBucket }

export type StreakState = { lastDay: number, count: number, best: number }

export type SeasonPassState = {
	seasonId: string,
	xp: number,
	claimedFree: { [string]: boolean }, -- tostring(tier) -> true
	claimedPaid: { [string]: boolean },
}

export type LedgerEntry = { k: string, a: number, r: string, t: number, b: number }

export type Stats = { roundsPlayed: number, roundsBuilt: number, wins: number, podiums: number }

export type Profile = {
	version: number,
	createdAt: number,
	lastSeen: number,
	coins: number,
	xp: number,
	level: number,
	owned: { [string]: boolean }, -- itemId -> true (bought with coins / granted)
	packs: { [string]: boolean }, -- product pack key -> true
	templates: { [string]: boolean }, -- extra template ids unlocked
	flair: { [string]: boolean }, -- cosmetic flair / badges / emotes
	extraGallerySlots: number,
	favourites: { string },
	-- Wave 3 inventory layout. hotbar: exactly 9 entries, "" = empty slot (no
	-- holes: DataStores can't store sparse arrays). folders: named favourite
	-- folders, each a list of item ids.
	hotbar: { string },
	favouriteFolders: { { name: string, items: { string } } },
	recents: { string },
	swatches: { string },
	fairJudge: FairJudgeStats,
	gallery: { SavedRoom },
	nextRoomId: number,
	settings: Settings,
	tutorialSeen: boolean,
	quests: QuestState,
	streak: StreakState,
	seasonPass: SeasonPassState,
	stats: Stats,
	purchases: { [string]: number }, -- PurchaseId -> granted at (unix seconds)
	grants: { [string]: number }, -- idempotency key -> applied at
	ledger: { LedgerEntry }, -- most recent coin movements (bounded)
	moderation: ModerationState,
}

local DEFAULT_SETTINGS: Settings = {
	textScale = 1,
	reducedMotion = false,
	colorblind = false,
	musicVolume = 0.6,
	sfxVolume = 0.8,
}

local function emptyBucket(): QuestBucket
	return { period = -1, quests = {} }
end

function Schema.new(now: number): Profile
	return {
		version = Schema.VERSION,
		createdAt = now,
		lastSeen = now,
		coins = 0,
		xp = 0,
		level = 1,
		owned = {},
		packs = {},
		templates = {},
		flair = {},
		extraGallerySlots = 0,
		favourites = {},
		hotbar = { "", "", "", "", "", "", "", "", "" },
		favouriteFolders = {},
		recents = {},
		swatches = {},
		fairJudge = {
			rounds = 0,
			multiplierSum = 0,
			best = 0,
			last = 0,
			tier = 0,
			trust = 1,
			flags = 0,
			patterns = {},
			scoringHistory = {},
		},
		gallery = {},
		nextRoomId = 1,
		settings = table.clone(DEFAULT_SETTINGS),
		tutorialSeen = false,
		quests = { daily = emptyBucket(), weekly = emptyBucket() },
		streak = { lastDay = -1, count = 0, best = 0 },
		seasonPass = { seasonId = "", xp = 0, claimedFree = {}, claimedPaid = {} },
		stats = { roundsPlayed = 0, roundsBuilt = 0, wins = 0, podiums = 0 },
		purchases = {},
		grants = {},
		ledger = {},
		moderation = { hidden = {} },
	}
end

function Schema.deepCopy<T>(value: T): T
	local v: any = value
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, item in v do
		out[k] = Schema.deepCopy(item)
	end
	return out :: any
end

-- Copy-on-write for narrow updates: shallow-copies the profile and deep-copies
-- only the named top-level fields, so a small change (a quest tick) doesn't
-- copy the whole gallery. Untouched fields are shared with the original,
-- which must therefore be treated as immutable by the caller.
function Schema.cloneFields(profile: { [string]: any }, fields: { string }): { [string]: any }
	local out = table.clone(profile)
	for _, f in fields do
		out[f] = Schema.deepCopy(profile[f])
	end
	return out
end

-- Fill missing fields from defaults (recursively for nested records, not for
-- maps/lists, which keep whatever the player has). Wrong-typed fields are
-- replaced by defaults so a corrupt field never crashes gameplay code.
local RECORD_KEYS = {
	fairJudge = true,
	settings = true,
	quests = true,
	streak = true,
	seasonPass = true,
	stats = true,
	moderation = true,
}

local function fill(target: { [string]: any }, defaults: { [string]: any }, recurse: boolean)
	for k, dv in defaults do
		local v = target[k]
		if v == nil or type(v) ~= type(dv) then
			target[k] = Schema.deepCopy(dv)
		elseif recurse and type(dv) == "table" and RECORD_KEYS[k] then
			fill(v, dv, k == "quests")
		end
	end
end

function Schema.reconcile(profile: { [string]: any }, now: number): Profile
	fill(profile, Schema.new(now) :: any, true)
	profile.settings = Schema.sanitizeSettings(profile.settings)
	if profile.coins < 0 or profile.coins ~= profile.coins then
		profile.coins = 0
	end
	return profile :: any
end

local function clampNum(v: any, lo: number, hi: number, default: number): number
	if type(v) ~= "number" or v ~= v then
		return default
	end
	return math.clamp(v, lo, hi)
end

function Schema.sanitizeSettings(raw: any): Settings
	local s = if type(raw) == "table" then raw else {}
	return {
		textScale = clampNum(s.textScale, 0.8, 1.5, DEFAULT_SETTINGS.textScale),
		reducedMotion = s.reducedMotion == true,
		colorblind = s.colorblind == true,
		musicVolume = clampNum(s.musicVolume, 0, 1, DEFAULT_SETTINGS.musicVolume),
		sfxVolume = clampNum(s.sfxVolume, 0, 1, DEFAULT_SETTINGS.sfxVolume),
	}
end

-- Most-recently-used list: value moves to the front, list capped at `max`.
function Schema.pushBounded<T>(list: { T }, value: T, max: number, unique: boolean)
	if unique then
		local idx = table.find(list, value)
		if idx then
			table.remove(list, idx)
		end
	end
	table.insert(list, 1, value)
	while #list > max do
		table.remove(list)
	end
end

-- Prune the PurchaseId ledger. Entries younger than keepDays are always
-- kept (Roblox may re-deliver a receipt for a while); older ones are only
-- dropped when the ledger is over its count cap, oldest first.
function Schema.pruneReceipts(
	profile: Profile,
	now: number,
	cfg: { maxReceipts: number, receiptKeepDays: number }
)
	local entries: { { id: string, t: number } } = {}
	for id, t in profile.purchases do
		table.insert(entries, { id = id, t = t })
	end
	if #entries <= cfg.maxReceipts then
		return
	end
	table.sort(entries, function(a: { id: string, t: number }, b: { id: string, t: number }): boolean
		return a.t < b.t
	end)
	local cutoff = now - cfg.receiptKeepDays * 86400
	local excess = #entries - cfg.maxReceipts
	for _, e in entries do
		if excess <= 0 or e.t >= cutoff then
			break
		end
		profile.purchases[e.id] = nil
		excess -= 1
	end
end

return Schema
