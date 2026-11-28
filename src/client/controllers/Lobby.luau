--!strict
--[[
	Lobby — Intermission theme vote (3 cards), Briefing card (title, blurb,
	mood board item names), spectator banner, and the Competitive/Freeplay
	mode choice (Round's `SetMode` remote).

	Cards stack vertically in portrait and sit side by side in landscape.
	The chosen card shows a check glyph and a thick outline (not colour alone).
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Net = require(Client:WaitForChild("Net")) :: any
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Format = require(Shared:WaitForChild("UI"):WaitForChild("Format")) :: any

local Lobby = { Priority = 30 }

local refs: any = {}
local voted: number? = nil
local maid = Util.maid()

local function itemName(id: string): string
	local ok, items = pcall(Config.items)
	if ok and items and items[id] and items[id].name then
		return items[id].name
	end
	return Format.prettyId(id)
end

local function clearVote()
	maid:clean()
	refs.vote.Visible = false
end

local function styleCards()
	for i, c in refs.cards or {} do
		local on = voted == i
		c.stroke.Thickness = if on then Theme.tokens.stroke.focus else Theme.tokens.stroke.thin
		Theme.paint(c.stroke, "Color", if on then "accent" else "stroke")
		c.check.Visible = on
		Theme.paint(c.button, "BackgroundColor3", if on then "accentSoft" else "surface")
	end
end

local function showVote(list: any, keepChoice: boolean?)
	clearVote()
	if type(list) ~= "table" or #list == 0 or Store.phaseName() ~= "Intermission" then
		return
	end
	if not keepChoice then
		voted = nil
	end
	refs.vote.Visible = true
	local holder = refs.voteCards
	local bp = Root.breakpoint()
	local portrait = bp.orientation == "portrait"
	local layout = holder:FindFirstChildOfClass("UIListLayout")
	if layout then
		layout.FillDirection = if portrait then Enum.FillDirection.Vertical else Enum.FillDirection.Horizontal
	end
	refs.cards = {}
	for i, choice in list do
		local btn = Util.create("TextButton", {
			Name = "ThemeCard" .. i,
			Text = "",
			AutoButtonColor = false,
			Size = if portrait then UDim2.new(1, 0, 0, 92) else UDim2.new(1 / #list, -8, 0, 150),
			LayoutOrder = i,
			SelectionImageObject = Theme.selectionRing(),
			Parent = holder,
		})
		maid:give(btn)
		Theme.paint(btn, "BackgroundColor3", "surface")
		Util.corner(Theme.radius("large")).Parent = btn
		local stroke = Util.stroke(Theme.color("stroke"), 1)
		stroke.Parent = btn
		Util.padding(12, 16).Parent = btn
		local title = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = choice.title or Format.prettyId(choice.themeId or "theme"),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = true,
			Size = UDim2.new(1, -36, 0, 28),
			Parent = btn,
		})
		Theme.text(title, "title", "ink")
		local blurb = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = choice.blurb or "",
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextWrapped = true,
			Size = UDim2.new(1, 0, 1, -32),
			Position = UDim2.fromOffset(0, 32),
			Parent = btn,
		})
		Theme.text(blurb, "body", "inkSoft")
		local check = Util.create("TextLabel", {
			Text = Theme.glyph("good"),
			Size = UDim2.fromOffset(28, 28),
			Position = UDim2.new(1, 0, 0, 0),
			AnchorPoint = Vector2.new(1, 0),
			Visible = false,
			Parent = btn,
		})
		Theme.paint(check, "BackgroundColor3", "accent")
		Theme.text(check, "label", "accentInk")
		Util.corner(14).Parent = check
		btn.Activated:Connect(function()
			voted = i
			styleCards()
			Cues.play("vote")
			Anim.pop(btn)
			Net.send("VoteThemeChoice", { choice = i })
		end)
		refs.cards[i] = { button = btn, stroke = stroke, check = check }
	end
	styleCards()
	task.defer(function()
		pcall(function()
			game:GetService("GuiService"):Select(holder)
		end)
	end)
end

local function showBriefing(b: any)
	local card = refs.briefing
	if type(b) ~= "table" or type(b.theme) ~= "table" then
		card.Visible = false
		return
	end
	refs.bTitle.Text = b.theme.title or ""
	refs.bBlurb.Text = b.theme.blurb or ""
	local names = {}
	for _, id in b.moodBoard or b.theme.moodBoard or {} do
		table.insert(names, "• " .. itemName(id))
	end
	refs.bMood.Text = if #names > 0 then "Mood board\n" .. table.concat(names, "\n") else ""
	card.Visible = Store.phaseName() == "Briefing"
	if card.Visible then
		card.GroupTransparency = 1
		Anim.tween(card, "fade", { GroupTransparency = 0 })
	end
end

