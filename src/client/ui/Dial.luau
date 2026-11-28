--!strict
--[[
	ui/Dial — angle dial with 15° snaps (Shared/UI/AngleDial does the maths).

	Dial.new({ value, step?, size?, onChanged(deg, final), layoutOrder?, parent? })
	-> { instance, set(deg, silent?), get(), setEnabled(bool), destroy }

	Touch / mouse: drag anywhere on the dial; the knob snaps every `step`
	degrees and a tick cue plays per notch. Gamepad / precise: the ⟲ and ⟳
	buttons step one notch (they are ordinary selectable buttons). onChanged
	fires with final = false while dragging and final = true on release or
	on a button step; callers send remotes only on final.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local AngleDial =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("AngleDial")) :: any
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Cues = require(script.Parent:WaitForChild("Cues")) :: any
local IconButton = require(script.Parent:WaitForChild("IconButton")) :: any
local Style = require(script.Parent:WaitForChild("Style")) :: any

local Dial = {}

function Dial.new(opts: any): any
	local step = opts.step or 15
	local size = opts.size or 132
	local value = AngleDial.snap(opts.value or 0, step)
	local enabled = true

	local root = Util.create("Frame", {
		Name = "AngleDial",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, size),
		LayoutOrder = opts.layoutOrder or 0,
	})
	Util.list(
		Enum.FillDirection.Horizontal,
		Theme.space("m"),
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		root

	local ccw =
		IconButton.new({ glyph = "⟲", label = `Rotate −{step}°`, layoutOrder = 1, parent = root })

	local face = Util.create("TextButton", {
		Name = "Face",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(size, size),
		LayoutOrder = 2,
		Selectable = false, -- gamepad uses the step buttons
		Parent = root,
	})
	Theme.paint(face, "BackgroundColor3", "surfaceAlt")
	Util.corner(size).Parent = face
	Style.stroke(face, "stroke", Theme.tokens.stroke.thick)
	Style.gradient(face, "sheen")

	for _, deg in AngleDial.ticks(step) do
		local major = deg % 90 == 0
		local p = AngleDial.knob(deg, 0.44)
		local dot = Util.create("Frame", {
			Name = "Tick",
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(if major then 6 else 3, if major then 6 else 3),
			Position = UDim2.fromScale(p[1], p[2]),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Parent = face,
		})
		Theme.paint(dot, "BackgroundColor3", if major then "inkSoft" else "stroke")
		Util.corner(3).Parent = dot
	end

	local knob = Util.create("Frame", {
		Name = "Knob",
		Size = UDim2.fromOffset(26, 26),
		AnchorPoint = Vector2.new(0.5, 0.5),
		ZIndex = 3,
		Parent = face,
	})
	Theme.paint(knob, "BackgroundColor3", "accent")
	Util.corner(13).Parent = knob
	Style.stroke(knob, "surface", 2)

	local readout = Util.create("TextLabel", {
		Name = "Readout",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "",
		ZIndex = 2,
		Parent = face,
	})
	Theme.text(readout, "heading", "ink")

	local cw = IconButton.new({ glyph = "⟳", label = `Rotate +{step}°`, layoutOrder = 3, parent = root })

	local self: any = { instance = root }

	local function render()
		local p = AngleDial.knob(value, 0.36)
		knob.Position = UDim2.fromScale(p[1], p[2])
		readout.Text = AngleDial.label(value)
	end

	function self.set(_: any, deg: number, silent: boolean?, final: boolean?)
		local v = AngleDial.snap(deg, step)
		local changed = v ~= value
		value = v
		render()
		if changed and not final then
			Cues.play("tick")
		end
		if not silent and opts.onChanged and (changed or final) then
			task.spawn(opts.onChanged, value, final == true)
		end
	end
	function self.get(_: any): number
		return value
	end
	function self.setEnabled(_: any, e: boolean)
		enabled = e
		ccw:setEnabled(e)
		cw:setEnabled(e)
		face.BackgroundTransparency = if e then 0 else 0.5
		knob.Visible = e
	end
	function self.destroy(_: any)
		root:Destroy()
	end

	ccw:onActivated(function()
		if enabled then
			self:set(AngleDial.step(value, -1, step), false, true)
		end
	end)
	cw:onActivated(function()
		if enabled then
			self:set(AngleDial.step(value, 1, step), false, true)
		end
	end)

	local dragging: InputObject? = nil
	local function fromInput(pos: Vector3)
		local c = face.AbsolutePosition + face.AbsoluteSize / 2
		local deg = AngleDial.fromPointer(pos.X - c.X, pos.Y - c.Y, size * 0.12)
		if deg then
			self:set(deg, false, false)
		end
	end
	face.InputBegan:Connect(function(input)
		if not enabled then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = input
			fromInput(input.Position)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging == nil then
			return
		end
		local t = input.UserInputType
		if
			(
				t == Enum.UserInputType.MouseMovement
				and dragging.UserInputType == Enum.UserInputType.MouseButton1
			) or input == dragging
		then
			fromInput(input.Position)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if dragging and (input == dragging or input.UserInputType == Enum.UserInputType.MouseButton1) then
			dragging = nil
			if opts.onChanged then
				task.spawn(opts.onChanged, value, true)
			end
		end
	end)

	render()
	if opts.parent then
		root.Parent = opts.parent
	end
	return self
end

return Dial
