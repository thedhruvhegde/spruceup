--!strict
--[[
	Results — podium for the top 3, highlight reel, and the player's own
	breakdown: Theme Match explanation ("books ✓✓, mood ✗ too bright"),
	craft checklist, Fair Judge multiplier + a tip, coins/XP gained.

	Data: Results (RoundResult: entries sorted by rank, own VoterReward only),
	RoundRewardSummary (Economy) and WalletChanged (fallback delta).
	Highlight reel: plays result.highlights ({RoomSnapshot}, winner then
	runner-up) through Tour:playReel when the server includes them.
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any
local Fx = require(UI:WaitForChild("Fx")) :: any
local Style = require(UI:WaitForChild("Style")) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local SharedUI = Shared:WaitForChild("UI")
local Podium = require(SharedUI:WaitForChild("Podium")) :: any
local ThemeExplain = require(SharedUI:WaitForChild("ThemeExplain")) :: any
local Format = require(SharedUI:WaitForChild("Format")) :: any

local Results = { Priority = 60 }

local registry: any = {}
local refs: any = {}
local maid = Util.maid()

local function label(
	parent: Instance,
	text: string,
	role: string,
	color: string,
	order: number,
	align: any?
): TextLabel
	local l = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextWrapped = true,
		TextXAlignment = align or Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order,
		Parent = parent,
	})
	Theme.text(l, role, color)
	return l
end

local function judgeCap(): number
	local ok, s = pcall(Config.get, "scoring")
	local cap = ok and s and s.fairJudge and (s.fairJudge.maxMultiplier or s.fairJudge.cap)
	return if type(cap) == "number" then cap else 2
end

local chipRow: (Instance, number, any, number) -> Frame

local function buildPodium(parent: Instance, entries: { any })
	local row = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = parent,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		8,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Bottom
	).Parent =
		row
	local heights = { 150, 124, 104 }

	local me = Players.LocalPlayer.UserId
	for i, p in Podium.arrange(entries, Theme.tokens.results.podiumOrder) do
		-- blocks grow with their text (big text scale) but keep the podium steps
		local block = Util.create("Frame", {
			Size = UDim2.new(1 / 3, -8, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = i,
			Parent = row,
		})
		Util.create("UISizeConstraint", { MinSize = Vector2.new(0, heights[p.place]), Parent = block })
		Theme.paint(
			block,
			"BackgroundColor3",
			if p.entry.ownerUserId == me then "accentSoft" else "surfaceAlt"
		)
		Util.corner(Theme.radius("medium")).Parent = block
		Util.padding(6).Parent = block
		-- hierarchy: place (big), room name (2 lines max), score, "You!" tag
		local medal = label(block, Format.ordinal(p.place), "title", "ink", 1, Enum.TextXAlignment.Center)
		local _ = medal
		local name = label(
			block,
			if p.entry.roomName ~= "" then p.entry.roomName else "A room",
			"label",
			"ink",
			2,
			Enum.TextXAlignment.Center
		)
		name.TextTruncate = Enum.TextTruncate.AtEnd
		Util.create("UISizeConstraint", {
			MaxSize = Vector2.new(math.huge, Theme.textSize("label") * 2.6),
			Parent = name,
		})
		if type(p.entry.finalScore) == "number" then
			label(
				block,
				`{math.floor(p.entry.finalScore + 0.5)} pts`,
				"caption",
				"inkSoft",
				3,
				Enum.TextXAlignment.Center
			)
		end
		if p.entry.ownerUserId == me then
			local you = Style.pill(block, "You!", "accent", 4)
			you.AutomaticSize = Enum.AutomaticSize.X
		end
		Util.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center).Parent = block
		if not Theme.reducedMotion() then
			task.delay(0.15 * (4 - p.place), function()
				Anim.open(block)
			end)
		end
	end
end

