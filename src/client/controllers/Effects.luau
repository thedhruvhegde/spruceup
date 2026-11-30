--!strict
--[[
	Effects — short, pooled world effects (client only, never replicated).

	API
	  Effects:play(name, at?, opts?) -> boolean    false = skipped (reduced motion, tier,
	                                               budget, unknown name)
	    name  place_pop | remove_poof | recolor_sparkle | confetti | fireworks |
	          spotlight_sweep | vote_burst | level_up      (data/visuals.json "effects")
	    at    Vector3 | CFrame | Model | BasePart | nil (nil = the effect's anchor:
	          in front of the camera, or the local character)
	    opts  { color: "#RRGGBB"?, stars: number? }

	Plans come from the pure Shared/Visuals/Fx (tier particle scale, reduced
	motion "skip"/"static"). Particles use ParticleEmitters with built-in
	rbxasset textures only (no uploaded ids); rays, shells and the sweep are
	plain Neon parts, a SpotLight and a texture-less Beam. Every part comes from
	a pool sized by the tier; at most tier.maxActiveEffects run at once.

	Hooks (signals only):
	  Build.RoomChanged        diff (Shared/Visuals/RoomDiff) -> place pop, remove poof,
	                           recolour sparkles on workspace.MyRoom.Items[uid]
	  Store.PhaseChanged/Tour  per-room reveal spotlight sweep on the tour stage
	  Store.Results            confetti + fireworks (extra confetti on the podium)
	  Store.Bus "tutorial"/"rate" during Tour -> vote star burst
	  Store.WalletChanged      level-up rays when the level goes up
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local VisualsFolder = Shared:WaitForChild("Visuals")
local Fx = require(VisualsFolder:WaitForChild("Fx")) :: any
local Grade = require(VisualsFolder:WaitForChild("Grade")) :: any
local Quality = require(VisualsFolder:WaitForChild("Quality")) :: any
local RoomDiff = require(VisualsFolder:WaitForChild("RoomDiff")) :: any

local Client = script.Parent.Parent

local Effects = { Priority = 25 }

local TEXTURES = {
	sparkle = "rbxasset://textures/particles/sparkles_main.dds",
	smoke = "rbxasset://textures/particles/smoke_main.dds",
}
local PARK = CFrame.new(0, -10000, 0)

local cfg: any = nil
local registry: any = {}
local Store: any = nil
local TourClock: any = nil
local folder: Folder? = nil
local pool: { BasePart } = {}
local active = 0
local rng = Random.new()
local prevSnap: any = nil
local lastPos: { [number]: Vector3 } = {}
local popping: { [Model]: number } = {}
local tourConn: RBXScriptConnection? = nil
local tourIndex: number? = nil

-- ------------------------------------------------------------------ helpers

local function tryRequire(parent: Instance?, name: string): any
	if not parent then
		return nil
	end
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

local function tierName(): string
	local W = registry.World
	if W and type(W.getTier) == "function" then
		return W:getTier()
	end
	return "medium"
end

local function tierCfg(): any
	return Quality.tierCfg(cfg, tierName())
end

local function reducedMotion(): boolean
	local ok, v = pcall(function()
		return Store.settings.reducedMotion == true
	end)
	return ok and v == true
end

local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "SpruceEffects"
	f.Parent = workspace
	folder = f
	return f
end

-- ------------------------------------------------------------------ pool

local function newPart(): BasePart
	local p = Instance.new("Part")
	p.Name = "Fx"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.CFrame = PARK
	local pe = Instance.new("ParticleEmitter")
	pe.Enabled = false
	pe.Rate = 0
	pe.Texture = TEXTURES.sparkle
	pe.Parent = p
	return p
end

local function acquire(): BasePart
	local p = table.remove(pool) or newPart()
	p.Parent = getFolder()
	return p
end

local function release(p: BasePart)
	if p.Parent == nil and table.find(pool, p) then
		return
	end
	for _, ch in p:GetChildren() do
		if not ch:IsA("ParticleEmitter") then
			ch:Destroy()
		end
	end
	local pe = p:FindFirstChildOfClass("ParticleEmitter")
	if pe then
		pe:Clear()
	end
	p.Transparency = 1
	p.Material = Enum.Material.SmoothPlastic
	p.Shape = Enum.PartType.Block
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.CFrame = PARK
	if #pool < (tierCfg().poolSize or 16) then
		p.Parent = nil
		table.insert(pool, p)
	else
		p:Destroy()
	end
end

local function releaseLater(parts: { BasePart }, seconds: number)
	task.delay(seconds, function()
		for _, p in parts do
			release(p)
		end
	end)
end

-- ------------------------------------------------------------------ anchors

local function cameraPoint(offset: { number }?): Vector3
	local cam = workspace.CurrentCamera
	local o = offset or { 0, 0, -12 }
	if not cam then
		return Vector3.new(o[1], o[2], o[3])
	end
	return (cam.CFrame * CFrame.new(o[1], o[2], o[3])).Position
end

local function characterPoint(): Vector3?
	local ch = Players.LocalPlayer and Players.LocalPlayer.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

local function resolveAt(at: any, plan: any): (Vector3?, Vector3?)
	-- returns (point, size) — size for Models / parts
	local t = typeof(at)
	if t == "Vector3" then
		return at, nil
	elseif t == "CFrame" then
		return (at :: CFrame).Position, nil
	elseif t == "Instance" then
		if at:IsA("Model") and at.Parent then
			local ok, cf, size = pcall(function()
				return (at :: Model):GetBoundingBox()
			end)
			if ok then
				return cf.Position, size
			end
		elseif at:IsA("BasePart") and at.Parent then
			return at.Position, at.Size
		end
		return nil, nil
	end
	if plan.anchor == "camera" then
		return cameraPoint(plan.cameraOffset), nil
	end
	return characterPoint() or cameraPoint(plan.cameraOffset), nil
end

-- ------------------------------------------------------------------ primitives

local function configure(pe: ParticleEmitter, plan: any, color: string)
	local s0, s1 = plan.size[1], plan.size[2]
	local mid = (s0 + s1) / 2
	local env = math.max(0, (s1 - s0) / 2)
	pe.Texture = TEXTURES[plan.texture or "sparkle"] or TEXTURES.sparkle
	pe.Color = ColorSequence.new(c3(color))
	pe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, mid, env),
		NumberSequenceKeypoint.new(1, mid * 0.25, 0),
	})
	local tr = plan.transparency or 0
	pe.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, tr),
		NumberSequenceKeypoint.new(0.7, math.min(1, tr + 0.15)),
		NumberSequenceKeypoint.new(1, 1),
	})
	pe.Lifetime = NumberRange.new(plan.lifetime[1], plan.lifetime[2])
	pe.Speed = NumberRange.new(plan.speed[1], plan.speed[2])
	local spread = plan.spread or 180
	pe.SpreadAngle = Vector2.new(spread, spread)
	pe.Drag = plan.drag or 0
	pe.Acceleration = Vector3.new(0, plan.gravity or 0, 0)
	pe.LightEmission = plan.lightEmission or 0
	local rs = plan.rotSpeed or { -60, 60 }
	pe.RotSpeed = NumberRange.new(if plan.motion then rs[1] else 0, if plan.motion then rs[2] else 0)
	pe.Rotation = NumberRange.new(0, 360)
	pe.EmissionDirection = Enum.NormalId.Top
	pe.LockedToPart = false
