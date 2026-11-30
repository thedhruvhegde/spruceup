--!strict
--[[
	ui/Style — the wave-2 visual layer on top of Theme tokens.

	Style.gradient(inst, name, rotation?) -> UIGradient
	  data/ui.json "gradients"[name] = { topHex, bottomHex }
	Style.stroke(inst, colorName?, thickness?) -> UIStroke (theme-bound)
	Style.corner(inst, radiusName?) -> UICorner
	Style.card(props) -> (holder: Frame, card: Frame)
	  A rounded surface with a soft fake shadow: transparent holder whose
	  first children are layered shadow Frames (data/ui.json
	  elevation[props.elevation or "low"]) and then the card itself.
	  props: name, size, position, anchor, gradient (name or false), radius,
	  color (theme name, default "surface"), autoY, elevation, parent,
	  layoutOrder, zIndex, canvas (CanvasGroup card for fade-in), visible
	Style.pill(parent, text, tone, order?) -> TextLabel  rounded badge
	Style.label(parent, text, role, color, order?, props?) -> TextLabel
	Style.space(name) -> px   spacing tokens on a 4-pt grid (xxs 2, xs 4, s 8, m 12, l 16, xl 24, xxl 32)
	Style.primaryDepth(button)  primary buttons: vertical UIGradient plus a
	  soft inner highlight along the top edge
	Style.header(parent, title, { icon?, subtitle?, order? }) -> Frame
	  the one panel-header style: icon badge + title (+ subtitle), truncating
	Style.section(parent, text, order) -> TextLabel   section header (caption,
	  bold, ink-soft), the same in every panel
	Style.divider(parent, order) -> Frame   1 px hairline in the stroke colour
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Icon = require(script.Parent:WaitForChild("Icon")) :: any

local Style = {}

function Style.space(name: string): number
	return Theme.space(name)
end

function Style.gradient(inst: Instance, name: string, rotation: number?): UIGradient?
	local g = Theme.tokens.gradients and Theme.tokens.gradients[name]
	if type(g) ~= "table" or #g < 2 then
		return nil
	end
	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new(Theme.rgb(g[1]), Theme.rgb(g[2]))
	grad.Rotation = rotation or 90
	grad.Parent = inst
	return grad
end

-- Decoration only: never call this on a frame whose own children are laid
-- out by a UIListLayout / UIGridLayout (the highlight would become a list
-- item). Buttons keep their laid-out children in an inner Content frame.
function Style.primaryDepth(btn: GuiObject)
	Style.gradient(btn, "primary")
	if btn:FindFirstChildOfClass("UIListLayout") or btn:FindFirstChildOfClass("UIGridLayout") then
		return
	end
	local hi = Instance.new("Frame")
	hi.Name = "InnerHighlight"
	hi.BorderSizePixel = 0
	hi.BackgroundColor3 = Color3.new(1, 1, 1)
	hi.BackgroundTransparency = 0.78
	hi.Size = UDim2.new(1, -16, 0, 1)
	hi.Position = UDim2.new(0.5, 0, 0, 2)
	hi.AnchorPoint = Vector2.new(0.5, 0)
	hi.ZIndex = btn.ZIndex + 1
	hi.Parent = btn
end

function Style.section(parent: Instance, text: string, order: number?): TextLabel
	local l = Util.create("TextLabel", {
		Name = "Section",
		BackgroundTransparency = 1,
		Text = string.upper(text),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 20),
		LayoutOrder = order or 0,
	})
	Theme.text(l, "caption", "inkSoft")
	l.FontFace = Theme.font("label")
	l.Parent = parent
	return l
end

function Style.divider(parent: Instance, order: number?): Frame
	local f = Util.create("Frame", {
		Name = "Divider",
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 1),
		LayoutOrder = order or 0,
	})
	Theme.paint(f, "BackgroundColor3", "stroke")
	f.Parent = parent
	return f
end

