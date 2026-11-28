--!strict
--[[
	World — the client-side look of the world: Lighting, Atmosphere and post
	effects, tweened per theme and per phase (data/visuals.json through the
	pure Shared/Visuals/Presets), plus the quality tier everyone else reads.

	API
	  World:applyPreset(themeOrPreset, phase)  theme id | ThemeDef | preset id | preset table | nil;
	                                           phase "hub"|"intermission"|"build"|"tour"|"podium"
	  World:refresh()                          re-apply for the current round phase + theme
	  World:getTier() -> "low"|"medium"|"high"
	  World:setTierOverride(tier?)             dev / settings override (nil = automatic)
	  World:reducedMotion() -> boolean
	  World.TierChanged(tier)                  Signal
	  World.PresetApplied(resolved)            Signal

	Hooks (signals only, no edits to other controllers):
	  Store.PhaseChanged / Store.Briefing      phase + theme -> preset (tour and photo
	                                           mode get restored by the next phase)
	  CurrentCamera children "SprucePhoto_*"   PhotoMode's own filters are active: our
	                                           ColorCorrection/Bloom/DoF stand down until
	                                           they are removed, then come back
	  ProximityPromptService.PromptTriggered   hub portals (attribute SpruceMode) call
	                                           Round's SetMode remote
	  CollectionService "SpruceHubLight"/"SpruceHubFx"  decorative lights/emitters off on low tier

	Lighting keys listed in a phase's `skip` (clock, brightness, ambients during
	build and tour) are left to the room's own ambient (Decor Render.ambient).
	Effects live under Lighting and are created on the client, so they never
	replicate. Low tier: no Bloom/SunRays/DoF, instant switches, no
	decorative lights; FPS is sampled and the tier steps down/up adaptively.
]]
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local VisualsFolder = Shared:WaitForChild("Visuals")
local Presets = require(VisualsFolder:WaitForChild("Presets")) :: any
local Grade = require(VisualsFolder:WaitForChild("Grade")) :: any
local Quality = require(VisualsFolder:WaitForChild("Quality")) :: any

local Client = script.Parent.Parent

local World = { Priority = 20 }
World.TierChanged = Signal.new()
World.PresetApplied = Signal.new()

local cfg: any = nil
local Store: any = nil
local tier = "medium"
local tierOverride: string? = nil
local stepState: any = nil
local inst: any = {}
local lastArgs: { any } = { nil, "hub" }
local lastResolved: any = nil
local transition: RBXScriptConnection? = nil
local photoCount = 0
local cameraConns: { RBXScriptConnection } = {}
local lastPromptAt = 0

-- ------------------------------------------------------------------ helpers

local function tryRequire(parent: Instance, name: string): any
	local m = parent:FindFirstChild(name) or parent:WaitForChild(name, 5)
	if not m then
		return nil
	end
	local ok, mod = pcall(require, m :: any)
	return if ok then mod else nil
end

local function c3(hex: string): Color3
	local r, g, b = Grade.toRGB(hex)
	return Color3.new(r, g, b)
end

local function hex(c: Color3): string
	return Grade.fromRGB(c.R, c.G, c.B)
end

function World:reducedMotion(): boolean
	local ok, v = pcall(function()
		return Store.settings.reducedMotion == true
	end)
	return ok and v == true
end

local function tierCfg(): any
	return Quality.tierCfg(cfg, tier)
end

local function ensure(className: string, name: string): any
	local e = Lighting:FindFirstChild(name)
	if e == nil or not e:IsA(className) then
		e = Instance.new(className)
		e.Name = name
		e.Parent = Lighting
	end
	return e
end

local function ensureInstances()
	local atm = Lighting:FindFirstChildOfClass("Atmosphere")
	if atm == nil then
		atm = Instance.new("Atmosphere")
		atm.Parent = Lighting
	end
	inst.atmosphere = atm
	inst.colorCorrection = ensure("ColorCorrectionEffect", "SpruceWorld_CC")
	inst.bloom = ensure("BloomEffect", "SpruceWorld_Bloom")
	inst.sunRays = ensure("SunRaysEffect", "SpruceWorld_SunRays")
	inst.dof = ensure("DepthOfFieldEffect", "SpruceWorld_DoF")
