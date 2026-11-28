--!strict
-- Remote definitions owned by the Round domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
local Guard = require("../../Guard")

-- Every phase, listed explicitly (CONVENTIONS rule 6): these remotes are
-- needed whatever the round is doing.
local ALL_PHASES =
	{ "Intermission", "Briefing", "Build", "Lockout", "Tour", "Results", "Practice", "Freeplay" }

local VARIANTS = { "classic", "speed", "twist", "duo", "remix", "secret", "tournament" }

local defs: { [string]: any } = {
	-- ===== wave 2: variants, twists, tournaments, VIP host ===============
	VoteVariantChoice = {
		kind = "Event",
		direction = "ClientToServer",
		payload = "{ choice: 1..6 }",
		phases = { "Intermission" },
		rate = { capacity = 3, refillPerSecond = 0.5 },
		schema = Guard.struct({ choice = Guard.int(1, 6) }),
		notes = "Vote among VariantChoices (index into choices). Last vote wins; ignored when pinned.",
	},
	HostSettings = {
		kind = "Function",
		direction = "ClientToServer",
		payload = '{ buildSeconds: int? (0 = default), variant: RoundVariant | "auto"?, themeId: string | "auto"?, clear: boolean? } -> { ok, reason?, settings: { buildSeconds?, variant?, themeId? } }',
		rate = { capacity = 3, refillPerSecond = 0.2 },
		phases = ALL_PHASES,
		schema = Guard.struct({
			buildSeconds = Guard.optional(Guard.int(0, 900)),
			variant = Guard.optional(Guard.enum({ "auto", table.unpack(VARIANTS) })),
			themeId = Guard.optional(Guard.id),
			clear = Guard.optional(Guard.boolean()),
		}),
		notes = "VIP servers only: the caller must be game.PrivateServerOwnerId (reason 'not_host' otherwise). Build time is clamped to data/round.json hostSettings.buildSeconds. Applies from the next round (or the current Intermission). Perks only: no scoring effect.",
	},
	VariantChoices = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ roundId, choices: { { variant, title, blurb, buildSeconds } }, pinned: boolean, series: { id, round, of }? }",
		notes = "Sent with ThemeChoices at every Intermission. pinned = true: nothing to vote on (rotation pin, host pick or tournament in progress).",
	},
	TwistDealt = {
		kind = "Event",
		direction = "ServerToClient",
		payload = '{ roundId, card: { id, text }, kind: "twist" | "secret", dealtAt: number }',
		notes = "twist: everyone, at variants.twist.dealAtFraction of Build. secret: only the room's own builders, at Briefing; revealed to others on TourSlot.secret and in Results entries.",
	},
	SeriesStandings = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ seriesId, round, of, final: boolean, standings: { { userId, points, wins, best, roundsPlayed, rank } }, podium: { UserId }? }",
		notes = "Tournament standings after each series round; final = true carries the top-3 podium.",
	},
	SetMode = {
		kind = "Function",
		direction = "ClientToServer",
		payload = '{ mode: "Competitive" | "Freeplay" } -> OpResult',
		rate = { capacity = 2, refillPerSecond = 0.2 },
		phases = ALL_PHASES,
		schema = Guard.struct({ mode = Guard.enum({ "Competitive", "Freeplay" }) }),
		notes = "Enter/leave Freeplay (no prompt, no timer, no scoring). Builders of a running round get reason 'in_round' until it ends. Leaving Freeplay mid-round makes you a spectator until the next Intermission.",
	},
	GetRoundState = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{} -> { phase: PhaseInfo, role: string?, themeChoices: { ThemeChoice }?, briefing: BriefingPayload?, tour: { TourSlot }? }",
		rate = { capacity = 3, refillPerSecond = 0.2 },
		phases = ALL_PHASES,
		schema = Guard.empty(),
		notes = "Resync for clients that (re)connect or missed a ServerToClient event. PhaseInfo.endsAt == 0 means no timer (Freeplay).",
	},
}

return defs
