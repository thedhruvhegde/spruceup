--!strict
--[[
	ui/Anim — TweenService wrapper that honours the reduced-motion setting.

	Anim.tween(inst, speed, props, style?) -> Tween?
	  speed: "fast" | "normal" | "slow" | "fade" (data/ui.json motion)
	  With reduced motion, movement/scale tweens apply instantly; "fade"
	  tweens stay short (opacity isn't motion).
	Anim.pop(inst)  tiny press bounce via a UIScale child (skipped when reduced)
	Anim.press(inst, down)  hold-down squish
	Anim.open(inst)  scale 0.92 -> 1 with a Back ease (+ fade for CanvasGroups)
	Anim.close(inst, onDone?)  reverse of open, then hides (or calls onDone)
	Anim.flip(inst, onMidpoint?)  card flip: squash X to 0, swap face, grow back
	Anim.bindPress(button)  wires press/pop to a GuiButton's input events
	Reduced motion: open/close/flip become instant (fades stay short).
]]
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Motion =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Motion")) :: any
local Theme = require(script.Parent:WaitForChild("Theme")) :: any

local Anim = {}

function Anim.duration(speed: string): number
	return Motion.duration(Theme.tokens.motion, speed, Theme.reducedMotion())
end

function Anim.tween(inst: Instance, speed: string, props: { [string]: any }, style: Enum.EasingStyle?): Tween?
	local d = Anim.duration(speed)
	if d <= 0 then
		for k, v in props do
			(inst :: any)[k] = v
		end
		return nil
	end
	local info = TweenInfo.new(d, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local tw = TweenService:Create(inst, info, props)
	tw:Play()
	return tw
end

local function scaleOf(inst: Instance): UIScale
	local s = inst:FindFirstChildOfClass("UIScale")
	if not s then
		s = Instance.new("UIScale")
		s.Parent = inst
	end
	return s :: UIScale
end

function Anim.pop(inst: Instance)
	if Theme.reducedMotion() then
		return
	end
	local s = scaleOf(inst)
	s.Scale = 0.94
	Anim.tween(s, "fast", { Scale = 1 }, Enum.EasingStyle.Back)
end

function Anim.press(inst: Instance, down: boolean)
	if Theme.reducedMotion() then
		return
	end
	Anim.tween(scaleOf(inst), "fast", { Scale = if down then 0.95 else 1 })
end

local token = 0
local function stamp(inst: Instance): number
	token += 1
	inst:SetAttribute("SpruceAnim", token)
	return token
end

function Anim.open(inst: GuiObject)
	stamp(inst)
	inst.Visible = true
	local s = scaleOf(inst)
	if inst:IsA("CanvasGroup") then
		(inst :: CanvasGroup).GroupTransparency = 1
		Anim.tween(inst, "fade", { GroupTransparency = 0 })
	end
	if Theme.reducedMotion() then
		s.Scale = 1
		return
	end
	s.Scale = 0.92
	Anim.tween(s, "normal", { Scale = 1 }, Enum.EasingStyle.Back)
end

function Anim.close(inst: GuiObject, onDone: (() -> ())?)
	local function finish()
		if onDone then
			onDone()
		else
			inst.Visible = false
		end
	end
	if Theme.reducedMotion() or not inst.Visible then
		finish()
		return
	end
	local mine = stamp(inst)
	local s = scaleOf(inst)
	Anim.tween(s, "fast", { Scale = 0.94 })
	if inst:IsA("CanvasGroup") then
		Anim.tween(inst, "fast", { GroupTransparency = 1 })
	end
	task.delay(Anim.duration("fast"), function()
		if inst:GetAttribute("SpruceAnim") ~= mine then
			return -- reopened meanwhile
		end
		s.Scale = 1
		if inst:IsA("CanvasGroup") then
			(inst :: CanvasGroup).GroupTransparency = 0
		end
		finish()
	end)
end

function Anim.flip(inst: GuiObject, onMidpoint: (() -> ())?)
	local s = scaleOf(inst)
	if Theme.reducedMotion() then
		if onMidpoint then
			onMidpoint()
		end
		return
	end
	-- UIScale is uniform, so fake the flip with a width squash on Size.
	local size = inst.Size
	local half = Anim.duration("normal") / 2
	local info = TweenInfo.new(half, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	local squash = TweenService:Create(inst, info, {
		Size = UDim2.new(0, 0, size.Y.Scale, size.Y.Offset),
	})
	squash.Completed:Once(function()
		if onMidpoint then
			onMidpoint()
		end
		local grow = TweenService:Create(
			inst,
			TweenInfo.new(half, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = size }
		)
		grow:Play()
	end)
	squash:Play()
	s.Scale = 1
end

function Anim.bindPress(btn: GuiButton)
	btn.MouseButton1Down:Connect(function()
		Anim.press(btn, true)
	end)
	btn.MouseButton1Up:Connect(function()
		Anim.press(btn, false)
	end)
	btn.MouseLeave:Connect(function()
		Anim.press(btn, false)
	end)
	btn.SelectionGained:Connect(function()
		Anim.press(btn, false)
	end)
	btn.Activated:Connect(function()
		Anim.pop(btn)
	end)
end

return Anim