end

-- Live values in preset shape (so a transition starts from what is on screen,
-- including whatever the room ambient or the tour set).
local function capture(): any
	local a, cc, bl, sr, df = inst.atmosphere, inst.colorCorrection, inst.bloom, inst.sunRays, inst.dof
	return {
		clockTime = Lighting.ClockTime,
		brightness = Lighting.Brightness,
		exposure = Lighting.ExposureCompensation,
		ambient = hex(Lighting.Ambient),
		outdoorAmbient = hex(Lighting.OutdoorAmbient),
		colorShiftTop = hex(Lighting.ColorShift_Top),
		envDiffuse = Lighting.EnvironmentDiffuseScale,
		envSpecular = Lighting.EnvironmentSpecularScale,
		atmosphere = {
			density = a.Density,
			offset = a.Offset,
			color = hex(a.Color),
			decay = hex(a.Decay),
			glare = a.Glare,
			haze = a.Haze,
		},
		colorCorrection = {
			brightness = if cc.Enabled then cc.Brightness else 0,
			contrast = if cc.Enabled then cc.Contrast else 0,
			saturation = if cc.Enabled then cc.Saturation else 0,
			tint = if cc.Enabled then hex(cc.TintColor) else "#FFFFFF",
		},
		bloom = {
			intensity = if bl.Enabled then bl.Intensity else 0,
			size = bl.Size,
			threshold = bl.Threshold,
		},
		sunRays = { intensity = if sr.Enabled then sr.Intensity else 0, spread = sr.Spread },
		dof = {
			focusDistance = df.FocusDistance,
			inFocusRadius = df.InFocusRadius,
			nearIntensity = if df.Enabled then df.NearIntensity else 0,
			farIntensity = if df.Enabled then df.FarIntensity else 0,
		},
	}
end

local PHOTO_OWNED = { colorCorrection = true, bloom = true, dof = true }

local function setEnabled(enabled: { [string]: boolean })
	for _, e in { "colorCorrection", "bloom", "sunRays", "dof" } do
		local on = enabled[e] == true
		if photoCount > 0 and PHOTO_OWNED[e] then
			on = false
		end
		if inst[e] then
			inst[e].Enabled = on
		end
	end
end

local function write(p: any, skip: { [string]: boolean }, enabled: { [string]: boolean })
	local function set(key: string, fn: () -> ())
		if not skip[key] then
			local ok, err = pcall(fn)
			if not ok then
				warn("[World] " .. key .. ": " .. tostring(err))
			end
		end
	end
	set("clockTime", function()
		Lighting.ClockTime = p.clockTime % 24
	end)
	set("brightness", function()
		Lighting.Brightness = p.brightness
	end)
	set("exposure", function()
		Lighting.ExposureCompensation = math.clamp(p.exposure, -3, 3)
	end)
	set("ambient", function()
		Lighting.Ambient = c3(p.ambient)
	end)
	set("outdoorAmbient", function()
		Lighting.OutdoorAmbient = c3(p.outdoorAmbient)
	end)
	set("colorShiftTop", function()
		Lighting.ColorShift_Top = c3(p.colorShiftTop)
	end)
	set("envDiffuse", function()
		Lighting.EnvironmentDiffuseScale = math.clamp(p.envDiffuse, 0, 1)
		Lighting.EnvironmentSpecularScale = math.clamp(p.envSpecular, 0, 1)
	end)
	set("atmosphere", function()
		local a, v = inst.atmosphere, p.atmosphere
		a.Density = if enabled.atmosphere then math.clamp(v.density, 0, 1) else 0
		a.Offset = math.clamp(v.offset, 0, 1)
		a.Color = c3(v.color)
		a.Decay = c3(v.decay)
		a.Glare = math.clamp(v.glare, 0, 10)
		a.Haze = math.clamp(v.haze, 0, 10)
	end)
	set("colorCorrection", function()
		local e, v = inst.colorCorrection, p.colorCorrection
		e.Brightness = v.brightness
		e.Contrast = v.contrast
		e.Saturation = v.saturation
		e.TintColor = c3(v.tint)
	end)
	set("bloom", function()
		local e, v = inst.bloom, p.bloom
		e.Intensity = v.intensity
		e.Size = math.clamp(v.size, 0, 56)
		e.Threshold = v.threshold
	end)
	set("sunRays", function()
		local e, v = inst.sunRays, p.sunRays
		e.Intensity = v.intensity
		e.Spread = math.clamp(v.spread, 0, 1)
	end)
	set("dof", function()
		local e, v = inst.dof, p.dof
		e.FocusDistance = v.focusDistance
		e.InFocusRadius = v.inFocusRadius
		e.NearIntensity = v.nearIntensity
		e.FarIntensity = v.farIntensity
	end)
	setEnabled(enabled)
