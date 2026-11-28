--!strict
local CameraRig = require("../../../src/shared/Input/CameraRig")
local Config = require("../../../src/shared/Config")

return function(T)
	local cfg = Config.get("input").camera
	local B = { minX = 0, minZ = 0, maxX = 20, maxZ = 16, floorY = 0, ceilingY = 12 }
	local function near(a: number, b: number, eps: number?): boolean
		return math.abs(a - b) <= (eps or 1e-6)
	end

	T.describe("Input.CameraRig", function()
		T.it("yaw 0 looks toward -Z and the camera sits behind the focus", function()
			local l = CameraRig.look(0, 0)
			T.expect(near(l.z, -1)).toBe(true)
			local p = CameraRig.position({
				focus = { x = 0, y = 0, z = 0 },
				yaw = 0,
				pitch = 0,
				distance = 10,
				fov = 60,
			})
			T.expect(near(p.z, 10)).toBe(true)
			local down = CameraRig.position({
				focus = { x = 0, y = 0, z = 0 },
				yaw = 0,
				pitch = math.rad(90),
				distance = 10,
				fov = 60,
			})
			T.expect(near(down.y, 10)).toBe(true)
		end)
		T.it("knows the six modes", function()
			for _, m in { "orbit", "corner", "top", "walk", "wall", "showcase" } do
				T.expect(CameraRig.isMode(m)).toBe(true)
			end
			T.expect(CameraRig.isMode("fly")).toBe(false)
		end)
		T.it("orbit clamps pitch and zoom to the room", function()
			local p = CameraRig.preset("orbit", B, cfg)
			p.pitch = math.rad(170)
			p.distance = 1e6
			local c = CameraRig.clamp("orbit", p, B, cfg)
			local mn, mx = CameraRig.distanceRange(B, cfg)
			T.expect(near(c.pitch, math.rad(cfg.maxPitchDeg))).toBe(true)
			T.expect(c.distance).toBe(mx)
			p.distance = 0.1
			T.expect(CameraRig.clamp("orbit", p, B, cfg).distance).toBe(mn)
		end)
		T.it("focus is clamped to the room bounds plus padding", function()
			local p = CameraRig.preset("orbit", B, cfg)
			p.focus = { x = -100, y = 99, z = 500 }
			local c = CameraRig.clamp("orbit", p, B, cfg)
			T.expect(c.focus.x).toBe(-cfg.boundsPaddingStuds)
			T.expect(c.focus.z).toBe(16 + cfg.boundsPaddingStuds)
			T.expect(c.focus.y).toBe(12)
		end)
		T.it("corner presets are four 45-degree isometric views", function()
			local seen: { [number]: boolean } = {}
			for k = 0, 3 do
				local p = CameraRig.preset("corner", B, cfg, { corner = k })
				local deg = math.floor(math.deg(p.yaw) + 0.5) % 360
				T.expect(deg % 90).toBe(45)
				seen[deg] = true
				T.expect(near(p.pitch, math.rad(cfg.cornerPitchDeg))).toBe(true)
			end
			local n = 0
			for _ in seen do
				n += 1
			end
			T.expect(n).toBe(4)
		end)
		T.it("top view looks straight down with a narrow lens and frames the room", function()
			local p = CameraRig.preset("top", B, cfg, { aspect = 16 / 9 })
			T.expect(near(p.pitch, math.rad(cfg.topPitchDeg))).toBe(true)
			T.expect(p.fov).toBe(cfg.topFov)
			local half = math.tan(math.rad(p.fov) / 2) * (p.distance - 12)
			T.expect(half >= 8).toBe(true) -- 16-stud depth fits vertically
		end)
		T.it("walk stays inside the walls at eye height", function()
			local p = CameraRig.preset("walk", B, cfg)
			T.expect(p.distance).toBe(0)
			T.expect(near(p.focus.y, cfg.eyeHeightStuds)).toBe(true)
			local moved = CameraRig.walkMove(p, 0, 1, 100, cfg) -- way past the wall
			local c = CameraRig.clamp("walk", moved, B, cfg)
			T.expect(c.focus.z >= cfg.walkWallMargin - 1e-9).toBe(true)
			T.expect(c.focus.z <= 16 - cfg.walkWallMargin + 1e-9).toBe(true)
		end)
		T.it("walk eye height respects a low ceiling", function()
			local low = { minX = 0, minZ = 0, maxX = 10, maxZ = 10, floorY = 0, ceilingY = 4 }
			local p = CameraRig.preset("walk", low, cfg)
			T.expect(p.focus.y <= 3.5 + 1e-9).toBe(true)
		end)
		T.it("walk moves forward along the look direction", function()
			local p = CameraRig.preset("walk", B, cfg)
			local m = CameraRig.walkMove(p, 0, 1, 0.1, cfg)
			T.expect(m.focus.z < p.focus.z).toBe(true) -- yaw 0 = -Z
			local s = CameraRig.walkMove(p, 1, 0, 0.1, cfg)
			T.expect(s.focus.x > p.focus.x).toBe(true) -- strafe right = +X
		end)
		T.it("wall pose faces the wall from inside the room and fits it", function()
			-- north wall z = 0, normal into the room +Z
			local w = { a = { x = 0, z = 0 }, b = { x = 20, z = 0 }, normal = { x = 0, z = 1 }, height = 12 }
			local p = CameraRig.wallPose(w, B, cfg, 16 / 9)
			local pos = CameraRig.position(p)
			T.expect(pos.z > 0).toBe(true)
			T.expect(pos.z <= 16).toBe(true)
			local l = CameraRig.look(p.yaw, p.pitch)
			T.expect(near(l.z, -1, 1e-6)).toBe(true)
			T.expect(near(p.focus.x, 10)).toBe(true)
		end)
		T.it("a shallow room widens the lens instead of leaving the room", function()
			local shallow = { minX = 0, minZ = 0, maxX = 40, maxZ = 6, floorY = 0, ceilingY = 12 }
			local w = { a = { x = 0, z = 0 }, b = { x = 40, z = 0 }, normal = { x = 0, z = 1 }, height = 12 }
			local p = CameraRig.wallPose(w, shallow, cfg, 16 / 9)
			T.expect(CameraRig.position(p).z <= 6).toBe(true)
			T.expect(p.fov > cfg.fov).toBe(true)
			T.expect(p.fov <= 85).toBe(true)
		end)
		T.it("collision clamp pulls the camera in front of a hit", function()
			T.expect(CameraRig.clampZoomForHit(20, nil, cfg)).toBe(20)
			T.expect(CameraRig.clampZoomForHit(20, 30, cfg)).toBe(20)
			T.expect(near(CameraRig.clampZoomForHit(20, 10, cfg), 10 - cfg.collisionMargin)).toBe(true)
			T.expect(CameraRig.clampZoomForHit(20, 0.1, cfg) >= 0.5).toBe(true)
		end)
		T.it("pinch zooms in on spread and twist turns the yaw", function()
			local p = CameraRig.preset("orbit", B, cfg)
			T.expect(near(CameraRig.pinch(p, 2, cfg).distance, p.distance / 2)).toBe(true)
			T.expect(near(CameraRig.twist(p, 0.5).yaw, p.yaw + 0.5)).toBe(true)
		end)
		T.it("pan moves the focus opposite to a right swipe", function()
			local p = CameraRig.preset("orbit", B, cfg)
			p.yaw = 0
			local q = CameraRig.pan(p, 100, 0, 800)
			T.expect(q.focus.x < p.focus.x).toBe(true)
			T.expect(near(q.focus.z, p.focus.z)).toBe(true)
		end)
		T.it("focusOn keeps the angle and frames the item", function()
			local p = CameraRig.preset("orbit", B, cfg)
			local f = CameraRig.focusOn(p, { x = 3, y = 1, z = 4 }, 1, cfg)
			T.expect(f.yaw).toBe(p.yaw)
			T.expect(f.focus.x).toBe(3)
			T.expect(f.distance).toBe(cfg.minDistance)
		end)
	end)
end
