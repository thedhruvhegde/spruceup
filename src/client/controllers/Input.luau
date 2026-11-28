--!strict
--[[
	Input controller — one place that turns mouse, touch, keyboard and gamepad
	input into build intents. Build (and ViewCamera through Build) listen to its signals.

	Touch goes through the pure recogniser Shared/Input/Gestures (tunables in data/input.json).
	Keyboard and gamepad buttons go through ContextActionService, and every handler PASSES
	(never sinks) while a TextBox has focus (chat, UI fields), while a GuiObject is selected for
	gamepad UI navigation, or while Input:setContext() says the build context is not active.

	Signals (Shared/Signal):
	  Input.Gesture(g)                            every recognised gesture (Gestures.Gesture, screen px);
	                                              the left mouse button is fed through a second recogniser
	                                              (Shift at press = lasso), right-drag arrives as
	                                              { type = "look", delta }.
	  Input.PointerMoved(screen: Vector2, dragging: boolean)
	  Input.PointerDown(screen: Vector2)
	  Input.PointerUp(screen: Vector2, wasDrag: boolean)
	  Input.PointerCancel()                       a one-finger drag turned into a two-finger gesture
	  Input.Tap(screen: Vector2)                  short press without drag
	  Input.Nudge(dx: number, dy: number)         gamepad left stick / d-pad, screen-relative steps, repeats
	  Input.Zoom(delta: number)                   mouse wheel / gamepad, + = closer (pinch is a Gesture)
	  Input.Look(dx: number, dy: number)          right stick per frame (pixels-equivalent)
	  Input.CameraMode(i: number)                 keys 1..6
	  Input.Action(name: string)                  "confirm" | "cancel" | "rotate" | "rotate_ccw" | "rotate_cw"
	                                              | "radial" | "undo" | "redo" | "delete" | "copy" | "paste"
	                                              | "duplicate" | "snap_toggle" | "fine_toggle" | "focus"
	                                              | "select_all" | "add_toggle" | "camera_next"
	                                              | "view_left" | "view_right"
	                                              | "nudge_up" | "nudge_down" | "nudge_left" | "nudge_right"
	  Input.lastDevice -> "mouse" | "touch" | "gamepad"
	  Input:setEnabled(boolean)   Input:setContext(fn() -> boolean)   Input:setStickMode("nudge" | "move")
	  Input:getMoveVector() -> Vector2           WASD / left stick in walk mode (x = strafe, y = forward)
	  Input:isShift() / :isCtrl() / :isAlt()     Input:touchCount() -> live fingers (palm-rejected excluded)
	  Input:setOneFingerKind("drag" | "lasso")   Input:setKindResolver(fn(Vector2) -> kind?)
	  Input:rotateView(dir)                      UI fallback: fires view_left / view_right

	Keyboard: R / E rotate cw, Q rotate ccw, Ctrl+Z / Ctrl+Y (Ctrl+Shift+Z) undo/redo, Ctrl+C / Ctrl+V,
	  Ctrl+D duplicate, Ctrl+A select all, Del / Backspace delete, G snap, T fine mode, F focus,
	  Enter confirm, Esc cancel, Shift+1..6 camera modes, V next camera mode (plain 1..9 = inventory hotbar), arrows nudge (fine nudge in fine mode),
	  WASD walk (walk mode only), Shift+drag lasso multi-select.
	Gamepad: A confirm/select, B cancel, X rotate, Y radial, R1 view right, L1 tap = view left,
	  L1 held = chord (L1+X copy, L1+Y paste, L1+A duplicate, L1+B delete, L1+R1 select all),
	  L2 undo, R2 redo, D-pad nudge, left stick cursor (walk: move), right stick orbit/look,
	  R3 next camera mode, L3 snap toggle, Select fine mode, Start toggles add-to-selection.
]]

local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Config = require(Shared:WaitForChild("Config")) :: any
local Gestures = require(Shared:WaitForChild("Input"):WaitForChild("Gestures")) :: any

