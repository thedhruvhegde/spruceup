--!strict
--[[
	ui/Toast — short, non-blocking messages stacked under the HUD top bar.
	Each toast carries a glyph for its kind (✓ ! ✗ i) as well as a colour.

	Toast.show(text, kind?: "info"|"good"|"warn"|"bad", seconds?)
	Max 3 visible; oldest is dropped first.
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Root = require(script.Parent:WaitForChild("Root")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any

local Toast = {}

local container: Frame? = nil
local live: { Frame } = {}
local counter = 0

local function host(): Frame
	if container and container.Parent then
		return container
	end
	local f = Util.create("Frame", {
		Name = "Toasts",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.new(0.5, 0, 0, Theme.tokens.layout.hudTopHeight + 12),
		AnchorPoint = Vector2.new(0.5, 0),
		Parent = Root.layer("Toast"),
	})
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(480, math.huge), Parent = f })
	Util.list(Enum.FillDirection.Vertical, 6, Enum.HorizontalAlignment.Center).Parent = f
	container = f
	return f
end

local Signal =
	require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Signal")) :: any
Toast.Changed = Signal.new() -- fired when the lane gains or loses a toast

-- Bottom edge (safe-area y) of the live toast stack, or nil when empty.
-- Layouts that share the lane's space (the Intermission vote) start below it.
function Toast.laneBottom(): number?
	if #live == 0 or container == nil then
		return nil
	end
	local top = math.max(Theme.tokens.layout.hudTopHeight + 12, Root.hudBottom() + 8)
	-- measured heights (wrapped notices at big text are taller than one line)
	local h = 0
	for _, f in live do
		h += math.max(56, f.AbsoluteSize.Y + 6)
	end
	return top + h
end

-- Removes one toast early (e.g. a hint whose context just went away).
function Toast.dismiss(f: Frame?)
	if f and f.Parent then
		local i = table.find(live, f)
		if i then
			table.remove(live, i)
		end
		f:Destroy()
		if #live == 0 then
			Root.setToastCovering(false)
		end
	end
end

-- Places the lane (below the HUD rows, inside the free area, clear of the
-- floating tool column) and drops the oldest toasts that no longer fit.
local function placeLane(): Frame
	local h = host()
	local bp = Root.breakpoint()
	local safe = Root.safeSize()
	local free = if bp.paletteDock == "side" then safe.X - (bp.paletteSize + 16) else safe.X
	local gutterRight = Theme.tap() + 16
	local laneW = math.max(160, free - 16 - gutterRight)
	local laneTop = math.max(Theme.tokens.layout.hudTopHeight + 12, Root.hudBottom() + 8)
	h.Position = UDim2.fromOffset(16 + laneW / 2, laneTop)
	h.Size = UDim2.fromOffset(laneW, 0)
	local avail = safe.Y - (Root.bottomReserve or 0) - laneTop - 8
	local function stackH(): number
		local total = 0
		for _, t in live do
			total += math.max(56, t.AbsoluteSize.Y + 6)
		end
		return total
	end
	-- the hotbar row (about 68 px) can be borrowed while toasts show
	local borrow = if stackH() > avail and #live > 0 then 68 else 0
	Root.setToastCovering(borrow > 0)
	avail += borrow
	while #live > 0 and stackH() > avail do
		local old = table.remove(live, 1)
		if old then
			old:Destroy()
		end
	end
	return h
end

Root.LaneChanged:connect(function()
	if container then
		placeLane()
		Toast.Changed:fire()
	end
end)

-- Toasts that arrive while a dialog is open wait for it to close (they would
-- otherwise cover the dialog's title or buttons).
local pending: { { string | number | nil } } = {}
local flushing = false
Root.ModalsClosed:connect(function()
	if flushing then
		return
	end
	flushing = true
	local list = pending
	pending = {}
	for _, p in list do
		Toast.show(p[1] :: string, p[2] :: string?, p[3] :: number?)
	end
	flushing = false
end)

-- A dialog opening clears the lane: notices never sit on a dialog's title.
Root.ModalOpened:connect(function()
	for _, f in table.clone(live) do
		Toast.dismiss(f)
	end
end)

function Toast.show(text: string, kind: string?, seconds: number?): Frame?
	if (Root.modalDepth or 0) > 0 then
		table.insert(pending, { text, kind, seconds })
		while #pending > 3 do
			table.remove(pending, 1)
		end
		return nil
	end
	local k = kind or "info"
	counter += 1
	local f = Util.create("Frame", {
		Name = "Toast",
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = counter,
		BackgroundTransparency = 0,
	})
	Theme.paint(f, "BackgroundColor3", "ink")
	Util.corner(Theme.radius("medium")).Parent = f
	Util.padding(10, 14).Parent = f
	Util.list(Enum.FillDirection.Horizontal, 10, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center).Parent =
		f
	local icon = Util.create("TextLabel", {
		Text = Theme.glyph(k),
		Size = UDim2.fromOffset(26, 26),
		LayoutOrder = 1,
		Parent = f,
	})
	Theme.paint(icon, "BackgroundColor3", k)
	Theme.text(icon, "label", "inkInverse")
	Util.corner(13).Parent = icon
	local label = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, -40, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = f,
	})
	Theme.text(label, "body", "inkInverse")
	local h = placeLane()
	local safe = Root.safeSize()
	f.Parent = h
	table.insert(live, f)
	Toast.Changed:fire() -- synchronously: layouts sharing the lane re-place at once
	-- the lane holds only as many toasts as fit below the HUD (~56 px each)
	local laneTop = math.max(Theme.tokens.layout.hudTopHeight + 12, Root.hudBottom() + 8)
	local room = math.floor((safe.Y - (Root.bottomReserve or 0) - laneTop - 8) / 56)
	if room < 1 and k == "info" then
		-- no free lane (tall sheet at big text): an info note waits for no one
		f:Destroy()
		table.remove(live, #live)
		return nil
	end
	local fit = math.max(1, room)
	while #live > math.min(3, fit) do
		local old = table.remove(live, 1)
		if old then
			old:Destroy()
		end
	end
	-- measured heights: wrapped notices are taller than one line, so drop the
	-- oldest until the stack fits above the bottom chrome
	local avail = safe.Y - (Root.bottomReserve or 0) - laneTop - 8
	local function stackH(): number
		local total = 0
		for _, t in live do
			total += math.max(56, t.AbsoluteSize.Y + 6)
		end
		return total
	end
	while #live > 1 and stackH() > avail + 68 do
		local old = table.remove(live, 1)
		if old then
			old:Destroy()
		end
	end
	placeLane() -- borrows the hotbar row when the new toast needs it
	Cues.play("toast")
	label.TextTransparency = 1
	Anim.tween(label, "fade", { TextTransparency = 0 })
	task.delay(seconds or 3, function()
		if f.Parent == nil then
			return
		end
		Anim.tween(f, "fade", { BackgroundTransparency = 1 })
		Anim.tween(label, "fade", { TextTransparency = 1 })
		Anim.tween(icon, "fade", { BackgroundTransparency = 1, TextTransparency = 1 })
		task.wait(Anim.duration("fade"))
		local i = table.find(live, f)
		if i then
			table.remove(live, i)
		end
		f:Destroy()
		placeLane() -- may hand the hotbar row back
		Toast.Changed:fire()
	end)
	return f
end

return Toast
