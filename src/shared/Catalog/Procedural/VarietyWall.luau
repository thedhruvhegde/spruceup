--!strict
-- Wave-3 lighting, window dressing, wall decor and planters.
-- Slot names follow Procedural/Families.luau (copied verbatim from
-- tools/catalog/WAVE3_FAMILIES.md). Wall items hang with their back at +Z.
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local GLOW: Kit.Opts = { emissive = true }
local BULB: Kit.Opts = { emissive = true, mat = "glass" }
local FLAME: Kit.Opts = { emissive = true, fixed = "#FFB25A", mat = "neon" }
local TUBE: Kit.Opts = { emissive = true, mat = "neon" }
local SOIL: Kit.Opts = { fixed = "#4A3424" }
local MIRROR: Kit.Opts = { mat = "glass", alpha = 0.15 }

-- back plane of a wall item
local function back(k: Kit): (number, number)
	return k.D / 2 - 0.12, k.D / 2
end

-- ------------------------------------------------------------------ lighting

B.track_light = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("rail", -W / 2, H - 0.25, -0.15, W / 2, H, 0.15, 0.1, "x")
	local n = math.max(2, math.floor(W / 2))
	for i = 0, n - 1 do
		local x = -W / 2 + (i + 0.5) * W / n
		k.cyl("rail", x, 0, H - 0.4, H - 0.25, 0.12)
		local cd = math.min(0.55, D - 0.05)
		k.cyl("heads", x, 0, 0.2, H - 0.4, cd)
		k.cyl("heads", x, 0, H - 0.5, H - 0.4, cd * 0.7)
		k.cyl("bulbs", x, 0, 0, 0.2, cd * 0.7, BULB)
	end
	k.light(0, 0.1, 0)
end

B.spotlight = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local hub = H * 0.55
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.cyl("stand", math.cos(a) * m * 0.36, math.sin(a) * m * 0.36, 0, hub, 0.14)
		k.ball("stand", math.cos(a) * m * 0.36, 0.07, math.sin(a) * m * 0.36, 0.2)
	end
	k.cyl("stand", 0, 0, hub - 0.15, hub + 0.1, m * 0.82)
	k.cyl("stand", 0, 0, hub, H - 0.6, 0.18)
	-- the can, lens facing the viewer
	local cd = math.min(m * 0.7, (H - hub) * 0.9)
	local cy = H - cd / 2
	k.cylZ("can", -m * 0.3, m * 0.45, 0, cy, cd)
	k.cylZ("can", -m * 0.38, -m * 0.3, 0, cy, cd * 1.08)
	k.cylZ("lens", -m / 2, -m * 0.38, 0, cy, cd * 0.85, BULB)
	k.box("stand", -cd / 2 - 0.08, cy - 0.06, -0.06, cd / 2 + 0.08, cy + 0.06, 0.06)
	k.light(0, cy, -m / 2)
end

B.wall_washer = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = back(k)
	k.rbox("housing", -W / 2, 0, -D / 2 + 0.15, W / 2, H * 0.7, D / 2, 0.15, "x")
	k.box("housing", -W / 2 + 0.2, H * 0.7, z0, W / 2 - 0.2, H, z1)
	k.rbox(
		"glow",
		-W / 2 + 0.15,
		H * 0.7 - 0.12,
		-D / 2 + 0.1,
		W / 2 - 0.15,
		H * 0.7,
		D / 2 - 0.1,
		0.05,
		"x",
		TUBE
	)
	k.light(0, H, -D / 4)
end

B.fairy_curtain = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cylX("wire", -W / 2, W / 2, H - 0.1, D / 2 - 0.12, 0.16)
	local n = math.clamp(math.floor(W / 0.7), 4, 10)
	for i = 0, n - 1 do
		local x = -W / 2 + 0.2 + i * (W - 0.4) / (n - 1)
		local len = H * (0.62 + 0.3 * ((i * 7) % 5) / 4)
		k.cyl("wire", x, 0, H - len, H - 0.1, 0.04)
		local beads = math.clamp(math.floor(len / 0.8), 3, 8)
		for j = 0, beads - 1 do
			k.ball("bulbs", x, H - 0.4 - j * (len - 0.3) / beads, 0, 0.2, GLOW)
		end
	end
	k.light(0, H / 2, 0)
end

B.star_projector = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, H * 0.4, m * 0.9)
	k.cyl("base", 0, 0, H * 0.4, H * 0.45, m * 0.95)
	local dd = math.min(m * 0.85, H * 0.68)
	k.ball("dome", 0, H - dd / 2, 0, dd, { emissive = true, mat = "glass", alpha = 0.15 })
	for i = 0, 4 do
		local a = i * 2 * math.pi / 5
		k.cbox("base", math.cos(a) * dd * 0.3, H - dd * 0.38, math.sin(a) * dd * 0.3, 0.1, 0.1, 0.1, TUBE)
	end
	k.light(0, H - dd / 2, 0)
end

B.moon_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stand", 0, 0, 0, 0.15, m * 0.7)
	k.cyl("stand", 0, 0, 0.15, H * 0.25, 0.15)
	local md = math.min(m * 0.95, H - H * 0.2)
	k.cyl("stand", 0, 0, H * 0.2, H * 0.27, md * 0.35)
	k.ball("moon", 0, H - md / 2, 0, md, GLOW)
	-- craters: shallow bumps
	for _, c in { { -0.2, 0.2, 0.22 }, { 0.22, -0.05, 0.16 }, { -0.05, -0.25, 0.12 } } do
		k.ball(
			"stand",
			c[1] * md,
			H - md / 2 + c[2] * md,
			-md * 0.42,
			md * c[3],
			{ emissive = true, fixed = "#E8E2C8" }
		)
	end
	k.light(0, H - md / 2, 0)
end

B.mushroom_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stem", 0, 0, 0, 0.1, m * 0.55)
	k.cyl("stem", 0, 0, 0.1, H * 0.55, m * 0.32)
	local cd = m * 0.98
	k.cyl("cap", 0, 0, H * 0.5, H * 0.66, cd)
	k.cyl("cap", 0, 0, H * 0.66, H * 0.82, cd * 0.82)
	k.cyl("cap", 0, 0, H * 0.82, H - 0.04, cd * 0.55)
	k.cyl("cap", 0, 0, H - 0.04, H, cd * 0.25)
	for _, s in { { 0.25, 0.1, 0.7 }, { -0.22, -0.2, 0.72 }, { 0.0, 0.3, 0.86 }, { -0.3, 0.18, 0.62 } } do
		k.ball("spots", s[1] * cd, H * s[3], s[2] * cd, 0.16, GLOW)
	end
	k.cyl("spots", 0, 0, H * 0.48, H * 0.5, cd * 0.7, GLOW)
	k.light(0, H * 0.45, 0)
end

