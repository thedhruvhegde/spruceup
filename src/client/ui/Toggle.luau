--!strict
--[[
	ui/Toggle — labelled on/off switch. State shows as knob position AND the
	words "On"/"Off" (not colour alone). Whole row is the tap target.

	Toggle.new({ label, value, onChanged(bool), layoutOrder?, parent? })
	-> { instance, set(bool, silent?), get(), destroy }
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any

local Toggle = {}

function Toggle.new(opts: any): any
	local tap = Theme.tap()
	local value = opts.value == true
	local row = Util.create("TextButton", {
		Name = "Toggle_" .. tostring(opts.label),
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, tap),
		LayoutOrder = opts.layoutOrder or 0,
		SelectionImageObject = Theme.selectionRing(),
	})
	local label = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = opts.label or "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Size = UDim2.new(1, -110, 1, 0),
		Parent = row,
	})
	Theme.text(label, "body", "ink")
	local state = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(40, tap),
		Position = UDim2.new(1, -60, 0, 0),
		AnchorPoint = Vector2.new(1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = row,
	})
	Theme.text(state, "caption", "inkSoft")
	local track = Util.create("Frame", {
		Size = UDim2.fromOffset(52, 30),
		Position = UDim2.new(1, 0, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		Parent = row,
	})
	Util.corner(15).Parent = track
	local knob = Util.create("Frame", {
		Size = UDim2.fromOffset(24, 24),
		AnchorPoint = Vector2.new(0, 0.5),
		Parent = track,
	})
	Theme.paint(knob, "BackgroundColor3", "surface")
	Util.corner(12).Parent = knob

	local self: any = { instance = row }
	local function render()
		state.Text = if value then "On" else "Off"
		Theme.paint(track, "BackgroundColor3", if value then "accent" else "surfaceSunken")
		Anim.tween(
			knob,
			"fast",
			{ Position = if value then UDim2.new(1, -27, 0.5, 0) else UDim2.new(0, 3, 0.5, 0) }
		)
	end
	function self.set(_: any, v: boolean, silent: boolean?)
		value = v
		render()
		if not silent and opts.onChanged then
			task.spawn(opts.onChanged, value)
		end
	end
	function self.get(_: any): boolean
		return value
	end
	function self.destroy(_: any)
		row:Destroy()
	end
	row.Activated:Connect(function()
		Cues.play("tap")
		Anim.pop(track)
		self:set(not value)
	end)
	knob.Position = if value then UDim2.new(1, -27, 0.5, 0) else UDim2.new(0, 3, 0.5, 0)
	render()
	if opts.parent then
		row.Parent = opts.parent
	end
	return self
end

return Toggle
