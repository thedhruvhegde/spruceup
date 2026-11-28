--!strict
--[[
	UIShell — boots the UI: theme, layers, and the bridge from server events
	into ui/Store. Every other UI controller reads Store, never raw remotes
	for shared state.

	Server -> client consumed here:
	  PhaseChanged, ThemeChoices, Briefing, RoomAssigned, TourSchedule, Results,
	  WalletChanged, Notice (base); RoundRewardSummary (Economy);
	  ContentHidden, ChatPolicy (Moderation).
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

local SharedUI = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI")
local Format = require(SharedUI:WaitForChild("Format")) :: any
local Settings = require(SharedUI:WaitForChild("Settings")) :: any

local UIShell = { Priority = 1 }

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
	p.swatches = if type(res.swatches) == "table" then res.swatches else p.swatches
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

function UIShell:Init(_registry: any)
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
		Toast.show(Format.template(tpl, n.args), n.kind or "info")
	end)
	SafeNet.on("RoundRewardSummary", function(s)
		Store.rewardSummary = s
		Store.RewardSummary:fire(s)
	end)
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