-- outline of a heart, star or cloud as glowing tube segments
B.neon_shape = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = back(k)
	k.rbox("backing", -W / 2, 0, z0, W / 2, H, z1, math.min(W, H) * 0.3, "z")
	local zf0, zf1 = -D / 2, -D / 2 + 0.12
	local r = math.min(W, H) * 0.22
	local cy = H * 0.55
	-- heart: two lobes (arcs) and a V
	k.arcZ("tube", -r * 0.95, cy, r, 0, math.pi, 10, 0.16, zf0, zf1, TUBE)
	k.arcZ("tube", r * 0.95, cy, r, 0, math.pi, 10, 0.16, zf0, zf1, TUBE)
	local steps = 7
	for i = 0, steps do
		local t = i / steps
		local yy = cy - t * (cy - H * 0.12)
		local xx = (2 * r - 0.05) * (1 - t)
		k.cylZ("tube", zf0, zf1, xx, yy, 0.16, TUBE)
		k.cylZ("tube", zf0, zf1, -xx, yy, 0.16, TUBE)
	end
	k.light(0, cy, -D / 2)
end

B.pendant_dome = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("cord", 0, 0, H - 0.12, H, 0.5)
	k.cyl("cord", 0, 0, m * 0.5, H - 0.12, 0.08)
	-- dome from stacked rings
	local dh = math.min(m * 0.5, H - 0.6)
	k.cyl("shade", 0, 0, 0.2, 0.2 + dh * 0.35, m)
	k.cyl("shade", 0, 0, 0.2 + dh * 0.35, 0.2 + dh * 0.65, m * 0.85)
	k.cyl("shade", 0, 0, 0.2 + dh * 0.65, 0.2 + dh * 0.88, m * 0.6)
	k.cyl("shade", 0, 0, 0.2 + dh * 0.88, 0.2 + dh, m * 0.3)
	k.ball("bulb", 0, 0.22, 0, math.min(0.5, m * 0.25), BULB)
	k.light(0, 0.2, 0)
end

B.lantern_hanging = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bodyH = math.min(H * 0.6, m * 1.3)
	-- chain of links
	local top = bodyH + 0.35
	local links = math.max(2, math.floor((H - top) / 0.25))
	for i = 0, links - 1 do
		local y = top + i * (H - top) / links + 0.12
		k.cyl("chain", 0, 0, y - 0.1, y + 0.1, 0.1)
	end
	local w = m * 0.7
	k.rbox("frame", -w / 2, 0, -w / 2, w / 2, 0.15, w / 2, 0.08, "y")
	k.rbox("frame", -w / 2, bodyH - 0.12, -w / 2, w / 2, bodyH, w / 2, 0.08, "y")
	k.cyl("frame", 0, 0, bodyH, bodyH + 0.2, w * 0.7)
	k.cyl("frame", 0, 0, bodyH + 0.2, top, w * 0.3)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cbox("frame", sx * (w / 2 - 0.05), bodyH / 2, sz * (w / 2 - 0.05), 0.1, bodyH - 0.2, 0.1)
		end
	end
	k.box(
		"glass",
		-w / 2 + 0.08,
		0.15,
		-w / 2 + 0.08,
		w / 2 - 0.08,
		bodyH - 0.12,
		w / 2 - 0.08,
		{ emissive = true, alpha = 0.3 }
	)
	k.ball("glass", 0, bodyH * 0.45, 0, w * 0.35, FLAME)
	k.light(0, bodyH * 0.45, 0)
end

B.desk_lamp_arm = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- base at the back left, two arm segments, a cone head over the front
	local bx, bz = -W / 2 + m * 0.4, D / 2 - m * 0.4
	k.cyl("base", bx, bz, 0, 0.15, m * 0.75)
	k.cyl("base", bx, bz, 0.15, 0.3, 0.3)
	local elbow = H * 0.7
	k.cyl("arm", bx, bz, 0.3, elbow, 0.12)
	k.ball("arm", bx, elbow, bz, 0.22)
	local hx = W / 2 - 0.45
	k.cylX("arm", bx, hx, elbow, bz, 0.12)
	k.ball("arm", hx, elbow, bz, 0.2)
	k.cylZ("arm", -D / 2 + 0.4, bz, hx, elbow, 0.12)
	k.cyl("arm", hx, -D / 2 + 0.4, elbow - 0.3, H, 0.42)
	k.cyl("arm", hx, -D / 2 + 0.4, elbow - 0.5, elbow - 0.3, 0.7)
	k.ball("bulb", hx, elbow - 0.55, -D / 2 + 0.4, 0.3, BULB)
	k.light(hx, elbow - 0.6, -D / 2 + 0.4)
end

B.globe_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.12, m * 0.7)
	k.cyl("base", 0, 0, 0.12, 0.3, m * 0.4)
	local gd = math.min(m * 0.95, H - 0.25)
	k.ball("globe", 0, H - gd / 2, 0, gd, { emissive = true, mat = "glass", alpha = 0.1 })
	k.light(0, H - gd / 2, 0)
end

B.candle_jar = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("jar", 0, 0, 0, H - 0.05, m * 0.8, { mat = "glass", alpha = 0.4 })
	k.cyl("jar", 0, 0, H - 0.08, H, m * 0.84)
	k.cyl("wax", 0, 0, 0.03, H * 0.6, m * 0.7)
	k.ball("flame", 0, H * 0.6 + 0.08, 0, 0.14, FLAME)
	k.light(0, H * 0.7, 0)
end

B.torch_stand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.bun("pole", math.cos(a) * m * 0.32, math.sin(a) * m * 0.32, 0, 0.25, 0.28)
	end
	k.cyl("pole", 0, 0, 0.12, 0.3, m * 0.75)
	k.cyl("pole", 0, 0, 0.3, H - 1.1, 0.2)
	k.cyl("pole", 0, 0, H * 0.4, H * 0.42, 0.4)
	k.cyl("bowl", 0, 0, H - 1.1, H - 0.95, m * 0.4)
	k.cyl("bowl", 0, 0, H - 0.95, H - 0.6, m * 0.85)
	k.cyl("bowl", 0, 0, H - 0.65, H - 0.55, m * 0.95)
	k.wedge("flame", -0.35, H - 0.6, -0.1, 0.05, H, 0.2, 0, FLAME)
	k.wedge("flame", 0.0, H - 0.6, -0.2, 0.35, H - 0.15, 0.1, 0, FLAME)
	k.ball("flame", 0, H - 0.45, 0, 0.5, FLAME)
	k.light(0, H - 0.4, 0)
end

B.led_panel = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("frame", -W / 2, 0, -D / 2 + 0.15, W / 2, H, D / 2, 0.25, "z")
	k.rbox(
		"panel",
		-W / 2 + 0.15,
		0.15,
		-D / 2 + 0.05,
		W / 2 - 0.15,
		H - 0.15,
		-D / 2 + 0.15,
		0.18,
		"z",
		GLOW
	)
	k.light(0, H / 2, -D / 2)
end

