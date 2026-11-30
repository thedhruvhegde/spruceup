--!strict
--[[
	ui/IconButton — round glyph button (>= 48 px) with an optional caption
	under it and a small badge.

	IconButton.new({ glyph, label (accessible name, shown as caption when
	showLabel), size?, style?, showLabel?, layoutOrder?, parent?, onActivated })
	-> { instance, setGlyph, setBadge(text?), setEnabled, setSelected, destroy }
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any
local Style = require(script.Parent:WaitForChild("Style")) :: any
local Icon = require(script.Parent:WaitForChild("Icon")) :: any

local IconButton = {}

-- Height of a captioned IconButton at the current text scale (rows that
-- hold them size from this, so 1.5x captions are never clipped).
function IconButton.labeledHeight(size: number?): number
	local s = math.max(size or Theme.tap(), Theme.tokens.minTapTarget)
	return s + math.ceil(Theme.textSize("caption") * 1.25) + 4
end

function IconButton.new(opts: any): any
	local size = math.max(opts.size or Theme.tap(), Theme.tokens.minTapTarget)
	-- caption height follows the text scale, with a 2 px gap under the button
	local captionH = if opts.showLabel then math.ceil(Theme.textSize("caption") * 1.25) + 2 else 0
	local bgName = if opts.style == "primary" then "accent" else "surface"
	local inkName = if opts.style == "primary" then "accentInk" else "ink"

	local holder = Util.create("Frame", {
		Name = "Icon_" .. tostring(opts.label or opts.glyph),
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(math.max(size, if opts.showLabel then 64 else 0), size + captionH),
		LayoutOrder = opts.layoutOrder or 0,
	})

	local btn = Util.create("TextButton", {
		Name = "Button",
		AutoButtonColor = false,
		Text = "",
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromScale(0.5, 0),
		AnchorPoint = Vector2.new(0.5, 0),
		Selectable = true,
		SelectionImageObject = Theme.selectionRing(),
		Parent = holder,
	})
	Theme.paint(btn, "BackgroundColor3", bgName)
	Theme.text(btn, "title", inkName)
	Util.corner(Theme.radius("pill")).Parent = btn
	local stroke = Util.stroke(Theme.color("stroke"), Theme.tokens.stroke.thin)
	Theme.paint(stroke, "Color", "stroke")
	stroke.Parent = btn
	if opts.style == "primary" then
		Style.primaryDepth(btn)
	else
		Style.gradient(btn, "sheen")
	end
	-- the glyph is an Icon (monoline image or clean text fallback), centred
	local glyph = Icon.new(opts.glyph or "", {
		size = math.floor(size * 0.5),
		color = inkName,
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		zIndex = 2,
		parent = btn,
	})
	Anim.bindPress(btn)

	if opts.showLabel then
		local cap = Util.create("TextLabel", {
			Name = "Caption",
			BackgroundTransparency = 1,
			Text = opts.label or "",
			Size = UDim2.new(1, 0, 0, captionH - 2),
			Position = UDim2.fromOffset(0, size + 2),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = holder,
		})
		Theme.text(cap, "caption", "inkSoft")
	end

	local badge = Util.create("TextLabel", {
		Name = "Badge",
		Visible = false,
		Size = UDim2.fromOffset(20, 20),
		AutomaticSize = Enum.AutomaticSize.X,
		-- sits on the corner, clear of the centred glyph even at 1.5x text
		Position = UDim2.new(1, 8, 0, -8),
		AnchorPoint = Vector2.new(1, 0),
		ZIndex = 3,
		Parent = btn,
	})
	Theme.paint(badge, "BackgroundColor3", "accent")
	Theme.text(badge, "caption", "accentInk")
	Util.corner(10).Parent = badge
	Util.padding(0, 5).Parent = badge

	local self: any = { instance = holder, button = btn, enabled = true }
	local onActivated = opts.onActivated
	btn.Activated:Connect(function()
		if not self.enabled then
			Cues.play("error")
			return
		end
		Cues.play(opts.cue or "tap")
		if onActivated then
			task.spawn(onActivated)
		end
	end)

	function self.setGlyph(_: any, g: string)
		Icon.set(glyph, g)
	end
	function self.setBadge(_: any, text: string?)
		badge.Visible = text ~= nil and text ~= ""
		badge.Text = text or ""
	end
	function self.setEnabled(_: any, e: boolean)
		self.enabled = e
		btn.BackgroundTransparency = if e then 0 else 0.4
		for _, d in glyph:GetDescendants() do
			if d:IsA("TextLabel") then
				d.TextTransparency = if e then 0 else 0.5
			elseif d:IsA("ImageLabel") then
				d.ImageTransparency = if e then 0 else 0.5
			end
		end
	end
	function self.setSelected(_: any, s: boolean)
		stroke.Thickness = if s then Theme.tokens.stroke.focus else Theme.tokens.stroke.thin
		Theme.paint(stroke, "Color", if s then "accent" else "stroke")
		Theme.paint(btn, "BackgroundColor3", if s then "accentSoft" else bgName)
	end
	function self.onActivated(_: any, fn: () -> ())
		onActivated = fn
	end
	function self.destroy(_: any)
		holder:Destroy()
	end

	if opts.parent then
		holder.Parent = opts.parent
	end
	return self
end

return IconButton
