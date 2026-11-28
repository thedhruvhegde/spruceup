--!strict
--[[
	Input controller — one place that turns mouse, touch, keyboard and gamepad
	input into build intents. Build (and anyone else) listens to its signals.

	Signals (Shared/Signal):
	  Input.PointerMoved(screen: Vector2, dragging: boolean)
	  Input.PointerDown(screen: Vector2)
	  Input.PointerUp(screen: Vector2, wasDrag: boolean)
	  Input.Tap(screen: Vector2)                  short press without drag
	  Input.Nudge(dx: number, dy: number)        gamepad stick / d-pad, screen-relative steps, repeats while held
	  Input.Zoom(delta: number)                  mouse wheel / pinch, + = closer
	  Input.Action(name: string)                 "confirm" | "cancel" | "rotate" | "radial" | "undo" | "redo"
	                                             | "delete" | "view_left" | "view_right"
	Input.lastDevice -> "mouse" | "touch" | "gamepad"
	Input:setEnabled(boolean)

	Input already consumed by UI (gameProcessed) is ignored, so palette taps
	never place items.
]]

local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Signal")) :: any

local Input = { Priority = 10 }
Input.PointerMoved = Signal.new()
Input.PointerDown = Signal.new()
Input.PointerUp = Signal.new()
Input.Tap = Signal.new()
Input.Nudge = Signal.new()
Input.Zoom = Signal.new()
Input.Action = Signal.new()
Input.lastDevice = if UserInputService.TouchEnabled and not UserInputService.MouseEnabled
	then "touch"
	else "mouse"

local enabled = true
local DRAG_PX = 12
local STICK_DEADZONE = 0.4
local NUDGE_FIRST_DELAY = 0.25
local NUDGE_REPEAT = 1 / 12

local downAt: Vector2? = nil
local dragging = false
local activeTouch: InputObject? = nil
local stick = Vector2.zero
local nudgeTimer = 0
local nudgeHeld = false
local pinchDist: number? = nil
local touches: { [InputObject]: Vector2 } = {}

local KEY_ACTIONS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.R] = "rotate",
	[Enum.KeyCode.Escape] = "cancel",
	[Enum.KeyCode.Delete] = "delete",
	[Enum.KeyCode.Backspace] = "delete",
	[Enum.KeyCode.Q] = "view_left",
	[Enum.KeyCode.E] = "view_right",
	[Enum.KeyCode.ButtonA] = "confirm",
	[Enum.KeyCode.ButtonB] = "cancel",
	[Enum.KeyCode.ButtonX] = "rotate",
	[Enum.KeyCode.ButtonY] = "radial",
	[Enum.KeyCode.ButtonL1] = "view_left",
	[Enum.KeyCode.ButtonR1] = "view_right",
	[Enum.KeyCode.ButtonL2] = "undo",
	[Enum.KeyCode.ButtonR2] = "redo",
}

local DPAD: { [Enum.KeyCode]: Vector2 } = {
	[Enum.KeyCode.DPadUp] = Vector2.new(0, 1),
	[Enum.KeyCode.DPadDown] = Vector2.new(0, -1),
	[Enum.KeyCode.DPadLeft] = Vector2.new(-1, 0),
	[Enum.KeyCode.DPadRight] = Vector2.new(1, 0),
}

local function pos2(input: InputObject): Vector2
	return Vector2.new(input.Position.X, input.Position.Y)
end

local function isGamepad(t: Enum.UserInputType): boolean
	return t == Enum.UserInputType.Gamepad1
		or t == Enum.UserInputType.Gamepad2
		or t == Enum.UserInputType.Gamepad3
		or t == Enum.UserInputType.Gamepad4
end

local function ctrlDown(): boolean
	return UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
		or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
		or UserInputService:IsKeyDown(Enum.KeyCode.LeftMeta)
end

local function stepStick(v: Vector2): Vector2
	local x = if math.abs(v.X) >= STICK_DEADZONE then math.sign(v.X) else 0
	local y = if math.abs(v.Y) >= STICK_DEADZONE then math.sign(v.Y) else 0
	return Vector2.new(x, y)