-- One row: "1st" + up to 4 theme chips + a "+N" button that expands in place.
function chipRow(parent: Instance, place: number, b: any, order: number): Frame
	local glyphs = { good = Theme.glyph("good"), bad = Theme.glyph("bad") }
	local row = Util.create("Frame", {
		Name = "Chips" .. place,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order,
		Parent = parent,
	})
	local list = Util.list(
		Enum.FillDirection.Horizontal,
		6,
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	)
	pcall(function()
		(list :: any).Wraps = true
	end)
	list.Parent = row
	local placeLabel = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = Format.ordinal(place),
		Size = UDim2.fromOffset(40, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 0,
		Parent = row,
	})
	Theme.text(placeLabel, "label", "ink")
	local chips: { Instance } = {}
	local function render(max: number)
		for _, c in chips do
			c:Destroy()
		end
		chips = {}
		local r = ThemeExplain.chips(b, max, glyphs)
		for i, c in r.chips do
			local pill = Style.pill(row, c.text, if c.good then "secondarySoft" else "surfaceAlt", i)
			Theme.text(pill, "caption", "ink")
			table.insert(chips, pill)
		end
		if r.more > 0 then
			local more = Util.create("TextButton", {
				Name = "More",
				Text = `+{r.more} more`,
				AutoButtonColor = false,
				Size = UDim2.fromOffset(0, 28),
				AutomaticSize = Enum.AutomaticSize.X,
				LayoutOrder = 99,
				SelectionImageObject = Theme.selectionRing(),
				Parent = row,
			})
			Theme.paint(more, "BackgroundColor3", "surface")
			Theme.text(more, "caption", "accent")
			Util.corner(Theme.radius("pill")).Parent = more
			Util.padding(0, 10).Parent = more
			Style.stroke(more, "stroke")
			more.Activated:Connect(function()
				render(99)
			end)
			table.insert(chips, more)
		end
	end
	render(4)
	return row
end

local function rewardsText(): string
	local s = Store.rewardSummary
	if type(s) == "table" then
		local parts = { `+{s.coins or 0} coins`, `+{s.xp or 0} XP` }
		if s.levelUp then
			table.insert(parts, "Level up!")
		end
		return table.concat(parts, "   ")
	end
	local d = Podium.walletDelta(Store.walletAtRoundStart, Store.wallet)
	if d.coins == 0 and d.xp == 0 then
		return ""
	end
	return `+{d.coins} coins   +{d.xp} XP` .. (if d.levelUp then "   Level up!" else "")
end

