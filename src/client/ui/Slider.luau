--!strict
--[[
	ui/Slider — horizontal slider with a large knob, value text and −/+
	stepper buttons (precise on touch, and the gamepad path: the steppers are
	ordinary selectable buttons, so DPad navigation never gets trapped).

	Slider.new({ label, min, max, step?, value, format?(v) -> string,
		onChanged(v, final: boolean), leftLabel?, rightLabel?, gradient?: {Color3, Color3},
		layoutOrder?, parent? })
	-> { instance, set(v, silent?), get(), setEnabled(bool), destroy }

	onChanged fires continuously while dragging (final = false) and once on
	release / stepper tap (final = true); callers send remotes only on final.
]]
local UserInputService = game:GetService("UserInputService")

local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any

local Slider = {}

function Slider.new(opts: any): any
	local min, max = opts.min or 0, opts.max or 1
	local step = opts.step or 0
	local value = math.clamp(opts.value or min, min, max)
	local tap = Theme.tap()
	local fmt = opts.format or function(v: number): string
		return string.format("%.1f", v)
	end

	local root = Util.create("Frame", {
		Name = "Slider_" .. tostring(opts.label),
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 24 + tap),
		LayoutOrder = opts.layoutOrder or 0,
	})
	local top =
		Util.create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), Parent = root })
	local label = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = opts.label or "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(0.65, 0, 1, 0),
		Parent = top,
	})
	Theme.text(label, "body", "ink")
	local valueLabel = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = fmt(value),
		TextXAlignment = Enum.TextXAlignment.Right,
		Size = UDim2.new(0.35, 0, 1, 0),
		Position = UDim2.fromScale(0.65, 0),
		Parent = top,
	})
	Theme.text(valueLabel, "body", "inkSoft")

	local row = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, tap),
		Position = UDim2.fromOffset(0, 24),
		Parent = root,
	})
	local function stepper(glyph: string, x: UDim2, anchor: Vector2): TextButton
		local b = Util.create("TextButton", {
			Text = glyph,
			AutoButtonColor = false,
			Size = UDim2.fromOffset(tap, tap),
			Position = x,
			AnchorPoint = anchor,
			SelectionImageObject = Theme.selectionRing(),
			Parent = row,
		})
		Theme.paint(b, "BackgroundColor3", "surfaceAlt")
		Theme.text(b, "title", "ink")
		Util.corner(Theme.radius("pill")).Parent = b
		return b
	end
	local minus = stepper("−", UDim2.fromScale(0, 0), Vector2.zero)
	local plus = stepper("+", UDim2.fromScale(1, 0), Vector2.new(1, 0))

	local track = Util.create("Frame", {
		Name = "Track",
		BorderSizePixel = 0,
		Size = UDim2.new(1, -(tap * 2 + 28), 0, 8),
		Position = UDim2.new(0.5, 0, 0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Active = true,
		Parent = row,
	})
	Theme.paint(track, "BackgroundColor3", "surfaceSunken")
	Util.corner(4).Parent = track
	if opts.gradient then
		track.BackgroundColor3 = Color3.new(1, 1, 1)
		Util.create("UIGradient", {
			Color = ColorSequence.new(opts.gradient[1], opts.gradient[2]),
			Parent = track,
		})
	end
	local fill = Util.create("Frame", {
		Name = "Fill",
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		Visible = opts.gradient == nil,
		Parent = track,
	})
	Theme.paint(fill, "BackgroundColor3", "accent")
	Util.corner(4).Parent = fill
	local knob = Util.create("Frame", {
		Name = "Knob",
		Size = UDim2.fromOffset(28, 28),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		ZIndex = 2,
		Parent = track,
	})
	Theme.paint(knob, "BackgroundColor3", "surface")
	Util.corner(14).Parent = knob
	local ks = Util.stroke(Theme.color("accent"), 3)
	Theme.paint(ks, "Color", "accent")
	ks.Parent = knob
	-- Invisible wide hit area so the 8 px track is easy to grab (>= 48 px tall).
	local hit = Util.create("TextButton", {
		Name = "Hit",
		Text = "",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 28, 0, tap),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Selectable = false,
		ZIndex = 3,
		Parent = track,
	})

	if opts.leftLabel or opts.rightLabel then
		root.Size = UDim2.new(1, 0, 0, 24 + tap + 16)
		local ends = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -(tap * 2 + 28), 0, 16),
			Position = UDim2.new(0.5, 0, 0, 24 + tap),
			AnchorPoint = Vector2.new(0.5, 0),
			Parent = root,
		})
		local l = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = opts.leftLabel or "",
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.fromScale(0.5, 1),
			Parent = ends,
		})
		Theme.text(l, "caption", "inkSoft")
		local r = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = opts.rightLabel or "",
			TextXAlignment = Enum.TextXAlignment.Right,
			Size = UDim2.fromScale(0.5, 1),
			Position = UDim2.fromScale(0.5, 0),
			Parent = ends,
		})
		Theme.text(r, "caption", "inkSoft")
	end

	local self: any = { instance = root, enabled = true }

	local function snap(v: number): number
		v = math.clamp(v, min, max)
		if step > 0 then
			v = min + math.floor((v - min) / step + 0.5) * step
			v = math.clamp(v, min, max)
		end
		return v
	end

	local function render()
		local f = if max > min then (value - min) / (max - min) else 0
		fill.Size = UDim2.fromScale(f, 1)
		knob.Position = UDim2.fromScale(f, 0.5)
		valueLabel.Text = fmt(value)
	end

	local function changed(final: boolean)
		if opts.onChanged then
			opts.onChanged(value, final)
		end
	end

	function self.set(_: any, v: number, silent: boolean?)
		value = snap(v)
		render()
		if not silent then
			changed(true)
		end
	end
	function self.get(_: any): number
		return value
	end
	function self.setEnabled(_: any, e: boolean)
		self.enabled = e
		root.Visible = true
		knob.BackgroundTransparency = if e then 0 else 0.5
		minus.Active, plus.Active, hit.Active = e, e, e
	end

	local stepSize = if step > 0 then step else (max - min) / 20
	minus.Activated:Connect(function()
		if self.enabled then
			Cues.play("tap")
			self:set(value - stepSize)
		end
	end)
	plus.Activated:Connect(function()
		if self.enabled then
			Cues.play("tap")
			self:set(value + stepSize)
		end
	end)

	local dragging = false
	local function fromX(x: number)
		local w = track.AbsoluteSize.X
		if w <= 0 then
			return
		end
		local f = math.clamp((x - track.AbsolutePosition.X) / w, 0, 1)
		local nv = snap(min + f * (max - min))
		if nv ~= value then
			value = nv
			render()
			changed(false)
		end
	end
	hit.InputBegan:Connect(function(input: InputObject)
		if not self.enabled then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = true
			fromX(input.Position.X)
		end
	end)
	local conns = {}
	conns[1] = UserInputService.InputChanged:Connect(function(input: InputObject)
		if not dragging then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch then
			fromX(input.Position.X)
		end
	end)
	conns[2] = UserInputService.InputEnded:Connect(function(input: InputObject)
		if not dragging then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = false
			changed(true)
		end
	end)

	function self.destroy(_: any)
		for _, c in conns do
			c:Disconnect()
		end
		root:Destroy()
	end
	root.Destroying:Connect(function()
		for _, c in conns do
			c:Disconnect()
		end
	end)

	render()
	if opts.parent then
		root.Parent = opts.parent
	end
	return self
end

return Slider
