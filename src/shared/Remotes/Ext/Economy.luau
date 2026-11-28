--!strict
-- Remote definitions owned by the Economy domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
--
-- The client never sends coins, XP, prices, grants or ownership. It only
-- names what it wants (an item id, a gallery slot, a share code); the server
-- looks everything else up.
local Guard = require("../../Guard")

local slotId = Guard.string(8, "^r%d+$")
-- share codes: 7 chars of the economy.json alphabet; clients may type
-- lower case, spaces or dashes, which the server normalises.
local shareCode = Guard.string(12, "^[A-Za-z0-9 %-]+$")
local roomName = Guard.string(40)

-- Phases where a player has a room to save but is not mid-competition.
local SAVE_PHASES = { "Intermission", "Results", "Practice", "Freeplay" }
-- Profile, settings and store remotes work in every phase (listed explicitly
-- so every client->server remote declares its phases).
local ALL_PHASES =
	{ "Intermission", "Briefing", "Build", "Lockout", "Tour", "Results", "Practice", "Freeplay" }
-- Browsing other people's rooms: not while building or rating.
local BROWSE_PHASES = { "Intermission", "Results", "Practice", "Freeplay" }

local defs: { [string]: any } = {
	-- ===== profile / settings =========================================
	GetProfileView = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{} -> { ok, wallet{coins,xp,level,xpIntoLevel,xpForNext}, owned{itemId}, packs{key}, favourites, recents, swatches, settings, judge{rounds,average,best,tier}, quests, streak, seasonPass, gallery{used,cap}, passes{key} }",
		rate = { capacity = 4, refillPerSecond = 0.5 },
		schema = Guard.empty(),
		notes = "Own profile only. Judge stats show your own numbers; never other players' votes.",
	},
	SaveSettings = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{ textScale?: 0.8..1.5, reducedMotion?: bool, colorblind?: bool, musicVolume?: 0..1, sfxVolume?: 0..1 } -> OpResult",
		rate = { capacity = 5, refillPerSecond = 0.5 },
		schema = Guard.struct({
			textScale = Guard.optional(Guard.number(0.8, 1.5)),
			reducedMotion = Guard.optional(Guard.boolean()),
			colorblind = Guard.optional(Guard.boolean()),
			musicVolume = Guard.optional(Guard.number(0, 1)),
			sfxVolume = Guard.optional(Guard.number(0, 1)),
		}),
		notes = "Partial updates allowed; missing fields keep their saved value.",
	},
	SetFavourite = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{ itemId, on: bool } -> OpResult",
		rate = { capacity = 10, refillPerSecond = 2 },
		schema = Guard.struct({ itemId = Guard.id, on = Guard.boolean() }),
		notes = "itemId must exist in the catalog. List capped (economy.json profile.maxFavourites).",
	},
	SaveInventoryLayout = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = '{ hotbar: {itemId|""} (9), folders: {{name, items:{itemId}}} (<=8, <=60 each) } -> OpResult',
		rate = { capacity = 4, refillPerSecond = 0.5 },
		schema = Guard.struct({
			hotbar = Guard.array(Guard.string(64, "^[a-z0-9_]*$"), 9),
			folders = Guard.array(
				Guard.struct({
					name = Guard.string(24),
					items = Guard.array(Guard.id, 60),
				}),
				8
			),
		}),
		notes = "Client debounces. Unknown item ids are dropped server-side; folder names are filtered before being shown to anyone (they never are: own-profile only).",
	},
	AddSwatch = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{ color: #RRGGBB } -> OpResult",
		rate = { capacity = 10, refillPerSecond = 2 },
		schema = Guard.struct({ color = Guard.hexColor }),
		notes = "Most-recent-first, capped (profile.maxSwatches).",
	},

	-- ===== coins / store ===============================================
	BuyItemWithCoins = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{ itemId } -> { ok, reason?, coins? }",
		rate = { capacity = 4, refillPerSecond = 1 },
		schema = Guard.struct({ itemId = Guard.id }),
		notes = "Price comes from the ItemDef (unlock.type == 'coins'). Idempotent per item ('buy:<itemId>'); never overdraws. reasons: not_for_coins | already_owned | insufficient | unknown_item | not_loaded",
	},
	GetStoreCatalog = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{} -> { ok, products{key,productId,title,description,kind}, passes{key,gamePassId,title,description,owned}, isVipServer }",
		rate = { capacity = 3, refillPerSecond = 0.2 },
		schema = Guard.empty(),
		notes = "Only entries with a non-zero id are listed. Client prompts with MarketplaceService; grants happen in ProcessReceipt only.",
	},
	ClaimSeasonReward = {
		kind = "Function",
		direction = "ClientToServer",
		phases = ALL_PHASES,
		payload = "{ tier: 1..50, track: 'free'|'paid' } -> { ok, reason?, reward? }",
		rate = { capacity = 5, refillPerSecond = 1 },
		schema = Guard.struct({ tier = Guard.int(1, 50), track = Guard.enum({ "free", "paid" }) }),
	},

	-- ===== gallery =====================================================
	GallerySave = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ slotId?: 'r<n>', name?: string<=40 } -> { ok, reason?, room? }",
		phases = SAVE_PHASES,
		rate = { capacity = 3, refillPerSecond = 0.1 },
		schema = Guard.struct({ slotId = Guard.optional(slotId), name = Guard.optional(roomName) }),
		notes = "Saves the player's CURRENT room as the server holds it (Room:getRoom). slotId overwrites; omitted appends. reasons: gallery_full | room_too_large | no_room | no_slot | not_loaded",
	},
	GalleryList = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{} -> { ok, rooms{id,name,themeId,savedAt,shareCode,likes}, cap }",
		rate = { capacity = 4, refillPerSecond = 0.5 },
		schema = Guard.empty(),
	},
	GalleryLoad = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ slotId } -> OpResult",
		phases = { "Freeplay" },
		rate = { capacity = 2, refillPerSecond = 0.1 },
		schema = Guard.struct({ slotId = slotId }),
		notes = "Own rooms only; loads into Freeplay via Room:loadForFreeplay.",
	},
	GalleryDelete = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{ slotId } -> OpResult",
		rate = { capacity = 3, refillPerSecond = 0.2 },
		schema = Guard.struct({ slotId = slotId }),
		notes = "Also retires the room's share code.",
	},
	GalleryShareCode = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{ slotId } -> { ok, reason?, code? }",
		rate = { capacity = 2, refillPerSecond = 0.05 },
		schema = Guard.struct({ slotId = slotId }),
		notes = "Returns the existing code if the room already has one.",
	},
	GalleryVisit = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{ code } -> { ok, reason?, room?{code,name,themeId,encoded,likes,likedByMe,isOwn,blurCanvases,canvasesHidden} }",
		rate = { capacity = 3, refillPerSecond = 0.2 },
		schema = Guard.struct({ code = shareCode }),
		notes = "Name is filtered for the viewer. Hidden/reported rooms return reason 'unavailable'. Snapshot renders client-side.",
	},
	GalleryLike = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{ code } -> { ok, reason?, likes? }",
		rate = { capacity = 5, refillPerSecond = 0.5 },
		schema = Guard.struct({ code = shareCode }),
		notes = "One like per user per room; liking your own room is refused.",
	},
	GalleryTop = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{} -> { ok, rooms{code,name,themeId,likes} }",
		rate = { capacity = 2, refillPerSecond = 0.1 },
		schema = Guard.empty(),
		notes = "Cross-server MemoryStore top list; moderation-hidden rooms excluded.",
	},
	GetLeaderboard = {
		kind = "Function",
		direction = "ClientToServer",
		phases = BROWSE_PHASES,
		payload = "{} -> { ok, week, entries{rank,userId,name,wins,rounds,avgScore} }",
		rate = { capacity = 2, refillPerSecond = 0.1 },
		schema = Guard.empty(),
	},

	-- ===== server -> client ============================================
	RoundRewardSummary = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ roundId, coins, xp, placementCoins, participationCoins, judgeCoins, judgeXp, multiplier, rank?, levelUp? }",
	},
	QuestsChanged = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ daily{id,title,progress,target,done}, weekly{...}, streak{count,best}, completed{id,coins,xp}? }",
	},
}

return defs
