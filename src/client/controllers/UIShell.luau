--!strict
--[[
	UIShell — boots the UI: theme, layers, and the bridge from server events
	into ui/Store. Every other UI controller reads Store, never raw remotes
	for shared state.

	Server -> client consumed here:
	  PhaseChanged, ThemeChoices, Briefing, RoomAssigned, TourSchedule, Results,
	  WalletChanged, Notice (base); RoundRewardSummary (Economy);
	  ContentHidden, ChatPolicy (Moderation).
	Wave 2 (Round, all optional): VariantChoices, TwistDealt (the twist card,
	or this builder's secret card), SeriesStandings, HostSettings, plus
	PhaseInfo.variant/.series and duo partner hints (PhaseInfo.partner,
	Briefing.partner, RoomState.coOwners).
	Client -> server: GetRoundState (Round) on start and when the role is
	unknown at Build start; GetProfileView (Economy) for settings/favourites.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Net = require(Client:WaitForChild("Net")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Theme = require(UI:WaitForChild("Theme")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any

local SharedUI = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI")
local Format = require(SharedUI:WaitForChild("Format")) :: any
local Settings = require(SharedUI:WaitForChild("Settings")) :: any

local UIShell = { Priority = 1 }

local Players = game:GetService("Players")

-- Duo partner from any of the shapes Rounds/Rooms may send.
local function setPartner(p: any)
	local partner = nil
	if type(p) == "table" then
		local uid = p.userId or p.partnerUserId
		if type(uid) == "number" then
			local name = p.name or p.displayName
			if type(name) ~= "string" then
				local plr = Players:GetPlayerByUserId(uid)
				name = if plr then plr.DisplayName else nil
			end
			partner = { userId = uid, name = name }
		end
	elseif type(p) == "number" then
		local plr = Players:GetPlayerByUserId(p)
		partner = { userId = p, name = if plr then plr.DisplayName else nil }
	end
	local prev = Store.partner
	if (prev and prev.userId) ~= (partner and partner.userId) then
		Store.partner = partner
		Store.PartnerChanged:fire(partner)
	end
end

local function partnerFromRoom(room: any)
	if type(room) ~= "table" then
		return
	end
	local me = Players.LocalPlayer and Players.LocalPlayer.UserId
	local owners = room.coOwners or room.owners
	if type(owners) == "table" then
		for _, uid in owners do
			if type(uid) == "number" and uid ~= me then
				setPartner(uid)
				return
			end
		end
	end
	if type(room.ownerUserId) == "number" and room.ownerUserId ~= me and me ~= nil then
		setPartner(room.ownerUserId) -- we are the duo partner; the lead owns the room
	end
end

-- VariantChoices: { roundId, choices, pinned, series? } (or a bare list).
local function setVariantChoices(p: any)
	if type(p) ~= "table" then
		return
	end
	local list = if type(p.choices) == "table" then p.choices else p
	Store.variantChoices = list
	Store.variantPinned = p.pinned == true
	if type(p.series) == "table" then
		Store.series = p.series
	end
	Store.VariantChoices:fire(list)
end

local function setVariant(v: any, series: any)
	if type(series) == "table" then
		Store.series = series
	end
	if type(v) == "string" and v ~= Store.variant then
		Store.variant = v
		Store.VariantChanged:fire(v)
	end
end

-- TwistDealt: the round's twist card, or (variant "secret") this builder's own
-- hidden card. Accepts { card, kind } or the card itself.
local function onTwist(p: any)
	if type(p) ~= "table" then
		return
	end
	local card = if type(p.card) == "table" then p.card else p
	if type(card.text) ~= "string" then
		return
	end
	local kind = p.kind
		or (if p.secret == true or card.secret == true then "secret" else nil)
		or (if Store.variant == "secret" then "secret" else "twist")
	if kind == "secret" then
		Store.secret = card
		Store.SecretAssigned:fire(card)
	else
		Store.twist = card
		Store.TwistDealt:fire(card)
	end
end

local function onHost(p: any)
	if type(p) ~= "table" then
		return
	end
	local settings = if type(p.settings) == "table" then p.settings else p
	local isHost = p.isHost
	if type(isHost) ~= "boolean" then
		isHost = Store.host.isHost
	end
	Store.host = { settings = settings, isHost = isHost }
	Store.HostChanged:fire(Store.host)
end

local function setPhase(info: any)
	if type(info) ~= "table" or type(info.phase) ~= "string" then
		return
	end
	local prev = Store.phase
	Store.phase = info
	if info.phase == "Intermission" and (prev == nil or prev.phase ~= "Intermission") then
		Store.result = nil
		Store.tour = nil
		Store.rewardSummary = nil
		Store.themeChoices = nil -- the new round's ThemeChoices follow PhaseChanged
		Store.briefing = nil
		Store.theme = nil
		Store.walletAtRoundStart = Store.wallet
		Store.twist = nil
		Store.secret = nil
		Store.variantChoices = nil
		Store.variantPinned = false
		if Store.partner then
			Store.partner = nil
			Store.PartnerChanged:fire(nil)
		end
	end
	setVariant(info.variant, info.series)
	if info.partner ~= nil then
		setPartner(info.partner)
	end
	if type(info.role) == "string" and info.role ~= Store.role then
		Store.role = info.role
		Store.RoleChanged:fire(info.role)
	end
	Store.PhaseChanged:fire(info, prev)
end

local function setRole(role: any)
	if type(role) == "string" and role ~= Store.role then
		Store.role = role
		Store.RoleChanged:fire(role)
	end
end

local function resync()
	local res = SafeNet.invoke("GetRoundState", {})
	if type(res) ~= "table" or res.ok == false then
		return
	end
	if res.phase then
		setPhase(res.phase)
	end
	setRole(res.role)
	if res.themeChoices then
		Store.themeChoices = res.themeChoices
		Store.ThemeChoices:fire(res.themeChoices)
	end
	if res.briefing then
		Store.briefing = res.briefing
		Store.theme = res.briefing.theme
		Store.Briefing:fire(res.briefing)
	end
	if res.tour and #res.tour > 0 then
		Store.tour = res.tour
		Store.Tour:fire(res.tour)
	end
	setVariantChoices(res.variantChoices)
	if res.twist then
		onTwist(res.twist)
	end
	if type(res.series) == "table" then
		Store.standings = res.series
		Store.SeriesStandings:fire(res.series)
	end
	if type(res.host) == "table" then
		onHost({ settings = res.host, isHost = res.isHost })
	end
end

local function loadProfile()
	local res = SafeNet.invoke("GetProfileView", {})
	if type(res) ~= "table" or res.ok == false then
		Theme.apply(Store.settings)
		return
	end
	local p = Store.profile
	p.favorites = if type(res.favourites) == "table" then res.favourites else p.favorites
	p.recents = if type(res.recents) == "table" then res.recents else p.recents
	p.hotbar = if type(res.hotbar) == "table" then res.hotbar else nil
	p.favoriteFolders = if type(res.favouriteFolders) == "table" then res.favouriteFolders else nil
	p.swatches = if type(res.swatches) == "table" then res.swatches else p.swatches
	-- wave 3 inventory: ownership sets (owned items, packs, passes, judge tier)
	local function set(list: any): { [string]: boolean }
		local out = {}
		for k, v in (if type(list) == "table" then list else {}) do
			if type(v) == "string" then
				out[v] = true
			elseif type(k) == "string" and v then
				out[k] = true
			end
		end
		return out
	end
	p.owned = set(res.owned)
	p.packs = set(res.packs)
	p.passes = set(res.passes)
	p.judgeTier = type(res.judge) == "table" and res.judge.tier or nil
	if type(res.tutorialSeen) == "boolean" then
		p.tutorialSeen = res.tutorialSeen
	end
	p.loaded = true
	if res.settings then
		Store.settings = Settings.sanitize(res.settings)
		Theme.apply(Store.settings)
		Store.SettingsChanged:fire(Store.settings)
	end
	if type(res.wallet) == "table" then
		Store.wallet = res.wallet
		Store.walletAtRoundStart = Store.walletAtRoundStart or res.wallet
		Store.WalletChanged:fire(res.wallet, nil)
	end
	Store.ProfileChanged:fire(p)
end

local function applyChat(enabled: boolean)
	pcall(function()
		for _, cls in { "ChatInputBarConfiguration", "ChatWindowConfiguration" } do
			local cfgInst = TextChatService:FindFirstChildOfClass(cls)
			if cfgInst then
				(cfgInst :: any).Enabled = enabled
			end
		end
	end)
end

function UIShell:Init(registry: any)
	Fx.setRegistry(registry)
	Theme.apply(Store.settings)
	-- create layers up front so DisplayOrder is stable
	for _, n in { "HUD", "Panels", "Overlay", "Fade", "Modal", "Toast" } do
		Root.layer(n)
	end
end

function UIShell:Start()
	Net.on("PhaseChanged", function(info)
		setPhase(info)
		if info and (info.phase == "Build" or info.phase == "Practice") then
			-- role check: a builder receives RoomAssigned; otherwise ask.
			task.delay(3, function()
				if Store.phase == info and Store.roomRoundId ~= info.roundId and Store.role ~= "builder" then
					resync()
				end
			end)
		end
	end)
	Net.on("ThemeChoices", function(list)
		Store.themeChoices = list
		Store.ThemeChoices:fire(list)
	end)
	Net.on("Briefing", function(b)
		Store.briefing = b
		Store.theme = b and b.theme
		if type(b) == "table" then
			setVariant(b.variant, b.series)
			if b.partner ~= nil then
				setPartner(b.partner)
			end
			if type(b.secret) == "table" then
				onTwist({ card = b.secret, kind = "secret" })
			end
		end
		Store.Briefing:fire(b)
	end)
	Net.on("RoomAssigned", function(room)
		Store.room = room
		Store.roomRoundId = Store.phase and Store.phase.roundId
		if type(room) == "table" then
			Store.counts = { items = room.itemCount or 0, lights = room.lightCount or 0 }
			Store.CountsChanged:fire(Store.counts.items, Store.counts.lights)
		end
		if Store.phase and Store.phase.phase ~= "Freeplay" then
			setRole("builder")
		end
		partnerFromRoom(room)
		Store.RoomChanged:fire(room)
	end)
	Net.on("TourSchedule", function(slots)
		Store.tour = slots
		Store.Tour:fire(slots)
	end)
	Net.on("Results", function(result)
		Store.result = result
		Store.Results:fire(result)
	end)
	Net.on("WalletChanged", function(w)
		local prev = Store.wallet
		Store.wallet = w
		if Store.walletAtRoundStart == nil then
			Store.walletAtRoundStart = prev or w
		end
		Store.WalletChanged:fire(w, prev)
	end)
	Net.on("Notice", function(n)
		if type(n) ~= "table" then
			return
		end
		local notices = Theme.tokens.notices
		local tpl = notices[n.code] or notices.default
		-- ids ("neon_lights") read as words ("Neon lights") inside sentences
		local args = {}
		for k, v in (if type(n.args) == "table" then n.args else {}) do
			args[k] = if type(v) == "string" and string.find(v, "^[%l%d_]+$") then Format.prettyId(v) else v
		end
		local kind = n.kind
			or (
				if n.code == "purchase_granted"
						or n.code == "pass_granted"
						or n.code == "streak_reward"
					then "good"
					else "info"
			)
		Toast.show(Format.template(tpl, args), kind)
	end)
	SafeNet.on("RoundRewardSummary", function(s)
		Store.rewardSummary = s
		Store.RewardSummary:fire(s)
	end)
	SafeNet.on("VariantChoices", setVariantChoices)
	SafeNet.on("TwistDealt", onTwist)
	SafeNet.on("SeriesStandings", function(p)
		Store.standings = p
		Store.SeriesStandings:fire(p)
	end)
	SafeNet.on("HostSettings", onHost)
	SafeNet.on("ContentHidden", function(info)
		Store.ContentHidden:fire(info)
	end)
	SafeNet.on("ChatPolicy", function(p)
		if type(p) == "table" and type(p.enabled) == "boolean" then
			applyChat(p.enabled)
		end
	end)

	task.spawn(loadProfile)
	task.spawn(resync)
end

return UIShell
