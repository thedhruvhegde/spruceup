--!strict
--[[
	Every network boundary in Spruce Up, in one table.

	The server Net layer (src/server/Net.luau, M0 task A-6) creates one
	RemoteEvent/RemoteFunction per entry under ReplicatedStorage.Remotes and
	wraps each client->server handler with, in order:

	  1. phase gate   — `phases`: request is dropped outside these round phases
	  2. rate limit   — token bucket per player per remote (`rate`)
	  3. schema       — Guard check of the payload (`schema`)
	  4. ownership    — services check the player owns the room / item / uid
	  5. handler      — service logic; returns OpResult for functions

	Failures at steps 1–3 never reach service code. They increment the
	player's anomaly counter (Telemetry "remote_rejected") and, for
	RemoteFunctions, return { ok = false, reason = <code> }.

	Clients NEVER send: scores, coins, XP, item grants, dwell time, timestamps,
	other players' ids, or room ownership. Those are server-derived.

	Type aliases for payloads live in Shared/Types.luau.
]]

local Guard = require("../Guard")

export type Direction = "ClientToServer" | "ServerToClient"
export type Kind = "Event" | "Function"
export type RemoteDef = {
	kind: Kind,
	direction: Direction,
	schema: Guard.Check?, -- client->server only
	rate: { capacity: number, refillPerSecond: number }?, -- client->server only
	phases: { string }?, -- allowed RoundPhase values; nil = any phase
	payload: string, -- Types.luau type name, for docs and codegen
	notes: string?,
}

-- ------------------------------------------------------------- shared pieces

local MAX_GRID = 400 -- grid units; largest L template is well under this
local BUILD_PHASES = { "Build", "Practice", "Freeplay" }

local cell = Guard.struct({
	x = Guard.int(-MAX_GRID, MAX_GRID),
	y = Guard.int(0, MAX_GRID),
	z = Guard.int(-MAX_GRID, MAX_GRID),
})
local surface = Guard.enum({ "floor", "wall", "ceiling", "mount" })
local quarterTurn = Guard.int(0, 3)
local uid = Guard.int(1, 1_000_000)
local wallIndex = Guard.int(1, 16)
local mountName = Guard.string(32, "^[a-z][a-z0-9_]*$")

local materialChoice = Guard.struct({
	material = Guard.enum({
		"wood",
		"metal",
		"glass",
		"fabric",
		"stone",
		"brick",
		"plaster",
		"tile",
		"marble",
		"leather",
		"plastic",
		"neon",
	}),
	wood = Guard.optional(Guard.enum({ "oak", "walnut", "pine", "ebony", "birch", "painted" })),
})

local placement = {
	surface = surface,
	cell = cell,
	rotation = quarterTurn,
	wallIndex = Guard.optional(wallIndex),
	parentUid = Guard.optional(uid),
	mountPoint = Guard.optional(mountName),
}

local function with(
	base: { [string]: Guard.Check },
	extra: { [string]: Guard.Check }
): { [string]: Guard.Check }
	local t = table.clone(base)
	for k, v in extra do
		t[k] = v
	end
	return t
end

local wallFinish = Guard.struct({
	paint = Guard.hexColor,
	pattern = Guard.enum({ "plain", "stripes", "damask", "geometric", "floral", "checker" }),
	patternColor = Guard.hexColor,
	patternScale = Guard.number(0.5, 2),
	wainscoting = Guard.boolean(),
	wainscotColor = Guard.optional(Guard.hexColor),
	baseboard = Guard.boolean(),
	crownMolding = Guard.boolean(),
})

local floorFinish = Guard.struct({
	style = Guard.enum({ "planks", "herringbone", "tiles", "carpet", "concrete", "stone" }),
	color = Guard.hexColor,
	material = materialChoice,
})

local CANVAS_MAX_PIXELS_PER_OP = 64
local pixel = Guard.tuple({ Guard.int(0, 31), Guard.int(0, 31), Guard.int(0, 16) })

-- ------------------------------------------------------------- definitions

