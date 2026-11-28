--!strict
--[[
	ui/Button — rounded text button, >= 48 px tap target, gamepad-selectable.

	Button.new({
		text: string, icon: string?, style: "primary"|"secondary"|"ghost"|"danger"?,
		role: string? (text role, default "label"), width: UDim? (default auto),
		height: number?, layoutOrder: number?, parent: Instance?,
		onActivated: (() -> ())?, cue: string? (default "tap"),
	}) -> Button

	Button methods: setText, setEnabled, setSelected (toggled look: bold
	stroke + leading check glyph, never colour alone), destroy. `.instance`
	is the TextButton.
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any
local Style = require(script.Parent:WaitForChild("Style")) :: any
local Icon = require(script.Parent:WaitForChild("Icon")) :: any

local Button = {}

local STYLES = {
	primary = { bg = "accent", ink = "accentInk", stroke = "accent" },
	secondary = { bg = "surface", ink = "ink", stroke = "stroke" },
	ghost = { bg = "surfaceAlt", ink = "ink", stroke = "surfaceAlt" },
	danger = { bg = "surface", ink = "bad", stroke = "bad" },
}

function Button.new(opts: any): any
	local style = STYLES[opts.style or "secondary"] or STYLES.secondary
	local tap = Theme.tap()
	local height = math.max(opts.height or tap, Theme.tokens.minTapTarget)
	local auto = opts.width == nil

	local btn = Util.create("TextButton", {
		Name = opts.name or ("Button_" .. tostring(opts.text)),
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Text = "",
		Size = if auto then UDim2.fromOffset(0, height) else UDim2.new(opts.width, UDim.new(0, height)),
		AutomaticSize = if auto then Enum.AutomaticSize.X else Enum.AutomaticSize.None,
		LayoutOrder = opts.layoutOrder or 0,
		Selectable = true,
		SelectionImageObject = Theme.selectionRing(),
	})
	Theme.paint(btn, "BackgroundColor3", style.bg)
	Util.corner(Theme.radius("pill")).Parent = btn
	local stroke = Util.stroke(Theme.color(style.stroke), Theme.tokens.stroke.thin)
	Theme.paint(stroke, "Color", style.stroke)
	stroke.Parent = btn
	Util.padding(0, Theme.space("l")).Parent = btn
	Util.minSize(height, height).Parent = btn
	-- Content holds the laid-out children (check, icon, label). Decoration
	-- (gradient, stroke, inner highlight) stays on the button itself so it
	-- can never become a list item and push the label out.
	local content = Util.create("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Size = if auto then UDim2.fromScale(0, 1) else UDim2.fromScale(1, 1),
		AutomaticSize = if auto then Enum.AutomaticSize.X else Enum.AutomaticSize.None,
		Parent = btn,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		Theme.space("s"),
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		content
	if opts.style == "primary" then
		Style.primaryDepth(btn)
	else
		Style.gradient(btn, "sheen")
	end

	local check = Util.create("TextLabel", {
		Name = "Check",
		BackgroundTransparency = 1,
		Text = Theme.glyph("good"),
		Size = UDim2.fromOffset(0, height),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		LayoutOrder = 0,
		Parent = content,
	})
	Theme.text(check, opts.role or "label", style.ink)

	local icon: Frame? = nil
	if opts.icon then
		icon = Icon.new(opts.icon, {
			name = "Icon",
			size = math.min(24, math.floor(height * 0.5)),
			color = style.ink,
			layoutOrder = 1,
			parent = content,
		})
	end

	local label = Util.create("TextLabel", {
		Name = "Label",
		BackgroundTransparency = 1,
		Text = opts.text or "",
		Size = if auto
			then UDim2.fromOffset(0, height)
			else UDim2.new(1, -(if opts.icon then 32 else 0), 1, 0),
		AutomaticSize = if auto then Enum.AutomaticSize.X else Enum.AutomaticSize.None,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 2,
		Visible = (opts.text or "") ~= "",
		Parent = content,
	})
	Theme.text(label, opts.role or "label", style.ink)
	if auto then
		-- long labels end in an ellipsis instead of pushing the row apart
		Util.create("UISizeConstraint", {
			MaxSize = Vector2.new(opts.maxTextWidth or Theme.tokens.type.maxButtonText or 240, math.huge),
			Parent = label,
		})
	end

	-- `content` is where callers add extra inline children (colour dots, strips)
	local self: any =
		{ instance = btn, content = content, label = label, icon = icon, enabled = true, selected = false }
	local onActivated = opts.onActivated

	btn.Activated:Connect(function()
		if not self.enabled then
			Cues.play("error")
			return
		end
		Cues.play(opts.cue or "tap")
		Anim.pop(btn)
		if onActivated then
			task.spawn(onActivated)
		end
	end)
	btn.MouseButton1Down:Connect(function()
		Anim.press(btn, true)
	end)
	btn.MouseButton1Up:Connect(function()
		Anim.press(btn, false)
	end)
	btn.MouseLeave:Connect(function()
		Anim.press(btn, false)
	end)

	function self.setText(_: any, text: string)
		label.Text = text
		label.Visible = text ~= ""
	end
	function self.setIcon(_: any, glyph: string)
		if icon then
			Icon.set(icon, glyph)
		end
	end
	function self.setEnabled(_: any, enabled: boolean)
		self.enabled = enabled
		btn.BackgroundTransparency = if enabled then 0 else 0.45
		label.TextTransparency = if enabled then 0 else 0.45
		if icon then
			for _, d in icon:GetDescendants() do
				if d:IsA("TextLabel") then
					d.TextTransparency = if enabled then 0 else 0.45
				elseif d:IsA("ImageLabel") then
					d.ImageTransparency = if enabled then 0 else 0.45
				end
			end
		end
	end
	function self.setSelected(_: any, selected: boolean)
		self.selected = selected
		check.Visible = selected
		stroke.Thickness = if selected then Theme.tokens.stroke.focus else Theme.tokens.stroke.thin
		Theme.paint(stroke, "Color", if selected then "accent" else style.stroke)
		Theme.paint(btn, "BackgroundColor3", if selected then "accentSoft" else style.bg)
	end
	function self.onActivated(_: any, fn: () -> ())
		onActivated = fn
	end
	function self.destroy(_: any)
		btn:Destroy()
	end

	if opts.parent then
		btn.Parent = opts.parent
	end
	return self
end

return Button