local function renderMode()
	local phase = Store.phaseName()
	refs.modeRow.Visible = phase == "Intermission" or phase == "Freeplay"
	refs.compBtn:setSelected(phase ~= "Freeplay")
	refs.freeBtn:setSelected(phase == "Freeplay")
	local spect = Store.isSpectator()
		and (phase == "Briefing" or phase == "Build" or phase == "Lockout" or phase == "Tour")
	refs.banner.Visible = spect
	if spect then
		refs.bannerText.Text = if phase == "Tour"
			then "You're spectating: your ratings still count (a little)."
			else Theme.tokens.notices.spectating
	end
end

local function setMode(mode: string)
	local res = SafeNet.invoke("SetMode", { mode = mode })
	if type(res) == "table" and res.ok == false then
		local msg = if res.reason == "in_round"
			then "You can switch once this round ends."
			else (Theme.tokens.notices[res.reason or ""] or "Couldn't switch mode right now.")
		Toast.show(msg, "warn")
	end
end

local function build()
	local overlay = Root.layer("Overlay")
	-- Theme vote
	local vote = Util.create("Frame", {
		Name = "ThemeVote",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.new(0.5, 0, 1, -96),
		AnchorPoint = Vector2.new(0.5, 1),
		Visible = false,
		Parent = overlay,
	})
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(900, math.huge), Parent = vote })
	Util.list(Enum.FillDirection.Vertical, 8).Parent = vote
	local heading = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Pick the next theme",
		Size = UDim2.new(1, 0, 0, 32),
		LayoutOrder = 0,
		Parent = vote,
	})
	Theme.text(heading, "heading", "ink")
	local cards = Util.create("Frame", {
		Name = "Cards",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		SelectionGroup = true,
		Parent = vote,
	})
	Util.list(Enum.FillDirection.Vertical, 8, Enum.HorizontalAlignment.Center).Parent = cards
	refs.vote, refs.voteCards = vote, cards

	-- Briefing card
	local brief = Util.create("CanvasGroup", {
		Name = "Briefing",
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Parent = overlay,
	})
	Theme.paint(brief, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("large")).Parent = brief
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(460, math.huge), Parent = brief })
	Util.padding(20).Parent = brief
	Util.list(Enum.FillDirection.Vertical, 10, Enum.HorizontalAlignment.Center).Parent = brief
	local kicker = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Your prompt",
		Size = UDim2.new(1, 0, 0, 20),
		LayoutOrder = 1,
		Parent = brief,
	})
	Theme.text(kicker, "caption", "inkSoft")
	local function wrapLabel(order: number, role: string, color: string): TextLabel
		local l = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = "",
			TextWrapped = true,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = order,
			Parent = brief,
		})
		Theme.text(l, role, color)
		return l
	end
	refs.bTitle = wrapLabel(2, "display", "ink")
	refs.bBlurb = wrapLabel(3, "body", "inkSoft")
	refs.bMood = wrapLabel(4, "body", "ink")
	refs.briefing = brief

	-- Spectator banner
	local banner = Util.create("Frame", {
		Name = "SpectatorBanner",
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.new(0.5, 0, 1, -12),
		AnchorPoint = Vector2.new(0.5, 1),
		Visible = false,
		Parent = Root.layer("Panels"),
	})
	Theme.paint(banner, "BackgroundColor3", "secondarySoft")
	Util.corner(Theme.radius("medium")).Parent = banner
	Util.padding(10, 14).Parent = banner
	refs.bannerText = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "👀  " .. Theme.tokens.notices.spectating,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = banner,
	})
	Theme.text(refs.bannerText, "body", "ink")
	refs.banner = banner

	-- Mode choice
	local modeRow = Util.create("Frame", {
		Name = "ModeChoice",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -32, 0, Theme.tap()),
		Position = UDim2.new(0.5, 0, 1, -24),
		AnchorPoint = Vector2.new(0.5, 1),
		Visible = false,
		Parent = overlay,
	})
	Util.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center).Parent = modeRow
	refs.compBtn = Button.new({
		text = "Competitive",
		icon = "🏆",
		layoutOrder = 1,
		parent = modeRow,
		onActivated = function()
			setMode("Competitive")
		end,
	})
	refs.freeBtn = Button.new({
		text = "Freeplay",
		icon = "🎨",
		layoutOrder = 2,
		parent = modeRow,
		onActivated = function()
			setMode("Freeplay")
		end,
	})
	refs.modeRow = modeRow
end

function Lobby:Init(_registry: any) end

function Lobby:Start()
	build()
	Store.ThemeChoices:connect(showVote)
	Store.Briefing:connect(showBriefing)
	Store.RoleChanged:connect(renderMode)
	Store.PhaseChanged:connect(function(info)
		local phase = info.phase
		if phase ~= "Intermission" then
			clearVote()
		elseif Store.themeChoices and not refs.vote.Visible then -- resync path
			showVote(Store.themeChoices)
		end
		refs.briefing.Visible = phase == "Briefing" and Store.briefing ~= nil
		if phase == "Briefing" and Store.briefing then
			showBriefing(Store.briefing)
		end
		renderMode()
	end)
	Root.BreakpointChanged:connect(function()
		if refs.vote.Visible and Store.themeChoices then
			showVote(Store.themeChoices, true)
		end
	end)
	renderMode()
end

return Lobby