local Input = { Priority = 10 }
Input.Gesture = Signal.new()
Input.PointerMoved = Signal.new()
Input.PointerDown = Signal.new()
Input.PointerUp = Signal.new()
Input.PointerCancel = Signal.new()
Input.Tap = Signal.new()
Input.Nudge = Signal.new()
Input.Zoom = Signal.new()
Input.Look = Signal.new()
Input.CameraMode = Signal.new()
Input.Action = Signal.new()
Input.lastDevice = if UserInputService.TouchEnabled and not UserInputService.MouseEnabled
	then "touch"
	else "mouse"

local enabled = true
local context: () -> boolean = function()
	return false
end
local stickMode = "nudge"

local cfg: any = {}
local touchG: any = nil
local mouseG: any = nil
local mouseDown = false
local rightDown: Vector2? = nil
local mousePos = Vector2.zero

local stick = Vector2.zero
local rstick = Vector2.zero
local nudgeTimer = 0
local nudgeHeld = false
local walkKeys: { [Enum.KeyCode]: boolean } = {}
local l1Held = false
local l1Chord = false

local BIND_KEYS = "SpruceUpBuildKeys"
local BIND_PAD = "SpruceUpBuildPad"
local BIND_WALK = "SpruceUpWalk"
local PRIORITY = Enum.ContextActionPriority.High.Value

local function now(): number
	return os.clock()
end

local function v2(p: any): Vector2
	return Vector2.new(p.x, p.y)
end

local function pos2(input: InputObject): Vector2
	return Vector2.new(input.Position.X, input.Position.Y)
end

local function isGamepad(t: Enum.UserInputType): boolean
	return t == Enum.UserInputType.Gamepad1
		or t == Enum.UserInputType.Gamepad2
		or t == Enum.UserInputType.Gamepad3
		or t == Enum.UserInputType.Gamepad4
end

local function down(k: Enum.KeyCode): boolean
	return UserInputService:IsKeyDown(k)
end

function Input:isShift(): boolean
	return down(Enum.KeyCode.LeftShift) or down(Enum.KeyCode.RightShift)
end

function Input:isCtrl(): boolean
	return down(Enum.KeyCode.LeftControl) or down(Enum.KeyCode.RightControl) or down(Enum.KeyCode.LeftMeta)
end

function Input:isAlt(): boolean
	return down(Enum.KeyCode.LeftAlt) or down(Enum.KeyCode.RightAlt)
end

-- Keyboard/gamepad shortcuts only while building and never while typing or navigating UI.
local function shortcutsAllowed(isPad: boolean): boolean
	if not enabled or UserInputService:GetFocusedTextBox() ~= nil then
		return false
	end
	if isPad and GuiService.SelectedObject ~= nil then
		return false
	end
	local ok, active = pcall(context)
	return ok and active == true
end

function Input:setEnabled(on: boolean)
	enabled = on
	mouseDown, rightDown = false, nil
	if touchG then
		touchG:cancel(now())
	end
	if mouseG then
		mouseG:cancel(now())
	end
end

function Input:setContext(fn: () -> boolean)
	context = fn
end

function Input:setStickMode(m: string)
	stickMode = if m == "move" then "move" else "nudge"
	if stickMode == "move" then
		ContextActionService:BindActionAtPriority(BIND_WALK, function(_n, state, input)
			if not shortcutsAllowed(false) or Input:isCtrl() then
				walkKeys[input.KeyCode] = false
				return Enum.ContextActionResult.Pass
			end
			walkKeys[input.KeyCode] = state == Enum.UserInputState.Begin
			return Enum.ContextActionResult.Sink
		end, false, PRIORITY, Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D)
	else
		pcall(ContextActionService.UnbindAction, ContextActionService, BIND_WALK)
		table.clear(walkKeys)
	end
end

function Input:getMoveVector(): Vector2
	local x, y = 0, 0
	if walkKeys[Enum.KeyCode.D] then
		x += 1
	end
	if walkKeys[Enum.KeyCode.A] then
		x -= 1
	end
	if walkKeys[Enum.KeyCode.W] then
		y += 1
	end
	if walkKeys[Enum.KeyCode.S] then
		y -= 1
	end
	if stickMode == "move" and stick.Magnitude > (cfg.stickDeadzone or 0.4) * 0.5 then
		x += stick.X
		y += stick.Y
	end
	local v = Vector2.new(x, y)
	return if v.Magnitude > 1 then v.Unit else v