end

local function colorsOf(plan: any, opts: any): { string }
	if plan.useOptColor and opts and Grade.isHex(opts.color) then
		return { opts.color, "#FFFFFF" }
	end
	return plan.colors or { "#FFFFFF" }
end

-- Emits `count` particles at `pos`, split across the plan's colours
-- (one pooled emitter per colour, max 4). Returns the parts used.
local function burst(plan: any, pos: Vector3, count: number, colors: { string }): { BasePart }
	local used: { BasePart } = {}
	local n = math.min(#colors, 4)
	if count <= 0 or n == 0 then
		return used
	end
	local per = math.max(1, math.floor(count / n + 0.5))
	for i = 1, n do
		local p = acquire()
		p.CFrame = CFrame.new(pos)
		local pe = p:FindFirstChildOfClass("ParticleEmitter") :: ParticleEmitter
		configure(pe, plan, colors[i])
		pe:Emit(per)
		table.insert(used, p)
	end
	return used
end

local function begin(plan: any): boolean
	if active >= (tierCfg().maxActiveEffects or 8) then
		return false
	end
	active += 1
	task.delay(plan.lifetimeMax + 0.1, function()
		active = math.max(0, active - 1)
	end)
	return true
end

-- Runs fn(alpha 0..1) every frame for `duration` seconds, then done().
local function animate(duration: number, fn: (number) -> boolean?, done: (() -> ())?)
	local t0 = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.Heartbeat:Connect(function()
		local a = math.clamp((os.clock() - t0) / math.max(duration, 0.01), 0, 1)
		local stop = fn(a)
		if a >= 1 or stop then
			conn:Disconnect()
			if done then
				done()
			end
		end
	end)
end

-- ------------------------------------------------------------------ effects

local function playPop(plan: any, at: any, pos: Vector3, size: Vector3?)
	local base = if size then pos - Vector3.new(0, size.Y / 2, 0) else pos
	releaseLater(burst(plan, base, plan.count, plan.colors or { "#FFFFFF" }), plan.lifetimeMax)
	if typeof(at) ~= "Instance" or not at:IsA("Model") or not plan.motion then
		return
	end
	local model = at :: Model
	local ok, scale = pcall(function()
		return popping[model] or model:GetScale()
	end)
	if not ok then
		return
	end
	popping[model] = scale
	local from, over = plan.from or 0.6, plan.overshoot or 1.08
	animate(plan.duration or 0.3, function(a)
		if model.Parent == nil then
			return true
		end
		local s = if a < 0.6
			then Grade.lerp(from, over, Grade.ease(a / 0.6))
			else Grade.lerp(over, 1, Grade.ease((a - 0.6) / 0.4))
		pcall(model.ScaleTo, model, scale * s)
		return false
	end, function()
		if model.Parent then
			pcall(model.ScaleTo, model, scale)
		end
		popping[model] = nil
	end)
end

local function playBurst(plan: any, pos: Vector3, opts: any)
	local p = pos + Vector3.new(0, plan.rise or 0, 0)
	releaseLater(burst(plan, p, plan.count, colorsOf(plan, opts)), plan.lifetimeMax)
end

local function playTrail(plan: any, pos: Vector3, size: Vector3?, opts: any)
	local colors = colorsOf(plan, opts)
	local radius = plan.orbitRadius or 1.5
	if size then
		radius = math.max(radius, math.max(size.X, size.Z) * 0.55)
	end
	if not plan.motion then
		releaseLater(burst(plan, pos, plan.count, colors), plan.lifetimeMax)
		return
	end
	local p = acquire()
	local pe = p:FindFirstChildOfClass("ParticleEmitter") :: ParticleEmitter
	configure(pe, plan, colors[1])
	local steps = 8
	local per = math.max(1, math.floor(plan.count / steps + 0.5))
	local emitted = 0
	local h = if size then size.Y else 2
	animate(plan.duration or 0.6, function(a)
		local ang = a * math.pi * 2
		p.CFrame =
			CFrame.new(pos + Vector3.new(math.cos(ang) * radius, (a - 0.5) * h * 0.8, math.sin(ang) * radius))
		local target = math.floor(a * steps)
		while emitted < target do
			emitted += 1
			pe.Color = ColorSequence.new(c3(colors[(emitted % #colors) + 1]))
			pe:Emit(per)
		end
		return false
	end)
	releaseLater({ p }, plan.lifetimeMax + 0.1)
end

local function flash(p: BasePart, color: string, f: any)
	if not f then
		return
	end
	local l = Instance.new("PointLight")
	l.Color = c3(color)
	l.Range = f.range or 30
	l.Brightness = f.brightness or 3
	l.Shadows = false
	l.Parent = p
	TweenService
		:Create(l, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 })
		:Play()
end

local function playFireworks(plan: any, pos: Vector3)
	local colors = plan.colors or { "#FFFFFF" }
	for b = 1, plan.bursts do
		task.delay((b - 1) * (plan.interval or 0.4), function()
			local r = plan.radius or 20
			local rise = plan.rise or { 24, 32 }
			local start = pos + Vector3.new(rng:NextNumber(-r, r), 0, rng:NextNumber(-r * 0.3, r * 0.3))
			local top = start + Vector3.new(0, rng:NextNumber(rise[1], rise[2]), 0)
			local color = colors[rng:NextInteger(1, #colors)]
			local shell = acquire()
			shell.Shape = Enum.PartType.Ball
			shell.Material = Enum.Material.Neon
			shell.Color = c3(color)
			shell.Size = Vector3.new(0.6, 0.6, 0.6)
			shell.Transparency = 0
			shell.CFrame = CFrame.new(start)
			animate(plan.riseSeconds or 0.6, function(a)
				shell.CFrame = CFrame.new(start:Lerp(top, 1 - (1 - a) * (1 - a)))
				return false
			end, function()
				shell.Transparency = 1
				local pe = shell:FindFirstChildOfClass("ParticleEmitter") :: ParticleEmitter
				configure(pe, plan, color)
				pe:Emit(plan.count)
				flash(shell, color, plan.flash)
				releaseLater({ shell }, plan.lifetime[2] + 0.2)
			end)
		end)
	end
end

local function playSweep(plan: any, pos: Vector3, size: Vector3?)
	local height = plan.height or 30
	local centre = if size then pos - Vector3.new(0, size.Y / 2, 0) else pos
	local top = centre + Vector3.new(0, height, 0)
	local p = acquire()
	local light = Instance.new("SpotLight")
	light.Face = Enum.NormalId.Bottom
	light.Color = c3(plan.color or "#FFFFFF")
	light.Range = plan.range or 70
	light.Angle = plan.angle or 40
	light.Brightness = 0
	light.Shadows = false
	light.Parent = p
	local a0 = Instance.new("Attachment")
	a0.Parent = p
	local a1 = Instance.new("Attachment")
	a1.Parent = p
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Color = ColorSequence.new(c3(plan.color or "#FFFFFF"))
	local bt = plan.beamTransparency or 0.8
	beam.Transparency =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, bt), NumberSequenceKeypoint.new(1, 1) })
	local bw = plan.beamWidth or { 1.5, 16 }
	beam.Width0 = bw[1]
	beam.Width1 = bw[2]
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.Segments = 1
	beam.Parent = p
	local sweep = math.rad(plan.sweepDegrees or 60)
	local yaw = rng:NextNumber(0, math.pi * 2)
	local peak = plan.brightness or 6
	local duration = plan.duration or 1.8
	animate(duration + 0.6, function(a)
		local t = a * (duration + 0.6)
		local tilt = if plan.motion then sweep / 2 * (1 - Grade.ease(math.min(1, t / duration))) else 0
		local cf = CFrame.new(top) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(tilt, 0, 0)
		p.CFrame = cf
		local down = -cf.UpVector
		local dist = height / math.max(0.3, -down.Y)
		a1.WorldPosition = top + down * dist
		local fadeIn = math.min(1, t / 0.35)
		local fadeOut = if t > duration then 1 - (t - duration) / 0.6 else 1
		local k = math.clamp(math.min(fadeIn, fadeOut), 0, 1)
		light.Brightness = peak * k
		beam.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1 - (1 - bt) * k),
			NumberSequenceKeypoint.new(1, 1),
		})
		return false
	end, function()
		release(p)
	end)
