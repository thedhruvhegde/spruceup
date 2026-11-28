--!strict
--[[
	Input/CameraRig — pure camera maths for the ViewCamera controller.

	A Pose is { focus = {x,y,z}, yaw, pitch, distance, fov } in ROOM-LOCAL studs (the plot origin
	frame). yaw 0 looks toward −Z, + yaw turns the view to the left as seen from above
	(right-handed, about +Y); pitch > 0 looks down. The camera sits at focus − look·distance, so
	walk mode is just distance = 0.

	  CameraRig.MODES                               { "orbit", "corner", "top", "walk", "wall", "showcase" }
	  CameraRig.look(yaw, pitch) -> Vec3            CameraRig.position(pose) -> Vec3
	  CameraRig.distanceRange(bounds, cfg) -> (min, max, default)
	  CameraRig.preset(mode, bounds, cfg, opts?) -> Pose     opts.corner (0..3), opts.aspect, opts.from (Pose)
	  CameraRig.wallPose(wall, bounds, cfg, aspect) -> Pose   wall = { a, b, normal (into room), height } studs
	  CameraRig.clamp(mode, pose, bounds, cfg) -> Pose        pitch, distance and focus limits for the mode
	  CameraRig.clampZoomForHit(desired, hitDistance?, cfg) -> number   collision-aware zoom
	  CameraRig.orbitDrag(pose, dxPx, dyPx, cfg) / pinch(pose, scaleDelta) / twist(pose, radians)
	  CameraRig.pan(pose, dxPx, dyPx, viewportH) / walkMove(pose, strafe, forward, dt, cfg)
	  CameraRig.focusOn(pose, point, radius, cfg) -> Pose
	bounds = { minX, minZ, maxX, maxZ, floorY, ceilingY } (studs, room-local)
]]

export type Vec3 = { x: number, y: number, z: number }
export type Pose = { focus: Vec3, yaw: number, pitch: number, distance: number, fov: number }
export type Bounds = {
	minX: number,
	minZ: number,
	maxX: number,
	maxZ: number,
	floorY: number,
	ceilingY: number,
}
export type Wall = {
	a: { x: number, z: number },
	b: { x: number, z: number },
	normal: { x: number, z: number },
	height: number,
}

local CameraRig = {}

CameraRig.MODES = { "orbit", "corner", "top", "walk", "wall", "showcase" }

local function num(cfg: any, key: string, default: number): number
	local val = cfg and cfg[key]
	return if type(val) == "number" then val else default
end

local function rad(cfg: any, key: string, defaultDeg: number): number
	return math.rad(num(cfg, key, defaultDeg))
end

function CameraRig.isMode(m: any): boolean
	return type(m) == "string" and table.find(CameraRig.MODES, m) ~= nil
end

function CameraRig.look(yaw: number, pitch: number): Vec3
	local cp = math.cos(pitch)
	return { x = -math.sin(yaw) * cp, y = -math.sin(pitch), z = -math.cos(yaw) * cp }
end

function CameraRig.position(p: Pose): Vec3
	local l = CameraRig.look(p.yaw, p.pitch)
	return {
		x = p.focus.x - l.x * p.distance,
		y = p.focus.y - l.y * p.distance,
		z = p.focus.z - l.z * p.distance,
	}
end

function CameraRig.copy(p: Pose): Pose
	return {
		focus = { x = p.focus.x, y = p.focus.y, z = p.focus.z },
		yaw = p.yaw,
		pitch = p.pitch,
		distance = p.distance,
		fov = p.fov,
	}
end

local function centre(b: Bounds): Vec3
	return { x = (b.minX + b.maxX) / 2, y = b.floorY, z = (b.minZ + b.maxZ) / 2 }
end

local function extent(b: Bounds): number
	return math.max(b.maxX - b.minX, b.maxZ - b.minZ, 1)
end

function CameraRig.distanceRange(b: Bounds, cfg: any): (number, number, number)
	local size = extent(b)
	local mn = num(cfg, "minDistance", 8)
	local mx = math.max(mn + 1, size * num(cfg, "maxDistanceFactor", 2.6) + mn)
	local def = math.clamp(size * num(cfg, "defaultDistanceFactor", 1.4), mn, mx)
	return mn, mx, def
end

function CameraRig.pitchRange(mode: string, cfg: any): (number, number)
	if mode == "walk" then
		return rad(cfg, "walkMinPitchDeg", -60), rad(cfg, "walkMaxPitchDeg", 70)
	elseif mode == "top" then
		local p = rad(cfg, "topPitchDeg", 89)
		return p, p
	elseif mode == "wall" then
		return rad(cfg, "walkMinPitchDeg", -60), rad(cfg, "walkMaxPitchDeg", 70)
	end
	return rad(cfg, "minPitchDeg", 12), rad(cfg, "maxPitchDeg", 80)
end

