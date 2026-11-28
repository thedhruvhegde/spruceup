--!strict
--[[
	Lobby — Intermission theme vote (3 cards), Briefing card (title, blurb,
	mood board item names), spectator banner, and the Competitive/Freeplay
	mode choice (Round's `SetMode` remote).

	Cards stack vertically in portrait and sit side by side in landscape.
	The chosen card shows a check glyph and a thick outline (not colour alone).

	Wave 2: a variant vote row under the theme cards (Round's VariantChoices
	{variant, title, blurb, buildSeconds}; vote via "VoteVariantChoice" {choice}; hidden when pinned),
	and the Briefing card leads with the variant badge and its rules
	(Shared/UI/Variants). Effects "vote" plays on every vote.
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
local Layout = require(Shared:WaitForChild("UI"):WaitForChild("Layout")) :: any
local Variants = require(Shared:WaitForChild("UI"):WaitForChild("Variants")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any
local Style = require(UI:WaitForChild("Style")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any

local Lobby = { Priority = 30 }

local refs: any = {}
local voted: number? = nil
local variantVoted: number? = nil
local maid = Util.maid()
local variantMaid = Util.maid()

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
			-- height follows the text: a 2-line title never runs into the blurb
			Size = if portrait then UDim2.new(1, 0, 0, 0) else UDim2.new(1 / #list, -8, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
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
		local body = Util.create("Frame", {
			Name = "Content",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Parent = btn,
		})
		Util.list(Enum.FillDirection.Vertical, 4).Parent = body
		local title = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = choice.title or Format.prettyId(choice.themeId or "theme"),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = true,
			Size = UDim2.new(1, -36, 0, 0), -- leaves room for the check badge
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 1,
			Parent = body,
		})
		Theme.text(title, "title", "ink")
		local blurb = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = choice.blurb or "",
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextWrapped = true,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 2,
			Parent = body,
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
			Fx.play("vote", nil, { kind = "theme", choice = i })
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

local function showVariantVote(list: any)
	variantMaid:clean()
	local holder = refs.variantRow
	if holder == nil then
		return
	end
	local valid = type(list) == "table"
		and #list > 1
		and not Store.variantPinned
		and Store.phaseName() == "Intermission"
	refs.variantHeading.Visible = valid
	holder.Visible = valid
	if not valid then
		return
	end
	local btns = {}
	for i, c in list do
		local info = Variants.info(Theme.tokens.variants, c.variant)
		local b = IconButton.new({
			glyph = info.icon,
			label = c.title or info.label,
			showLabel = true,
			size = 52,
			layoutOrder = i,
			parent = holder,
			onActivated = function()
				variantVoted = i
				for k, bb in btns do
					bb:setSelected(k == i)
					bb:setBadge(if k == i then Theme.glyph("good") else nil)
				end
				Cues.play("vote")
				Fx.play("vote", nil, { kind = "variant", choice = i })
				if not SafeNet.send("VoteVariantChoice", { choice = i }) then
					Toast.show(Theme.tokens.notices.unavailable, "info", 2)
				end
				local secs = if type(c.buildSeconds) == "number"
					then ` · {Variants.formatSeconds(c.buildSeconds)}`
					else ""
				Toast.show(`{c.blurb or info.short}{secs}`, "info", 2)
			end,
		})
		btns[i] = b
		b:setSelected(variantVoted == i)
		variantMaid:give(b.instance)
	end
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
	-- variant badge + rules
	local variant = Store.variant or b.variant
	local info = Variants.info(Theme.tokens.variants, variant)
	refs.bVariant.Text = info.label
	Theme.paint(refs.bVariant, "BackgroundColor3", info.tone)
	local secs = b.buildSeconds
	if type(secs) ~= "number" then
		for _, c in Store.variantChoices or {} do
			if c.variant == variant then
				secs = c.buildSeconds
			end
		end
	end
	local lines = {}
	for _, l in Variants.rules(info, secs) do
		table.insert(lines, `{Theme.glyph("good")}  {l}`)
	end
	refs.bRules.Text = table.concat(lines, "\n")
	refs.bRulesCard.Visible = variant ~= nil and variant ~= "classic" or secs ~= nil
	card.Visible = Store.phaseName() == "Briefing"
	-- the card repeats the title: the HUD steps aside so they never collide
	Root.setHudVisible(not card.Visible, "briefing")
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
	-- The vote lives in a band between the HUD and the mode buttons and
	-- scrolls when it is taller (landscape phones): it never covers the HUD.
	local vote = Util.create("ScrollingFrame", {
		Name = "ThemeVote",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, -32, 0, 200),
		Position = UDim2.new(0.5, 0, 1, -96),
		AnchorPoint = Vector2.new(0.5, 0),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		Visible = false,
		Parent = overlay,
	})
	vote.ScrollBarImageColor3 = Theme.color("stroke")
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(900, math.huge), Parent = vote })
	local voteList = Util.list(Enum.FillDirection.Vertical, 8)
	voteList.Parent = vote
	local function placeVote()
		local safeH = Root.safeSize().Y
		if safeH <= 0 then
			return
		end
		local hud = Root.layer("HUD"):FindFirstChild("TopBar")
		local topReserve =
			math.max(Root.hudBottom() + 8, (if hud then (hud :: GuiObject).AbsoluteSize.Y + 16 else 0) + 8)
		-- the toast lane sits right under the HUD: start below any live toasts
		local lane = Toast.laneBottom()
		if lane then
			topReserve = math.max(topReserve, lane + 8)
		end
		local bottomReserve = Theme.tap() + 40
		local y, h, scrolls =
			Layout.band(safeH, topReserve, bottomReserve, voteList.AbsoluteContentSize.Y + 4)
		vote.Position = UDim2.new(0.5, 0, 0, y)
		vote.Size = UDim2.new(1, -32, 0, h)
		vote.ScrollBarThickness = if scrolls then 4 else 0
	end
	voteList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(placeVote)
	overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeVote)
	vote:GetPropertyChangedSignal("Visible"):Connect(placeVote)
	refs.placeVote = placeVote
	Toast.Changed:connect(placeVote)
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
	refs.variantHeading = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "…and how to play",
		Size = UDim2.new(1, 0, 0, 26),
		LayoutOrder = 2,
		Visible = false,
		Parent = vote,
	})
	Theme.text(refs.variantHeading, "title", "ink")
	local vrow = Util.create("ScrollingFrame", {
		Name = "VariantVote",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 52 + 22),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = 3,
		Visible = false,
		SelectionGroup = true,
		Parent = vote,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		8,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		vrow
	refs.variantRow = vrow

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
	refs.bVariant = Style.pill(brief, "", "secondary", 1)
	refs.bTitle = wrapLabel(2, "display", "ink")
	refs.bBlurb = wrapLabel(3, "body", "inkSoft")
	refs.bMood = wrapLabel(4, "body", "ink")
	local rulesCard = Util.create("Frame", {
		Name = "Rules",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 5,
		Visible = false,
		Parent = brief,
	})
	Theme.paint(rulesCard, "BackgroundColor3", "surfaceAlt")
	Style.corner(rulesCard, "medium")
	Util.padding(Theme.space("m")).Parent = rulesCard
	refs.bRules = Style.label(rulesCard, "", "body", "ink", 1)
	refs.bRulesCard = rulesCard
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
		Text = "" .. Theme.tokens.notices.spectating,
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
		icon = "trophy",
		width = UDim.new(0.5, -4), -- fixed halves: long labels truncate, never overflow
		layoutOrder = 1,
		parent = modeRow,
		onActivated = function()
			setMode("Competitive")
		end,
	})
	refs.freeBtn = Button.new({
		text = "Freeplay",
		icon = "palette",
		width = UDim.new(0.5, -4),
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
	Store.VariantChoices:connect(function(list)
		variantVoted = nil
		showVariantVote(list)
	end)
	Store.VariantChanged:connect(function()
		if Store.briefing and Store.phaseName() == "Briefing" then
			showBriefing(Store.briefing)
		end
	end)
	Store.Briefing:connect(showBriefing)
	Store.RoleChanged:connect(renderMode)
	Store.PhaseChanged:connect(function(info)
		local phase = info.phase
		if phase ~= "Intermission" then
			clearVote()
			showVariantVote(nil)
		elseif Store.themeChoices and not refs.vote.Visible then -- resync path
			showVote(Store.themeChoices)
		end
		refs.briefing.Visible = phase == "Briefing" and Store.briefing ~= nil
		if not refs.briefing.Visible then
			Root.setHudVisible(true, "briefing")
		end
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
