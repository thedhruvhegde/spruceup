--!strict
--[[
	PhotoMode — free camera in your own room, filters, a themed frame, and
	one-tap "save to gallery" (brief §13, §19A).

	Camera: orbit around a focus point inside the room. Touch: drag to look,
	pinch to zoom. Mouse: drag to look, wheel to zoom. Keyboard: WASD/QE move
	the focus. Gamepad: right stick looks, left stick moves, LT/RT zoom,
	B exits. The focus is clamped to the room bounds (+ photo.maxDistanceFromRoom).

	Filters: ColorCorrection / Bloom / DepthOfField presets from data/ui.json,
	created under the local CurrentCamera (client-only) and removed on exit.
	Save: Economy's GallerySave {name?} (saves the room as the server holds
	it), then GalleryShareCode {slotId} if no code came back; the code is
	shown in a selectable, read-only box ("copy room code"). Roblox gives
	scripts no clipboard API, so players copy it by selecting the text.

	PhotoMode:toggle() / :enter() / :exit()
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local Tabs = require(UI:WaitForChild("Tabs")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any

local Format =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Format")) :: any

local PhotoMode = { Priority = 80 }
-- Lifecycle signals for World/Effects (fired after the mode switch completes).
PhotoMode.Entered =
	require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Signal")).new()
PhotoMode.Exited =
	require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Signal")).new()

local BIND = "SpruceUpPhoto"
local registry: any = {}
local refs: any = {}
local active = false
local effects: { Instance } = {}
local orbit = { focus = Vector3.zero, yaw = 0, pitch = -0.35, dist = 14 }
local bounds: { min: Vector3, max: Vector3 }? = nil
local conns: { RBXScriptConnection } = {}
local move = Vector3.zero
local look = Vector2.zero
local zoom = 0
local dragging = false

local function photoCfg(): any
	return Theme.tokens.photo
end

local function clearEffects()
	for _, e in effects do
		e:Destroy()
	end
	effects = {}
end

local function applyFilter(id: string)
	clearEffects()
	local f = nil
	for _, x in photoCfg().filters do
		if x.id == id then
			f = x
		end
	end
	if not f then
		return
	end
	local cam = workspace.CurrentCamera
	if f.colorCorrection then
		local c = f.colorCorrection
		local e = Instance.new("ColorCorrectionEffect")
		e.Name = "SprucePhoto_CC"
		e.Brightness = c.brightness or 0
		e.Contrast = c.contrast or 0
		e.Saturation = c.saturation or 0
		e.TintColor = Theme.rgb(c.tint or "#FFFFFF")
		e.Parent = cam
		table.insert(effects, e)
	end
	if f.bloom then
		local b = f.bloom
		local e = Instance.new("BloomEffect")
		e.Name = "SprucePhoto_Bloom"
		e.Intensity = b.intensity or 0.5
		e.Size = b.size or 24
		e.Threshold = b.threshold or 1.5
		e.Parent = cam
		table.insert(effects, e)
	end
	if f.depthOfField then
		local d = f.depthOfField
		local e = Instance.new("DepthOfFieldEffect")
		e.Name = "SprucePhoto_DoF"
		e.FocusDistance = d.focusDistance or 12
		e.InFocusRadius = d.inFocusRadius or 10
		e.NearIntensity = d.nearIntensity or 0.3
		e.FarIntensity = d.farIntensity or 0.5
		e.Parent = cam
		table.insert(effects, e)
	end
end

local function applyFrame(id: string)
	local fr = nil
	for _, x in photoCfg().frames do
		if x.id == id then
			fr = x
		end
	end
	local on = fr ~= nil and fr.id ~= "none"
	refs.frame.Visible = on
	if on and fr then
		refs.frameStroke.Thickness = fr.thickness or 12
		refs.frameStroke.Color = Theme.rgb(fr.color or "#FFFFFF")
		local theme = Store.theme
		refs.frameCaption.Text = if theme then theme.title else "Spruce Up"
		refs.frameCaption.BackgroundColor3 = Theme.rgb(fr.color or "#FFFFFF")
	end
end

local function roomBounds(): { min: Vector3, max: Vector3 }?
	-- Build renders the own room as workspace.Rooms["Room_<userId>"]
	local folder = workspace:FindFirstChild("Rooms")
	local model = folder
		and folder:FindFirstChild("Room_" .. tostring(game:GetService("Players").LocalPlayer.UserId))
	if not (model and model:IsA("Model")) then
		return nil
	end
	local cf, size = (model :: Model):GetBoundingBox()
	local half = size / 2
	return { min = cf.Position - half, max = cf.Position + half }
end

local function clampFocus(p: Vector3): Vector3
	local b = bounds
	if not b then
		return p
	end
	local m = photoCfg().maxDistanceFromRoom or 20
	return Vector3.new(
		math.clamp(p.X, b.min.X - m, b.max.X + m),
		math.clamp(p.Y, b.min.Y, b.max.Y + m),
		math.clamp(p.Z, b.min.Z - m, b.max.Z + m)
	)
end

local function step(dt: number)
	local speed = photoCfg().moveSpeed or 10
	local turn = photoCfg().lookSpeed or 0.25
	orbit.yaw -= look.X * turn * dt * 8
	orbit.pitch = math.clamp(orbit.pitch - look.Y * turn * dt * 8, -1.35, 0.3)
	orbit.dist = math.clamp(orbit.dist + zoom * dt * 12, 3, 40)
	local fwd = Vector3.new(-math.sin(orbit.yaw), 0, -math.cos(orbit.yaw))
	local right = Vector3.new(math.cos(orbit.yaw), 0, -math.sin(orbit.yaw))
	orbit.focus =
		clampFocus(orbit.focus + (fwd * -move.Z + right * move.X + Vector3.yAxis * move.Y) * speed * dt)
	local rot = CFrame.Angles(0, orbit.yaw, 0) * CFrame.Angles(orbit.pitch, 0, 0)
	local pos = orbit.focus + rot:VectorToWorldSpace(Vector3.new(0, 0, orbit.dist))
	local cam = registry.Camera
	if cam then
		cam:set("photo", CFrame.lookAt(pos, orbit.focus))
	end
	-- touch/mouse look is a one-frame impulse; sticks are continuous
	if dragging == false and not UserInputService.GamepadEnabled then
		look = Vector2.zero
	end
end

local KEYS = {
	[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
	[Enum.KeyCode.E] = Vector3.new(0, 1, 0),
	[Enum.KeyCode.Q] = Vector3.new(0, -1, 0),
}
local held: { [Enum.KeyCode]: boolean } = {}

local function recomputeKeys()
	local m = Vector3.zero
	for k, v in KEYS do
		if held[k] then
			m += v
		end
	end
	move = m
end

local function bindInput()
	table.insert(
		conns,
		UserInputService.InputBegan:Connect(function(input, processed)
			if processed then
				return
			end
			if KEYS[input.KeyCode] then
				held[input.KeyCode] = true
				recomputeKeys()
			elseif
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.MouseButton2
			then
				dragging = true
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputEnded:Connect(function(input)
			if KEYS[input.KeyCode] then
				held[input.KeyCode] = nil
				recomputeKeys()
			elseif
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.MouseButton2
			then
				dragging = false
			elseif input.KeyCode == Enum.KeyCode.ButtonL2 or input.KeyCode == Enum.KeyCode.ButtonR2 then
				zoom = 0
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputChanged:Connect(function(input, processed)
			local t = input.UserInputType
			if t == Enum.UserInputType.MouseMovement and dragging then
				orbit.yaw -= input.Delta.X * 0.005
				orbit.pitch = math.clamp(orbit.pitch - input.Delta.Y * 0.005, -1.35, 0.3)
			elseif t == Enum.UserInputType.MouseWheel and not processed then
				orbit.dist = math.clamp(orbit.dist - input.Position.Z * 1.5, 3, 40)
			elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
				local p = input.Position
				look = if p.Magnitude > 0.15 then Vector2.new(p.X, -p.Y) else Vector2.zero
			elseif input.KeyCode == Enum.KeyCode.Thumbstick1 then
				local p = input.Position
				move = if p.Magnitude > 0.15 then Vector3.new(p.X, 0, -p.Y) else Vector3.zero
			elseif input.KeyCode == Enum.KeyCode.ButtonR2 then
				zoom = -input.Position.Z
			elseif input.KeyCode == Enum.KeyCode.ButtonL2 then
				zoom = input.Position.Z
			end
		end)
	)
	-- touch: TouchPan(touchPositions, totalTranslation, velocity, state, processed)
	table.insert(
		conns,
		UserInputService.TouchPan:Connect(function(_positions, _total, velocity, _state, processed)
			if not processed then
				orbit.yaw -= velocity.X * 0.00012
				orbit.pitch = math.clamp(orbit.pitch - velocity.Y * 0.00012, -1.35, 0.3)
			end
		end)
	)
	-- TouchPinch(touchPositions, scale, velocity, state, processed)
	table.insert(
		conns,
		UserInputService.TouchPinch:Connect(function(_positions, _scale, velocity, _state, processed)
			if not processed then
				orbit.dist = math.clamp(orbit.dist - velocity * 0.4, 3, 40)
			end
		end)
	)
	ContextActionService:BindAction("SprucePhotoExit", function(_, s)
		if s == Enum.UserInputState.Begin then
			PhotoMode:exit()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.ButtonB)
	RunService:BindToRenderStep(BIND, Enum.RenderPriority.Camera.Value + 2, step)
end

local function unbindInput()
	for _, c in conns do
		c:Disconnect()
	end
	conns = {}
	held = {}
	move, look, zoom = Vector3.zero, Vector2.zero, 0
	ContextActionService:UnbindAction("SprucePhotoExit")
	RunService:UnbindFromRenderStep(BIND)
end

local function showCode(code: string)
	Modal.open({
		title = "Room code",
		body = "Friends can visit your room with this code. Select it to copy.",
		build = function(content: Frame)
			local box = Util.create("TextBox", {
				Text = code,
				TextEditable = false,
				ClearTextOnFocus = false,
				Size = UDim2.new(1, 0, 0, 56),
				SelectionImageObject = Theme.selectionRing(),
				Parent = content,
			})
			Theme.paint(box, "BackgroundColor3", "surfaceAlt")
			Theme.text(box, "display", "ink")
			Util.corner(Theme.radius("medium")).Parent = box
		end,
		actions = { { text = "Done" } },
	})
end

local function save()
	Cues.play("tap")
	local r = Store.room
	local name = r and type(r.name) == "string" and r.name ~= "" and Format.truncate(r.name, 40) or nil
	if name and #name > 40 then
		name = string.sub(name, 1, 40)
	end
	local res = SafeNet.invoke("GallerySave", { name = name })
	if type(res) ~= "table" or res.ok == false then
		local reason = if type(res) == "table" then res.reason else nil
		Toast.show(Theme.tokens.notices[reason or ""] or "Couldn't save right now.", "warn")
		return
	end
	Cues.play("reward")
	Toast.show("Saved to your gallery!", "good")
	local room = res.room or {}
	local code = room.shareCode
	if not code and room.id then
		local c = SafeNet.invoke("GalleryShareCode", { slotId = room.id })
		code = type(c) == "table" and c.code or nil
	end
	if code then
		showCode(code)
	end
end

function PhotoMode:enter()
	if active then
		return
	end
	local phase = Store.phaseName()
	if not (Store.isBuildPhase() or phase == "Results" or phase == "Lockout") then
		Toast.show("Photo mode opens while you build or during results.", "info")
		return
	end
	active = true
	bounds = roomBounds()
	local cam = workspace.CurrentCamera
	if bounds then
		orbit.focus = (bounds.min + bounds.max) / 2
		orbit.dist = math.clamp((bounds.max - bounds.min).Magnitude * 0.6, 6, 30)
	else
		orbit.focus = cam.CFrame.Position + cam.CFrame.LookVector * 12
		orbit.dist = 12
	end
	local lv = cam.CFrame.LookVector
	orbit.yaw = math.atan2(-lv.X, -lv.Z)
	orbit.pitch = -0.35
	Util.call(registry.Build, "setOrbitCamera", false) -- stop the builder camera fighting ours
	Util.call(registry.Build, "setRoomDetail", "high") -- photos always get full detail
	if registry.Camera then
		registry.Camera:take("photo")
	end
	Root.setHudVisible(false, "photo")
	refs.root.Visible = true
	refs.filterTabs:select("none")
	applyFrame("none")
	bindInput()
	PhotoMode.Entered:fire()
end

function PhotoMode:exit()
	if not active then
		return
	end
	active = false
	unbindInput()
	clearEffects()
	refs.root.Visible = false
	Root.setHudVisible(true, "photo")
	if registry.Camera then
		registry.Camera:release("photo")
	end
	if Store.isBuildPhase() then
		Util.call(registry.Build, "setOrbitCamera", true)
	end
	Util.call(registry.Build, "setRoomDetail", nil)
	PhotoMode.Exited:fire()
end

function PhotoMode:toggle()
	if active then
		self:exit()
	else
		self:enter()
	end
end

local function build()
	local root = Util.create("Frame", {
		Name = "PhotoMode",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		Parent = Root.layer("Overlay"),
	})
	-- themed frame overlay
	local frame = Util.create("Frame", {
		Name = "PhotoFrame",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -24, 1, -24),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Visible = false,
		Parent = root,
	})
	Util.corner(Theme.radius("small")).Parent = frame
	refs.frameStroke = Util.stroke(Color3.new(1, 1, 1), 12)
	refs.frameStroke.Parent = frame
	refs.frameCaption = Util.create("TextLabel", {
		Text = "",
		Size = UDim2.fromOffset(0, 30),
		AutomaticSize = Enum.AutomaticSize.X,
		Position = UDim2.new(0.5, 0, 1, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Parent = frame,
	})
	Theme.text(refs.frameCaption, "label", "ink")
	Util.corner(15).Parent = refs.frameCaption
	Util.padding(0, 12).Parent = refs.frameCaption
	refs.frame = frame

	-- controls
	local bar = Util.create("Frame", {
		Name = "PhotoControls",
		Size = UDim2.new(1, -16, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.new(0.5, 0, 1, -8),
		AnchorPoint = Vector2.new(0.5, 1),
		Active = true,
		SelectionGroup = true,
		Parent = root,
	})
	Theme.paint(bar, "BackgroundColor3", "surface")
	bar.BackgroundTransparency = 0.1
	Util.corner(Theme.radius("large")).Parent = bar
	Util.padding(8, 10).Parent = bar
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(560, math.huge), Parent = bar })
	Util.list(Enum.FillDirection.Vertical, 6).Parent = bar
	local filters = {}
	for _, f in photoCfg().filters do
		table.insert(filters, { id = f.id, label = f.label })
	end
	refs.filterTabs =
		Tabs.new({ tabs = filters, height = 44, layoutOrder = 1, parent = bar, onChanged = applyFilter })
	local frames = {}
	for _, f in photoCfg().frames do
		table.insert(frames, { id = f.id, label = f.label })
	end
	Tabs.new({ tabs = frames, height = 44, layoutOrder = 2, parent = bar, onChanged = applyFrame })
	local actions = Util.create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, Theme.tap()),
		LayoutOrder = 3,
		Parent = bar,
	})
	Util.list(Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center).Parent = actions
	Button.new({
		text = "Exit",
		icon = "✕",
		layoutOrder = 1,
		parent = actions,
		onActivated = function()
			PhotoMode:exit()
		end,
	})
	Button.new({
		text = "Save to gallery",
		icon = "save",
		style = "primary",
		layoutOrder = 2,
		parent = actions,
		onActivated = save,
	})
	refs.root = root
end

function PhotoMode:Init(reg: any)
	registry = reg
end

function PhotoMode:Start()
	build()
	Store.PhaseChanged:connect(function(info)
		if active and not (Store.isBuildPhase() or info.phase == "Results" or info.phase == "Lockout") then
			self:exit()
		end
	end)
end

return PhotoMode