B.tripod_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local top = H - 1.5
	-- three legs gathered by a collar, splayed feet on round pads
	for i = 0, 2 do
		local ang = i * 2 * math.pi / 3 + math.pi / 2
		local r = m * 0.3
		k.cyl("legs", math.cos(ang) * r, math.sin(ang) * r, 0.12, top, 0.16)
		k.cyl("legs", math.cos(ang) * m * 0.36, math.sin(ang) * m * 0.36, 0, 0.12, 0.3)
		k.cylX(
			"legs",
			math.min(0, math.cos(ang) * r),
			math.max(0, math.cos(ang) * r) + 0.01,
			top * 0.45,
			math.sin(ang) * r * 0.5,
			0.08
		)
	end
	k.cyl("legs", 0, 0, top - 0.3, top - 0.1, m * 0.7)
	k.ball("legs", 0, top, 0, 0.3)
	k.cyl("legs", 0, 0, top, H - 1.0, 0.12)
	k.ball("bulb", 0, H - 1.0, 0, 0.45, BULB)
	k.cyl("shade", 0, 0, H - 1.2, H - 0.6, m * 0.75)
	k.cyl("shade", 0, 0, H - 0.6, H, m * 0.62)
	k.light(0, H - 1.0, 0)
end

B.tiki_torch = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("pole", 0, 0, 0, H - 1.0, 0.24)
	for i = 0, 3 do
		k.cyl("pole", 0, 0, H * (0.2 + i * 0.15), H * (0.2 + i * 0.15) + 0.1, 0.32)
	end
	k.cyl("cup", 0, 0, H - 1.05, H - 0.9, m * 0.45)
	k.cyl("cup", 0, 0, H - 0.9, H - 0.45, m * 0.6)
	k.cyl("cup", 0, 0, H - 0.5, H - 0.4, m * 0.7)
	k.ball("flame", 0, H - 0.25, 0, math.min(0.4, m * 0.4), FLAME)
	k.wedge("flame", -0.12, H - 0.4, -0.08, 0.12, H, 0.08, 0, FLAME)
	k.light(0, H - 0.25, 0)
end

B.rope_light = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local dd = math.min(H, D) * 0.9
	k.cylX("rope", -W / 2 + dd / 2, W / 2 - dd / 2, dd / 2, 0, dd)
	for _, sx in { -1, 1 } do
		k.ball("rope", sx * (W / 2 - dd / 2), dd / 2, 0, dd)
	end
	local n = math.max(4, math.floor(W / 0.5))
	for i = 0, n - 1 do
		local x = -W / 2 + dd + i * (W - 2 * dd) / (n - 1)
		k.ball("glow", x, dd / 2, -dd * 0.15, dd * 0.75, GLOW)
	end
	k.light(0, dd / 2, 0)
end

B.lightbox_sign = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("frame", -W / 2, 0, -D / 2 + 0.1, W / 2, H, D / 2, 0.2, "z")
	k.rbox("face", -W / 2 + 0.15, 0.15, -D / 2 + 0.05, W / 2 - 0.15, H - 0.15, -D / 2 + 0.1, 0.12, "z", GLOW)
	-- three rows of chunky "letters"
	for row = 0, 1 do
		local y = H * (0.3 + row * 0.38)
		local n = math.max(3, math.floor((W - 0.6) / 0.42))
		for i = 0, n - 1 do
			if (i + row) % 4 ~= 3 then
				local x = -W / 2 + 0.35 + i * (W - 0.7) / n
				k.box("letters", x, y - 0.18, -D / 2, x + 0.28, y + 0.18, -D / 2 + 0.05)
			end
		end
	end
	k.light(0, H / 2, -D / 2)
end

B.ceiling_fan = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("motor", 0, 0, H - 0.15, H, 0.6)
	k.cyl("motor", 0, 0, 0.75, H - 0.15, 0.14)
	k.cyl("motor", 0, 0, 0.45, 0.85, 0.9)
	k.cyl("motor", 0, 0, 0.35, 0.45, 0.7)
	-- four paddle blades with rounded tips
	local bl = m / 2 - 0.05
	for _, dir in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
		local ex, ez = dir[1] * bl, dir[2] * bl
		if dir[1] ~= 0 then
			k.rbox("blades", math.min(0, ex), 0.6, -0.3, math.max(0, ex), 0.68, 0.3, 0.29, "y")
		else
			k.rbox("blades", -0.3, 0.6, math.min(0, ez), 0.3, 0.68, math.max(0, ez), 0.29, "y")
		end
	end
	k.ball("bulb", 0, 0.25, 0, 0.5, BULB)
	k.light(0, 0.25, 0)
end

B.jellyfish_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bd = math.min(m * 0.9, H * 0.5)
	local by = H - bd * 0.55
	k.cyl("tentacles", 0, 0, by + bd * 0.4, H, 0.06)
	k.ball("bell", 0, by, 0, bd, { emissive = true, alpha = 0.2 })
	k.cyl("bell", 0, 0, by - bd * 0.2, by, bd * 1.0, { emissive = true, alpha = 0.3 })
	-- wavy tentacles: chains of small balls
	for i = 0, 5 do
		local a = i * math.pi / 3
		local r = bd * 0.3
		local n = 6
		for j = 1, n do
			local t = j / n
			local yy = by - bd * 0.2 - t * (by - bd * 0.2 - 0.1)
			local wob = math.sin(t * 6 + i) * 0.08
			k.ball("tentacles", math.cos(a) * (r + wob), yy, math.sin(a) * (r + wob), 0.16 - 0.06 * t)
		end
	end
	k.light(0, by, 0)
end

B.fire_pit = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("ring", 0, 0, 0, 0.25, m * 0.85)
	-- a ring of chunky stones
	local n = 12
	local r = m / 2 - 0.35
	for i = 0, n - 1 do
		local a = i * 2 * math.pi / n
		k.ball("stones", math.cos(a) * r, 0.45, math.sin(a) * r, 0.68)
	end
	k.cyl("ring", 0, 0, 0.25, 0.5, m * 0.55)
	for _, l in { { -0.6, 0.6 }, { 0.6, -0.6 } } do
		k.cylX("ring", -0.7, 0.7, 0.62, l[1] * 0.3, 0.3)
	end
	local f = math.min(H - 0.65, 1.2)
	k.wedge("fire", -0.45, 0.6, -0.15, 0.05, 0.6 + f, 0.2, 0, FLAME)
	k.wedge("fire", 0.0, 0.6, -0.25, 0.45, 0.6 + f * 0.75, 0.1, 0, FLAME)
	k.ball("fire", 0, 0.75, 0, 0.6, FLAME)
	k.light(0, 1.0, 0)
end

B.garden_light = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("post", 0, 0, 0, 0.12, m * 0.6)
	k.cyl("post", 0, 0, 0.12, H - 0.6, 0.18)
	k.cyl("lamp", 0, 0, H - 0.6, H - 0.2, m * 0.5, GLOW)
	k.cyl("post", 0, 0, H - 0.2, H - 0.1, m * 0.8)
	k.cyl("post", 0, 0, H - 0.1, H, m * 0.4)
	k.light(0, H - 0.4, 0)
