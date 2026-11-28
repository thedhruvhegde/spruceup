--!strict
-- Remote definitions owned by the Round domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
local Guard = require("../../Guard")

-- Every phase, listed explicitly (CONVENTIONS rule 6): these remotes are
-- needed whatever the round is doing.
local ALL_PHASES =
	{ "Intermission", "Briefing", "Build", "Lockout", "Tour", "Results", "Practice", "Freeplay" }

local defs: { [string]: any } = {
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
