--!strict
--[[
	ui/Panel — soft rounded card with an optional title row and close button.
	Content goes into `panel.content` (vertical list, auto height unless
	`scroll` is set, in which case content is a ScrollingFrame).

	Panel.new({ title?, closable?, onClose?, size: UDim2, position?: UDim2,
		anchor?: Vector2, scroll?: boolean, padding?: number, parent?, name? })
	-> { instance, content, titleLabel, setTitle, setVisible, isVisible, focus, destroy }
]]
local GuiService = game:GetService("GuiService")

local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Style = require(script.Parent:WaitForChild("Style")) :: any

local Panel = {}

function Panel.new(opts: any): any
	local pad = opts.padding or Theme.space("l")
	local frame = Util.create("Frame", {
		Name = opts.name or "Panel",
		Size = opts.size or UDim2.fromOffset(320, 200),
		Position = opts.position or UDim2.fromScale(0.5, 0.5),
		AnchorPoint = opts.anchor or Vector2.new(0.5, 0.5),
		AutomaticSize = opts.autoY and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
		BorderSizePixel = 0,
		-- keeps gamepad navigation inside the panel until it closes
		SelectionGroup = true,
	})
	Theme.paint(frame, "BackgroundColor3", "surface")
	Util.corner(Theme.radius("large")).Parent = frame
	local st = Util.stroke(Theme.color("stroke"), Theme.tokens.stroke.thin)
	Theme.paint(st, "Color", "stroke")
	st.Parent = frame
	Style.gradient(frame, "sheen")

	local headerH = 0
	local titleLabel: TextLabel? = nil
	local closeBtn: TextButton? = nil
	if opts.title or opts.closable then
		headerH = Theme.tap()
		local header = Util.create("Frame", {
			Name = "Header",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -pad * 2, 0, headerH),
			Position = UDim2.fromOffset(pad, pad / 2),
			Parent = frame,
		})
		titleLabel = Util.create("TextLabel", {
			Name = "Title",
			BackgroundTransparency = 1,
			Text = opts.title or "",
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(1, if opts.closable then -headerH - 8 else 0, 1, 0),
			Parent = header,
		})
		Theme.text(titleLabel, "title", "ink")
		if opts.closable then
			closeBtn = Util.create("TextButton", {
				Name = "Close",
				Text = "✕",
				AutoButtonColor = false,
				Size = UDim2.fromOffset(headerH, headerH),
				Position = UDim2.fromScale(1, 0),
				AnchorPoint = Vector2.new(1, 0),
				SelectionImageObject = Theme.selectionRing(),
				Parent = header,
			})
			Theme.paint(closeBtn, "BackgroundColor3", "surfaceAlt")
			Theme.text(closeBtn, "title", "inkSoft")
			Util.corner(Theme.radius("pill")).Parent = closeBtn
		end
	end

	local content: any
	local contentProps = {
		Name = "Content",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(pad, pad / 2 + headerH + (if headerH > 0 then 4 else pad / 2)),
		Size = UDim2.new(1, -pad * 2, 1, -(headerH + pad * 1.5 + (if headerH > 0 then 4 else 0))),
		Parent = frame,
	}
	if opts.scroll then
		content = Util.create("ScrollingFrame", contentProps)
		content.BorderSizePixel = 0
		content.CanvasSize = UDim2.new()
		content.AutomaticCanvasSize = Enum.AutomaticSize.Y
		content.ScrollingDirection = Enum.ScrollingDirection.Y
		content.ScrollBarThickness = 4
		content.ScrollBarImageColor3 = Theme.color("stroke")
		content.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	else
		content = Util.create("Frame", contentProps)
	end
	if opts.autoY then
		content.Size = UDim2.new(1, -pad * 2, 0, 0)
		content.AutomaticSize = Enum.AutomaticSize.Y
		Util.padding(0, 0, pad, 0).Parent = frame
	end
	Util.list(Enum.FillDirection.Vertical, Theme.space("m")).Parent = content

	local self: any = { instance = frame, content = content, titleLabel = titleLabel, visible = true }
	local onClose = opts.onClose

	function self.setTitle(_: any, t: string)
		if titleLabel then
			titleLabel.Text = t
		end
	end
	function self.isVisible(_: any): boolean
		return self.visible
	end
	function self.setVisible(_: any, v: boolean)
		if self.visible == v then
			return
		end
		self.visible = v
		if v then
			frame.Visible = true
			frame.BackgroundTransparency = 0.2
			Anim.tween(frame, "fade", { BackgroundTransparency = 0 })
			Anim.open(frame)
		else
			if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(frame) then
				GuiService.SelectedObject = nil
			end
			Anim.close(frame)
		end
	end
	-- Gamepad: move selection into this panel.
	function self.focus(_: any)
		pcall(function()
			GuiService:Select(frame)
		end)
	end
	function self.destroy(_: any)
		frame:Destroy()
	end

	if closeBtn then
		closeBtn.Activated:Connect(function()
			self:setVisible(false)
			if onClose then
				task.spawn(onClose)
			end
		end)
	end
	if opts.parent then
		frame.Parent = opts.parent
	end
	return self
end

return Panel