end

-- ------------------------------------------------------------------ window dressing

B.blinds_roller = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cylX("roller", -W / 2, W / 2, H - 0.2, 0, math.min(0.4, D - 0.05))
	k.box("shade", -W / 2 + 0.1, H * 0.35, -0.05, W / 2 - 0.1, H - 0.2, 0.05)
	k.rbox("roller", -W / 2 + 0.05, H * 0.35 - 0.15, -0.12, W / 2 - 0.05, H * 0.35, 0.12, 0.07, "x")
	k.cyl("roller", W / 2 - 0.4, 0, H * 0.15, H * 0.35 - 0.15, 0.05)
	k.ball("roller", W / 2 - 0.4, H * 0.15, 0, 0.16)
end

B.blinds_venetian = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("rail", -W / 2, H - 0.3, -D / 2, W / 2, H, D / 2, 0.1, "x")
	local n = math.max(6, math.floor((H - 0.8) / 0.3))
	for i = 0, n - 1 do
		local y = H - 0.5 - i * (H - 0.8) / n
		k.box("slats", -W / 2 + 0.1, y - 0.04, -D / 2 + 0.05, W / 2 - 0.1, y + 0.04, D / 2 - 0.05)
	end
	k.rbox("rail", -W / 2 + 0.05, 0.1, -D / 2 + 0.05, W / 2 - 0.05, 0.25, D / 2 - 0.05, 0.07, "x")
	for _, x in { -W / 3, W / 3 } do
		k.box("rail", x - 0.02, 0.25, -0.02, x + 0.02, H - 0.3, 0.02)
	end
	k.cyl("rail", W / 2 - 0.3, -D / 2 + 0.1, 0.4, H - 0.3, 0.04)
end

local function rodWithFinials(k: Kit, y: number, slot: string)
	local W, D = k.W, k.D
	local z = D / 2 - 0.15
	k.cylX(slot, -W / 2 + 0.15, W / 2 - 0.15, y, z, 0.18)
	k.ball(slot, -W / 2 + 0.15, y, z, 0.28)
	k.ball(slot, W / 2 - 0.15, y, z, 0.28)
end

-- vertical fabric folds between x0 and x1, alternating depth
local function folds(k: Kit, slot: string, x0: number, x1: number, y0: number, y1: number, n: number)
	local D = k.D
	local fw = (x1 - x0) / n
	for i = 0, n - 1 do
		local cx = x0 + (i + 0.5) * fw
		local zc = if i % 2 == 0 then -D / 2 + 0.2 else -D / 2 + 0.3
		k.cylZ(slot, zc - 0.1, D / 2 - 0.05, cx, y1 - 0.01, 0.02)
		k.rbox(
			slot,
			cx - fw / 2 - 0.02,
			y0,
			zc - 0.12,
			cx + fw / 2 + 0.02,
			y1,
			D / 2 - 0.05,
			math.min(fw / 2, 0.2),
			"y"
		)
	end
end

B.curtain_cafe = function(k: Kit)
	local W, H = k.W, k.H
	rodWithFinials(k, H - 0.15, "rod")
	local n = math.max(4, math.floor(W / 0.6))
	folds(k, "fabric", -W / 2 + 0.25, W / 2 - 0.25, 0.1, H - 0.3, n)
end

B.valance = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	rodWithFinials(k, H - 0.15, "rod")
	k.box("fabric", -W / 2 + 0.2, H * 0.35, -D / 2 + 0.1, W / 2 - 0.2, H - 0.25, D / 2 - 0.05)
	local n = math.max(3, math.floor((W - 0.4) / 0.8))
	local step = (W - 0.4) / n
	for i = 0, n - 1 do
		k.cylZ("fabric", -D / 2 + 0.1, D / 2 - 0.05, -W / 2 + 0.2 + step * (i + 0.5), H * 0.35, step)
		k.ball("trim", -W / 2 + 0.2 + step * (i + 0.5), H * 0.35 - step / 2 + 0.06, -D / 2 + 0.12, 0.18)
	end
	k.box("trim", -W / 2 + 0.2, H - 0.45, -D / 2 + 0.05, W / 2 - 0.2, H - 0.35, -D / 2 + 0.1)
end

B.curtain_beaded = function(k: Kit)
	local W, H = k.W, k.H
	rodWithFinials(k, H - 0.15, "rod")
	local n = math.clamp(math.floor((W - 0.4) / 0.4), 5, 10)
	local beads = math.clamp(math.floor((H - 0.6) / 0.6), 6, 9)
	for i = 0, n - 1 do
		local x = -W / 2 + 0.25 + i * (W - 0.5) / (n - 1)
		for j = 0, beads - 1 do
			local y = H - 0.45 - j * (H - 0.7) / beads
			local slot = if (i + j) % 5 == 0 then "accent" else "beads"
			k.ball(slot, x, y, 0, 0.2)
		end
	end
end

B.drape_swag = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	rodWithFinials(k, H - 0.15, "rod")
	-- side panels gathered at tie-backs, a swag sagging between them
	local pw = W * 0.22
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 + 0.2 else W / 2 - 0.2 - pw
		folds(k, "fabric", x0, x0 + pw, 0.1, H - 0.3, 3)
		k.cyl("tassel", x0 + pw / 2, -D / 2 + 0.15, H * 0.4, H * 0.48, 0.18)
		k.ball("tassel", x0 + pw / 2, H * 0.36, -D / 2 + 0.15, 0.24)
	end
	local inner = W - 0.4 - 2 * pw
	local steps = 7
	for i = 0, steps - 1 do
		local t = (i + 0.5) / steps
		local sag = math.sin(t * math.pi) * H * 0.12
		local x = -inner / 2 + i * inner / steps
		k.box("fabric", x - 0.02, H - 0.9 - sag, -D / 2 + 0.1, x + inner / steps + 0.02, H - 0.3, D / 2 - 0.1)
	end
end

B.shutters = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = -D / 2 + 0.1, D / 2
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - W * 0.3
		local x1 = x0 + W * 0.3
		k.box("frame", x0, 0, z0, x0 + 0.15, H, z1)
		k.box("frame", x1 - 0.15, 0, z0, x1, H, z1)
		k.box("frame", x0, H - 0.15, z0, x1, H, z1)
		k.box("frame", x0, 0, z0, x1, 0.15, z1)
		k.box("frame", x0, H / 2 - 0.08, z0, x1, H / 2 + 0.08, z1)
		local n = math.max(4, math.floor((H / 2 - 0.25) / 0.28))
		for half = 0, 1 do
			local yb = 0.15 + half * (H / 2 - 0.07)
			for i = 0, n - 1 do
				local y = yb + (i + 0.5) * (H / 2 - 0.23) / n
				k.wedge("louvres", x0 + 0.15, y - 0.1, z0 + 0.02, x1 - 0.15, y + 0.1, z1 - 0.02, 0)
			end
		end
		k.ball("frame", sx * (W / 2 - W * 0.3) + (if sx < 0 then -0.25 else 0.25) * 0, H / 2, z0, 0.12)
	end