local function render()
	maid:clean()
	local result = Store.result
	if type(result) ~= "table" then
		refs.root.Visible = false
		return
	end
	refs.root.Visible = true
	-- start below the HUD (its rows wrap differently per device)
	local safe = Root.safeSize()
	local top = math.max(Theme.tokens.layout.hudTopHeight + 32, Root.hudBottom() + 8)
	refs.root.Size = UDim2.new(1, -16, 0, math.max(200, safe.Y - top - 8))
	local body = refs.body
	local function add(i: Instance)
		maid:give(i)
	end
	local glyphs = { good = Theme.glyph("good"), bad = Theme.glyph("bad") }
	local entries = result.entries or {}
	local me = Players.LocalPlayer.UserId

	add(
		label(
			body,
			if result.mode == "Practice" then "Practice round" else "And the winners are…",
			"heading",
			"ink",
			1,
			Enum.TextXAlignment.Center
		)
	)
	if result.mode == "Practice" then
		add(
			label(body, Theme.tokens.notices.practice_round, "body", "inkSoft", 2, Enum.TextXAlignment.Center)
		)
	elseif #entries > 0 then
		local holder = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 2,
			Parent = body,
		})
		add(holder)
		buildPodium(holder, entries)
		-- Effects: confetti/fireworks for the winner (World & Visuals decide how big)
		local ranked = Podium.ranked(entries)
		local winner = ranked[1]
		if winner and result.roundId ~= refs.celebrated then
			refs.celebrated = result.roundId
			Fx.preset(Store.theme and (Store.theme.id or Store.theme.themeId), "podium")
			Fx.play("win", nil, { userId = winner.ownerUserId, isMe = winner.ownerUserId == me })
		end
		-- compact chips per podium room (top 4, "+N" opens the rest); the full
		-- sentence-level explanation is only in your own Theme Match section
		for i, e in Podium.ranked(entries) do
			if i > 3 then
				break
			end
			if e.themeMatch then
				add(chipRow(body, i, e.themeMatch, 2 + i))
			end
		end
	end

	-- highlight reel
	local highlights = result.highlights
	if type(highlights) == "table" and #highlights > 0 and registry.Tour then
		local reel = Button.new({
			text = "Watch the highlight reel",
			icon = "film",
			style = "primary",
			layoutOrder = 6,
			parent = body,
			onActivated = function()
				refs.root.Visible = false
				registry.Tour:playReel(highlights, Theme.tokens.results.reelSecondsPerRoom, function()
					if Store.phaseName() == "Results" then
						refs.root.Visible = true
					end
				end)
			end,
		})
		add(reel.instance)
	end

	-- own breakdown
	local mine = Podium.find(entries, me) :: any
	if mine == nil then
		-- duo: the room is owned by the lead; partners are listed in entry.members
		for _, e in entries do
			if type(e.members) == "table" and table.find(e.members, me) then
				mine = e
			end
		end
	end
	if mine then
		add(label(body, `You placed {Format.ordinal(mine.rank)} of {#entries}`, "title", "accent", 10))
		if mine.twistMet ~= nil then
			local secret = Store.variant == "secret" or mine.secret ~= nil
			local what = if secret then "Secret challenge" else "Twist card"
			add(
				label(
					body,
					if mine.twistMet
						then `{if secret then "" else ""} {what}: {Theme.glyph("good")} done, nice!`
						else `{if secret then "" else ""} {what}: {Theme.glyph("bad")} not this time`,
					"body",
					if mine.twistMet then "good" else "inkSoft",
					10
				)
			)
		end
		if mine.themeMatch then
			add(label(body, "Theme Match", "label", "ink", 11))
			add(label(body, ThemeExplain.summary(mine.themeMatch, glyphs), "body", "ink", 12))
			-- only what the summary above does not already say (never both ✓ and ✗)
			local extra = ThemeExplain.extraNotes(mine.themeMatch.notes)
			if #extra > 0 then
				add(label(body, table.concat(extra, " "), "caption", "inkSoft", 13))
			end
		end
		local checks = ThemeExplain.craftChecklist(mine.craft)
		if #checks > 0 then
			add(label(body, "Craft checklist", "label", "ink", 14))
			local lines = {}
			for _, c in checks do
				table.insert(lines, `{if c.ok then glyphs.good else glyphs.bad}  {c.label}`)
			end
			add(label(body, table.concat(lines, "\n"), "body", "ink", 15))
		end
	elseif Store.isSpectator() then
		add(label(body, "You watched this round. Build in the next one!", "body", "inkSoft", 10))
	end

	-- Fair Judge (own reward only; other players' votes are never shown)
	local reward = result.voterRewards and result.voterRewards[1]
	local summary = Store.rewardSummary
	local mult = (reward and reward.fairJudgeMultiplier)
		or (type(summary) == "table" and summary.multiplier)
		or nil
	if type(mult) == "number" then
		add(label(body, `Fair Judge  {Format.multiplier(mult)}`, "label", "ink", 20))
		local bar = Util.create("Frame", { Size = UDim2.new(1, 0, 0, 12), LayoutOrder = 21, Parent = body })
		add(bar)
		Theme.paint(bar, "BackgroundColor3", "surfaceSunken")
		Util.corner(6).Parent = bar
		local fill = Util.create("Frame", {
			Size = UDim2.fromScale(Podium.multiplierFill(mult, judgeCap()), 1),
			BorderSizePixel = 0,
			Parent = bar,
		})
		Theme.paint(fill, "BackgroundColor3", "secondary")
		Util.corner(6).Parent = fill
		add(label(body, "Tip: " .. Podium.judgeTip(Theme.tokens.judgeTips, mult), "caption", "inkSoft", 22))
	end

	refs.rewards = label(body, rewardsText(), "title", "good", 30, Enum.TextXAlignment.Center)
	add(refs.rewards)
	Cues.play("reward")
end

local function build()
	local root = Util.create("Frame", {
		Name = "Results",
		Size = UDim2.new(1, -16, 1, -(Theme.tokens.layout.hudTopHeight + 40)),
		Position = UDim2.new(0.5, 0, 1, -8),
		AnchorPoint = Vector2.new(0.5, 1),
		Visible = false,
		Active = true,
		Parent = Root.layer("Overlay"),
	})
	Theme.paint(root, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("large")).Parent = root
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(560, math.huge), Parent = root })
	local body = Util.create("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		-- ends above the pinned Close button (48 px + 8 margin + 8 gap)
		Size = UDim2.new(1, -24, 1, -(12 + Theme.tap() + 16)),
		Position = UDim2.fromOffset(12, 12),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
		SelectionGroup = true,
		Parent = root,
	})
	Util.list(Enum.FillDirection.Vertical, 8).Parent = body
	local close = Button.new({
		text = "Close",
		parent = root,
		onActivated = function()
			root.Visible = false
		end,
	})
	close.instance.Position = UDim2.new(0.5, 0, 1, -8)
	close.instance.AnchorPoint = Vector2.new(0.5, 1)
	refs.root, refs.body = root, body
end

function Results:Init(reg: any)
	registry = reg
end

function Results:Start()
	build()
	Store.Results:connect(render)
	Store.RewardSummary:connect(function()
		if refs.rewards and refs.rewards.Parent then
			refs.rewards.Text = rewardsText()
		end
	end)
	Store.WalletChanged:connect(function()
		if refs.rewards and refs.rewards.Parent then
			refs.rewards.Text = rewardsText()
		end
	end)
	Store.PhaseChanged:connect(function(info)
		if info.phase ~= "Results" then
			maid:clean()
			refs.root.Visible = false
			Util.call(registry.Tour, "stopReel")
		end
	end)
end

return Results