end

function Input:setEnabled(on: boolean)
	enabled = on
	downAt, dragging, activeTouch = nil, false, nil
end

function Input:Init(_registry: any) end

function Input:Start()
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not enabled then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch then
			touches[input] = pos2(input)
		end
		if processed then
			return
		end
		if t == Enum.UserInputType.MouseButton1 or (t == Enum.UserInputType.Touch and activeTouch == nil) then
			Input.lastDevice = if t == Enum.UserInputType.Touch then "touch" else "mouse"
			if t == Enum.UserInputType.Touch then
				activeTouch = input
			end
			downAt = pos2(input)
			dragging = false
			Input.PointerDown:fire(downAt)
		elseif t == Enum.UserInputType.Keyboard then
			if ctrlDown() and input.KeyCode == Enum.KeyCode.Z then
				Input.Action:fire("undo")
			elseif ctrlDown() and input.KeyCode == Enum.KeyCode.Y then
				Input.Action:fire("redo")
			elseif KEY_ACTIONS[input.KeyCode] then
				Input.Action:fire(KEY_ACTIONS[input.KeyCode])
			end
		elseif isGamepad(t) then
			Input.lastDevice = "gamepad"
			local d = DPAD[input.KeyCode]
			if d then
				Input.Nudge:fire(d.X, d.Y)
			elseif KEY_ACTIONS[input.KeyCode] then
				Input.Action:fire(KEY_ACTIONS[input.KeyCode])
			end
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject, processed: boolean)
		if not enabled then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseMovement then
			local p = pos2(input)
			if downAt and (p - downAt).Magnitude > DRAG_PX then
				dragging = true
			end
			if not processed or downAt then
				Input.PointerMoved:fire(p, dragging)
			end
		elseif t == Enum.UserInputType.Touch then
			touches[input] = pos2(input)
			local count, a, b = 0, nil :: Vector2?, nil :: Vector2?
			for _, v in touches do
				count += 1
				if a == nil then
					a = v
				else
					b = v
				end
			end
			if count >= 2 and a and b then
				local d = (a - b).Magnitude
				if pinchDist then
					Input.Zoom:fire((d - pinchDist) / 40)
				end
				pinchDist = d
				return
			end
			if input == activeTouch then
				local p = pos2(input)
				if downAt and (p - downAt).Magnitude > DRAG_PX then
					dragging = true
				end
				Input.PointerMoved:fire(p, dragging)
			end
		elseif t == Enum.UserInputType.MouseWheel and not processed then
			Input.Zoom:fire(input.Position.Z)
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick1 then
			Input.lastDevice = "gamepad"
			stick = Vector2.new(input.Position.X, input.Position.Y)
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick2 then
			Input.Zoom:fire(input.Position.Y * 0.2)
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject, _processed: boolean)
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch then
			touches[input] = nil
			pinchDist = nil
		end
		if not enabled then
			return
		end
		if
			(t == Enum.UserInputType.MouseButton1 and downAt ~= nil)
			or (t == Enum.UserInputType.Touch and input == activeTouch)
		then
			local p = pos2(input)
			local wasDrag = dragging
			downAt, dragging, activeTouch = nil, false, nil
			Input.PointerUp:fire(p, wasDrag)
			if not wasDrag then
				Input.Tap:fire(p)
			end
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick1 then
			stick = Vector2.zero
		end
	end)

	RunService.Heartbeat:Connect(function(dt: number)
		if not enabled then
			return
		end
		local s = stepStick(stick)
		if s == Vector2.zero then
			nudgeHeld = false
			nudgeTimer = 0
			return
		end
		if not nudgeHeld then
			nudgeHeld = true
			nudgeTimer = NUDGE_FIRST_DELAY
			Input.Nudge:fire(s.X, s.Y)
			return
		end
		nudgeTimer -= dt
		if nudgeTimer <= 0 then
			nudgeTimer = NUDGE_REPEAT
			Input.Nudge:fire(s.X, s.Y)
		end
	end)
end

return Input