end

-- ------------------------------------------------------------------ planters

local function leafMound(k: Kit, x0: number, x1: number, y: number, z: number, depth: number, slot: string)
	local n = math.max(2, math.floor((x1 - x0) / 0.5))
	local step = (x1 - x0) / n
	for i = 0, n - 1 do
		local d = math.min(step * 1.3, depth)
		k.ball(slot, x0 + step * (i + 0.5), y + d * 0.3, z + (if i % 2 == 0 then 0.06 else -0.06), d)
	end
end

B.sill_planter = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local bh = math.min(0.7, H * 0.45)
	k.rbox("box", -W / 2, 0, -D / 2, W / 2, bh, D / 2, 0.12, "x")
	k.box("box", -W / 2 + 0.12, bh - 0.02, -D / 2 + 0.12, W / 2 - 0.12, bh + 0.02, D / 2 - 0.12, SOIL)
	local ld = math.min(D - 0.1, H - bh)
	leafMound(k, -W / 2 + 0.1, W / 2 - 0.1, bh, 0, ld * 0.85, "leaves")
	for i = 0, 3 do
		local x = -W / 2 + 0.4 + i * (W - 0.8) / 3
		k.ball("blooms", x, H - 0.17, (i % 2 - 0.5) * 0.2, 0.32)
	end
end

B.wall_planter = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = back(k)
	k.rbox("pot", -W * 0.3, H * 0.3, z0, W * 0.3, H * 0.8, z1, 0.12, "z")
	local pd = math.min(W * 0.75, D * 0.95)
	k.cyl("pot", 0, D / 2 - pd / 2, 0.1, H * 0.55, pd * 0.8)
	k.cyl("pot", 0, D / 2 - pd / 2, 0, 0.12, pd * 0.6)
	k.cyl("pot", 0, D / 2 - pd / 2, H * 0.5, H * 0.58, pd * 0.9)
	k.ball("leaves", 0, H * 0.72, D / 2 - pd / 2, math.min(pd * 0.9, H * 0.55))
	k.ball("leaves", -pd * 0.3, H * 0.45, -D / 2 + 0.22, 0.32)
	k.ball("leaves", pd * 0.3, H * 0.3, -D / 2 + 0.22, 0.3)
end

B.planter_box = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local bh = math.min(1.4, H * 0.55)
	for _, sx in { -1, 1 } do
		k.box(
			"box",
			sx * (W / 2 - 0.2) - 0.15,
			0,
			-D / 2 + 0.05,
			sx * (W / 2 - 0.2) + 0.15,
			0.2,
			D / 2 - 0.05
		)
	end
	k.rbox("box", -W / 2, 0.2, -D / 2, W / 2, bh, D / 2, 0.15, "x")
	for i = 1, 2 do
		k.box(
			"box",
			-W / 2 - 0,
			0.2 + i * (bh - 0.2) / 3 - 0.03,
			-D / 2,
			W / 2,
			0.2 + i * (bh - 0.2) / 3 + 0.03,
			-D / 2 + 0.02
		)
	end
	k.box("box", -W / 2 + 0.15, bh - 0.02, -D / 2 + 0.15, W / 2 - 0.15, bh + 0.02, D / 2 - 0.15, SOIL)
	leafMound(k, -W / 2 + 0.15, W / 2 - 0.15, bh, 0, math.min(D - 0.2, (H - bh) * 1.1), "leaves")
	local n = math.max(3, math.floor(W / 0.9))
	for i = 0, n - 1 do
		local x = -W / 2 + 0.5 + i * (W - 1.0) / (n - 1)
		k.ball("blooms", x, H - 0.2, (i % 2 - 0.5) * 0.4, 0.38)
	end
end

-- ------------------------------------------------------------------ wall decor

local function frameRing(
	k: Kit,
	slot: string,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	t: number,
	z0: number,
	z1: number
)
	k.box(slot, x0, y0, z0, x1, y0 + t, z1)
	k.box(slot, x0, y1 - t, z0, x1, y1, z1)
	k.box(slot, x0, y0 + t, z0, x0 + t, y1 - t, z1)
	k.box(slot, x1 - t, y0 + t, z0, x1, y1 - t, z1)
end

B.curio_shelf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0 = -D / 2
	k.box("back", -W / 2 + 0.15, 0.15, D / 2 - 0.1, W / 2 - 0.15, H - 0.15, D / 2)
	frameRing(k, "frame", -W / 2, 0, W / 2, H, 0.15, z0, D / 2)
	k.box("frame", -W / 2 + 0.15, H / 2 - 0.06, z0, W / 2 - 0.15, H / 2 + 0.06, D / 2 - 0.1)
	k.box("frame", -0.06, 0.15, z0, 0.06, H - 0.15, D / 2 - 0.1)
	-- little curios in each cubby: a vase, a ball, a block, a tiny house
	local cw = (W - 0.3) / 2
	local ch = (H - 0.3) / 2
	local s = math.min(cw, ch) * 0.55
	k.cyl("curios", -W / 2 + 0.15 + cw / 2, 0, 0.15, 0.15 + s, s * 0.6)
	k.ball("curios", -W / 2 + 0.15 + cw / 2, 0.15 + s + s * 0.15, 0, s * 0.3)
	k.ball("curios", W / 2 - 0.15 - cw / 2, 0.15 + s / 2, 0, s)
	k.rbox(
		"curios",
		-W / 2 + 0.15 + cw / 2 - s / 2,
		H / 2 + 0.06,
		-s / 2,
		-W / 2 + 0.15 + cw / 2 + s / 2,
		H / 2 + 0.06 + s,
		s / 2,
		s * 0.2,
		"y"
	)
	k.box(
		"curios",
		W / 2 - 0.15 - cw / 2 - s / 2,
		H / 2 + 0.06,
		-s / 2,
		W / 2 - 0.15 - cw / 2 + s / 2,
		H / 2 + 0.06 + s * 0.6,
		s / 2
	)
	k.wedge(
		"curios",
		W / 2 - 0.15 - cw / 2 - s / 2,
		H / 2 + 0.06 + s * 0.6,
		-s / 2,
		W / 2 - 0.15 - cw / 2,
		H / 2 + 0.06 + s,
		s / 2,
		1
	)
	k.wedge(
		"curios",
		W / 2 - 0.15 - cw / 2,
		H / 2 + 0.06 + s * 0.6,
		-s / 2,
		W / 2 - 0.15 - cw / 2 + s / 2,
		H / 2 + 0.06 + s,
		s / 2,
		3
	)
end