end

local function playRays(plan: any, pos: Vector3, opts: any)
	local n = plan.rays or 8
	local parts: { BasePart } = {}
	for _i = 1, n do
		local r = acquire()
		r.Material = Enum.Material.Neon
		r.Color = c3(plan.color or "#FFE48A")
		r.Transparency = 0.2
		table.insert(parts, r)
	end
	local L, W = plan.length or 12, plan.width or 0.5
	local spin = math.rad(plan.spin or 90)
	local duration = plan.duration or 1.5
	animate(duration, function(a)
		local len = L * (if plan.motion then Grade.ease(math.min(1, a * 2)) else 1)
		local rot = if plan.motion then spin * a * duration else 0
		for i, r in parts do
			local ang = rot + (i - 1) / n * math.pi * 2
			r.Size = Vector3.new(W, W * 0.4, math.max(0.2, len))
			r.CFrame = CFrame.new(pos) * CFrame.Angles(0, ang, 0) * CFrame.new(0, 0, -len / 2 - 1)
			r.Transparency = 0.2 + 0.8 * Grade.ease(a)
		end
		return false
	end, function()
		for _, r in parts do
			release(r)
		end
	end)
	releaseLater(burst(plan, pos, plan.count, colorsOf(plan, opts)), plan.lifetimeMax)
