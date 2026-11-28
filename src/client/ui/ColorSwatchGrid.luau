--!strict
--[[
	ui/ColorSwatchGrid — round colour swatches in a wrapping grid. The chosen
	swatch shows a ring and a check glyph in a contrasting ink, so selection is
	visible to colour-blind players.

	ColorSwatchGrid.new({ colors: {"#RRGGBB"}, selected?, onPicked(hex), size?,
		title?, layoutOrder?, parent? })
	-> { instance, setColors(list), setSelected(hex?), destroy }
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Color =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Color")) :: any
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any

local ColorSwatchGrid = {}

function ColorSwatchGrid.new(opts: any): any
	local size = math.max(opts.size or 44, Theme.tokens.minTapTarget)
	local gap = Theme.space("s")
	local root = Util.create("Frame", {
		Name = "Swatches",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = opts.layoutOrder or 0,
	})
	Util.list(Enum.FillDirection.Vertical, 4).Parent = root
	if opts.title then
		local t = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = opts.title,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.new(1, 0, 0, 20),
			LayoutOrder = 0,
			Parent = root,
		})
		Theme.text(t, "caption", "inkSoft")
	end
	local grid = Util.create("Frame", {
		Name = "Grid",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = 1,
		Parent = root,
	})
	Util.create("UIGridLayout", {
		CellSize = UDim2.fromOffset(size, size),
		CellPadding = UDim2.fromOffset(gap, gap),
		SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = Enum.FillDirection.Horizontal,
		Parent = grid,
	})

	local self: any = { instance = root, cells = {}, selected = opts.selected }

	local function style()
		for hex, cell in self.cells do
			local on = self.selected ~= nil and string.upper(hex) == string.upper(self.selected)
			cell.ring.Thickness = if on then 3 else 1
			Theme.paint(cell.ring, "Color", if on then "focus" else "stroke")
			cell.button.Text = if on then Theme.glyph("good") else ""
		end
	end

	function self.setColors(_: any, colors: { string })
		for _, c in self.cells do
			c.button:Destroy()
		end
		self.cells = {}
		for i, hex in colors do
			if Color.isHex(hex) and self.cells[hex] == nil then
				local b = Util.create("TextButton", {
					Name = hex,
					Text = "",
					AutoButtonColor = false,
					BackgroundColor3 = Theme.rgb(hex),
					LayoutOrder = i,
					SelectionImageObject = Theme.selectionRing(),
					Parent = grid,
				})
				Theme.text(b, "title")
				b.TextColor3 = Theme.rgb(Color.inkOn(hex, "#2B211A", "#FFFFFF"))
				Util.corner(Theme.radius("pill")).Parent = b
				local ring = Util.stroke(Theme.color("stroke"), 1)
				ring.Parent = b
				b.Activated:Connect(function()
					Cues.play("select")
					self.selected = hex
					style()
					if opts.onPicked then
						task.spawn(opts.onPicked, hex)
					end
				end)
				self.cells[hex] = { button = b, ring = ring }
			end
		end
		style()
	end

	function self.setSelected(_: any, hex: string?)
		self.selected = hex
		style()
	end

	function self.destroy(_: any)
		root:Destroy()
	end

	self:setColors(opts.colors or {})
	if opts.parent then
		root.Parent = opts.parent
	end
	return self
end

return ColorSwatchGrid