B.map_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = -D / 2 + 0.1, D / 2
	frameRing(k, "frame", -W / 2, 0, W / 2, H, 0.18, z0, z1)
	k.box("map", -W / 2 + 0.18, 0.18, D / 2 - 0.2, W / 2 - 0.18, H - 0.18, D / 2)
	-- continents as rounded blobs, a compass rose, a dotted route
	k.rbox("ink", -W * 0.35, H * 0.45, D / 2 - 0.25, -W * 0.08, H * 0.78, D / 2 - 0.2, 0.25, "z")
	k.rbox("ink", W * 0.02, H * 0.2, D / 2 - 0.25, W * 0.32, H * 0.55, D / 2 - 0.2, 0.3, "z")
	k.rbox("ink", W * 0.12, H * 0.62, D / 2 - 0.25, W * 0.38, H * 0.8, D / 2 - 0.2, 0.15, "z")
	k.cylZ("frame", D / 2 - 0.25, D / 2 - 0.2, -W * 0.32, H * 0.25, 0.4)
	for i = 0, 4 do
		k.cylZ("frame", D / 2 - 0.25, D / 2 - 0.2, -W * 0.08 + i * W * 0.04, H * (0.62 - i * 0.04), 0.08)
	end
end

B.mirror_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, H)
	k.cylZ("frame", -D / 2 + 0.1, D / 2, 0, H / 2, m)
	k.arcZ("frame", 0, H / 2, m / 2 - 0.15, 0, 2 * math.pi, 24, 0.3, -D / 2, -D / 2 + 0.12)
	k.cylZ("glass", -D / 2 + 0.05, -D / 2 + 0.1, 0, H / 2, m - 0.4, MIRROR)
end

B.mirror_arched = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local r = W / 2
	k.rbox("frame", -W / 2, 0, -D / 2 + 0.1, W / 2, H, D / 2, r, "z", nil, true)
	k.rbox(
		"glass",
		-W / 2 + 0.25,
		0.25,
		-D / 2 + 0.05,
		W / 2 - 0.25,
		H - 0.25,
		-D / 2 + 0.1,
		r - 0.25,
		"z",
		MIRROR,
		true
	)
	k.box("frame", -W / 2 - 0, 0, -D / 2, W / 2, 0.25, -D / 2 + 0.1)
end

B.mirror_sunburst = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, H)
	local cy = H / 2
	local n = 16
	for i = 0, n - 1 do
		local a = i * 2 * math.pi / n
		local len = if i % 2 == 0 then m / 2 - 0.12 else m * 0.38
		for t = 2, 5 do
			local r = len * t / 5.2
			k.cylZ(
				"rays",
				-D / 2 + 0.15,
				D / 2 - 0.05,
				math.cos(a) * r,
				cy + math.sin(a) * r,
				0.16 - 0.015 * t
			)
		end
		k.ball("rays", math.cos(a) * len, cy + math.sin(a) * len, 0, 0.2)
	end
	k.cylZ("rays", -D / 2 + 0.1, D / 2, 0, cy, m * 0.42)
	k.cylZ("glass", -D / 2, -D / 2 + 0.1, 0, cy, m * 0.32, MIRROR)
end

B.plate_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local plates = {
		{ -W * 0.3, H * 0.6, 0.42 },
		{ W * 0.05, H * 0.5, 0.48 },
		{ W * 0.33, H * 0.62, 0.36 },
		{ -W * 0.05, H * 0.2, 0.28 },
		{ W * 0.3, H * 0.22, 0.3 },
	}
	local m = math.min(W, H)
	for _, p in plates do
		local d = math.min(p[3] * m * 1.1, 2 * math.min(H - p[2], p[2]) - 0.05)
		k.cylZ("plates", -D / 2 + 0.2, D / 2, p[1], p[2], d)
		k.arcZ("pattern", p[1], p[2], d * 0.38, 0, 2 * math.pi, 14, 0.08, -D / 2 + 0.15, -D / 2 + 0.2)
		k.cylZ("pattern", -D / 2 + 0.15, -D / 2 + 0.2, p[1], p[2], d * 0.3)
	end
end

B.mask_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = -D / 2, D / 2
	k.rbox("face", -W / 2 + 0.05, 0.1, z0 + 0.1, W / 2 - 0.05, H - 0.05, z1, (W - 0.1) / 2, "z", nil, true)
	k.rbox("face", -W * 0.32, 0, z0 + 0.15, W * 0.32, H * 0.5, z1, W * 0.3, "z")
	-- eyes, cheeks, a smile and a painted crown stripe
	for _, sx in { -1, 1 } do
		k.cylZ("paint", z0 + 0.03, z0 + 0.12, sx * W * 0.2, H * 0.62, W * 0.2)
		k.cylZ("face", z0, z0 + 0.03, sx * W * 0.2, H * 0.62, W * 0.1, { fixed = "#2A1F2E" })
		k.cylZ("paint", z0 + 0.05, z0 + 0.12, sx * W * 0.28, H * 0.38, W * 0.12)
	end
	k.box("paint", -W * 0.2, H * 0.2, z0 + 0.05, W * 0.2, H * 0.26, z0 + 0.12)
	k.box("paint", -W * 0.35, H - 0.4, z0 + 0.05, W * 0.35, H - 0.28, z0 + 0.12)
end

B.pennant_banner = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z = D / 2 - 0.15
	local n = math.max(4, math.floor(W / 0.9))
	local fw = (W - 0.4) / n
	for i = 0, n - 1 do
		local x0 = -W / 2 + 0.2 + i * fw
		local t = (i + 0.5) / n
		local sag = math.sin(t * math.pi) * H * 0.18
		local top = H - 0.12 - sag
		k.box("string", x0, top - 0.03, z - 0.03, x0 + fw, top + 0.03, z + 0.03)
		local slot = if i % 2 == 0 then "flags" else "flags_alt"
		local fh = math.min(H * 0.7, top - 0.05)
		k.wedge(slot, x0 + 0.05, top - fh, z - 0.05, x0 + fw / 2, top, z + 0.05, 3)
		k.wedge(slot, x0 + fw / 2, top - fh, z - 0.05, x0 + fw - 0.05, top, z + 0.05, 1)
	end
	k.ball("string", -W / 2 + 0.12, H - 0.12, z, 0.2)
	k.ball("string", W / 2 - 0.12, H - 0.12, z, 0.2)
end