end

-- ------------------------------------------------------------------ API

function Effects:play(name: string, at: any?, opts: any?): boolean
	if cfg == nil then
		return false
	end
	local plan = Fx.plan(cfg, name, tierName(), reducedMotion(), opts)
	if plan == nil then
		return false
	end
	local pos, size = resolveAt(at, plan)
	if pos == nil then
		return false
	end
	if not begin(plan) then
		return false
	end
	local ok, err = pcall(function()
		local kind = plan.kind
		if kind == "pop" then
			playPop(plan, at, pos :: Vector3, size)
		elseif kind == "trail" then
			playTrail(plan, pos :: Vector3, size, opts)
		elseif kind == "fireworks" then
			playFireworks(plan, pos :: Vector3)
		elseif kind == "sweep" then
			playSweep(plan, pos :: Vector3, size)
		elseif kind == "rays" then
			playRays(plan, pos :: Vector3, opts)
		else
			playBurst(plan, pos :: Vector3, opts)
		end
	end)
	if not ok then
		warn("[Effects] " .. name .. ": " .. tostring(err))
	end
	return ok
end

-- ------------------------------------------------------------------ hooks

local function myRoomItem(uid: number): Model?
	local B = registry.Build
	if B and type(B.getItemModel) == "function" then
		local ok, im = pcall(B.getItemModel, B, uid)
		if ok then
			return im
		end
	end
	local m = workspace:FindFirstChild("MyRoom")
	local items = m and m:FindFirstChild("Items")
	local im = items and items:FindFirstChild(tostring(uid))
	return if im and im:IsA("Model") then im else nil
