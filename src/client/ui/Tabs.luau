--!strict
--[[
	ui/Tabs — horizontally scrolling pill tabs. The selected tab gets a bold
	outline, a filled background AND an underline bar, so it never relies on
	colour alone. Gamepad: LB/RB (ButtonL1/ButtonR1) cycle tabs while bound.

	Tabs.new({ tabs = { {id, label, icon?} }, selected?, onChanged(id), height?, parent?, layoutOrder? })
	-> { instance, select(id, silent?), selected(), setTabs(list), bindShoulders(name), unbindShoulders(), destroy }
]]
local ContextActionService = game:GetService("ContextActionService")

local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Icon = require(script.Parent:WaitForChild("Icon")) :: any

local Tabs = {}

function Tabs.new(opts: any): any
	local height = math.max(opts.height or Theme.tap(), Theme.tokens.minTapTarget)
	local scroller = Util.create("ScrollingFrame", {
		Name = "Tabs",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, height + 6),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		LayoutOrder = opts.layoutOrder or 0,
		SelectionGroup = true,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		Theme.space("s"),
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	).Parent =
		scroller
	Util.padding(0, 2).Parent = scroller

	local self: any = { instance = scroller, buttons = {}, order = {}, current = nil }

	-- When the labels don't fit, unselected tabs that have an icon show the
	-- icon only (the selected tab keeps its label), so a tab is never cut
	-- through its label at the edge.
	local compact = false
	local fullWidth = 0
	local function applyCompact()
		for id, b in self.buttons do
			b.label.Visible = (not compact) or id == self.current or not b.hasIcon
		end
	end
	local function fitLabels()
		local avail = scroller.AbsoluteSize.X
		if avail <= 0 then
			return
		end
		if not compact then
			local total, n = 0, 0
			for _, b in self.buttons do
				total += b.button.AbsoluteSize.X
				n += 1
			end
			fullWidth = total + math.max(0, n - 1) * Theme.space("s") + 4
		end
		local want = fullWidth > avail
		if want ~= compact then
			compact = want
			applyCompact()
		end
	end
	self.fitLabels = fitLabels
	scroller:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitLabels)

	local function style(id: string)
		for tid, b in self.buttons do
			local on = tid == id
			Theme.paint(b.button, "BackgroundColor3", if on then "accentSoft" else "surface")
			b.stroke.Thickness = if on then Theme.tokens.stroke.thick else Theme.tokens.stroke.thin
			Theme.paint(b.stroke, "Color", if on then "accent" else "stroke")
			b.bar.Visible = on
			Theme.text(b.label, "label", if on then "ink" else "inkSoft")
		end
	end

	function self.select(_: any, id: string, silent: boolean?)
		if self.buttons[id] == nil then
			return
		end
		self.current = id
		style(id)
		applyCompact()
		local b = self.buttons[id].button
		-- keep the selected tab in view
		local x = b.AbsolutePosition.X - scroller.AbsolutePosition.X + scroller.CanvasPosition.X
		if
			x < scroller.CanvasPosition.X
			or x + b.AbsoluteSize.X > scroller.CanvasPosition.X + scroller.AbsoluteSize.X
		then
			scroller.CanvasPosition = Vector2.new(math.max(0, x - 16), 0)
		end
		if not silent and opts.onChanged then
			task.spawn(opts.onChanged, id)
		end
	end

	function self.selected(_: any): string?
		return self.current
	end

	function self.setTabs(_: any, list: { any })
		for _, b in self.buttons do
			b.button:Destroy()
		end
		self.buttons = {}
		self.order = {}
		for i, t in list do
			local btn = Util.create("TextButton", {
				Name = "Tab_" .. t.id,
				AutoButtonColor = false,
				Text = "",
				Size = UDim2.fromOffset(0, height),
				AutomaticSize = Enum.AutomaticSize.X,
				LayoutOrder = i,
				SelectionImageObject = Theme.selectionRing(),
				Parent = scroller,
			})
			Util.corner(Theme.radius("pill")).Parent = btn
			local stroke = Util.stroke(Theme.color("stroke"), 1)
			stroke.Parent = btn
			Util.padding(0, Theme.space("m")).Parent = btn
			Util.minSize(height, height).Parent = btn
			-- icon + label in their own row so the underline stays free-floating
			local row = Util.create("Frame", {
				Name = "Row",
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(0, 1),
				AutomaticSize = Enum.AutomaticSize.X,
				Parent = btn,
			})
			Util.list(
				Enum.FillDirection.Horizontal,
				Theme.space("xs"),
				Enum.HorizontalAlignment.Center,
				Enum.VerticalAlignment.Center
			).Parent =
				row
			if t.icon then
				Icon.new(t.icon, { size = 18, color = "inkSoft", layoutOrder = 1, parent = row })
			end
			local label = Util.create("TextLabel", {
				Name = "Label",
				BackgroundTransparency = 1,
				Text = t.label,
				Size = UDim2.fromScale(0, 1),
				AutomaticSize = Enum.AutomaticSize.X,
				LayoutOrder = 2,
				Parent = row,
			})
			Theme.text(label, "label", "inkSoft")
			local bar = Util.create("Frame", {
				Name = "Underline",
				BorderSizePixel = 0,
				Size = UDim2.new(0.6, 0, 0, 3),
				Position = UDim2.new(0.5, 0, 1, -5),
				AnchorPoint = Vector2.new(0.5, 0),
				Visible = false,
				Parent = btn,
			})
			Theme.paint(bar, "BackgroundColor3", "accent")
			Util.corner(2).Parent = bar
			Anim.bindPress(btn)
			btn.Activated:Connect(function()
				Cues.play("select")
				self:select(t.id)
			end)
			self.buttons[t.id] =
				{ button = btn, stroke = stroke, label = label, bar = bar, hasIcon = t.icon ~= nil }
			table.insert(self.order, t.id)
		end
		compact = false
		fitLabels()
		local first = self.order[1]
		if self.current and self.buttons[self.current] then
			style(self.current)
		elseif first then
			self.current = first
			style(first)
		end
		applyCompact()
	end

	function self.cycle(_: any, dir: number)
		local n = #self.order
		if n == 0 then
			return
		end
		local i = table.find(self.order, self.current) or 1
		i = ((i - 1 + dir) % n) + 1
		Cues.play("select")
		self:select(self.order[i])
	end

	local bound: string? = nil
	function self.bindShoulders(_: any, actionName: string)
		self:unbindShoulders()
		bound = actionName
		ContextActionService:BindAction(actionName, function(_, state, input)
			if state ~= Enum.UserInputState.Begin then
				return Enum.ContextActionResult.Pass
			end
			self:cycle(if input.KeyCode == Enum.KeyCode.ButtonL1 then -1 else 1)
			return Enum.ContextActionResult.Sink
		end, false, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)
	end
	function self.unbindShoulders(_: any)
		if bound then
			ContextActionService:UnbindAction(bound)
			bound = nil
		end
	end
	function self.destroy(_: any)
		self:unbindShoulders()
		scroller:Destroy()
	end

	self:setTabs(opts.tabs or {})
	if opts.selected then
		self:select(opts.selected, true)
	end
	if opts.parent then
		scroller.Parent = opts.parent
	end
	return self
end

return Tabs
