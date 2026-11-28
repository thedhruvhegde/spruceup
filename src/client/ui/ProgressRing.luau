--!strict
--[[
	ui/ProgressRing — dotted countdown ring with the time in the middle.
	Lit dots = time left. Urgency changes both colour and the dot shape
	(round -> square), so it reads without colour vision.

	ProgressRing.new({ size?, dots?, parent?, position?, anchor? })
	-> { instance, label, set(fraction, urgency: "calm"|"warn"|"urgent"|"done", text), setVisible, destroy }
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SharedUI = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI")
local Layout = require(SharedUI:WaitForChild("Layout")) :: any
local Timer = require(SharedUI:WaitForChild("Timer")) :: any
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any

local ProgressRing = {}

local URGENCY_COLOR = { calm = "secondary", warn = "warn", urgent = "bad", done = "inkSoft" }

function ProgressRing.new(opts: any): any
	local size = opts.size or 56
	local n = opts.dots or Theme.tokens.timer.ringDots
	local dotSize = math.max(3, math.floor(size * 0.1))

	local root = Util.create("Frame", {
		Name = "ProgressRing",
		Size = UDim2.fromOffset(size, size),
		Position = opts.position or UDim2.new(),
		AnchorPoint = opts.anchor or Vector2.zero,
		LayoutOrder = opts.layoutOrder or 0,
	})
	Theme.paint(root, "BackgroundColor3", "surface")
	Util.corner(size // 2).Parent = root

	local dots = {}
	local corners = {}
	for i, p in Layout.ringPoints(n, 0.42) do
		local d = Util.create("Frame", {
			Name = "Dot" .. i,
			BorderSizePixel = 0,
			Size = UDim2.fromOffset(dotSize, dotSize),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(p[1], p[2]),
			Parent = root,
		})
		corners[i] = Util.corner(dotSize // 2)
		corners[i].Parent = d
		dots[i] = d
	end
	local label = Util.create("TextLabel", {
		Name = "Time",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(0.8, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Text = "",
		Parent = root,
	})
	Theme.text(label, "label", "ink")

	local self: any = { instance = root, label = label }
	function self.set(_: any, fraction: number, urgency: string, text: string)
		local lit = Timer.litDots(fraction, n)
		local colorName = URGENCY_COLOR[urgency] or "secondary"
		local square = urgency == "urgent"
		for i, d in dots do
			-- dots run clockwise from 12; time drains from the end
			local on = i <= lit
			Theme.paint(d, "BackgroundColor3", if on then colorName else "surfaceSunken")
			corners[i].CornerRadius = UDim.new(0, if square then 1 else dotSize // 2)
		end
		label.Text = text
	end
	function self.setVisible(_: any, v: boolean)
		root.Visible = v
	end
	function self.destroy(_: any)
		root:Destroy()
	end
	if opts.parent then
		root.Parent = opts.parent
	end
	return self
end

return ProgressRing