end

local function remember(uid: number)
	local m = myRoomItem(uid)
	if m then
		local ok, cf = pcall(m.GetPivot, m)
		if ok then
			lastPos[uid] = cf.Position
		end
	end
end

local function onRoomChanged(room: any)
	local snap = RoomDiff.snapshot(room)
	local d = RoomDiff.diff(prevSnap, snap, cfg.maxBatchEffects or 3)
	prevSnap = snap
	-- let the Build controller update the rendered model first
	task.defer(function()
		task.wait()
		if d.bulk then
			lastPos = {}
			for uid in snap.items do
				remember(uid)
			end
			return
		end
		for _, uid in d.removed do
			local p = lastPos[uid]
			lastPos[uid] = nil
			if p then
				Effects:play("remove_poof", p)
			end
		end
		for _, uid in d.placed do
			remember(uid)
			local m = myRoomItem(uid)
			if m then
				Effects:play("place_pop", m)
			end
		end
		for _, uid in d.moved do
			remember(uid)
		end
		for _, uid in d.recolored do
			local m = myRoomItem(uid)
			if m then
				Effects:play("recolor_sparkle", m, { color = d.colors[uid] })
			end
		end
	end)
end

local function tourTarget(index: number): any
	local stage = workspace:FindFirstChild("SpruceUpTourStage")
	local m = stage and stage:FindFirstChild("TourRoom" .. index)
	if m and m:IsA("Model") then
		return m
	end
	local ok, ui = pcall(Config.get, "ui")
	if ok and ui.tour and ui.tour.stageOrigin then
		local o = ui.tour.stageOrigin
		local off = cfg.hub.tourStage.centerOffset
		-- same stage slot as Tour's originFor(index): index % 4
		return Vector3.new(
			o[1] + (index % 4) * ui.tour.stageSpacing + off[1] * 0.5,
			o[2],
			o[3] + off[2] * 0.5
		)
	end
	return nil
