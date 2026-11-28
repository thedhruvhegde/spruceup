--!strict
--[[
	ui/EmptyState — friendly placeholder for empty lists (icon, title, one
	line of help, optional action). Copy lives in data/ui.json "emptyStates".

	EmptyState.new(kind, { parent?, layoutOrder?, action?: {text, onActivated} })
	-> Frame
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Button = require(script.Parent:WaitForChild("Button")) :: any
local Icon = require(script.Parent:WaitForChild("Icon")) :: any

local EmptyState = {}

function EmptyState.new(kind: string, opts: any?): Frame
	local o = opts or {}
	local copy = (Theme.tokens.emptyStates or {})[kind]
		or { icon = "sparkle", title = "Nothing here yet", body = "" }
	local f = Util.create("Frame", {
		Name = "Empty_" .. kind,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = o.layoutOrder or 0,
	})
	Util.padding(Theme.space("l"), Theme.space("m")).Parent = f
	Util.list(Enum.FillDirection.Vertical, Theme.space("xs"), Enum.HorizontalAlignment.Center).Parent = f
	local icon = Util.create("Frame", {
		Name = "Icon",
		Size = UDim2.fromOffset(56, 56),
		LayoutOrder = 1,
		Parent = f,
	})
	Theme.paint(icon, "BackgroundColor3", "surfaceAlt")
	Util.corner(28).Parent = icon
	Icon.new(copy.icon or "sparkle", {
		size = 28,
		color = "inkSoft",
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		parent = icon,
	})
	for i, part in { { copy.title or "", "label", "ink" }, { copy.body or "", "caption", "inkSoft" } } do
		if part[1] ~= "" then
			local l = Util.create("TextLabel", {
				BackgroundTransparency = 1,
				Text = part[1],
				TextWrapped = true,
				Size = UDim2.new(1, 0, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				LayoutOrder = 1 + i,
				Parent = f,
			})
			Theme.text(l, part[2], part[3])
		end
	end
	if o.action then
		Button.new({
			text = o.action.text,
			style = "primary",
			height = 44,
			layoutOrder = 5,
			parent = f,
			onActivated = o.action.onActivated,
		})
	end
	if o.parent then
		f.Parent = o.parent
	end
	Anim.pop(icon)
	return f
end

return EmptyState
