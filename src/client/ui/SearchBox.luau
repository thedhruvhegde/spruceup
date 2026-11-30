--!strict
--[[
	ui/SearchBox — rounded search field with a clear button. Text scales with
	the theme; the box and the clear button are gamepad-selectable.

	SearchBox.new({ placeholder?, onChanged(text), debounce?, layoutOrder?, parent? })
	-> { instance, box, set(text, silent?), get(), destroy }
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Style = require(script.Parent:WaitForChild("Style")) :: any
local Icon = require(script.Parent:WaitForChild("Icon")) :: any

local SearchBox = {}

function SearchBox.new(opts: any): any
	local h = Theme.tap()
	local root = Util.create("Frame", {
		Name = "Search",
		Size = UDim2.new(1, 0, 0, h),
		LayoutOrder = opts.layoutOrder or 0,
	})
	Theme.paint(root, "BackgroundColor3", "surfaceAlt")
	Util.corner(Theme.radius("pill")).Parent = root
	local stroke = Style.stroke(root, "stroke")
	Icon.new("search", {
		size = 20,
		color = "inkSoft",
		position = UDim2.fromOffset(h / 2, h / 2),
		anchor = Vector2.new(0.5, 0.5),
		parent = root,
	})
	local box = Util.create("TextBox", {
		Name = "Box",
		BackgroundTransparency = 1,
		ClearTextOnFocus = false,
		PlaceholderText = opts.placeholder or "Search",
		TextTruncate = Enum.TextTruncate.AtEnd,
		ClipsDescendants = true,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, -(h + 8), 1, 0),
		Position = UDim2.fromOffset(h, 0),
		SelectionImageObject = Theme.selectionRing(),
		Parent = root,
	})
	Theme.text(box, "body", "ink")
	Theme.paint(box, "PlaceholderColor3", "inkSoft")
	local clear = Util.create("TextButton", {
		Name = "Clear",
		Text = "✕",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(h, h),
		Position = UDim2.fromScale(1, 0),
		AnchorPoint = Vector2.new(1, 0),
		Visible = false,
		SelectionImageObject = Theme.selectionRing(),
		Parent = root,
	})
	Theme.text(clear, "label", "inkSoft")

	local self: any = { instance = root, box = box }
	local version = 0
	local function changed(silent: boolean?)
		clear.Visible = box.Text ~= ""
		-- the clear button only reserves its width while there is text
		box.Size = UDim2.new(1, -(h + (if clear.Visible then h else 8)), 1, 0)
		if silent or not opts.onChanged then
			return
		end
		version += 1
		local v = version
		task.delay(opts.debounce or 0.15, function()
			if v == version then
				opts.onChanged(box.Text)
			end
		end)
	end
	box:GetPropertyChangedSignal("Text"):Connect(function()
		changed(false)
	end)
	box.Focused:Connect(function()
		stroke.Thickness = Theme.tokens.stroke.thick
		Theme.paint(stroke, "Color", "accent")
	end)
	box.FocusLost:Connect(function()
		stroke.Thickness = Theme.tokens.stroke.thin
		Theme.paint(stroke, "Color", "stroke")
	end)
	clear.Activated:Connect(function()
		box.Text = ""
	end)
	function self.set(_: any, t: string, silent: boolean?)
		box.Text = t
		changed(silent)
	end
	function self.get(_: any): string
		return box.Text
	end
	function self.destroy(_: any)
		root:Destroy()
	end
	if opts.parent then
		root.Parent = opts.parent
	end
	return self
end

return SearchBox