function CameraRig.clampFocus(f: Vec3, b: Bounds, cfg: any): Vec3
	local pad = num(cfg, "boundsPaddingStuds", 2)
	return {
		x = math.clamp(f.x, b.minX - pad, b.maxX + pad),
		y = math.clamp(f.y, b.floorY, math.max(b.floorY, b.ceilingY)),
		z = math.clamp(f.z, b.minZ - pad, b.maxZ + pad),
	}
end

-- Eye position for walk mode: inside the room, eye height above the floor.
function CameraRig.clampWalk(f: Vec3, b: Bounds, cfg: any): Vec3
	local m = num(cfg, "walkWallMargin", 1.2)
	local eye = num(cfg, "eyeHeightStuds", 4.8)
	local cx, cz = (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2
	local x0, x1 = b.minX + m, b.maxX - m
	local z0, z1 = b.minZ + m, b.maxZ - m
	if x0 > x1 then
		x0, x1 = cx, cx
	end
	if z0 > z1 then
		z0, z1 = cz, cz
	end
	local y = math.min(b.floorY + eye, math.max(b.floorY + 1, b.ceilingY - 0.5))
	return { x = math.clamp(f.x, x0, x1), y = y, z = math.clamp(f.z, z0, z1) }
end

function CameraRig.clampZoomForHit(desired: number, hitDistance: number?, cfg: any): number
	local mn = math.min(num(cfg, "minDistance", 8), desired)
	if hitDistance == nil then
		return desired
	end
	local limit = (hitDistance :: number) - num(cfg, "collisionMargin", 0.75)
	if limit >= desired then
		return desired
	end
	-- never pull in closer than a quarter of the minimum: the camera may then see through a wall,
	-- which beats sitting inside the focus item
	return math.max(limit, mn * 0.25, 0.5)
end

function CameraRig.clamp(mode: string, p: Pose, b: Bounds, cfg: any): Pose
	local out = CameraRig.copy(p)
	local lo, hi = CameraRig.pitchRange(mode, cfg)
	out.pitch = math.clamp(out.pitch, lo, hi)
	if mode == "walk" then
		out.focus = CameraRig.clampWalk(out.focus, b, cfg)
		out.distance = 0
	elseif mode == "wall" then
		out.focus = CameraRig.clampFocus(out.focus, b, cfg)
	else
		local mn, mx = CameraRig.distanceRange(b, cfg)
		if mode == "top" then
			mx *= 3
		end
		out.distance = math.clamp(out.distance, mn, mx)
		out.focus = CameraRig.clampFocus(out.focus, b, cfg)
	end
	return out
end

local function topDistance(b: Bounds, cfg: any, aspect: number): number
	local fov = rad(cfg, "topFov", 22)
	local w = (b.maxX - b.minX) / math.max(aspect, 0.3)
	local d = b.maxZ - b.minZ
	local need = math.max(w, d) / 2 * num(cfg, "wallFitPadding", 1.15)
	return need / math.tan(fov / 2) + math.max(0, b.ceilingY - b.floorY)
end

function CameraRig.preset(mode: string, b: Bounds, cfg: any, opts: any?): Pose
	local o = opts or {}
	local c = centre(b)
	local _, _, def = CameraRig.distanceRange(b, cfg)
	local fov = num(cfg, "fov", 60)
	local from: Pose? = o.from
	if mode == "corner" then
		local k = (if type(o.corner) == "number" then o.corner else 0) % 4
		return {
			focus = c,
			yaw = math.pi / 4 + k * math.pi / 2,
			pitch = rad(cfg, "cornerPitchDeg", 38),
			distance = def,
			fov = fov,
		}
	elseif mode == "top" then
		return {
			focus = c,
			yaw = if from then from.yaw else 0,
			pitch = rad(cfg, "topPitchDeg", 89),
			distance = topDistance(b, cfg, if type(o.aspect) == "number" then o.aspect else 16 / 9),
			fov = num(cfg, "topFov", 22),
		}
	elseif mode == "walk" then
		return {
			focus = CameraRig.clampWalk(if from then from.focus else c, b, cfg),
			yaw = if from then from.yaw else 0,
			pitch = 0,
			distance = 0,
			fov = math.max(fov, 70),
		}
	elseif mode == "showcase" then
		return {
			focus = c,
			yaw = if from then from.yaw else math.pi / 4,
			pitch = rad(cfg, "showcasePitchDeg", 28),
			distance = def * 1.1,
			fov = fov,
		}
	end
	-- orbit (and the fallback for unknown modes)
	if from and from.distance > 0 then
		return CameraRig.clamp("orbit", from, b, cfg)
	end
	return { focus = c, yaw = math.pi / 4, pitch = math.rad(35), distance = def, fov = fov }
end

-- How far from point (x, z) along direction (nx, nz) until the bounds rectangle is left.
local function depthInside(x: number, z: number, nx: number, nz: number, b: Bounds): number
	local t = math.huge
	if nx > 1e-6 then
		t = math.min(t, (b.maxX - x) / nx)
	elseif nx < -1e-6 then
		t = math.min(t, (b.minX - x) / nx)
	end
	if nz > 1e-6 then
		t = math.min(t, (b.maxZ - z) / nz)
	elseif nz < -1e-6 then
		t = math.min(t, (b.minZ - z) / nz)
	end
	return if t == math.huge then 0 else math.max(0, t)
end

function CameraRig.wallPose(w: Wall, b: Bounds, cfg: any, aspect: number): Pose
	local mx, mz = (w.a.x + w.b.x) / 2, (w.a.z + w.b.z) / 2
	local nlen = math.sqrt(w.normal.x ^ 2 + w.normal.z ^ 2)
	local nx, nz = w.normal.x / math.max(nlen, 1e-6), w.normal.z / math.max(nlen, 1e-6)
	local width = math.sqrt((w.b.x - w.a.x) ^ 2 + (w.b.z - w.a.z) ^ 2)
	local height = math.max(w.height, 1)
	local pad = num(cfg, "wallFitPadding", 1.15)
	local fov = rad(cfg, "fov", 60)
	local hHalf = math.atan(math.tan(fov / 2) * math.max(aspect, 0.3))
	local need = math.max(width * pad / 2 / math.tan(hHalf), height * pad / 2 / math.tan(fov / 2))
	local depth = depthInside(mx, mz, nx, nz, b) - num(cfg, "collisionMargin", 0.75)
	local dist = need
	local outFov = math.deg(fov)
	if depth > 0.5 and need > depth then
		-- room too shallow: stand at the back and widen the lens instead of leaving the room
		dist = depth
		local vNeed = 2 * math.atan(height * pad / 2 / dist)
		local hNeed = 2 * math.atan(math.tan(math.atan(width * pad / 2 / dist)) / math.max(aspect, 0.3))
		outFov = math.clamp(math.deg(math.max(vNeed, hNeed)), math.deg(fov), 85)
	end
	return {
		focus = { x = mx, y = b.floorY + height * num(cfg, "wallHeightFraction", 0.5), z = mz },
		yaw = math.atan2(nx, nz),
		pitch = 0,
		distance = dist,
		fov = outFov,
	}
end

function CameraRig.orbitDrag(p: Pose, dx: number, dy: number, cfg: any): Pose
	local out = CameraRig.copy(p)
	local k = math.rad(num(cfg, "orbitDegPerPx", 0.35))
	out.yaw -= dx * k
	out.pitch += dy * k
	return out
end

function CameraRig.lookDrag(p: Pose, dx: number, dy: number, cfg: any): Pose
	local out = CameraRig.copy(p)
	local k = math.rad(num(cfg, "walkDegPerPx", 0.22))
	out.yaw += dx * k
	out.pitch += dy * k
	return out
end

function CameraRig.pinch(p: Pose, scaleDelta: number, cfg: any?): Pose
	local out = CameraRig.copy(p)
	local s = math.max(scaleDelta, 1e-3) ^ num(cfg, "pinchZoomPower", 1)
	out.distance = out.distance / s
	return out
end

function CameraRig.twist(p: Pose, radians: number): Pose
	local out = CameraRig.copy(p)
	out.yaw += radians -- clockwise finger twist turns the room clockwise on screen
	return out
end

-- Screen-space pan: moves the focus in the ground plane so content follows the fingers.
function CameraRig.pan(p: Pose, dx: number, dy: number, viewportH: number): Pose
	local out = CameraRig.copy(p)
	local worldPerPx = 2 * math.max(p.distance, 1) * math.tan(math.rad(p.fov) / 2) / math.max(viewportH, 1)
	local rx, rz = math.cos(p.yaw), -math.sin(p.yaw) -- camera right on the ground
	local fx, fz = -math.sin(p.yaw), -math.cos(p.yaw) -- camera forward on the ground
	-- dragging right moves content right => focus moves left; dragging down => focus forward
	out.focus = {
		x = p.focus.x - rx * dx * worldPerPx + fx * dy * worldPerPx,
		y = p.focus.y,
		z = p.focus.z - rz * dx * worldPerPx + fz * dy * worldPerPx,
	}
	return out
end

function CameraRig.walkMove(p: Pose, strafe: number, forward: number, dt: number, cfg: any): Pose
	local out = CameraRig.copy(p)
	local speed = num(cfg, "walkSpeed", 10) * dt
	local rx, rz = math.cos(p.yaw), -math.sin(p.yaw)
	local fx, fz = -math.sin(p.yaw), -math.cos(p.yaw)
	out.focus = {
		x = p.focus.x + (rx * strafe + fx * forward) * speed,
		y = p.focus.y,
		z = p.focus.z + (rz * strafe + fz * forward) * speed,
	}
	return out
end

function CameraRig.focusOn(p: Pose, point: Vec3, radius: number, cfg: any): Pose
	local out = CameraRig.copy(p)
	out.focus = { x = point.x, y = point.y, z = point.z }
	out.distance = math.max(num(cfg, "minDistance", 8), radius * 4)
	return out
end

return CameraRig
