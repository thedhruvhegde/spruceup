--!strict
--[[
	ui/StarRating — five large star buttons (1..5). Filled stars use the ★
	glyph and empty ones ☆, so the value reads without colour. A caption
	shows the state ("Rate this room", "Voting opens in 2 s", "4 stars ✓").

	StarRating.new({ size?: number, onRated(stars), caption?: boolean, layoutOrder?, parent? })
	-> { instance, setValue(n?), getValue(), setEnabled(bool, reason?), setCaption(text), destroy }

	Gamepad: stars are ordinary selectable buttons in a row (DPad left/right
	moves, A rates).
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Stars =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Stars")) :: any
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any

local StarRating = {}

function StarRating.new(opts: any): any
	local size = math.max(opts.size or 52, Theme.tokens.minTapTarget)
	local gap = 6
	local width = size * Stars.MAX + gap * (Stars.MAX - 1)
	local showCaption = opts.caption ~= false

	local root = Util.create("Frame", {
		Name = "StarRating",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(width, size + (if showCaption then 24 else 0)),
		LayoutOrder = opts.layoutOrder or 0,
		SelectionGroup = true,
	})
	local row = Util.create("Frame", {
		Name = "Row",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(width, size),
		Parent = root,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		gap,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		row
	local caption = Util.create("TextLabel", {
		Name = "Caption",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 22),
		Position = UDim2.fromOffset(0, size + 2),
		Visible = showCaption,
		Text = "",
		Parent = root,
	})
	Theme.text(caption, "caption", "inkSoft")

	local self: any = { instance = root, value = nil, enabled = true, buttons = {} }

	local function render(hover: number?)
		local v = hover or self.value or 0
		for i, b in self.buttons do
			local on = i <= v
			b.Text = if on then Theme.glyph("star") else Theme.glyph("starEmpty")
			Theme.paint(b, "TextColor3", if on then "star" else "starEmpty")
			b.TextTransparency = if self.enabled then 0 else 0.55
		end
	end

	for i = 1, Stars.MAX do
		local b = Util.create("TextButton", {
			Name = "Star" .. i,
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(size, size),
			LayoutOrder = i,
			SelectionImageObject = Theme.selectionRing(),
			Parent = row,
		})
		Theme.text(b, "display")
		b.TextSize = math.floor(size * 0.8)
		b.Activated:Connect(function()
			if not self.enabled then
				Cues.play("error")
				return
			end
			self.value = Stars.clamp(i)
			render()
			Anim.pop(b)
			Cues.play("vote")
			caption.Text = `{Stars.label(i)} {Theme.glyph("good")}`
			if opts.onRated then
				task.spawn(opts.onRated, self.value)
			end
		end)
		b.MouseEnter:Connect(function()
			if self.enabled then
				render(i)
			end
		end)
		b.MouseLeave:Connect(function()
			render()
		end)
		b.SelectionGained:Connect(function()
			if self.enabled then
				render(i)
			end
		end)
		b.SelectionLost:Connect(function()
			render()
		end)
		self.buttons[i] = b
	end

	function self.setValue(_: any, n: number?)
		self.value = if n then Stars.clamp(n) else nil
		render()
	end
	function self.getValue(_: any): number?
		return self.value
	end
	function self.setEnabled(_: any, e: boolean, reason: string?)
		self.enabled = e
		for _, b in self.buttons do
			b.Selectable = e
		end
		if reason then
			caption.Text = reason
		end
		render()
	end
	function self.setCaption(_: any, text: string)
		caption.Text = text
	end
	function self.destroy(_: any)
		root:Destroy()
	end

	render()
	if opts.parent then
		root.Parent = opts.parent
	end
	return self
end

return StarRating
