--!strict
--[[
	UI/TourPath — cinematic camera shots for one room in the tour (pure).

	Three shots per room (brief §13):
	  1. wide   — establishing shot from a high inside corner, slow push-in
	  2. pan    — slow orbit across the focal point
	  3. close  — close-up on the focus item (highest-tagged / most colourful)

	Vectors are {x, y, z} arrays in studs (world space). The client turns
	samples into CFrame.lookAt(pos, look). Reduced motion = static cuts: each
	shot holds a single framing for its whole window.
]]

local Motion = require("./Motion")

export type Vec3 = { number }
export type Bounds = { min: Vec3, max: Vec3 }
export type Shot = {
	kind: "wide" | "pan" | "close",
	t0: number, -- seconds from slot start
	t1: number,
	fromPos: Vec3,
	toPos: Vec3,
	fromLook: Vec3,
	toLook: Vec3,
	orbit: { centre: Vec3, radius: number, a0: number, a1: number, height: number }?,
}
export type TourCfg = {
	shots: { wide: number, pan: number, close: number },
	wideCornerFactor: number,
	wideHeightFactor: number,
	viewDir: { number }, -- {x, z} horizontal direction from centre to the camera corner
	panRadiusFactor: number,
	panHeightFactor: number,
	panSweepDegrees: number,
	closeDistance: number,
	closeHeight: number,
}

local TourPath = {}

local function v(x: number, y: number, z: number): Vec3
	return { x, y, z }
end

local function norm2(x: number, z: number): (number, number)
	local l = math.sqrt(x * x + z * z)
	if l < 1e-6 then
		return 0, -1
	end
	return x / l, z / l
end

-- Keep a camera position inside the room (0.5 stud margin) so walls never block it.
local function clampInside(p: Vec3, b: Bounds): Vec3
	local m = 0.5
	local function c(i: number): number
		local lo, hi = b.min[i] + m, b.max[i] - m
		if lo > hi then
			return (b.min[i] + b.max[i]) / 2
		end
		return math.clamp(p[i], lo, hi)
	end
	return v(c(1), c(2), c(3))
end

function TourPath.centre(b: Bounds): Vec3
	return v((b.min[1] + b.max[1]) / 2, (b.min[2] + b.max[2]) / 2, (b.min[3] + b.max[3]) / 2)
end

function TourPath.build(b: Bounds, focus: Vec3?, duration: number, cfg: TourCfg): { Shot }
	local c = TourPath.centre(b)
	local sx = b.max[1] - b.min[1]
	local sy = b.max[2] - b.min[2]
	local sz = b.max[3] - b.min[3]
	local hx, hz = sx / 2, sz / 2
	local dx, dz = norm2(cfg.viewDir[1], cfg.viewDir[2])
	local floorY = b.min[2]
	local f: Vec3 = focus or v(c[1], floorY + sy * 0.25, c[3])

	-- shot windows
	local total = cfg.shots.wide + cfg.shots.pan + cfg.shots.close
	local tw = duration * cfg.shots.wide / total
	local tp = duration * cfg.shots.pan / total

	-- 1. wide: high corner, slight push-in toward the centre
	local cornerFrom = v(
		c[1] + dx * hx * cfg.wideCornerFactor,
		floorY + sy * cfg.wideHeightFactor,
		c[3] + dz * hz * cfg.wideCornerFactor
	)
	local cornerTo = Motion.lerp3(cornerFrom, v(c[1], floorY + sy * 0.7, c[3]), 0.15)
	local lookWide = v(c[1], floorY + sy * 0.3, c[3])

	-- 2. pan: orbit around the focal point, sweeping across it
	local radius = math.max(2, math.min(hx, hz) * 2 * cfg.panRadiusFactor)
	local baseAngle = math.atan2(dx, dz) -- angle of the camera corner around Y
	local sweep = math.rad(cfg.panSweepDegrees)
	local a0, a1 = baseAngle - sweep / 2, baseAngle + sweep / 2
	local panH = floorY + sy * cfg.panHeightFactor
	local function orbitAt(a: number): Vec3
		return clampInside(v(f[1] + math.sin(a) * radius, panH, f[3] + math.cos(a) * radius), b)
	end

	-- 3. close: from the room centre side of the focus, a little above it
	local cx, cz = norm2(c[1] - f[1], c[3] - f[3])
	if math.abs(c[1] - f[1]) + math.abs(c[3] - f[3]) < 0.5 then
		cx, cz = dx, dz
	end
	local closeFrom = clampInside(
		v(f[1] + cx * cfg.closeDistance * 1.3, f[2] + cfg.closeHeight, f[3] + cz * cfg.closeDistance * 1.3),
		b
	)
	local closeTo = clampInside(
		v(f[1] + cx * cfg.closeDistance, f[2] + cfg.closeHeight * 0.8, f[3] + cz * cfg.closeDistance),
		b
	)

	return {
		{
			kind = "wide",
			t0 = 0,
			t1 = tw,
			fromPos = clampInside(cornerFrom, b),
			toPos = clampInside(cornerTo, b),
			fromLook = lookWide,
			toLook = lookWide,
		},
		{
			kind = "pan",
			t0 = tw,
			t1 = tw + tp,
			fromPos = orbitAt(a0),
			toPos = orbitAt(a1),
			fromLook = f,
			toLook = f,
			orbit = { centre = f, radius = radius, a0 = a0, a1 = a1, height = panH },
		},
		{
			kind = "close",
			t0 = tw + tp,
			t1 = duration,
			fromPos = closeFrom,
			toPos = closeTo,
			fromLook = f,
			toLook = f,
		},
	}
end

function TourPath.shotAt(shots: { Shot }, t: number): (Shot, number)
	for _, s in shots do
		if t < s.t1 then
			local span = s.t1 - s.t0
			return s, if span > 0 then math.clamp((t - s.t0) / span, 0, 1) else 1
		end
	end
	local last = shots[#shots]
	return last, 1
end

-- Returns camera position, look target and shot kind at time t (seconds into the slot).
function TourPath.sample(
	shots: { Shot },
	t: number,
	reducedMotion: boolean,
	bounds: Bounds?
): (Vec3, Vec3, string)
	local s, u = TourPath.shotAt(shots, t)
	if reducedMotion then
		-- Static cut: hold the end framing (the "composed" one) for the whole shot.
		return s.toPos, s.toLook, s.kind
	end
	local e = Motion.easeInOutSine(u)
	if s.orbit then
		local o = s.orbit
		local a = Motion.lerp(o.a0, o.a1, e)
		local p = v(o.centre[1] + math.sin(a) * o.radius, o.height, o.centre[3] + math.cos(a) * o.radius)
		if bounds then
			p = clampInside(p, bounds)
		end
		return p, o.centre, s.kind
	end
	return Motion.lerp3(s.fromPos, s.toPos, e), Motion.lerp3(s.fromLook, s.toLook, e), s.kind
end

return TourPath
