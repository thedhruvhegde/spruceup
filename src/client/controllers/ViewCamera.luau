--!strict
--[[
	ViewCamera — the builder's camera while building (Build turns it on and off). The maths is
	the pure Shared/Input/CameraRig; motion uses critically damped Shared/Input/Spring springs.
	Reduced motion (UI Theme setting) cuts straight to the target instead of gliding.

	It never fights the UI's Camera controller: while Camera:isOwned() (tour, highlight reel,
	photo mode) it does not touch workspace.CurrentCamera, and when ownership comes back it
	cuts to its own pose.

	API
	  ViewCamera:setMode(mode, opts?) -> boolean
	      mode = "orbit" | "corner" | "top" | "walk" | "wall" | "showcase"
	      opts = { corner = 0..3?, wall = wallIndex?, instant = boolean? }
	  ViewCamera:getMode() -> string            ViewCamera.MODES (index = keys 1..6)
	  ViewCamera.ModeChanged(mode, previous)
	  ViewCamera:faceWall(i)                    "wall" mode facing wall i (used for painting)
	  ViewCamera:focus(uid)                     frame a placed item (double-tap / F)
	  ViewCamera:cycleMode(dir)                 next / previous mode
	  ViewCamera:rotateStep(dir)                quarter turn (corner mode: next preset)
	  ViewCamera:zoom(delta)                    + = closer (wheel / gamepad)
	  ViewCamera:look(dx, dy)                   gamepad right stick (per-frame, already * dt)
	  ViewCamera:gesture(g)                     camera part of a touch / mouse gesture (Build routes)
	  ViewCamera:setEnabled(on)  ViewCamera:isEnabled()   ViewCamera:isDriving() (enabled and not deferred)
	  ViewCamera:getPose() -> CameraRig.Pose?   room-local
	  ViewCamera:setRoom(geometry, origin: CFrame, gridUnit)   ViewCamera:setRoomModel(model?)
	DecorTools integration: entering a canvas faces that wall; leaving it restores the previous mode.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local InputShared = Shared:WaitForChild("Input")
local CameraRig = require(InputShared:WaitForChild("CameraRig")) :: any
local Spring = require(InputShared:WaitForChild("Spring")) :: any

local ViewCamera = { Priority = 25 }
ViewCamera.ModeChanged = Signal.new()
ViewCamera.MODES = CameraRig.MODES

local BIND = "SpruceUpViewCamera"
local CUTAWAY_ALPHA = 0.85
local CUTAWAY_PERIOD = 0.1
local SHOWCASE_CUT_SECONDS = 4

local cfg: any = {}
local Input: any = nil
local CameraCtl: any = nil
local DecorTools: any = nil
local Build: any = nil
local Theme: any = nil

local enabled = false
local deferred = false
local snapNext = true
local mode = "orbit"
local returnMode: string? = nil
local corner = 0
local wallIndex = 0

local geo: any = nil
local origin: CFrame? = nil
local unit = 0.5
local bounds: any = nil
local roomModel: Model? = nil

local target: any = nil -- CameraRig.Pose (room-local)
local sFocus: any = nil
local sYaw: any = nil
local sPitch: any = nil
local sDist: any = nil
local sFov: any = nil

local showcaseTimer = 0
local cutTimer = 0
local cutParts: { { part: BasePart, kind: string } } = {}
local cutState: { [BasePart]: number } = {}
local cutDirty = true

-- ------------------------------------------------------------ helpers

local function reduced(): boolean
	if Theme and type(Theme.reducedMotion) == "function" then
		local ok, r = pcall(Theme.reducedMotion)
		return ok and r == true
	end
	return false
end

local function camOwnedElsewhere(): boolean
	if CameraCtl and type(CameraCtl.isOwned) == "function" then
		local ok, owned = pcall(CameraCtl.isOwned, CameraCtl)
		return ok and owned == true
	end
	return false
end

local function aspect(): number
	local cam = Workspace.CurrentCamera
	if cam and cam.ViewportSize.Y > 0 then
		return cam.ViewportSize.X / cam.ViewportSize.Y
	end
	return 16 / 9
end

local function viewportH(): number
	local cam = Workspace.CurrentCamera
	return if cam then math.max(cam.ViewportSize.Y, 1) else 720
end

local function ensureSprings()
	if target == nil then
		return
	end
	if sFocus == nil then
		local omega = cfg.springOmega or 14
		sFocus = Spring.vector({ target.focus.x, target.focus.y, target.focus.z }, omega)
		sYaw = Spring.new(target.yaw, omega, true)
		sPitch = Spring.new(target.pitch, omega)
		sDist = Spring.new(target.distance, cfg.zoomOmega or 10)
		sFov = Spring.new(target.fov, cfg.zoomOmega or 10)
	end
end

local function pushTarget()
	if target == nil or sFocus == nil then
		return
	end
	sFocus.target = { target.focus.x, target.focus.y, target.focus.z }
	-- keep the yaw target continuous with the current value (shortest way round)
	sYaw.target = sYaw.value + Spring.wrapAngle(target.yaw - sYaw.value)
	target.yaw = sYaw.target
	sPitch.target = target.pitch
	sDist.target = target.distance
	sFov.target = target.fov
end

local function snapAll()
	if sFocus == nil then
		return
	end
	pushTarget()
	sFocus:snap()
	sYaw:snap()
	sPitch:snap()
	sDist:snap()
	sFov:snap()
end

local function clampTarget()
	if target and bounds then
		target = CameraRig.clamp(mode, target, bounds, cfg)
		if mode == "wall" then
			target.distance = math.max(target.distance, 1)
		end
	end
end

local function wallFor(i: number): any
	if geo == nil then
		return nil
	end
	for _, w in geo.walls do
		if w.index == i then
			return {
				a = { x = w.a.x * unit, z = w.a.z * unit },
				b = { x = w.b.x * unit, z = w.b.z * unit },
				normal = { x = w.normal.x, z = w.normal.z },
				height = math.min(w.height, w.heightEnd) * unit,
			}
		end
	end
	return nil
end

-- The wall most in front of the current view (used when "wall" is chosen without an index).
local function facingWall(): number
	if geo == nil or target == nil then
		return 1
	end
	local l = CameraRig.look(target.yaw, 0)
	local best, bestDot = 1, -math.huge
	for _, w in geo.walls do
		-- looking at a wall means looking against its inward normal
		local d = -(w.normal.x * l.x + w.normal.z * l.z)
		if d > bestDot then
			best, bestDot = w.index, d
		end
	end
	return best
end

local function presetFor(m: string, opts: any?): any
	if bounds == nil then
		return nil
	end
	if m == "wall" then
		local w = wallFor(wallIndex)
		if w then
			return CameraRig.wallPose(w, bounds, cfg, aspect())
		end
		return CameraRig.preset("orbit", bounds, cfg, { from = target })
	end
	local o = table.clone(opts or {})
	o.from = target
	o.corner = corner
	o.aspect = aspect()
	if m == "orbit" and target and (mode == "top" or mode == "walk" or mode == "wall") then
		o.from = nil -- coming back from a special view: start from the default framing
	end
	return CameraRig.preset(m, bounds, cfg, o)
end

-- ------------------------------------------------------------ cutaway

local function scanCutaway()
	cutDirty = false
	for p in cutState do
		if p.Parent then
			p.LocalTransparencyModifier = 0
		end
	end
	table.clear(cutState)
	table.clear(cutParts)
	local m = roomModel
	if m == nil or m.Parent == nil then
		return
	end
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			local n = d.Name
			local inItems = d:FindFirstAncestor("Items") ~= nil
			if not inItems then
				if n == "Ceiling" then
					table.insert(cutParts, { part = d, kind = "ceiling" })
				elseif
					string.sub(n, 1, 4) == "Wall"
					or n == "Corner"
					or d:GetAttribute("DecorWallIndex") ~= nil
					-- Decor baseboard / wainscot / crown trims, tagged by the Room Renderer
					or CollectionService:HasTag(d, "SpruceWallTrim")
				then
					table.insert(cutParts, { part = d, kind = "wall" })
				end
			end
		end
	end
end

local function setLtm(p: BasePart, a: number)
	if cutState[p] ~= a then
		cutState[p] = a
		p.LocalTransparencyModifier = a
	end
end

local function updateCutaway(camPos: Vector3)
	if cutDirty then
		scanCutaway()
	end
	local o = origin
	if o == nil or bounds == nil then
		return
	end
	local inside = mode == "walk" or mode == "wall"
	local c = Vector3.new((bounds.minX + bounds.maxX) / 2, 0, (bounds.minZ + bounds.maxZ) / 2)
	local camL = (o :: CFrame):PointToObjectSpace(camPos)
	local toCam = Vector3.new(camL.X - c.X, 0, camL.Z - c.Z)
	local ext = math.max(bounds.maxX - bounds.minX, bounds.maxZ - bounds.minZ, 1)
	for _, e in cutParts do
		local p = e.part
		if p.Parent == nil then
			cutDirty = true
		elseif inside then
			setLtm(p, 0)
		elseif e.kind == "ceiling" then
			setLtm(p, 1)
		elseif mode == "top" then
			setLtm(p, 0)
		else
			local pl = (o :: CFrame):PointToObjectSpace(p.Position)
			local rel = Vector3.new(pl.X - c.X, 0, pl.Z - c.Z)
			local facing = toCam.Magnitude > 0.01
				and rel.Magnitude > ext * 0.2
				and rel:Dot(toCam.Unit) > rel.Magnitude * 0.35
			setLtm(p, if facing then CUTAWAY_ALPHA else 0)
		end
	end
end

local function clearCutaway()
	for p in cutState do
		if p.Parent then
			p.LocalTransparencyModifier = 0
		end
	end
	table.clear(cutState)
end

-- ------------------------------------------------------------ collision

local function hitDistance(fromW: Vector3, dirW: Vector3, maxD: number): number?
	local m = roomModel
	if m == nil or maxD <= 0 then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { m }
	local travelled = 0
	local start = fromW
	for _ = 1, 6 do
		local res = Workspace:Raycast(start, dirW * (maxD - travelled), params)
		if res == nil then
			return nil
		end
		local part = res.Instance
		local d = (res.Position - start).Magnitude
		local hidden = part:IsA("BasePart") and (part.Transparency >= 0.95 or (cutState[part] or 0) >= 0.5)
		if not hidden then
			return travelled + d
		end
		travelled += d + 0.05
		start = res.Position + dirW * 0.05
		if travelled >= maxD then
			return nil
		end
	end
	return nil
end

-- ------------------------------------------------------------ frame

local function step(dt: number)
	if not enabled or origin == nil or bounds == nil or target == nil then
		return
	end
	if camOwnedElsewhere() then
		deferred = true
		return
	end
	if deferred then
		deferred = false
		snapNext = true
	end
	local rm = reduced()
	if mode == "showcase" then
		if rm then
			showcaseTimer += dt
			if showcaseTimer >= SHOWCASE_CUT_SECONDS then
				showcaseTimer = 0
				target.yaw += math.pi / 2
				snapNext = true
			end
		else
			target.yaw += math.rad(cfg.showcaseSpeedDeg or 9) * dt
		end
	elseif mode == "walk" and Input and type(Input.getMoveVector) == "function" then
		local mv = Input:getMoveVector()
		if mv.Magnitude > 0 then
			target = CameraRig.walkMove(target, mv.X, mv.Y, dt, cfg)
		end
	end
	clampTarget()
	ensureSprings()
	pushTarget()
	if rm or snapNext then
		snapAll()
		snapNext = false
	else
		sFocus:update(dt)
		sYaw:update(dt)
		sPitch:update(dt)
		sDist:update(dt)
		sFov:update(dt)
	end
	local f = sFocus.value
	local pose = {
		focus = { x = f[1], y = f[2], z = f[3] },
		yaw = sYaw.value,
		pitch = sPitch.value,
		distance = sDist.value,
		fov = sFov.value,
	}
	local o = origin :: CFrame
	local focusW = o * Vector3.new(f[1], f[2], f[3])
	local l = CameraRig.look(pose.yaw, pose.pitch)
	local lookW = o:VectorToWorldSpace(Vector3.new(l.x, l.y, l.z))
	local dist = pose.distance
	if mode ~= "walk" and mode ~= "top" and dist > 0 then
		dist = CameraRig.clampZoomForHit(dist, hitDistance(focusW, -lookW, dist), cfg)
	end
	local camPos = focusW - lookW * dist
	local cam = Workspace.CurrentCamera
	if cam == nil then
		return
	end
	if cam.CameraType ~= Enum.CameraType.Scriptable then
		cam.CameraType = Enum.CameraType.Scriptable
	end
	cam.CFrame = CFrame.lookAt(camPos, camPos + lookW)
	cam.FieldOfView = math.clamp(pose.fov, 10, 100)
	cutTimer += dt
	if cutTimer >= CUTAWAY_PERIOD then
		cutTimer = 0
		updateCutaway(camPos)
	end
end

-- ------------------------------------------------------------ API

function ViewCamera:getMode(): string
	return mode
end

function ViewCamera:isEnabled(): boolean
	return enabled
end

function ViewCamera:isDriving(): boolean
	return enabled and not camOwnedElsewhere()
end

function ViewCamera:getPose(): any
	return if target then CameraRig.copy(target) else nil
end

function ViewCamera:setMode(m: string, opts: any?): boolean
	if not CameraRig.isMode(m) then
		return false
	end
	local o = opts or {}
	local prev = mode
	if m == "corner" then
		if type(o.corner) == "number" then
			corner = o.corner % 4
		elseif prev == "corner" then
			corner = (corner + 1) % 4
		end
	elseif m == "wall" then
		wallIndex = if type(o.wall) == "number" then o.wall else facingWall()
	end
	if m ~= "wall" then
		returnMode = nil
	end
	local p = presetFor(m, o) -- before `mode` changes: the preset looks at where we come from
	mode = m
	if p then
		target = p
		clampTarget()
	end
	showcaseTimer = 0
	if o.instant then
		snapNext = true
	end
	if Input and type(Input.setStickMode) == "function" then
		Input:setStickMode(if m == "walk" then "move" else "nudge")
	end
	cutTimer = CUTAWAY_PERIOD -- refresh cutaway next frame
	if prev ~= m or m == "corner" or m == "wall" then
		ViewCamera.ModeChanged:fire(m, prev)
	end
	return true
end

function ViewCamera:cycleMode(dir: number)
	local i = table.find(CameraRig.MODES, mode) or 1
	local n = #CameraRig.MODES
	local nextI = ((i - 1 + (if dir < 0 then -1 else 1)) % n) + 1
	ViewCamera:setMode(CameraRig.MODES[nextI])
end

function ViewCamera:faceWall(i: number): boolean
	if mode ~= "wall" then
		returnMode = mode
	end
	local keep = returnMode
	local ok = ViewCamera:setMode("wall", { wall = i })
	returnMode = keep
	return ok
end

function ViewCamera:focus(uid: number): boolean
	if Build == nil or type(Build.getItemFocus) ~= "function" or target == nil then
		return false
	end
	local pos, radius = Build:getItemFocus(uid)
	if pos == nil then
		return false
	end
	if mode == "walk" or mode == "top" or mode == "wall" or mode == "showcase" then
		ViewCamera:setMode("orbit")
	end
	target = CameraRig.focusOn(target, { x = pos.X, y = pos.Y, z = pos.Z }, radius or 1, cfg)
	clampTarget()
	return true
end

function ViewCamera:rotateStep(dir: number)
	if target == nil then
		return
	end
	local d = if dir < 0 then -1 else 1
	if mode == "corner" then
		corner = (corner + d) % 4
		target.yaw = math.pi / 4 + corner * math.pi / 2
	elseif mode ~= "wall" then
		target.yaw += d * math.pi / 2
	end
end

function ViewCamera:zoom(delta: number)
	if target == nil then
		return
	end
	if mode == "walk" then
		target = CameraRig.walkMove(target, 0, delta, 0.15, cfg)
	else
		target.distance *= math.max(0.2, 1 - delta * (cfg.wheelZoomStep or 0.12))
	end
	clampTarget()
end

function ViewCamera:look(dx: number, dy: number)
	if target == nil then
		return
	end
	local k = math.rad(cfg.gamepadOrbitDegPerSec or 120)
	if mode == "walk" or mode == "wall" then
		target.yaw -= dx * k
		target.pitch -= dy * k
	else
		target.yaw -= dx * k
		target.distance *= math.max(0.2, 1 - dy * (cfg.gamepadZoomPerSec or 1.4))
	end
	clampTarget()
end

function ViewCamera:gesture(g: any)
	if target == nil or type(g) ~= "table" then
		return
	end
	local t = g.type
	if t == "drag" or t == "look" then
		local d = g.delta
		if type(d) ~= "table" then
			return
		end
		if mode == "walk" then
			target = CameraRig.lookDrag(target, -d.x, -d.y, cfg)
		elseif mode == "top" or mode == "wall" then
			target = CameraRig.pan(target, d.x, d.y, viewportH())
		else
			target = CameraRig.orbitDrag(target, d.x, d.y, cfg)
		end
	elseif t == "pinch" and type(g.scaleDelta) == "number" then
		if mode == "walk" then
			target = CameraRig.walkMove(target, 0, (g.scaleDelta - 1) * 8, 0.1, cfg)
		else
			target = CameraRig.pinch(target, g.scaleDelta, cfg)
		end
	elseif t == "twist" and type(g.angleDelta) == "number" then
		if mode ~= "wall" and mode ~= "top" then
			target = CameraRig.twist(target, g.angleDelta)
		elseif mode == "top" then
			target.yaw += g.angleDelta
		end
	elseif t == "pan" and type(g.delta) == "table" then
		if mode == "walk" then
			target = CameraRig.walkMove(target, -g.delta.x * 0.02, g.delta.y * 0.02, 1, cfg)
		else
			target = CameraRig.pan(target, g.delta.x, g.delta.y, viewportH())
		end
	end
	clampTarget()
end

function ViewCamera:setRoom(geometry: any, o: CFrame?, gridUnit: number?)
	geo = geometry
	origin = o
	unit = gridUnit or unit
	if geo == nil then
		bounds = nil
		return
	end
	local b = geo.bounds
	bounds = {
		minX = b.minX * unit,
		minZ = b.minZ * unit,
		maxX = b.maxX * unit,
		maxZ = b.maxZ * unit,
		floorY = 0,
		ceilingY = (geo.ceilingHeight or 24) * unit,
	}
	if target == nil then
		target = presetFor(mode, nil)
		snapNext = true
	end
	clampTarget()
	cutDirty = true
end

function ViewCamera:setRoomModel(model: Model?)
	if roomModel ~= model then
		clearCutaway()
	end
	roomModel = model
	cutDirty = true
end

function ViewCamera:markDirty()
	cutDirty = true
end

function ViewCamera:setEnabled(on: boolean)
	if on == enabled then
		return
	end
	enabled = on
	snapNext = true
	if on then
		if target == nil and bounds then
			target = presetFor(mode, nil)
		end
		RunService:BindToRenderStep(BIND, Enum.RenderPriority.Camera.Value, step)
	else
		pcall(RunService.UnbindFromRenderStep, RunService, BIND)
		clearCutaway()
		if Input and type(Input.setStickMode) == "function" then
			Input:setStickMode("nudge")
		end
		local cam = Workspace.CurrentCamera
		if cam and not camOwnedElsewhere() then
			cam.CameraType = Enum.CameraType.Custom
			cam.FieldOfView = cfg.fov or 70
		end
	end
end

-- ------------------------------------------------------------ lifecycle

function ViewCamera:Init(registry: any)
	Input = registry.Input
	CameraCtl = registry.Camera
	DecorTools = registry.DecorTools
	Build = registry.Build
	local ok, data = pcall(Config.get, "input")
	cfg = if ok and type(data) == "table" and type(data.camera) == "table" then data.camera else {}
	local okT, T = pcall(function()
		return (require :: any)(script.Parent.Parent:WaitForChild("ui"):WaitForChild("Theme"))
	end)
	Theme = if okT then T else nil
end

function ViewCamera:Start()
	-- painting: one finger paints (DecorTools), two fingers move this camera (Build routes gestures)
	if DecorTools and DecorTools.Changed and type(DecorTools.Changed.connect) == "function" then
		DecorTools.Changed:connect(function(state: any)
			if type(state) ~= "table" then
				return
			end
			if state.active and type(state.wallIndex) == "number" and state.wallIndex > 0 then
				if mode ~= "wall" or wallIndex ~= state.wallIndex then
					ViewCamera:faceWall(state.wallIndex)
				end
			elseif not state.active and mode == "wall" and returnMode then
				local back = returnMode :: string
				returnMode = nil
				ViewCamera:setMode(back)
			end
		end)
	end
end

return ViewCamera