end

local function stopTransition()
	if transition then
		transition:Disconnect()
		transition = nil
	end
end

local function run(resolved: any)
	stopTransition()
	local to = resolved.preset
	local instant = tierCfg().tween == false or World:reducedMotion()
	local duration = cfg.tweenSeconds or 1.5
	if instant or duration <= 0 then
		write(to, resolved.skip, resolved.enabled)
		return
	end
	local from = capture()
	local during: { [string]: boolean } = {}
	for _, e in Presets.EFFECTS do
		during[e] = resolved.enabled[e] or (inst[e] ~= nil and inst[e].Enabled == true) or e == "atmosphere"
	end
	local t0 = os.clock()
	transition = RunService.Heartbeat:Connect(function()
		local t = (os.clock() - t0) / duration
		if t >= 1 then
			stopTransition()
			write(to, resolved.skip, resolved.enabled)
			return
		end
		write(Presets.blend(from, to, Grade.ease(t)), resolved.skip, during)
	end)
end

-- ------------------------------------------------------------------ API

function World:applyPreset(themeOrPreset: any, phase: string?)
	if cfg == nil then
		return
	end
	local ph = phase or "hub"
	lastArgs = { themeOrPreset, ph }
	local themes = nil
	local ok, t = pcall(Config.themes)
	if ok then
		themes = t
	end
	local resolved = Presets.resolve(cfg, themeOrPreset, ph, { themes = themes, tier = tier })
	lastResolved = resolved
	run(resolved)
	World.PresetApplied:fire(resolved)
end

function World:refresh()
	if Store == nil then
		self:applyPreset(lastArgs[1], lastArgs[2])
		return
	end
	local name = if Store.phase then Store.phase.phase else nil
	local phase = if name then Presets.phaseFor(name) else "hub"
	self:applyPreset(Store.theme, phase)
end

function World:getTier(): string
	return tier
end

local function applyDecor()
	local on = tierCfg().decorLights ~= false
	for _, tag in { "SpruceHubLight", "SpruceHubFx" } do
		for _, x in CollectionService:GetTagged(tag) do
			for _, d in x:GetDescendants() do
				if d:IsA("Light") or d:IsA("ParticleEmitter") then
					d.Enabled = on
				end
			end
			if x:IsA("ParticleEmitter") or x:IsA("Light") then
				(x :: any).Enabled = on
			end
		end
	end
end

local function setTier(newTier: string)
	if newTier == tier then
		return
	end
	tier = newTier
	applyDecor()
	World:applyPreset(lastArgs[1], lastArgs[2])
	World.TierChanged:fire(tier)
end

local function savedQuality(): number
	local ok, v = pcall(function()
		return (UserSettings():GetService("UserGameSettings") :: any).SavedQualityLevel.Value
	end)
	return if ok and type(v) == "number" then v else 0
end