function Style.header(parent: Instance, title: string, opts: any?): Frame
	local o = opts or {}
	local h = Util.create("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = o.order or 0,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		Theme.space("s"),
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	).Parent =
		h
	local textW = 0
	if o.icon then
		local badge = Util.create("Frame", {
			Name = "IconBadge",
			Size = UDim2.fromOffset(32, 32),
			LayoutOrder = 1,
			Parent = h,
		})
		Theme.paint(badge, "BackgroundColor3", "accentSoft")
		Util.corner(Theme.radius("small")).Parent = badge
		Icon.new(o.icon, {
			size = 20,
			color = "accent",
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			parent = badge,
		})
		textW = 40
	end
	local col = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -textW, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 2,
		Parent = h,
	})
	Util.list(Enum.FillDirection.Vertical, 0).Parent = col
	local t = Util.create("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Text = title,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = col,
	})
	Theme.text(t, "title", "ink")
	if o.subtitle then
		local st = Util.create("TextLabel", {
			Name = "Subtitle",
			BackgroundTransparency = 1,
			Text = o.subtitle,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = true,
			Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 2,
			Parent = col,
		})
		Theme.text(st, "caption", "inkSoft")
	end
	h.Parent = parent
	return h
end

function Style.stroke(inst: Instance, colorName: string?, thickness: number?): UIStroke
	local s = Util.stroke(Theme.color(colorName or "stroke"), thickness or Theme.tokens.stroke.thin)
	Theme.paint(s, "Color", colorName or "stroke")
	s.Parent = inst
	return s
end

function Style.corner(inst: Instance, radiusName: string?): UICorner
	local c = Util.corner(Theme.radius(radiusName or "large"))
	c.Parent = inst
	return c
end

function Style.card(props: any): (Frame, any)
	local radius = Theme.radius(props.radius or "large")
	local holder = Util.create("Frame", {
		Name = props.name or "Card",
		BackgroundTransparency = 1,
		Size = props.size or UDim2.fromOffset(300, 120),
		Position = props.position or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		AutomaticSize = if props.autoY then Enum.AutomaticSize.Y else Enum.AutomaticSize.None,
		LayoutOrder = props.layoutOrder or 0,
		ZIndex = props.zIndex or 1,
		Visible = props.visible ~= false,
	})
	local layers = Theme.tokens.elevation and Theme.tokens.elevation[props.elevation or "low"] or {}
	local shadowHex = (Theme.tokens.elevation and Theme.tokens.elevation.shadowColor) or "#2B211A"
	for i, l in layers do
		local grow = l.grow or 0
		local sh = Util.create("Frame", {
			Name = "Shadow" .. i,
			BorderSizePixel = 0,
			BackgroundColor3 = Theme.rgb(shadowHex),
			BackgroundTransparency = l.transparency or 0.88,
			Size = UDim2.new(1, grow * 2, 1, grow * 2),
			Position = UDim2.fromOffset(-grow, (l.offset or 2) - grow),
			ZIndex = 0,
			Parent = holder,
		})
		Util.corner(radius + grow).Parent = sh
	end
	local card = Util.create(if props.canvas then "CanvasGroup" else "Frame", {
		Name = "Surface",
		BorderSizePixel = 0,
		Size = if props.autoY then UDim2.fromScale(1, 0) else UDim2.fromScale(1, 1),
		AutomaticSize = if props.autoY then Enum.AutomaticSize.Y else Enum.AutomaticSize.None,
		ZIndex = 1,
		Active = true, -- taps on the card never fall through to the 3D world
		Parent = holder,
	})
	Theme.paint(card, "BackgroundColor3", props.color or "surface")
	Util.corner(radius).Parent = card
	Style.stroke(card, props.strokeColor or "stroke")
	if props.gradient ~= false then
		Style.gradient(card, props.gradient or "sheen")
	end
	if props.parent then
		holder.Parent = props.parent
	end
	return holder, card
end

function Style.pill(parent: Instance, text: string, tone: string, order: number?): TextLabel
	local l = Util.create("TextLabel", {
		Name = "Pill",
		Text = text,
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		LayoutOrder = order or 0,
		Parent = parent,
	})
	Theme.paint(l, "BackgroundColor3", tone)
	Theme.text(l, "caption", "inkInverse")
	l.TextTruncate = Enum.TextTruncate.AtEnd
	Util.corner(Theme.radius("pill")).Parent = l
	Util.padding(0, 10).Parent = l
	Util.create("UISizeConstraint", {
		MaxSize = Vector2.new((Theme.tokens.type and Theme.tokens.type.maxPillText) or 180, math.huge),
		Parent = l,
	})
	return l
end

function Style.label(
	parent: Instance,
	text: string,
	role: string,
	color: string,
	order: number?,
	props: { [string]: any }?
): TextLabel
	local l = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order or 0,
	})
	for k, v in props or {} do
		(l :: any)[k] = v
	end
	Theme.text(l, role, color)
	l.Parent = parent
	return l
end

return Style
