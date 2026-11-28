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

function Toast.show(text: string, kind: string?, seconds: number?)
	local k = kind or "info"
	counter += 1
	local f = Util.create("Frame", {
		Name = "Toast",
		Size = UDim2.new(1, 0, 0, 0),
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
	f.Parent = host()
	table.insert(live, f)
	while #live > 3 do
		local old = table.remove(live, 1)
		if old then
			old:Destroy()
		end
	end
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
	end)
end

return Toast
