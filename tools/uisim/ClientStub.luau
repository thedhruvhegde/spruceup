--!strict
--[[
	tools/uisim/ClientStub.luau — runs the REAL Spruce Up client (src/client) under Lune.

	It extends the Hardening agent's server stub (tests/stubs/Roblox.luau: Rojo tree,
	require(instance), reflection-checked properties, virtual clock) with what a LocalScript sees:

	  local ClientStub = require("./ClientStub")
	  local cs = ClientStub.new({ device = "phone_landscape", textScale = 1.0, fixture = "twist" })
	  cs:boot()                         -- runs StarterPlayerScripts LocalScripts (init.client.luau)
	  cs:push("PhaseChanged", payload)  -- server -> client event (wire-copied)
	  cs:advance(1)                     -- virtual seconds; Heartbeat, RenderStepped, render steps
	  local L = cs:layout()             -- Layout.run over PlayerGui (tools/uisim/Layout.luau)
	  cs:controller("Palette")          -- the live controller module table
	  cs.sent                           -- every client -> server call { name, payload, t }

	Faked for the client
	  * Players.LocalPlayer (+ PlayerGui, PlayerScripts, Backpack, Character, GetMouse)
	  * StarterGui (SetCore*/GetCore*), GuiService (GetGuiInset, SelectedObject, safe insets),
	    UserInputService (TouchEnabled / GamepadEnabled / KeyboardEnabled / MouseEnabled per
	    device, input events, IsKeyDown, GetFocusedTextBox ...), ContextActionService,
	    HapticService, SoundService, UserSettings()
	  * TweenService: end values are applied immediately (Completed fires next frame);
	    reversing or infinitely repeating tweens keep their start values
	  * RunService: IsClient, RenderStepped / PreRender, BindToRenderStep
	  * workspace.CurrentCamera with ViewportSize, a pinhole WorldToViewportPoint and
	    ViewportPointToRay
	  * TextService:GetTextSize / GetTextBoundsAsync from the simulator's font metrics
	  * GuiObject events (Activated, MouseButton1Click, InputBegan ...), ViewportFrame, TextBox
	  * AbsolutePosition / AbsoluteSize / AbsoluteContentSize / AbsoluteWindowSize /
	    AbsoluteCanvasSize / TextBounds / TextFits are computed by the layout engine on demand;
	    GetPropertyChangedSignal("AbsoluteSize") fires after each layout pass
	  * Loopback remotes: ReplicatedStorage.Remotes is built from Shared/Remotes/Definitions;
	    FireServer / InvokeServer go to scripted handlers that answer from fixtures recorded
	    from the real server (tools/uisim/fixtures/*.json, see capture_fixtures.luau)
	  * every Instance.new records the Luau file:line that created it (node.site in the lint)
]]
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")
local Roblox = require("../../tests/stubs/Roblox")
local Layout = require("./Layout")
local Text = require("./Text")

local REnum = roblox.Enum
local Vector2 = roblox.Vector2
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame

local ClientStub = {}
ClientStub.__index = ClientStub

-- ------------------------------------------------------------------ devices

-- Safe-area insets in px (device coordinates). Phones get a notch; Roblox's top bar reserves
-- 58 px below the device's top inset for CoreUISafeInsets layers.
ClientStub.DEVICES = {
	phone_small = {
		w = 360,
		h = 640,
		touch = true,
		safe = { l = 0, t = 24, r = 0, b = 0 },
		label = "360x640 Android phone",
	},
	phone_portrait = {
		w = 390,
		h = 844,
		touch = true,
		safe = { l = 0, t = 47, r = 0, b = 34 },
		label = "390x844 iPhone (notch)",
	},
	phone_landscape = {
		w = 844,
		h = 390,
		touch = true,
		safe = { l = 47, t = 0, r = 47, b = 21 },
		label = "844x390 iPhone landscape (notch)",
	},
	tablet = {
		w = 1024,
		h = 768,
		touch = true,
		safe = { l = 0, t = 24, r = 0, b = 20 },
		label = "1024x768 tablet",
	},
	laptop = {
		w = 1280,
		h = 720,
		touch = false,
		safe = { l = 0, t = 0, r = 0, b = 0 },
		label = "1280x720 desktop",
	},
	desktop = {
		w = 1920,
		h = 1080,
		touch = false,
		safe = { l = 0, t = 0, r = 0, b = 0 },
		label = "1920x1080 desktop",
	},
}
ClientStub.TOPBAR = 58

-- Events the server stub does not know about, by class (resolved through the class chain).
local CLIENT_EVENTS: { [string]: { string } } = {
	GuiObject = {
		"InputBegan",
		"InputChanged",
		"InputEnded",
		"MouseEnter",
		"MouseLeave",
		"MouseMoved",
		"MouseWheelForward",
		"MouseWheelBackward",
		"SelectionGained",
		"SelectionLost",
		"SelectionChanged",
		"TouchTap",
		"TouchPan",
		"TouchPinch",
		"TouchLongPress",
		"TouchSwipe",
		"TouchRotate",
	},
	GuiButton = {
		"Activated",
		"MouseButton1Click",
		"MouseButton1Down",
		"MouseButton1Up",
		"MouseButton2Click",
		"MouseButton2Down",
		"MouseButton2Up",
	},
	TextBox = { "FocusLost", "Focused", "ReturnPressedFromOnScreenKeyboard" },
	UserInputService = {
		"InputBegan",
		"InputChanged",
		"InputEnded",
		"TouchStarted",
		"TouchMoved",
		"TouchEnded",
		"TouchTap",
		"TouchTapInWorld",
		"TouchPinch",
		"TouchPan",
		"TouchSwipe",
		"TouchLongPress",
		"TouchRotate",
		"JumpRequest",
		"LastInputTypeChanged",
		"GamepadConnected",
		"GamepadDisconnected",
		"TextBoxFocused",
		"TextBoxFocusReleased",
		"WindowFocused",
		"WindowFocusReleased",
		"PointerAction",
	},
	GuiService = { "MenuOpened", "MenuClosed", "UiMessageChanged" },
	ContextActionService = { "LocalToolEquipped", "LocalToolUnequipped" },
	ProximityPromptService = {
		"PromptTriggered",
		"PromptShown",
		"PromptHidden",
		"PromptButtonHoldBegan",
		"PromptButtonHoldEnded",
		"PromptTriggerEnded",
	},
	ProximityPrompt = { "Triggered", "TriggerEnded", "PromptShown", "PromptHidden" },
	ClickDetector = { "MouseClick", "MouseHoverEnter", "MouseHoverLeave" },
	Sound = { "Ended", "Played", "Loaded", "Paused", "Resumed", "Stopped", "DidLoop" },
	TextChatService = { "MessageReceived", "SendingMessage" },
	Humanoid = { "Died", "StateChanged", "Running", "MoveToFinished" },
	Camera = {},
	AnimationTrack = { "Stopped", "Ended", "KeyframeReached", "DidLoop" },
	Animator = { "AnimationPlayed" },
}

local COMPUTED = {
	AbsoluteSize = true,
	AbsolutePosition = true,
	AbsoluteRotation = true,
	AbsoluteContentSize = true,
	AbsoluteWindowSize = true,
	AbsoluteCanvasSize = true,
	AbsoluteCellSize = true,
	AbsoluteCellCount = true,
	TextBounds = true,
	TextFits = true,
	ViewportSize = true,
}

-- ------------------------------------------------------------------ instance hooks

local hooked = false
local function installHooks(sample: any)
	if hooked then
		return
	end
	hooked = true
	local mt = getmetatable(sample)
	local baseIndex = mt.__index
	local baseNewIndex = mt.__newindex
	mt.__index = function(self: any, k: any): any
		local w = rawget(self, "__w")
		local cs = w and rawget(w, "__uisim")
		if cs and type(k) == "string" then
			if COMPUTED[k] then
				local v = cs:_computed(self, k)
				if v ~= nil then
					return v
				end
			end
			local info = rawget(self, "__info")
			if info then
				for _, cn in info.chain do
					local list = CLIENT_EVENTS[cn]
					if list and table.find(list, k) then
						local evs = rawget(self, "__events")
						local s = evs[k]
						if s == nil then
							s = w:_signal(rawget(self, "__class") .. "." .. k)
							evs[k] = s
						end
						return s
					end
				end
			end
			if k == "Destroy" or k == "ClearAllChildren" or k == "Remove" then
				cs.dirty = true
			elseif k == "Clone" then
				local base = baseIndex(self, k)
				return function(inst: any, ...: any): any
					local c = base(inst, ...)
					if c then
						cs:_stampTree(c, inst)
					end
					return c
				end
			end
		end
		return baseIndex(self, k)
	end
	mt.__newindex = function(self: any, k: any, v: any)
		local w = rawget(self, "__w")
		local cs = w and rawget(w, "__uisim")
		if cs then
			cs.dirty = true
			if k == "CanvasPosition" and v ~= nil then
				-- not read-only, but keep it a Vector2
				rawget(self, "__props")[k] = v
			end
		end
		return baseNewIndex(self, k, v)
	end
end

-- ------------------------------------------------------------------ construction

local ROOT = "."

local function loadFixture(name: string): any
	local path = ROOT .. "/tools/uisim/fixtures/" .. name .. ".json"
	local ok, src = pcall(fs.readFile, path)
	if not ok then
		error("ClientStub: no fixture " .. path .. " (run lune run tools/uisim/capture_fixtures)")
	end
	return serde.decode("json", src)
end
ClientStub.loadFixture = loadFixture

function ClientStub.new(opts: any?): any
	local o = opts or {}
	local dev = table.clone(ClientStub.DEVICES[o.device or "phone_landscape"] or o.deviceSpec)
	if o.w then
		dev.w, dev.h = o.w, o.h
	end
	dev.topbar = o.topbar or ClientStub.TOPBAR
	local self = setmetatable({}, ClientStub)
	self.dev = dev
	self.textScale = o.textScale or 1
	self.gamepad = o.gamepad == true
	self.fixtureName = o.fixture or "classic"
	self.fixture = loadFixture(self.fixtureName)
	self.sent = {}
	self.handlers = {}
	self.dirty = true
	self.sites = setmetatable({}, { __mode = "k" })
	self.renderSteps = {}
	self.lastLayout = nil
	self.latency = o.latency or 0.05
	self.errors = {}
	local w = Roblox.new({
		seed = o.seed or 1,
		root = ROOT,
		studio = false,
		signalBehavior = "Deferred",
		dataPatch = o.dataPatch,
	})
	self.w = w
	rawset(w, "__uisim", self)
	installHooks(w.game)
	self:_initEnv()
	self:_initServices()
	self:_initPlayer()
	self:_initRemotes()
	self:_installDefaultHandlers()
	return self
end

-- record where each Instance came from (first frames inside src/)
local function siteOf(): { string }
	local out = {}
	for lvl = 3, 40 do
		local src, line = debug.info(lvl, "sl")
		if src == nil then
			break
		end
		if string.find(src, "src/", 1, true) and line and line > 0 then
			local short = string.match(src, '(src/[^"%]]+)') or src
			short = string.gsub(short, "%.luau$", "") .. ".luau"
			if not string.find(short, "ui/Util.luau", 1, true) then
				table.insert(out, short .. ":" .. tostring(line))
				if #out >= 4 then
					break
				end
			end
		end
	end
	return out
end

-- Instance.new defaults that differ from Lune's reflection defaults (engine Instance.new values)
local ENGINE_DEFAULTS: { [string]: { [string]: any } } = {
	Frame = { Size = roblox.UDim2.fromOffset(100, 100) },
	CanvasGroup = { Size = roblox.UDim2.fromOffset(100, 100) },
	ImageLabel = { Size = roblox.UDim2.fromOffset(100, 100) },
	ImageButton = { Size = roblox.UDim2.fromOffset(100, 100) },
	ViewportFrame = { Size = roblox.UDim2.fromOffset(100, 100) },
	ScrollingFrame = { Size = roblox.UDim2.fromOffset(100, 100) },
	VideoFrame = { Size = roblox.UDim2.fromOffset(100, 100) },
	TextLabel = { Size = roblox.UDim2.fromOffset(200, 50), TextSize = 14 },
	TextButton = { Size = roblox.UDim2.fromOffset(200, 50), TextSize = 14 },
	TextBox = { Size = roblox.UDim2.fromOffset(200, 50), TextSize = 14 },
	UICorner = { CornerRadius = roblox.UDim.new(0, 8) },
	ScreenGui = { ZIndexBehavior = REnum.ZIndexBehavior.Sibling },
}

function ClientStub:_stampTree(inst: any, from: any?)
	local site = siteOf()
	local function stamp(i: any)
		if self.sites[i] == nil then
			self.sites[i] = site
		end
	end
	stamp(inst)
	for _, d in inst:GetDescendants() do
		stamp(d)
	end
	-- clones of templates keep the template's creation site as a second hint
	if from and self.sites[from] then
		self.sites[inst] = table.move(self.sites[from], 1, #self.sites[from], #site + 1, table.clone(site))
	end
end

function ClientStub:_initEnv()
	local w = self.w
	local cs = self
	w:_env(w.game) -- builds the shared environment table
	local shared = w._shared
	local baseNew = shared.Instance.new
	shared.Instance = {
		new = function(className: string, parent: any?): any
			local inst = baseNew(className)
			local d = ENGINE_DEFAULTS[className]
			if d then
				local props = rawget(inst, "__props")
				for k, v in d do
					props[k] = v
				end
			end
			cs.sites[inst] = siteOf()
			if parent ~= nil then
				inst.Parent = parent
			end
			return inst
		end,
		fromExisting = function(inst: any): any
			return inst:Clone()
		end,
	}
	local ugs = w:_newInstance("UserGameSettings", "UserGameSettings", true)
	rawget(ugs, "__props").SavedQualityLevel = REnum.SavedQualitySetting.Automatic
	rawget(ugs, "__props").MasterVolume = 1
	local userSettings = w:_newInstance("UserSettings", "UserSettings", true)
	rawset(userSettings, "__ugs", ugs)
	w.CM.UserSettings = {
		GetService = function(_s: any, name: string): any
			if name == "UserGameSettings" then
				return ugs
			end
			error("UserSettings: unknown service " .. tostring(name), 2)
		end,
	}
	shared.UserSettings = function()
		return userSettings
	end
	shared.settings = function()
		return userSettings
	end
end

function ClientStub:_initServices()
	local w = self.w
	local cs = self
	local dev = self.dev
	local S = w.services
	local function props(inst: any): any
		return rawget(inst, "__props")
	end
	local function merge(cls: string, t: { [string]: any })
		local cur = w.CM[cls] or {}
		local out = table.clone(cur)
		for k, v in t do
			out[k] = v
		end
		w.CM[cls] = out
	end
	-- RunService (client)
	w.CM.RunService.IsClient = function()
		return true
	end
	w.CM.RunService.IsServer = function()
		return false
	end
	w.CM.RunService.BindToRenderStep = function(_s: any, name: string, prio: number, fn: any)
		cs.renderSteps[name] = { prio = prio, fn = fn }
	end
	w.CM.RunService.UnbindFromRenderStep = function(_s: any, name: string)
		cs.renderSteps[name] = nil
	end
	rawset(S.RunService, "__onEvent", nil)
	-- UserInputService
	local uis = props(S.UserInputService)
	uis.TouchEnabled = dev.touch
	uis.KeyboardEnabled = not dev.touch
	uis.MouseEnabled = not dev.touch
	uis.GamepadEnabled = self.gamepad
	uis.AccelerometerEnabled = dev.touch
	uis.GyroscopeEnabled = dev.touch
	uis.VREnabled = false
	uis.OnScreenKeyboardVisible = false
	uis.PreferredInput = if self.gamepad
		then REnum.PreferredInput.Gamepad
		elseif dev.touch then REnum.PreferredInput.Touch
		else REnum.PreferredInput.KeyboardAndMouse
	merge("UserInputService", {
		GetFocusedTextBox = function()
			return nil
		end,
		IsKeyDown = function()
			return false
		end,
		IsMouseButtonPressed = function()
			return false
		end,
		IsGamepadButtonDown = function()
			return false
		end,
		GetKeysPressed = function()
			return {}
		end,
		GetMouseButtonsPressed = function()
			return {}
		end,
		GetMouseLocation = function()
			return Vector2.new(dev.w / 2, dev.h / 2)
		end,
		GetMouseDelta = function()
			return Vector2.zero
		end,
		GetLastInputType = function()
			return if cs.gamepad
				then REnum.UserInputType.Gamepad1
				elseif dev.touch then REnum.UserInputType.Touch
				else REnum.UserInputType.MouseMovement
		end,
		GetConnectedGamepads = function()
			return if cs.gamepad then { REnum.UserInputType.Gamepad1 } else {}
		end,
		GetNavigationGamepads = function()
			return if cs.gamepad then { REnum.UserInputType.Gamepad1 } else {}
		end,
		GetGamepadConnected = function()
			return cs.gamepad
		end,
		GetSupportedGamepadKeyCodes = function()
			return {}
		end,
		GetStringForKeyCode = function(_s: any, kc: any)
			return tostring(kc.Name)
		end,
		GetImageForKeyCode = function()
			return ""
		end,
		GetGamepadState = function()
			return {}
		end,
	})
	-- GuiService
	merge("GuiService", {
		GetGuiInset = function()
			return Vector2.new(0, dev.topbar), Vector2.zero
		end,
		IsTenFootInterface = function()
			return false
		end,
		AddSelectionParent = function() end,
		RemoveSelectionGroup = function() end,
		Select = function(_s: any, inst: any)
			props(S.GuiService).SelectedObject = inst
		end,
		GetEmotesMenuOpen = function()
			return false
		end,
		SetEmotesMenuOpen = function() end,
		GetInspectMenuEnabled = function()
			return false
		end,
		SetInspectMenuEnabled = function() end,
		CloseInspectMenu = function() end,
		InspectPlayerFromUserId = function() end,
	})
	props(S.GuiService).TouchControlsEnabled = dev.touch
	props(S.GuiService).MenuIsOpen = false
	-- ContextActionService
	cs.actions = {}
	merge("ContextActionService", {
		BindAction = function(_s: any, name: string, fn: any, touchButton: boolean?, ...: any)
			cs.actions[name] = { fn = fn, inputs = { ... }, touch = touchButton }
		end,
		BindActionAtPriority = function(
			_s: any,
			name: string,
			fn: any,
			touchButton: boolean?,
			prio: number,
			...: any
		)
			cs.actions[name] = { fn = fn, inputs = { ... }, touch = touchButton, prio = prio }
		end,
		UnbindAction = function(_s: any, name: string)
			cs.actions[name] = nil
		end,
		UnbindAllActions = function()
			cs.actions = {}
		end,
		GetBoundActionInfo = function(_s: any, name: string)
			return cs.actions[name] or {}
		end,
		GetAllBoundActionInfo = function()
			return cs.actions
		end,
		SetTitle = function() end,
		SetDescription = function() end,
		SetImage = function() end,
		SetPosition = function() end,
		GetButton = function()
			return nil
		end,
		BindActivate = function() end,
		UnbindActivate = function() end,
	})
	-- StarterGui
	cs.coreGui = {}
	merge("StarterGui", {
		SetCoreGuiEnabled = function(_s: any, t: any, on: boolean)
			cs.coreGui[tostring(t)] = on
		end,
		GetCoreGuiEnabled = function(_s: any, t: any)
			return cs.coreGui[tostring(t)] ~= false
		end,
		SetCore = function() end,
		GetCore = function()
			return nil
		end,
	})
	-- Haptics and sound
	merge("HapticService", {
		IsVibrationSupported = function()
			return false
		end,
		IsMotorSupported = function()
			return false
		end,
		SetMotor = function() end,
		GetMotor = function()
			return 0
		end,
	})
	w.CM.SoundService = w.CM.SoundService or {}
	w.CM.SoundService.PlayLocalSound = function() end
	merge("Sound", {
		Play = function(s: any)
			props(s).IsPlaying = true
		end,
		Stop = function(s: any)
			props(s).IsPlaying = false
		end,
		Pause = function(s: any)
			props(s).IsPlaying = false
		end,
		Resume = function(s: any)
			props(s).IsPlaying = true
		end,
	})
	-- TextService metrics
	local textCM = w.CM.TextService or {}
	w.CM.TextService = textCM
	textCM.GetTextSize = function(_s: any, str: string, size: number, _font: any, frame: any): any
		local maxW = if frame and frame.X > 0 and frame.X < 1e6 then frame.X else nil
		local tw, th = Text.measure(str, size, "Medium", maxW, 1)
		return Vector2.new(math.ceil(tw), math.ceil(th))
	end
	textCM.GetTextBoundsAsync = function(_s: any, params: any): any
		local size = params.Size or 14
		local weight = Text.weightName(params.Font)
		local width = params.Width
		local tw, th =
			Text.measure(params.Text or "", size, weight, if width and width > 0 then width else nil, 1)
		return Vector2.new(math.ceil(tw), math.ceil(th))
	end
	w._shared.GetTextBoundsParams = {
		new = function()
			return { __typeof = "GetTextBoundsParams", Text = "", Size = 14, Width = 0 }
		end,
	}
	-- Tweens: apply end values now
	local tweenCM = w.CM.Tween
	tweenCM.Play = function(t: any)
		local info = rawget(t, "__tweenInfo")
		local target = rawget(t, "__target")
		local goal = rawget(t, "__goal")
		local reverses = info and info.Reverses
		local infinite = info and (info.RepeatCount or 0) < 0
		props(t).PlaybackState = REnum.PlaybackState.Playing
		if not reverses then
			for k, v in goal do
				pcall(function()
					target[k] = v
				end)
			end
		end
		if not infinite then
			w:defer(function()
				if rawget(t, "__cancelled") then
					return
				end
				props(t).PlaybackState = REnum.PlaybackState.Completed
				w:_fire(t.Completed, REnum.PlaybackState.Completed)
			end)
		end
	end
	tweenCM.Destroy = function(t: any)
		rawset(t, "__cancelled", true)
	end
	-- legacy GuiObject tweens
	local function legacy(fieldSize: boolean, fieldPos: boolean)
		return function(g: any, a: any, b: any, ...: any): boolean
			if fieldSize and fieldPos then
				g.Size = a
				g.Position = b
			elseif fieldSize then
				g.Size = a
			else
				g.Position = a
			end
			return true
		end
	end
	merge("GuiObject", {
		TweenSize = legacy(true, false),
		TweenPosition = legacy(false, true),
		TweenSizeAndPosition = legacy(true, true),
	})
	merge("TextBox", {
		CaptureFocus = function() end,
		ReleaseFocus = function() end,
		IsFocused = function()
			return false
		end,
	})
	merge("ParticleEmitter", {
		Emit = function() end,
		Clear = function() end,
	})
	merge("Beam", { SetTextureOffset = function() end })
	merge("ScrollingFrame", {
		ScrollToTop = function(sf: any)
			sf.CanvasPosition = Vector2.zero
		end,
	})
	w.CM.LayerCollector = {}
	merge("Player", {
		GetMouse = function(p: any)
			local m = rawget(p, "__mouse")
			if m == nil then
				m = w:_newInstance("Mouse", "Mouse", true)
				local mp = props(m)
				mp.X, mp.Y = dev.w / 2, dev.h / 2
				mp.Hit = CFrame.new()
				mp.Target = nil
				mp.ViewSizeX, mp.ViewSizeY = dev.w, dev.h
				mp.Icon = ""
				rawset(p, "__mouse", m)
			end
			return m
		end,
		Kick = function() end,
		IsFriendsWith = function()
			return false
		end,
		GetRankInGroup = function()
			return 0
		end,
		IsInGroup = function()
			return false
		end,
	})
	-- Camera
	local cam = w:_newInstance("Camera", "Camera")
	local cp = props(cam)
	cp.ViewportSize = Vector2.new(dev.w, dev.h)
	cp.CFrame = CFrame.lookAt(Vector3.new(0, 20, 30), Vector3.new(0, 2, 0))
	cp.FieldOfView = 70
	cp.CameraType = REnum.CameraType.Custom
	cam.Parent = w.workspace
	props(w.workspace).CurrentCamera = cam
	self.camera = cam
	local function project(c: any, p: any): (any, boolean)
		local cf = props(c).CFrame or CFrame.new()
		local rel = cf:PointToObjectSpace(p)
		local vp = props(c).ViewportSize
		local fov = math.rad(props(c).FieldOfView or 70)
		local f = (vp.Y / 2) / math.tan(fov / 2)
		local z = -rel.Z
		if z <= 0.01 then
			return Vector3.new(0, 0, z), false
		end
		local sx = vp.X / 2 + rel.X / z * f
		local sy = vp.Y / 2 - rel.Y / z * f
		local on = sx >= 0 and sy >= 0 and sx <= vp.X and sy <= vp.Y
		return Vector3.new(sx, sy, z), on
	end
	local function ray(c: any, x: number, y: number, depth: number?): any
		local cf = props(c).CFrame or CFrame.new()
		local vp = props(c).ViewportSize
		local fov = math.rad(props(c).FieldOfView or 70)
		local f = (vp.Y / 2) / math.tan(fov / 2)
		local dir = cf:VectorToWorldSpace(Vector3.new((x - vp.X / 2) / f, -(y - vp.Y / 2) / f, -1).Unit)
		return roblox.Ray.new(cf.Position, dir * (depth or 1))
	end
	merge("Camera", {
		WorldToViewportPoint = project,
		WorldToScreenPoint = function(c: any, p: any)
			local v, on = project(c, p)
			return Vector3.new(v.X, v.Y - dev.topbar, v.Z), on
		end,
		ViewportPointToRay = ray,
		ScreenPointToRay = function(c: any, x: number, y: number, d: number?)
			return ray(c, x, y + dev.topbar, d)
		end,
		GetPartsObscuringTarget = function()
			return {}
		end,
		ZoomToExtents = function() end,
		Interpolate = function() end,
		GetRenderCFrame = function(c: any)
			return props(c).CFrame
		end,
	})
	-- workspace extras the client uses
	w.CM.Workspace.GetRealPhysicsFPS = function()
		return 60
	end
end

function ClientStub:_initPlayer()
	local w = self.w
	local fx = self.fixture
	local uid = fx.userId or 9100001
	local name = (fx.names and fx.names[tostring(uid)]) or "Maple"
	local p = w:_newInstance("Player", name)
	local pp = rawget(p, "__props")
	pp.UserId = uid
	pp.DisplayName = name
	pp.AccountAge = 300
	pp.MembershipType = REnum.MembershipType.None
	pp.LocaleId = "en-us"
	w.playersById[uid] = p
	for _, cls in { "PlayerGui", "PlayerScripts", "Backpack" } do
		local c = w:_newInstance(cls, cls)
		c.Parent = p
	end
	p.Parent = w.services.Players
	rawget(w.services.Players, "__props").LocalPlayer = p
	self.player = p
	self.playerGui = p:FindFirstChildOfClass("PlayerGui")
	w:_spawnCharacter(p)
	-- other players from the fixture, so names resolve
	for idStr, n in fx.names or {} do
		local id = tonumber(idStr) :: number
		if id ~= uid then
			local o = w:_newInstance("Player", n)
			local op = rawget(o, "__props")
			op.UserId = id
			op.DisplayName = n
			w.playersById[id] = o
			o.Parent = w.services.Players
		end
	end
end

function ClientStub:_initRemotes()
	local w = self.w
	local cs = self
	local Defs = w:requireModule("ReplicatedStorage.Shared.Remotes.Definitions")
	self.defs = Defs
	local folder = w:_newInstance("Folder", "Remotes")
	for name, def in Defs do
		local r = w:_newInstance(if def.kind == "Function" then "RemoteFunction" else "RemoteEvent", name)
		r.Parent = folder
	end
	folder.Parent = w.services.ReplicatedStorage
	self.remotes = folder
	w.CM.RemoteEvent = {
		FireServer = function(r: any, ...: any)
			local name = rawget(r, "__props").Name
			local args = table.pack(...)
			local payload = Roblox.wireCopy(w, args[1], "C->S " .. name)
			table.insert(cs.sent, { name = name, payload = payload, t = w.now })
			local h = cs.handlers[name]
			if h then
				w:delay(cs.latency, function()
					h(payload)
				end)
			end
		end,
		FireClient = function()
			error("FireClient can only be called from the server", 2)
		end,
		FireAllClients = function()
			error("FireAllClients can only be called from the server", 2)
		end,
	}
	w.CM.UnreliableRemoteEvent = w.CM.RemoteEvent
	w.CM.RemoteFunction = {
		InvokeServer = function(r: any, ...: any): any
			local name = rawget(r, "__props").Name
			local args = table.pack(...)
			local payload = Roblox.wireCopy(w, args[1], "C->S " .. name)
			table.insert(cs.sent, { name = name, payload = payload, t = w.now, invoke = true })
			w:sleep(cs.latency)
			local h = cs.handlers[name]
			local res
			if h then
				res = h(payload)
			else
				res = { ok = true }
			end
			return Roblox.wireCopy(w, res, "S->C " .. name)
		end,
		InvokeClient = function()
			error("InvokeClient can only be called from the server", 2)
		end,
	}
end

local function deepCopy(v: any): any
	if type(v) ~= "table" then
		return v
	end
	local t = {}
	for k, x in v do
		t[k] = deepCopy(x)
	end
	return t
end
ClientStub.deepCopy = deepCopy

function ClientStub:_installDefaultHandlers()
	local fx = self.fixture
	local cs = self
	for name, value in fx.invokes or {} do
		self.handlers[name] = function()
			return deepCopy(value)
		end
	end
	self.handlers.GetRoundState = function()
		local rs = fx.roundState or {}
		local v = rs[cs.phase or "Intermission"] or rs.Intermission or rs.Build
		return deepCopy(v)
	end
end

-- ------------------------------------------------------------------ driving

-- Server -> client event (payload is wire-copied like a real remote)
function ClientStub:push(name: string, payload: any)
	local r = self.remotes:FindFirstChild(name)
	assert(r, "ClientStub: no remote " .. name)
	if name == "PhaseChanged" and type(payload) == "table" then
		self.phase = payload.phase
	end
	local copy = Roblox.wireCopy(self.w, deepCopy(payload), "S->C " .. name)
	self.w:_fire(r.OnClientEvent, copy)
	self.dirty = true
end

-- Events recorded in the fixture (optionally only up to a phase / name filter)
function ClientStub:fixtureEvents(filter: ((any) -> boolean)?): { any }
	local out = {}
	for _, e in self.fixture.events do
		if filter == nil or filter(e) then
			table.insert(out, e)
		end
	end
	return out
end

function ClientStub:lastFixture(name: string, phase: string?): any
	local found = nil
	for _, e in self.fixture.events do
		if e.name == name and (phase == nil or e.phase == phase) then
			found = e.payload
		end
	end
	return deepCopy(found)
end

function ClientStub:boot()
	local w = self.w
	local sps = w:find("StarterPlayer.StarterPlayerScripts")
	for _, d in sps:GetDescendants() do
		if rawget(d, "__class") == "LocalScript" then
			w:runScript(d)
		end
	end
	self:advance(0.1)
end

function ClientStub:advance(dt: number)
	local w = self.w
	local target = w.now + dt
	local step = 1 / 30
	local rs = w.services.RunService
	while w.now < target - 1e-9 do
		w:pump(math.min(target, w.now + step))
		local evs = rawget(rs, "__events")
		local steps = {}
		for name, s in self.renderSteps do
			table.insert(steps, { name = name, prio = s.prio, fn = s.fn })
		end
		table.sort(steps, function(a, b)
			return a.prio < b.prio
		end)
		for _, s in steps do
			w:spawn(function()
				local ok, err = pcall(s.fn, step)
				if not ok then
					w:_recordError("BindToRenderStep " .. s.name, err)
				end
			end)
		end
		for _, ev in
			{ "PreRender", "RenderStepped", "Stepped", "PreSimulation", "Heartbeat", "PostSimulation" }
		do
			local sig = evs[ev]
			if sig and next(sig.__conns) then
				if ev == "Stepped" then
					w:_fire(sig, w.now, step)
				else
					w:_fire(sig, step)
				end
			end
		end
		w:pump(w.now)
		-- layout passes are throttled to ~10 per virtual second (and always at the end)
		if self.dirty and (w.now - (self.lastRelayout or -1) >= 0.1 or w.now >= target - 1e-9) then
			self.lastRelayout = w.now
			self:_relayout()
		end
	end
end

-- Pump without passing time (lets deferred threads run)
function ClientStub:settle()
	self:advance(0.05)
end

-- ------------------------------------------------------------------ layout bridge

function ClientStub:deviceSpec(): any
	return { w = self.dev.w, h = self.dev.h, safe = self.dev.safe, topbar = self.dev.topbar }
end

function ClientStub:layout(): any
	if self.dirty or self.lastLayout == nil then
		self.dirty = false
		self.lastLayout = Layout.run(self.w, self:deviceSpec())
	end
	return self.lastLayout
end

local WATCHED =
	{ "AbsoluteSize", "AbsolutePosition", "AbsoluteContentSize", "AbsoluteWindowSize", "AbsoluteCanvasSize" }

-- Recompute and fire property-changed signals for Absolute* values that changed
function ClientStub:_relayout()
	for _ = 1, 4 do
		local prev = self.absCache or {}
		local L = self:layout()
		local nextCache = setmetatable({}, { __mode = "k" })
		local changed = {}
		for inst, n in L.byInst do
			local pcs = rawget(inst, "__propSignals")
			if pcs then
				local vals = {}
				for _, k in WATCHED do
					if pcs[k] then
						vals[k] = self:_computed(inst, k)
					end
				end
				nextCache[inst] = vals
				local old = prev[inst]
				for k, v in vals do
					if old == nil or old[k] ~= v then
						table.insert(changed, pcs[k])
					end
				end
			end
		end
		self.absCache = nextCache
		if #changed == 0 then
			return
		end
		for _, s in changed do
			self.w:_fire(s)
		end
		self.w:pump(self.w.now)
		if not self.dirty then
			return
		end
	end
end

local ZERO2 = Vector2.zero

function ClientStub:_computed(inst: any, k: string): any
	if k == "ViewportSize" then
		return nil -- stored prop on Camera
	end
	local L = self:layout()
	local n = L.byInst[inst]
	if k == "AbsoluteContentSize" then
		if n and n.contentSize then
			return Vector2.new(n.contentSize[1], n.contentSize[2])
		end
		return ZERO2
	elseif k == "AbsoluteCellSize" then
		return if n and n.cellSize then Vector2.new(n.cellSize[1], n.cellSize[2]) else ZERO2
	elseif k == "AbsoluteCellCount" then
		return if n and n.cellCount then Vector2.new(n.cellCount, 1) else ZERO2
	end
	if n == nil or n.hidden or n.x == nil then
		if k == "TextFits" then
			return true
		elseif k == "AbsoluteRotation" then
			return 0
		end
		return ZERO2
	end
	if k == "AbsoluteSize" then
		return Vector2.new(n.w, n.h)
	elseif k == "AbsolutePosition" then
		-- Roblox reports positions below the GuiInset (top bar) for inset layers
		return Vector2.new(n.x, n.y - self.dev.topbar)
	elseif k == "AbsoluteRotation" then
		return rawget(inst, "__props").Rotation or 0
	elseif k == "AbsoluteWindowSize" then
		if n.canvas then
			return Vector2.new(n.canvas.window[1], n.canvas.window[2])
		end
		return Vector2.new(n.w, n.h)
	elseif k == "AbsoluteCanvasSize" then
		if n.canvas then
			return Vector2.new(n.canvas.w, n.canvas.h)
		end
		return Vector2.new(n.w, n.h)
	elseif k == "TextBounds" then
		if n.textBounds then
			return Vector2.new(n.textBounds[1], n.textBounds[2])
		end
		return ZERO2
	elseif k == "TextFits" then
		return n.textFits ~= false
	end
	return nil
end

function ClientStub:siteOf(inst: any): { string }
	return self.sites[inst] or {}
end

-- live controller module (same table the client's registry holds)
function ClientStub:controller(name: string): any
	local inst = self.w:find("StarterPlayer.StarterPlayerScripts.Client.controllers." .. name)
	assert(inst, "no controller " .. name)
	return self.w:require(inst)
end

function ClientStub:module(path: string): any
	return self.w:requireModule(path)
end

-- Run fn inside a world thread (so it may yield), then settle.
function ClientStub:run(fn: any, timeout: number?): ...any
	local res = table.pack(self.w:run(fn, timeout or 30))
	self:settle()
	return table.unpack(res, 1, res.n)
end

function ClientStub:setViewport(wpx: number, hpx: number)
	self.dev.w, self.dev.h = wpx, hpx
	rawget(self.camera, "__props").ViewportSize = Vector2.new(wpx, hpx)
	local pcs = rawget(self.camera, "__propSignals")
	if pcs and pcs.ViewportSize then
		self.w:_fire(pcs.ViewportSize)
	end
	self.dirty = true
	self:settle()
end

function ClientStub:errorsAndWarnings(): { string }
	local out = {}
	for _, e in self.w.errors do
		table.insert(out, "ERROR " .. tostring(e.where) .. ": " .. tostring(e.msg))
	end
	for _, l in self.w.logs do
		if l.level == "warn" then
			table.insert(out, "WARN " .. l.msg)
		end
	end
	return out
end

-- Click a GuiButton: fires MouseButton1Down/Up, MouseButton1Click and Activated.
function ClientStub:click(btn: any)
	local w = self.w
	for _, ev in { "MouseButton1Down", "MouseButton1Up", "MouseButton1Click", "Activated" } do
		local sig = rawget(btn, "__events")[ev]
		if sig and next(sig.__conns) then
			if ev == "Activated" then
				w:_fire(sig, {
					UserInputType = REnum.UserInputType.Touch,
					UserInputState = REnum.UserInputState.End,
					Position = Vector3.zero,
				}, 1)
			else
				w:_fire(sig, 0, 0)
			end
		end
	end
	self:settle()
end

return ClientStub
