--!strict
--[[
	Onboarding — the 45-second interactive tutorial in the first Practice
	Round (brief §17): place -> recolour -> light -> rate. Skippable; it never
	blocks play and ends by itself after 45 s.

	"Never repeated": runs only when the profile says tutorialSeen == false
	(Economy's GetProfileView; see the report) and at most once per session.
	Progress goes to the server with TutorialProgress {step}; finishing or
	skipping sends "done" / "skipped" so Data can persist the flag.

	Step detection: item count rises (place), Palette emits "recolor" after
	SetItemSlot, light count rises or a light/mood change (light), and a
	practice star tap on the card (rate).
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local StarRating = require(UI:WaitForChild("StarRating")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any

local Tutorial =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Tutorial")) :: any

local Onboarding = { Priority = 70 }
local registry: any = nil

local refs: any = {}
local tstate: any = nil
local ranThisSession = false
local conn: RBXScriptConnection? = nil
local lastCounts = { items = 0, lights = 0 }

local function cfg(): any
	return Theme.tokens.tutorial
end

local function finish()
	if conn then
		conn:Disconnect()
		conn = nil
	end
	local outcome = tstate and tstate.outcome
	SafeNet.send("TutorialProgress", { step = if outcome == "skipped" then "skipped" else "done" })
	Store.profile.tutorialSeen = true
	if outcome == "done" then
		Toast.show("You're ready! Build the best room you can.", "good")
		Cues.play("reward")
	end
	Anim.tween(refs.card, "fade", { GroupTransparency = 1 })
	task.delay(Anim.duration("fade"), function()
		refs.card.Visible = false
		Util.call(registry and registry.HUD, "setCompact", "tutorial", false)
	end)
	tstate = nil
end

local function render()
	if not tstate then
		return
	end
	local step = Tutorial.current(cfg(), tstate)
	if not step then
		return
	end
	local total = #cfg().steps
	refs.stepLabel.Text = `Step {tstate.index} of {total}`
	refs.text.Text = step.text
	local dots = {}
	for i = 1, total do
		table.insert(dots, if i < tstate.index then "●" elseif i == tstate.index then "◉" else "○")
	end
	refs.dots.Text = table.concat(dots, " ")
	refs.stars.instance.Visible = step.id == "rate"
end

local function event(id: string)
	if not tstate then
		return
	end
	local newly
	tstate, newly = Tutorial.event(cfg(), tstate, id)
	for _, s in newly do
		SafeNet.send("TutorialProgress", { step = s })
		Cues.play("place")
	end
	if tstate.finished then
		finish()
	else
		render()
	end
end

local function start()
	ranThisSession = true
	tstate = Tutorial.start(os.clock())
	lastCounts = { items = Store.counts.items, lights = Store.counts.lights }
	refs.stars:setValue(nil)
	-- the HUD's second row steps aside for the tutorial (room for the card)
	Util.call(registry and registry.HUD, "setCompact", "tutorial", true)
	-- below the HUD, inside the free area (left of a side-docked palette)
	do
		local safe = Root.safeSize()
		local bp = Root.breakpoint()
		local free = safe.X
		if bp.paletteDock == "side" then
			free = safe.X - (bp.paletteSize + 16)
		end
		refs.card.Size = UDim2.fromOffset(math.min(420, free - 32), 0)
		refs.card.Position =
			UDim2.fromOffset(free / 2, math.max(Theme.tokens.layout.hudTopHeight + 64, Root.hudBottom() + 8))
	end
	refs.card.Visible = true
	refs.card.GroupTransparency = 1
	Anim.tween(refs.card, "fade", { GroupTransparency = 0 })
	render()
	conn = RunService.Heartbeat:Connect(function()
		if not tstate then
			return
		end
		tstate = Tutorial.tick(cfg(), tstate, os.clock())
		refs.timeLeft.Text = `{math.ceil(Tutorial.remaining(cfg(), tstate, os.clock()))} s`
		if tstate.finished then
			finish()
		end
	end)
end

local function maybeStart(info: any)
	if tstate or ranThisSession or info.phase ~= "Practice" or Store.isSpectator() then
		return
	end
	-- wait briefly for the profile so a returning player isn't shown it again
	local t0 = os.clock()
	while not Store.profile.loaded and os.clock() - t0 < 5 do
		task.wait(0.25)
	end
	if Tutorial.shouldRun(Store.phaseName(), Store.profile.tutorialSeen, ranThisSession) then
		start()
	end
end

local function build()
	local card = Util.create("CanvasGroup", {
		Name = "Tutorial",
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.new(0.5, 0, 0, Theme.tokens.layout.hudTopHeight + 64),
		AnchorPoint = Vector2.new(0.5, 0),
		Visible = false,
		Parent = Root.layer("Overlay"),
	})
	Theme.paint(card, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("large")).Parent = card
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(420, math.huge), Parent = card })
	Util.padding(12, 14).Parent = card
	Util.list(Enum.FillDirection.Vertical, 6).Parent = card
	local head = Util.create(
		"Frame",
		{ BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44), LayoutOrder = 1, Parent = card }
	)
	refs.stepLabel = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(0.4, 0.5),
		Parent = head,
	})
	Theme.text(refs.stepLabel, "caption", "inkSoft")
	refs.dots = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(0.4, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Parent = head,
	})
	Theme.text(refs.dots, "caption", "accent")
	refs.timeLeft = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.new(0, 40, 1, 0),
		Position = UDim2.new(1, -96, 0, 0),
		AnchorPoint = Vector2.new(1, 0),
		Parent = head,
	})
	Theme.text(refs.timeLeft, "caption", "inkSoft")
	local skip = Button.new({
		text = "Skip",
		style = "ghost",
		role = "caption",
		height = 44,
		parent = head,
		onActivated = function()
			if tstate then
				tstate = Tutorial.skip(tstate)
				finish()
			end
		end,
	})
	skip.instance.Position = UDim2.fromScale(1, 0)
	skip.instance.AnchorPoint = Vector2.new(1, 0)
	refs.text = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = card,
	})
	Theme.text(refs.text, "label", "ink")
	refs.stars = StarRating.new({
		size = 48,
		layoutOrder = 3,
		parent = card,
		onRated = function()
			event("rate")
		end,
	})
	refs.stars.instance.Visible = false
	refs.card = card
end

function Onboarding:Init(reg: any)
	registry = reg
end

function Onboarding:Start()
	build()
	Store.PhaseChanged:connect(function(info)
		if info.phase ~= "Practice" and tstate then
			tstate = Tutorial.skip(tstate)
			finish()
		else
			task.spawn(maybeStart, info)
		end
	end)
	Store.CountsChanged:connect(function(items: number, lights: number)
		if tstate then
			if items > lastCounts.items then
				event("place")
			end
			if lights > lastCounts.lights then
				event("light")
			end
		end
		lastCounts = { items = items, lights = lights }
	end)
	Store.Bus:connect(function(name: string, id: any)
		if name == "tutorial" and type(id) == "string" then
			event(id)
		end
	end)
	if Store.phase then
		task.spawn(maybeStart, Store.phase)
	end
end

return Onboarding