local function selectTier(): string
	return Quality.select({
		savedQuality = savedQuality(),
		isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled,
		isGamepad = UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled,
		override = tierOverride,
	}, cfg)
end

function World:setTierOverride(t: string?)
	tierOverride = t
	local sel = selectTier()
	stepState.ceiling = sel
	stepState.lastChange = os.clock()
	stepState.tier = sel
	setTier(sel)
end

-- ------------------------------------------------------------------ hooks

local function watchCamera()
	for _, c in cameraConns do
		c:Disconnect()
	end
	cameraConns = {}
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local function recount()
		local n = 0
		for _, ch in cam:GetChildren() do
			if string.sub(ch.Name, 1, 12) == "SprucePhoto_" then
				n += 1
			end
		end
		if n ~= photoCount then
			photoCount = n
			if lastResolved then
				setEnabled(lastResolved.enabled)
			end
		end
	end
	table.insert(cameraConns, cam.ChildAdded:Connect(recount))
	table.insert(cameraConns, cam.ChildRemoved:Connect(recount))
	recount()
end

local function onPrompt(prompt: ProximityPrompt, player: Player)
	if player ~= Players.LocalPlayer then
		return
	end
	local mode = prompt:GetAttribute("SpruceMode")
	if mode ~= "Competitive" and mode ~= "Freeplay" then
		return
	end
	if os.clock() - lastPromptAt < 2 then
		return
	end
	lastPromptAt = os.clock()
	task.spawn(function()
		local UI = Client:FindFirstChild("ui")
		local SafeNet = UI and tryRequire(UI, "SafeNet")
		local Toast = UI and tryRequire(UI, "Toast")
		local res: any
		if SafeNet then
			res = SafeNet.invoke("SetMode", { mode = mode })
		else
			local Net = tryRequire(Client, "Net")
			res = if Net then Net.invoke("SetMode", { mode = mode }) else { ok = false }
		end
		if not Toast then
			return
		end
		if type(res) == "table" and res.ok == false then
			local msg = if res.reason == "in_round"
				then "You can switch once this round ends."
				else "Couldn't switch mode right now."
			Toast.show(msg, "warn")
		elseif mode == "Freeplay" then
			Toast.show("Freeplay: build at your own pace!", "good")
		else
			Toast.show("You're in! The next round is yours.", "good")
		end
	end)
end

local function monitorFps()
	local fcfg = (cfg.quality and cfg.quality.fps) or {}
	local sample = fcfg.sampleSeconds or 4
	local frames, t0 = 0, os.clock()
	RunService.Heartbeat:Connect(function()
		frames += 1
		local now = os.clock()
		if now - t0 >= sample then
			local fps = frames / (now - t0)
			frames, t0 = 0, now
			local newTier, changed = Quality.step(stepState, fps, now, cfg)
			if changed then
				setTier(newTier)
			end
		end
	end)
end

function World:Init(_registry: any)
	cfg = Config.get("visuals")
	local UI = Client:FindFirstChild("ui") or Client:WaitForChild("ui", 5)
	Store = UI and tryRequire(UI, "Store")
	ensureInstances()
	tier = selectTier()
	stepState = { tier = tier, lastChange = os.clock(), ceiling = tier }
end

function World:Start()
	applyDecor()
	for _, tag in { "SpruceHubLight", "SpruceHubFx" } do
		CollectionService:GetInstanceAddedSignal(tag):Connect(function()
			task.defer(applyDecor)
		end)
	end
	watchCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	ProximityPromptService.PromptTriggered:Connect(onPrompt)
	pcall(function()
		(UserSettings():GetService("UserGameSettings") :: any)
			:GetPropertyChangedSignal("SavedQualityLevel")
			:Connect(function()
				World:setTierOverride(tierOverride)
			end)
	end)
	if Store then
		Store.PhaseChanged:connect(function()
			World:refresh()
		end)
		Store.Briefing:connect(function()
			World:refresh()
		end)
	end
	monitorFps()
	World:refresh()
end

return World
