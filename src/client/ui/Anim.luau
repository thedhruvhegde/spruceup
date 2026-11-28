--!strict
--[[
	ui/Anim — TweenService wrapper that honours the reduced-motion setting.

	Anim.tween(inst, speed, props, style?) -> Tween?
	  speed: "fast" | "normal" | "slow" | "fade" (data/ui.json motion)
	  With reduced motion, movement/scale tweens apply instantly; "fade"
	  tweens stay short (opacity isn't motion).
	Anim.pop(inst)  tiny press bounce via a UIScale child (skipped when reduced)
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

return Anim
