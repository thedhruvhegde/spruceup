--!strict
--[[
	ui/Store — the client's UI-side view of the session (singleton).

	Written by the UIShell controller from server events; read by every UI
	controller. Never authoritative: it only mirrors what the server sent.

	Fields: phase (PhaseInfo?), role (string?), themeChoices, briefing, theme,
	room (own RoomState?), tour ({TourSlot}?), result (RoundResult?),
	wallet ({coins,xp,level}?), walletAtRoundStart, profile {favorites,
	recents, swatches, tutorialSeen, loaded}, settings (UISettings).

	Signals (Shared/Signal): PhaseChanged(info, prev), RoleChanged(role),
	ThemeChoices(list), Briefing(payload), RoomChanged(room), Tour(slots),
	Results(result), RewardSummary(summary), WalletChanged(wallet, prev),
	ProfileChanged(profile), SettingsChanged(settings), ContentHidden(info),
	Bus(name, ...) — a loose UI event bus (e.g. "tutorial", "recolor").

	Wave 2 (Rounds): variant (RoundVariant?), series ({round, of}?),
	variantChoices, twist (public card {id, text}?), secret (own hidden card?),
	partner ({userId, name}?), standings (SeriesStandings payload?),
	host ({settings, isHost}). Signals: VariantChanged(variant),
	VariantChoices(list), TwistDealt(card), SecretAssigned(card),
	PartnerChanged(partner?), SeriesStandings(payload), HostChanged(host).
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Settings = require(Shared:WaitForChild("UI"):WaitForChild("Settings")) :: any

local Store = {
	phase = nil :: any,
	role = nil :: string?,
	themeChoices = nil :: any,
	briefing = nil :: any,
	theme = nil :: any,
	room = nil :: any,
	roomRoundId = nil :: string?,
	tour = nil :: any,
	result = nil :: any,
	rewardSummary = nil :: any,
	wallet = nil :: any,
	walletAtRoundStart = nil :: any,
	profile = {
		favorites = {} :: { string },
		recents = {} :: { string },
		swatches = {} :: { string },
		tutorialSeen = false,
		loaded = false,
		owned = {} :: { [string]: boolean }, -- wave 3: GetProfileView owned/packs/passes
		packs = {} :: { [string]: boolean },
		passes = {} :: { [string]: boolean },
		judgeTier = nil :: number?,
	},
	settings = Settings.defaults(),
	counts = { items = 0, lights = 0 },
	variant = nil :: string?,
	series = nil :: any,
	variantChoices = nil :: any, -- { {variant, title, blurb, buildSeconds} }
	variantPinned = false,
	twist = nil :: any,
	secret = nil :: any,
	partner = nil :: any,
	standings = nil :: any,
	host = { settings = {}, isHost = false } :: any,
}

Store.PhaseChanged = Signal.new()
Store.RoleChanged = Signal.new()
Store.ThemeChoices = Signal.new()
Store.Briefing = Signal.new()
Store.RoomChanged = Signal.new()
Store.Tour = Signal.new()
Store.Results = Signal.new()
Store.RewardSummary = Signal.new()
Store.WalletChanged = Signal.new()
Store.ProfileChanged = Signal.new()
Store.SettingsChanged = Signal.new()
Store.ContentHidden = Signal.new()
Store.CountsChanged = Signal.new()
Store.Bus = Signal.new()
Store.VariantChanged = Signal.new()
Store.VariantChoices = Signal.new()
Store.TwistDealt = Signal.new()
Store.SecretAssigned = Signal.new()
Store.PartnerChanged = Signal.new()
Store.SeriesStandings = Signal.new()
Store.HostChanged = Signal.new()

function Store.now(): number
	return workspace:GetServerTimeNow()
end

function Store.phaseName(): string
	return if Store.phase then Store.phase.phase else "Intermission"
end

function Store.isBuildPhase(): boolean
	local p = Store.phaseName()
	return p == "Build" or p == "Practice" or p == "Freeplay"
end

function Store.isSpectator(): boolean
	return Store.role == "spectator"
end

function Store.emit(name: string, ...: any)
	Store.Bus:fire(name, ...)
end

return Store