B.clock_cuckoo = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local eave = H * 0.68
	k.box("house", -W / 2 + 0.15, H * 0.2, -D / 2 + 0.15, W / 2 - 0.15, eave, D / 2)
	k.wedge("roof", -W / 2, eave, -D / 2, 0, H, D / 2, 1)
	k.wedge("roof", 0, eave, -D / 2, W / 2, H, D / 2, 3)
	k.cylZ("face", -D / 2 + 0.05, -D / 2 + 0.15, 0, H * 0.47, math.min(W * 0.55, 0.85))
	k.box("roof", -0.03, H * 0.47, -D / 2, 0.03, H * 0.47 + 0.3, -D / 2 + 0.05)
	k.box("roof", -0.03, H * 0.47 - 0.03, -D / 2, 0.22, H * 0.47 + 0.03, -D / 2 + 0.05)
	k.rbox("roof", -0.18, eave + 0.02, -D / 2 + 0.05, 0.18, eave + 0.36, -D / 2 + 0.15, 0.17, "z", nil, true)
	k.ball("face", 0, eave + 0.15, -D / 2 + 0.08, 0.16) -- the bird peeking out
	-- pine-cone weights on chains
	for _, sx in { -1, 1 } do
		k.cyl("roof", sx * 0.25, 0, 0.45, H * 0.2, 0.04)
		k.cyl("house", sx * 0.25, 0, 0, 0.45, 0.22)
	end
end

B.wall_hooks = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("board", -W / 2, 0, D / 2 - 0.15, W / 2, H, D / 2, math.min(0.25, H / 2), "z")
	local n = math.max(3, math.floor(W / 0.7))
	for i = 0, n - 1 do
		local x = -W / 2 + 0.35 + i * (W - 0.7) / (n - 1)
		k.cylZ("hooks", -D / 2 + 0.1, D / 2 - 0.15, x, H * 0.45, 0.12)
		k.ball("hooks", x, H * 0.5, -D / 2 + 0.1, 0.2)
	end
end

B.gallery_grid = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local cols, rows = math.max(2, math.floor(W / 1.3)), math.max(2, math.floor(H / 1.3))
	local cw, rh = W / cols, H / rows
	for i = 0, cols - 1 do
		for j = 0, rows - 1 do
			local x0, y0 = -W / 2 + i * cw + 0.06, j * rh + 0.06
			local x1, y1 = x0 + cw - 0.12, y0 + rh - 0.12
			frameRing(k, "frames", x0, y0, x1, y1, 0.1, -D / 2 + 0.15, D / 2)
			k.box("mats", x0 + 0.1, y0 + 0.1, D / 2 - 0.12, x1 - 0.1, y1 - 0.1, D / 2)
			local m = math.min(x1 - x0, y1 - y0) * 0.5
			if (i + j) % 2 == 0 then
				k.cylZ("prints", D / 2 - 0.17, D / 2 - 0.12, (x0 + x1) / 2, (y0 + y1) / 2, m)
			else
				k.box(
					"prints",
					(x0 + x1) / 2 - m / 2,
					(y0 + y1) / 2 - m / 2,
					D / 2 - 0.17,
					(x0 + x1) / 2 + m / 2,
					(y0 + y1) / 2 + m / 2,
					D / 2 - 0.12
				)
			end
		end
	end
end

B.wall_sword = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = back(k)
	local m = math.min(W, H)
	-- a round plaque with a blunt toy sword standing on it, point up
	k.cylZ("plaque", z0, z1, 0, H / 2, m * 0.8)
	k.arcZ("hilt", 0, H / 2, m * 0.4 - 0.06, 0, 2 * math.pi, 20, 0.12, z0 - 0.04, z0)
	local zb0, zb1 = -D / 2 + 0.12, z0
	local bw = math.min(0.4, W * 0.14)
	local gy = H * 0.3
	k.rbox("blade", -bw / 2, gy, zb0, bw / 2, H - 0.45, zb1, 0.06, "y")
	k.wedge("blade", -bw / 2, H - 0.45, zb0, 0, H - 0.1, zb1, 1)
	k.wedge("blade", 0, H - 0.45, zb0, bw / 2, H - 0.1, zb1, 3)
	k.box("plaque", -0.03, gy + 0.2, zb0 - 0.02, 0.03, H - 0.6, zb0)
	k.rbox("hilt", -bw * 2.2, gy - 0.15, -D / 2 + 0.05, bw * 2.2, gy + 0.05, zb1, 0.08, "z")
	k.rbox("hilt", -bw * 0.4, 0.35, -D / 2 + 0.1, bw * 0.4, gy - 0.15, zb1, 0.06, "y")
	k.ball("hilt", 0, 0.3, -D / 2 + 0.15, math.min(0.3, bw * 1.2))
end

B.shield_crest = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- a heater shield: rounded top block tapering to a point (stacked rows)
	local z0, z1 = -D / 2 + 0.1, D / 2
	k.rbox("shield", -W / 2, H * 0.4, z0, W / 2, H, z1, 0.25, "z", nil, true)
	local rows = 5
	for i = 0, rows - 1 do
		local t = (i + 1) / rows
		local hw = W / 2 * (1 - t * 0.85)
		k.rbox(
			"shield",
			-hw,
			H * 0.4 * (1 - t),
			z0,
			hw,
			H * 0.4 * (1 - t) + H * 0.4 / rows + 0.02,
			z1,
			math.min(hw, 0.12),
			"z"
		)
	end
	-- a chevron band and a lion-ish round badge
	k.wedge("crest", -W * 0.4, H * 0.42, -D / 2, 0, H * 0.62, z0, 1)
	k.wedge("crest", 0, H * 0.42, -D / 2, W * 0.4, H * 0.62, z0, 3)
	k.cylZ("crest", -D / 2, z0, 0, H * 0.78, W * 0.32)
	k.cylZ("shield", -D / 2 - 0, -D / 2 + 0.02, 0, H * 0.78, W * 0.18)
end

B.corkboard = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("frame", -W / 2, 0, -D / 2 + 0.15, W / 2, H, D / 2, 0.15, "z")
	k.box("cork", -W / 2 + 0.15, 0.15, -D / 2 + 0.1, W / 2 - 0.15, H - 0.15, -D / 2 + 0.15)
	local notes = { { -0.3, 0.6, 0.55 }, { 0.05, 0.35, 0.5 }, { 0.3, 0.65, 0.45 }, { -0.15, 0.2, 0.4 } }
	for i, n in notes do
		local x, y, s = n[1] * W, n[2] * H, n[3] * math.min(W, H) * 0.5
		local o: Kit.Opts? = if i == 2 then { fixed = "#FFF4A8" } else nil
		k.box("notes", x - s / 2, y - s / 2, -D / 2 + 0.06, x + s / 2, y + s / 2, -D / 2 + 0.1, o)
		k.ball("frame", x, y + s / 2 - 0.08, -D / 2 + 0.05, 0.12, { fixed = "#D7263D" })
	end
end