local Definitions: { [string]: RemoteDef } = {
	-- ===== Build (client -> server) =====================================
	PlaceItem = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "PlaceItemRequest -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct(with(placement, { itemId = Guard.id })),
		notes = "Server checks ownership/unlock of itemId, item cap, light cap, footprint overlap, bounds, surface & mount compatibility.",
	},
	MoveItem = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "MoveItemRequest -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 15, refillPerSecond = 6 },
		schema = Guard.struct(with(placement, { uid = uid })),
		notes = "Children mounted on the moved item move with it; move is rejected if any child would become invalid.",
	},
	RemoveItem = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 15, refillPerSecond = 6 },
		schema = Guard.struct({ uid = uid }),
		notes = "Removes mounted children too (recorded as one undo step).",
	},
	DuplicateItem = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid, cell, rotation } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({ uid = uid, cell = cell, rotation = quarterTurn }),
	},
	SetItemSlot = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "SetSlotRequest -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 20, refillPerSecond = 8 },
		schema = Guard.struct({
			uid = uid,
			slot = mountName,
			color = Guard.optional(Guard.hexColor),
			material = Guard.optional(materialChoice),
		}),
		notes = "Slot must exist on ItemDef.colorSlots; material must be in ItemDef.materialOptions[slot]; wood finish must be unlocked.",
	},
	SetLight = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid, color, brightness, range } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 20, refillPerSecond = 8 },
		schema = Guard.struct({
			uid = uid,
			color = Guard.hexColor,
			brightness = Guard.number(0, 10), -- further clamped by Config
			range = Guard.number(0, 60),
		}),
	},
	SetWallFinish = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ wallIndex, finish: WallFinish } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({ wallIndex = wallIndex, finish = wallFinish }),
	},
	SetFloorFinish = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ finish: FloorFinish } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({ finish = floorFinish }),
	},
	SetAmbient = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "AmbientSettings -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({
			timeOfDay = Guard.number(0, 24),
			preset = Guard.enum({ "cozy", "bright", "moody", "neon", "candlelit", "custom" }),
		}),
	},
	TweakLayout = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "LayoutTweaks -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 5, refillPerSecond = 1 },
		schema = Guard.struct({
			wallLengthDeltas = Guard.optional(Guard.map(Guard.int(1, 16), Guard.int(-40, 40), 16)),
			ceilingHeight = Guard.optional(Guard.int(8, 60)),
			doorOffset = Guard.optional(Guard.int(0, MAX_GRID)),
			windows = Guard.optional(Guard.array(
				Guard.struct({
					kind = Guard.enum({ "window" }),
					wallIndex = wallIndex,
					offset = Guard.int(0, MAX_GRID),
					width = Guard.int(2, 20),
					height = Guard.int(2, 20),
					sill = Guard.optional(Guard.int(0, 20)),
				}),
				8
			)),
		}),
		notes = "Rejected if any placed item would become out of bounds; server re-validates the whole room against TemplateDef.tweakLimits.",
	},
	CanvasOp = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "CanvasOpRequest -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 20, refillPerSecond = 10 },
		schema = Guard.struct({
			wallIndex = wallIndex,
			op = Guard.enum({ "paint", "fill", "clear", "stamp" }),
			pixels = Guard.optional(Guard.array(pixel, CANVAS_MAX_PIXELS_PER_OP)),
			at = Guard.optional(Guard.tuple({ Guard.int(0, 31), Guard.int(0, 31) })),
			paletteIndex = Guard.optional(Guard.int(0, 16)),
			stampId = Guard.optional(Guard.id),
			mirror = Guard.optional(Guard.boolean()),
		}),
		notes = "Clients batch strokes (<=64 px/op). Canvas content is never replicated to other players before Results.",
	},
	PipeOp = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "PipeOpRequest -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 15, refillPerSecond = 6 },
		schema = Guard.struct({
			op = Guard.enum({ "add", "remove", "set_finish" }),
			structureId = Guard.optional(uid),
			segment = Guard.optional(Guard.struct({
				kind = Guard.enum({
					"straight",
					"elbow",
					"tee",
					"cross",
					"valve",
					"end_cap",
					"bracket",
					"board",
				}),
				cell = cell,
				rotation = Guard.tuple({ quarterTurn, quarterTurn, quarterTurn }),
				length = Guard.optional(Guard.int(1, 16)),
			})),
			segmentUid = Guard.optional(uid),
			finish = Guard.optional(materialChoice),
			color = Guard.optional(Guard.hexColor),
		}),
		notes = "Server recomputes connectivity + anchoring after every op; unanchored structures are flagged in UI and excluded from craft score.",
	},
	Undo = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{} -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 5 },
		schema = Guard.empty(),
		notes = "Command history (>=30 steps) lives on the server; client mirrors it for instant feedback.",
	},
	Redo = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{} -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 5 },
		schema = Guard.empty(),
	},
	SetRoomName = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ name } -> OpResult",
		phases = { "Build", "Lockout", "Practice", "Freeplay" },
		rate = { capacity = 3, refillPerSecond = 0.2 },
		schema = Guard.struct({ name = Guard.string(40) }),
		notes = "Filtered with TextService:FilterStringAsync + GetNonChatStringForBroadcastAsync before anyone else sees it. Filter failure => default name.",
	},
	RequestThemePreview = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{} -> ThemeMatchBreakdown",
		phases = { "Build", "Practice" },
		rate = { capacity = 2, refillPerSecond = 0.2 },
		schema = Guard.empty(),
		notes = "Category breakdown only vs numeric score is an open playtest decision (brief §20.4).",
	},
	RequestResync = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{} -> RoomState (own room only)",
		rate = { capacity = 2, refillPerSecond = 0.1 },
		schema = Guard.empty(),
	},

	-- ===== Round (client -> server) =====================================
	VoteThemeChoice = {
		kind = "Event",
		direction = "ClientToServer",
		payload = "{ choice: 1..3 }",
		phases = { "Intermission" },
		rate = { capacity = 3, refillPerSecond = 0.5 },
		schema = Guard.struct({ choice = Guard.int(1, 3) }),
		notes = "Last vote wins.",
	},
	SubmitVote = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "VoteRequest -> OpResult",
		phases = { "Tour" },
		rate = { capacity = 6, refillPerSecond = 2 },
		schema = Guard.struct({ token = Guard.token, stars = Guard.int(1, 5) }),
		notes = "Token must belong to this voter's tour schedule and not be their own room. Dwell is computed server-side from the schedule; <3s => recorded with eligible=false. Re-voting the same token overwrites until the slot's final window closes (no replay accumulation).",
	},
	React = {
		kind = "Event",
		direction = "ClientToServer",
		payload = "ReactRequest",
		phases = { "Tour", "Results" },
		rate = { capacity = 5, refillPerSecond = 1 },
		schema = Guard.struct({
			token = Guard.token,
			reaction = Guard.enum({ "heart", "sparkle", "laugh", "wow" }),
		}),
		notes = "Cosmetic only; never read by Scoring.",
	},
	Report = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "ReportRequest -> OpResult",
		rate = { capacity = 3, refillPerSecond = 0.05 },
		schema = Guard.struct({
			token = Guard.optional(Guard.token),
			galleryRoomId = Guard.optional(Guard.string(40, "^[A-Za-z0-9_-]+$")),
			target = Guard.enum({ "room", "canvas", "room_name" }),
			reason = Guard.enum({ "inappropriate", "offensive", "spam", "other" }),
		}),
		notes = "Reporter immediately stops seeing the target. Threshold of reports => server-wide hide pending review.",
	},
	TutorialProgress = {
		kind = "Event",
		direction = "ClientToServer",
		payload = "{ step }",
		rate = { capacity = 5, refillPerSecond = 1 },
		schema = Guard.struct({
			step = Guard.enum({ "place", "recolor", "light", "rate", "done", "skipped" }),
		}),
		notes = "Only affects tutorial-seen flag; grants nothing.",
	},

	-- ===== Server -> client ============================================
	PhaseChanged = { kind = "Event", direction = "ServerToClient", payload = "PhaseInfo" },
	ThemeChoices = { kind = "Event", direction = "ServerToClient", payload = "{ ThemeChoice }" },
	Briefing = { kind = "Event", direction = "ServerToClient", payload = "BriefingPayload" },
	RoomAssigned = { kind = "Event", direction = "ServerToClient", payload = "RoomState (own, initial)" },
	TourSchedule = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ TourSlot }",
		notes = "Per-voter randomized order; no author ids; no tallies.",
	},
	Results = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "RoundResult (flaggedVoters stripped, own VoterReward only)",
	},
	WalletChanged = { kind = "Event", direction = "ServerToClient", payload = "{ coins, xp, level }" },
	Notice = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ code, args }",
		notes = "Localizable toast codes.",
	},
}

-- Domain extension files (each owned by one agent; see docs/CONVENTIONS.md).
local extensions: { { [string]: any } } = {
	require("./Ext/Round"),
	require("./Ext/Build"),
	require("./Ext/Decor"),
	require("./Ext/Scoring"),
	require("./Ext/UI"),
	require("./Ext/Economy"),
	require("./Ext/Moderation"),
}
for _, ext in extensions do
	for name, def in ext do
		assert(Definitions[name] == nil, "duplicate remote " .. name)
		Definitions[name] = def
	end
end

return Definitions