end

function Input:touchCount(): number
	return if touchG then touchG:activeCount() else 0
end

function Input:setOneFingerKind(kind: string)
	if touchG then
		touchG:setOneFingerKind(kind)
	end
end

function Input:setKindResolver(fn: ((Vector2) -> string?)?)
	local wrapped = if fn
		then function(p: any): string?
			return (fn :: (Vector2) -> string?)(v2(p))
		end
		else nil
	if touchG then
		touchG:setKindResolver(wrapped)
	end
end

function Input:rotateView(dir: number)
	Input.Action:fire(if dir < 0 then "view_left" else "view_right")
end

-- ------------------------------------------------------------ gesture fan-out

local function dispatch(list: { any })
	for _, g in list do
		Input.Gesture:fire(g)
		-- legacy pointer signals for one-finger gestures
		if g.type == "tap" then
			local p = v2(g.pos)
			Input.PointerMoved:fire(p, false)
			Input.PointerUp:fire(p, false)
			Input.Tap:fire(p)
		elseif g.type == "drag" then
			local p = v2(g.pos)
			if g.phase == "begin" then
				Input.PointerMoved:fire(p, true)
			elseif g.phase == "change" then
				Input.PointerMoved:fire(p, true)
			elseif g.phase == "end" then
				Input.PointerUp:fire(p, true)
			elseif g.phase == "cancel" then
				Input.PointerCancel:fire()
			end
		elseif g.type == "lasso" and g.phase == "cancel" then
			Input.PointerCancel:fire()
		end
	end
end

local function feedTouch(input: InputObject, phase: string)
	if touchG == nil then
		return
	end
	local radius: number? = nil
	local ok, r = pcall(function()
		return (input :: any).Radius
	end)
	if ok and typeof(r) == "Vector2" then
		radius = math.max((r :: Vector2).X, (r :: Vector2).Y)
	end
	dispatch(touchG:feed({
		id = input,
		phase = phase,
		pos = { x = input.Position.X, y = input.Position.Y },
		t = now(),
		radius = radius,
	}))
end

local function feedMouse(phase: string, p: Vector2)
	if mouseG == nil then
		return
	end
	dispatch(mouseG:feed({ id = "mouse", phase = phase, pos = { x = p.X, y = p.Y }, t = now() }))
end

-- ------------------------------------------------------------ CAS shortcuts

local KEY_ACTIONS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.R] = "rotate",
	[Enum.KeyCode.E] = "rotate_cw",
	[Enum.KeyCode.Q] = "rotate_ccw",
	[Enum.KeyCode.Escape] = "cancel",
	[Enum.KeyCode.Return] = "confirm",
	[Enum.KeyCode.Delete] = "delete",
	[Enum.KeyCode.Backspace] = "delete",
	[Enum.KeyCode.G] = "snap_toggle",
	[Enum.KeyCode.T] = "fine_toggle",
	[Enum.KeyCode.F] = "focus",
	[Enum.KeyCode.V] = "camera_next", -- Ctrl+V stays paste (CTRL_ACTIONS is checked first)
	[Enum.KeyCode.Up] = "nudge_up",
	[Enum.KeyCode.Down] = "nudge_down",
	[Enum.KeyCode.Left] = "nudge_left",
	[Enum.KeyCode.Right] = "nudge_right",
}

local CTRL_ACTIONS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.Z] = "undo",
	[Enum.KeyCode.Y] = "redo",
	[Enum.KeyCode.C] = "copy",
	[Enum.KeyCode.V] = "paste",
	[Enum.KeyCode.D] = "duplicate",
	[Enum.KeyCode.A] = "select_all",
}

local MODE_KEYS: { [Enum.KeyCode]: number } = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
	[Enum.KeyCode.Six] = 6,
}

local PAD_ACTIONS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.ButtonA] = "confirm",
	[Enum.KeyCode.ButtonB] = "cancel",
	[Enum.KeyCode.ButtonX] = "rotate",
	[Enum.KeyCode.ButtonY] = "radial",
	[Enum.KeyCode.ButtonR1] = "view_right",
	[Enum.KeyCode.ButtonL2] = "undo",
	[Enum.KeyCode.ButtonR2] = "redo",
	[Enum.KeyCode.ButtonR3] = "camera_next",
	[Enum.KeyCode.ButtonL3] = "snap_toggle",
	[Enum.KeyCode.ButtonSelect] = "fine_toggle",
	[Enum.KeyCode.ButtonStart] = "add_toggle",
}