B.chalkboard = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("frame", -W / 2, 0.2, -D / 2 + 0.12, W / 2, H, D / 2, 0.15, "z")
	k.box("board", -W / 2 + 0.18, 0.38, -D / 2 + 0.08, W / 2 - 0.18, H - 0.18, -D / 2 + 0.12)
	k.rbox("frame", -W / 2 + 0.1, 0, -D / 2, W / 2 - 0.1, 0.25, D / 2, 0.08, "x")
	k.box("frame", -W * 0.2, 0.25, -D / 2 + 0.05, -W * 0.2 + 0.4, 0.33, -D / 2 + 0.15, { fixed = "#F4F1EA" })
	-- chalk doodles: a sun and a few lines
	local chalk: Kit.Opts = { fixed = "#F4F1EA" }
	k.arcZ(
		"board",
		-W * 0.25,
		H * 0.65,
		math.min(W, H) * 0.12,
		0,
		2 * math.pi,
		12,
		0.05,
		-D / 2 + 0.06,
		-D / 2 + 0.08,
		chalk
	)
	for i = 0, 2 do
		k.box(
			"board",
			-W * 0.02,
			H * (0.7 - i * 0.12),
			-D / 2 + 0.06,
			W * (0.32 - i * 0.06),
			H * (0.7 - i * 0.12) + 0.05,
			-D / 2 + 0.08,
			chalk
		)
	end
end

B.record_display = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local cols, rows = math.max(2, math.floor(W / 1.4)), math.max(2, math.floor(H / 1.4))
	local cw, rh = W / cols, H / rows
	local d = math.min(cw, rh) - 0.12
	for i = 0, cols - 1 do
		for j = 0, rows - 1 do
			local x, y = -W / 2 + (i + 0.5) * cw, (j + 0.5) * rh
			k.box("records", x - d / 2, y - d / 2, D / 2 - 0.1, x + d / 2, y + d / 2, D / 2)
			k.cylZ("records", -D / 2 + 0.1, D / 2 - 0.1, x, y, d * 0.9)
			k.cylZ("labels", -D / 2 + 0.05, -D / 2 + 0.1, x, y, d * 0.32)
			k.box(
				"records",
				x - 0.15,
				y + d / 2 - 0.02,
				-D / 2 + 0.12,
				x + 0.15,
				y + d / 2 + 0.04,
				D / 2 - 0.1
			)
		end
	end
end

B.macrame_hanger = function(k: Kit)
	local W, H = k.W, k.H
	local z = 0
	k.cylX("cord", -W / 2, W / 2, H - 0.15, z, 0.2)
	local n = math.max(5, math.floor(W / 0.3))
	for i = 0, n - 1 do
		local x = -W / 2 + 0.2 + i * (W - 0.4) / (n - 1)
		local len = H * (0.55 + 0.35 * math.sin((i / (n - 1)) * math.pi))
		k.cyl("cord", x, z, H - len, H - 0.15, 0.08)
		k.ball("cord", x, H - len - 0.05, z, 0.14)
		if i % 2 == 0 then
			k.ball("beads", x, H - len * 0.45, z, 0.22)
		end
	end
	-- knotted diamond band
	for i = 0, n - 2 do
		local x = -W / 2 + 0.2 + (i + 0.5) * (W - 0.4) / (n - 1)
		k.ball("cord", x, H * 0.72 - (i % 2) * 0.25, z, 0.16)
	end
end

B.porthole_mirror = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, H)
	k.cylZ("rim", -D / 2 + 0.15, D / 2, 0, H / 2, m)
	k.arcZ("rim", 0, H / 2, m / 2 - 0.18, 0, 2 * math.pi, 24, 0.3, -D / 2, -D / 2 + 0.15)
	for i = 0, 7 do
		local a = i * math.pi / 4 + math.pi / 8
		k.ball("rim", math.cos(a) * (m / 2 - 0.18), H / 2 + math.sin(a) * (m / 2 - 0.18), -D / 2 + 0.03, 0.12)
	end
	k.cylZ("glass", -D / 2 + 0.06, -D / 2 + 0.15, 0, H / 2, m - 0.5, { mat = "glass", alpha = 0.35 })
end

B.skateboard_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0 = D / 2 - 0.15
	k.rbox("deck", -W / 2, H * 0.3, z0 - 0.1, W / 2, H * 0.7, z0, math.min(H * 0.2, 0.4), "z")
	k.rbox(
		"deck",
		-W / 2 + 0.3,
		H * 0.5 - 0.06,
		-D / 2 + 0.1,
		W / 2 - 0.3,
		H * 0.5 + 0.06,
		z0 - 0.1,
		0.05,
		"z"
	)
	for _, sx in { -1, 1 } do
		k.box(
			"wheels",
			sx * (W / 2 - 0.8) - 0.06,
			H * 0.3,
			-D / 2 + 0.12,
			sx * (W / 2 - 0.8) + 0.06,
			H * 0.7,
			z0 - 0.1
		)
		for _, sy in { 0.18, 0.82 } do
			k.cylZ("wheels", -D / 2, -D / 2 + 0.15, sx * (W / 2 - 0.8), H * sy, math.min(0.3, H * 0.3))
		end
	end
	k.box("deck", -W * 0.3, H * 0.75, D / 2 - 0.1, W * 0.3, H, D / 2)
end

B.stocking_set = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("hooks", -W / 2, H - 0.2, D / 2 - 0.15, W / 2, H, D / 2)
	local n = math.max(2, math.floor(W / 1.3))
	for i = 0, n - 1 do
		local x = -W / 2 + (i + 0.5) * W / n
		k.cylZ("hooks", -D / 2 + 0.1, D / 2 - 0.15, x, H - 0.3, 0.1)
		local sw = math.min(0.55, W / n * 0.5)
		k.rbox(
			"cuffs",
			x - sw / 2 - 0.05,
			H - 0.65,
			-D / 2 + 0.05,
			x + sw / 2 + 0.05,
			H - 0.3,
			D / 2 - 0.15,
			0.1,
			"z"
		)
		k.rbox("stockings", x - sw / 2, H * 0.3, -D / 2 + 0.08, x + sw / 2, H - 0.62, D / 2 - 0.18, 0.15, "z")
		k.rbox(
			"stockings",
			x - sw / 2,
			0,
			-D / 2 + 0.08,
			x + sw / 2 + 0.35,
			H * 0.3 + 0.1,
			D / 2 - 0.18,
			math.min(0.25, H * 0.15),
			"z"
		)
	end
end

B.wreath = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, H)
	local r = m / 2 - 0.3
	k.arcZ("ring", 0, H / 2, r, 0, 2 * math.pi, 18, 0.6, -D / 2 + 0.05, D / 2)
	for i = 0, 5 do
		local a = i * math.pi / 3 + 0.3
		k.ball("bow", math.cos(a) * r, H / 2 + math.sin(a) * r, -D / 2 + 0.12, 0.18, { fixed = "#D7263D" })
	end
	-- bow at the bottom
	local by = H / 2 - r
	k.ball("bow", -0.22, by, -D / 2 + 0.15, 0.32)
	k.ball("bow", 0.22, by, -D / 2 + 0.15, 0.32)
	k.ball("bow", 0, by, -D / 2 + 0.12, 0.2)
	k.box("bow", -0.18, by - 0.35, -D / 2 + 0.05, -0.05, by, -D / 2 + 0.15)
	k.box("bow", 0.05, by - 0.3, -D / 2 + 0.05, 0.18, by, -D / 2 + 0.15)
end

return B