end

local function stopTour()
	if tourConn then
		tourConn:Disconnect()
		tourConn = nil
	end
	tourIndex = nil
end

local function startTour()
	stopTour()
	if not (Store and TourClock and type(Store.tour) == "table") then
		return
	end
	local slots = TourClock.sorted(Store.tour)
	local acc = 0
	tourConn = RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < 0.2 then
			return
		end
		acc = 0
		local st = TourClock.at(slots, Store.now(), 0)
		if st.status == "room" and st.index ~= tourIndex and st.elapsed < 2 then
			tourIndex = st.index
			local idx = st.index :: number
			task.delay(0.3, function()
				-- Tour indexes its stage by slot index (index % 4 picks the stage)
				local target = tourTarget(idx)
				if target then
					Effects:play("spotlight_sweep", target)
				end
			end)
		elseif st.status == "final" then
			stopTour()
		end
	end)
end

local function onResults(result: any)
	Effects:play("confetti")
	Effects:play("fireworks")
	local me = Players.LocalPlayer and Players.LocalPlayer.UserId
	if type(result) == "table" and type(result.entries) == "table" then
		for _, e in result.entries do
			if e.ownerUserId == me and type(e.rank) == "number" and e.rank <= 3 then
				task.delay(0.8, function()
					Effects:play("confetti")
				end)
			end
		end
	end
end

function Effects:Init(reg: any)
	registry = reg
	cfg = Config.get("visuals")
	local UI = Client:FindFirstChild("ui") or Client:WaitForChild("ui", 5)
	Store = tryRequire(UI, "Store")
	local SharedUI = Shared:FindFirstChild("UI")
	TourClock = tryRequire(SharedUI, "TourClock")
end

function Effects:Start()
	local Build = registry.Build
	if Build and Build.RoomChanged then
		Build.RoomChanged:connect(function(room)
			local ok, err = pcall(onRoomChanged, room)
			if not ok then
				warn("[Effects] room diff: " .. tostring(err))
			end
		end)
	end
	if not Store then
		return
	end
	Store.Tour:connect(function()
		if Store.phaseName() == "Tour" then
			startTour()
		end
	end)
	Store.PhaseChanged:connect(function(info)
		if info and info.phase == "Tour" then
			startTour()
		else
			stopTour()
		end
		if info and info.phase == "Intermission" then
			prevSnap = nil
		end
	end)
	Store.Results:connect(onResults)
	Store.Bus:connect(function(name: string, arg: any)
		if name == "tutorial" and arg == "rate" and Store.phaseName() == "Tour" then
			Effects:play("vote_burst", nil, { stars = 3 })
		end
	end)
	Store.WalletChanged:connect(function(w: any, prev: any)
		if
			type(w) == "table"
			and type(prev) == "table"
			and type(w.level) == "number"
			and type(prev.level) == "number"
		then
			if w.level > prev.level then
				Effects:play("level_up")
			end
		end
	end)
	if Store.phaseName() == "Tour" then
		startTour()
	end
end

return Effects