local PAD_CHORDS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.ButtonX] = "copy",
	[Enum.KeyCode.ButtonY] = "paste",
	[Enum.KeyCode.ButtonA] = "duplicate",
	[Enum.KeyCode.ButtonB] = "delete",
	[Enum.KeyCode.ButtonR1] = "select_all",
}

local DPAD: { [Enum.KeyCode]: Vector2 } = {
	[Enum.KeyCode.DPadUp] = Vector2.new(0, 1),
	[Enum.KeyCode.DPadDown] = Vector2.new(0, -1),
	[Enum.KeyCode.DPadLeft] = Vector2.new(-1, 0),
	[Enum.KeyCode.DPadRight] = Vector2.new(1, 0),
}

local function onKey(_name: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin or not shortcutsAllowed(false) then
		return Enum.ContextActionResult.Pass
	end
	local k = input.KeyCode
	if Input:isCtrl() then
		if k == Enum.KeyCode.Z and Input:isShift() then
			Input.Action:fire("redo")
			return Enum.ContextActionResult.Sink
		end
		local a = CTRL_ACTIONS[k]
		if a then
			Input.Action:fire(a)
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end
	-- Plain 1..9 belong to the inventory hotbar; camera modes are Shift+1..6.
	if MODE_KEYS[k] and Input:isShift() then
		Input.CameraMode:fire(MODE_KEYS[k])
		return Enum.ContextActionResult.Sink
	end
	local a = KEY_ACTIONS[k]
	if a then
		if string.sub(a, 1, 6) == "nudge_" and stickMode == "move" then
			return Enum.ContextActionResult.Pass
		end
		Input.Action:fire(a)
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function onPad(_name: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	local k = input.KeyCode
	if k == Enum.KeyCode.ButtonL1 then
		-- chord modifier; a tap without a chord rotates the view left
		if state == Enum.UserInputState.Begin then
			l1Held, l1Chord = true, false
		elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
			local fire = l1Held and not l1Chord and state == Enum.UserInputState.End
			l1Held = false
			if fire and shortcutsAllowed(true) then
				Input.Action:fire("view_left")
			end
		end
		return if shortcutsAllowed(true) then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
	end
	if state ~= Enum.UserInputState.Begin or not shortcutsAllowed(true) then
		return Enum.ContextActionResult.Pass
	end
	Input.lastDevice = "gamepad"
	local d = DPAD[k]
	if d then
		Input.Nudge:fire(d.X, d.Y)
		return Enum.ContextActionResult.Sink
	end
	if l1Held and PAD_CHORDS[k] then
		l1Chord = true
		Input.Action:fire(PAD_CHORDS[k])
		return Enum.ContextActionResult.Sink
	end
	local a = PAD_ACTIONS[k]
	if a then
		Input.Action:fire(a)
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function bindShortcuts()
	local keys: { Enum.KeyCode } = {}
	for k in KEY_ACTIONS do
		table.insert(keys, k)
	end
	for k in CTRL_ACTIONS do
		if table.find(keys, k) == nil then
			table.insert(keys, k)
		end
	end
	for k in MODE_KEYS do
		table.insert(keys, k)
	end
	ContextActionService:BindActionAtPriority(BIND_KEYS, onKey, false, PRIORITY, table.unpack(keys))
	local pads: { Enum.KeyCode } = { Enum.KeyCode.ButtonL1 }
	for k in PAD_ACTIONS do
		table.insert(pads, k)
	end
	for k in DPAD do
		table.insert(pads, k)
	end
	ContextActionService:BindActionAtPriority(BIND_PAD, onPad, false, PRIORITY, table.unpack(pads))
end

-- ------------------------------------------------------------ lifecycle

function Input:Init(_registry: any)
	local ok, data = pcall(Config.get, "input")
	local all = if ok and type(data) == "table" then data else {}
	cfg = all.gamepad or {}
	touchG = Gestures.new(all.gestures)
	-- a mouse click may be slow, and Shift+click (not a long hold) adds to the selection
	local mouseCfg = table.clone(all.gestures or {})
	mouseCfg.tapMaxTime = 1
	mouseCfg.longPressTime = 1e9
	mouseCfg.twoFingerWindow = 0
	mouseG = Gestures.new(mouseCfg)
	mouseG:setKindResolver(function(_p: any): string?
		return if Input:isShift() then "lasso" else "drag"
	end)
end

function Input:Start()
	bindShortcuts()

	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if not enabled then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch then
			if processed then
				return -- a palette / button tap never reaches the room
			end
			Input.lastDevice = "touch"
			if touchG:activeCount() == 0 then
				Input.PointerDown:fire(pos2(input))
			end
			feedTouch(input, "began")
		elseif t == Enum.UserInputType.MouseButton1 and not processed then
			Input.lastDevice = "mouse"
			mouseDown = true
			Input.PointerDown:fire(pos2(input))
			feedMouse("began", pos2(input))
		elseif t == Enum.UserInputType.MouseButton2 and not processed then
			Input.lastDevice = "mouse"
			rightDown = pos2(input)
		elseif isGamepad(t) then
			Input.lastDevice = "gamepad"
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject, processed: boolean)
		if not enabled then
			return
		end
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseMovement then
			local p = pos2(input)
			local delta = p - mousePos
			mousePos = p
			if rightDown then
				Input.Gesture:fire({
					type = "look",
					phase = "change",
					pos = { x = p.X, y = p.Y },
					delta = { x = delta.X, y = delta.Y },
					t = now(),
				})
			end
			if mouseDown then
				feedMouse("moved", p)
			elseif not processed then
				-- hover: the ghost follows the mouse
				Input.PointerMoved:fire(p, false)
			end
		elseif t == Enum.UserInputType.Touch then
			feedTouch(input, "moved")
		elseif t == Enum.UserInputType.MouseWheel and not processed then
			Input.Zoom:fire(input.Position.Z)
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick1 then
			Input.lastDevice = "gamepad"
			stick = Vector2.new(input.Position.X, input.Position.Y)
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick2 then
			Input.lastDevice = "gamepad"
			rstick = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject, _processed: boolean)
		local t = input.UserInputType
		if t == Enum.UserInputType.Touch then
			feedTouch(input, if enabled then "ended" else "cancelled")
		elseif t == Enum.UserInputType.MouseButton1 and mouseDown then
			mouseDown = false
			feedMouse(if enabled then "ended" else "cancelled", pos2(input))
		elseif t == Enum.UserInputType.MouseButton2 then
			rightDown = nil
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick1 then
			stick = Vector2.zero
		elseif isGamepad(t) and input.KeyCode == Enum.KeyCode.Thumbstick2 then
			rstick = Vector2.zero
		end
	end)

	RunService.Heartbeat:Connect(function(dt: number)
		local t = now()
		if touchG then
			dispatch(touchG:update(t))
		end
		if mouseG then
			dispatch(mouseG:update(t))
		end
		if not enabled then
			return
		end
		local dz = cfg.stickDeadzone or 0.4
		-- right stick: camera orbit / look
		if rstick.Magnitude >= dz * 0.5 then
			Input.Look:fire(rstick.X * dt, rstick.Y * dt)
		end
		if stickMode == "move" then
			return
		end
		local s = Vector2.new(
			if math.abs(stick.X) >= dz then math.sign(stick.X) else 0,
			if math.abs(stick.Y) >= dz then math.sign(stick.Y) else 0
		)
		if s == Vector2.zero then
			nudgeHeld = false
			nudgeTimer = 0
			return
		end
		if not nudgeHeld then
			nudgeHeld = true
			nudgeTimer = cfg.nudgeFirstDelay or 0.25
			Input.Nudge:fire(s.X, s.Y)
			return
		end
		nudgeTimer -= dt
		if nudgeTimer <= 0 then
			nudgeTimer = cfg.nudgeRepeat or 1 / 12
			Input.Nudge:fire(s.X, s.Y)
		end
	end)
end

return Input
