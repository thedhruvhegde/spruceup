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

local function buildPodium(parent: Instance, entries: { any })
	local row = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 170),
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
	local heights = { 130, 100, 80 }
	local medals = { "🥇", "🥈", "🥉" }
	local me = Players.LocalPlayer.UserId
	for i, p in Podium.arrange(entries, Theme.tokens.results.podiumOrder) do
		local col = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1 / 3, -8, 1, 0),
			LayoutOrder = i,
			Parent = row,
		})
		local block = Util.create("Frame", {
			Size = UDim2.new(1, 0, 0, heights[p.place]),
			Position = UDim2.fromScale(0, 1),
			AnchorPoint = Vector2.new(0, 1),
			Parent = col,
		})
		Theme.paint(
			block,
			"BackgroundColor3",
			if p.entry.ownerUserId == me then "accentSoft" else "surfaceAlt"
		)
		Util.corner(Theme.radius("medium")).Parent = block
		Util.padding(6).Parent = block
		local medal = label(
			block,
			medals[p.place] .. " " .. Format.ordinal(p.place),
			"label",
			"ink",
			1,
			Enum.TextXAlignment.Center
		)
		local _ = medal
		label(
			block,
			(p.entry.roomName ~= "" and p.entry.roomName or "A room")
				.. (if p.entry.ownerUserId == me then "\n(you!)" else ""),
			"caption",
			"inkSoft",
			2,
			Enum.TextXAlignment.Center
		)
		Util.list(Enum.FillDirection.Vertical, 2, Enum.HorizontalAlignment.Center).Parent = block
		if not Theme.reducedMotion() then
			block.Size = UDim2.new(1, 0, 0, 0)
			task.delay(0.15 * (4 - p.place), function()
				Anim.tween(
					block,
					"slow",
					{ Size = UDim2.new(1, 0, 0, heights[p.place]) },
					Enum.EasingStyle.Back
				)
			end)
		end
	end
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
			Size = UDim2.new(1, 0, 0, 170),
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
		-- one-line explanation for each podium room
		for i, e in Podium.ranked(entries) do
			if i > 3 then
				break
			end
			if e.themeMatch then
				add(
					label(
						body,
						`{Format.ordinal(i)}: {ThemeExplain.summary(e.themeMatch, glyphs)}`,
						"caption",
						"inkSoft",
						2 + i
					)
				)
			end
		end
	end

	-- highlight reel
	local highlights = result.highlights
	if type(highlights) == "table" and #highlights > 0 and registry.Tour then
		local reel = Button.new({
			text = "Watch the highlight reel",
			icon = "🎬",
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
						then `{if secret then "🤫" else "🃏"} {what}: {Theme.glyph("good")} done, nice!`
						else `{if secret then "🤫" else "🃏"} {what}: {Theme.glyph("bad")} not this time`,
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
		Size = UDim2.new(1, -24, 1, -64),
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
