--!strict
-- Wave-3 props, pets, outdoor, kitchen & bath, structure, storage, seating,
-- beds, tables and rugs. Slot names follow Procedural/Families.luau (copied
-- verbatim from tools/catalog/WAVE3_FAMILIES.md).
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local GLOW: Kit.Opts = { emissive = true }

local function feet(k: Kit, slot: string, inset: number, diam: number, y1: number)
	local x = k.W / 2 - inset - diam / 2
	local z = k.D / 2 - inset - diam / 2
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.bun(slot, sx * x, sz * z, 0, y1, diam)
		end
	end
end

-- ------------------------------------------------------------------ small props

B.clock_digital = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("case", -W / 2, 0, -D / 2 + 0.1, W / 2, H, D / 2, math.min(0.3, H / 2), "z")
	k.rbox(
		"digits",
		-W / 2 + 0.15,
		0.15,
		-D / 2 + 0.05,
		W / 2 - 0.15,
		H - 0.15,
		-D / 2 + 0.1,
		0.12,
		"z",
		GLOW
	)
	for i = 0, 3 do
		local x = -W / 2 + 0.35 + i * (W - 0.7) / 3
		k.box("case", x - 0.06, H * 0.3, -D / 2, x + 0.06, H * 0.7, -D / 2 + 0.05)
	end
	k.ball("case", -W / 2 + 0.25, H - 0.11, 0, 0.22)
	k.ball("case", W / 2 - 0.25, H - 0.11, 0, 0.22)
end

B.board_games = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local h = H / 3
	k.rbox("box_a", -W / 2, 0, -D / 2, W / 2 - 0.1, h, D / 2, 0.05, "y")
	k.rbox("box_b", -W / 2 + 0.15, h, -D / 2 + 0.1, W / 2, 2 * h, D / 2 - 0.05, 0.05, "y")
	k.rbox("box_c", -W / 2 + 0.05, 2 * h, -D / 2 + 0.2, W / 2 - 0.25, H, D / 2 - 0.1, 0.05, "y")
	k.box("box_b", -W / 2 + 0.02, h * 0.3, -D / 2 - 0, W / 2 - 0.15, h * 0.7, -D / 2 + 0.02)
	k.box("box_a", -W / 2 + 0.2, h * 1.3, -D / 2 + 0.08, W / 2 - 0.05, h * 1.7, -D / 2 + 0.1)
end

B.chess_set = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("board", -m / 2, 0, -m / 2, m / 2, 0.15, m / 2, 0.08, "y")
	local c = (m - 0.2) / 8
	for i = 0, 7 do
		for j = 0, 7 do
			if (i + j) % 2 == 0 then
				k.box(
					"pieces",
					-m / 2 + 0.1 + i * c,
					0.15,
					-m / 2 + 0.1 + j * c,
					-m / 2 + 0.1 + (i + 1) * c,
					0.17,
					-m / 2 + 0.1 + (j + 1) * c
				)
			end
		end
	end
	-- a few pieces: pawns and a king per side
	for _, side in { -1, 1 } do
		local o: Kit.Opts? = if side > 0 then { fixed = "#F4F1EA" } else nil
		for i = 0, 3 do
			local x = -m / 2 + 0.1 + (i * 2 + 0.5) * c
			local z = side * (m / 2 - 0.1 - 1.5 * c)
			k.cyl("pieces", x, z, 0.17, 0.3, c * 0.6, o)
			k.ball("pieces", x, 0.36, z, c * 0.5, o)
		end
		local kx, kz = 0.5 * c, side * (m / 2 - 0.1 - 0.5 * c)
		k.cyl("pieces", kx, kz, 0.17, H - 0.12, c * 0.65, o)
		k.ball("pieces", kx, H - 0.08, kz, 0.14, o)
	end
end

B.harp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- column on the left, soundbox rising from front-right, curved neck on top
	k.rbox("frame", -W / 2 + 0.1, 0, -D / 2 + 0.1, W / 2 - 0.1, 0.3, D / 2 - 0.1, 0.12, "y")
	k.cyl("frame", -W / 2 + 0.3, 0, 0.3, H - 0.5, 0.36)
	k.ball("frame", -W / 2 + 0.3, H - 0.4, 0, 0.5)
	local steps = 6
	for i = 0, steps - 1 do
		local t = i / steps
		local x = -W / 2 + 0.6 + t * (W - 1.0)
		local y = 0.3 + t * (H * 0.55)
		k.rbox("frame", x, y, -0.3, x + (W - 1.0) / steps + 0.15, y + 0.5, 0.3, 0.2, "z")
	end
	k.arcZ("frame", 0.1, H - 1.1, W / 2 - 0.35, math.pi * 0.05, math.pi * 0.95, 10, 0.3, -0.12, 0.12)
	-- strings between soundbox and neck
	local n = 7
	for i = 0, n - 1 do
		local t = (i + 0.5) / n
		local x = -W / 2 + 0.6 + t * (W - 1.1)
		local y0 = 0.8 + t * (H * 0.55)
		k.cyl("strings", x, 0, y0, H - 0.75 - math.abs(t - 0.5) * 0.4, 0.04)
	end
end

B.keyboard_synth = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local top = H - 0.4
	-- T-legs: a foot bar, an upright and a cross support each side
	for _, sx in { -1, 1 } do
		local x = sx * (W / 2 - 0.6)
		k.rbox("stand", x - 0.12, 0, -D / 2 + 0.1, x + 0.12, 0.18, D / 2 - 0.1, 0.08, "z")
		k.rbox("stand", x - 0.1, 0.1, -0.12, x + 0.1, top - 0.1, 0.12, 0.08, "y")
	end
	k.cylX("stand", -W / 2 + 0.6, W / 2 - 0.6, top * 0.4, 0, 0.14)
	k.rbox("body", -W / 2, top - 0.15, -D / 2 + 0.1, W / 2, H, D / 2 - 0.1, 0.12, "x")
	k.box("keys", -W / 2 + 0.3, H - 0.05, -D / 2 + 0.1, W / 2 - 0.3, H, -D / 2 + 0.75)
	local n = math.floor((W - 0.6) / 0.17)
	local kw = (W - 0.6) / n
	local pattern = { 1, 1, 0, 1, 1, 1, 0 }
	for i = 0, n - 2 do
		if pattern[(i % 7) + 1] == 1 then
			local x = -W / 2 + 0.3 + (i + 1) * kw
			k.box("stand", x - kw * 0.3, H - 0.05, -D / 2 + 0.4, x + kw * 0.3, H, -D / 2 + 0.75)
		end
	end
	for i = 0, 3 do
		k.cyl("keys", -W / 2 + 0.5 + i * 0.35, D / 2 - 0.4, H - 0.05, H, 0.18, GLOW)
	end
end

B.microphone_stand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stand", 0, 0, 0, 0.12, m * 0.85)
	k.cyl("stand", 0, 0, 0.12, H - 0.7, 0.12)
	k.cyl("stand", 0, 0, H * 0.5, H * 0.55, 0.22)
	k.cylZ("stand", -D / 2 + 0.25, 0, 0, H - 0.7, 0.1)
	k.cyl("mic", 0, -D / 2 + 0.25, H - 0.75, H - 0.35, 0.2)
	k.ball("mic", 0, H - 0.2, -D / 2 + 0.25, math.min(0.4, m * 0.4))
end

B.toy_train_set = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- oval track: two straights and two half-loops made of discs
	local r = D / 2 - 0.2
	local cx = W / 2 - 0.2 - r
	k.box("track", -cx, 0, -D / 2 + 0.05, cx, 0.08, -D / 2 + 0.35)
	k.box("track", -cx, 0, D / 2 - 0.35, cx, 0.08, D / 2 - 0.05)
	for _, sx in { -1, 1 } do
		for i = 0, 12 do
			local a = -math.pi / 2 + i * math.pi / 12
			k.cyl("track", sx * (cx + math.cos(a) * (r - 0.15)), math.sin(a) * (r - 0.15), 0, 0.08, 0.36)
		end
	end
	-- engine + two cars on the front straight
	local z0, z1 = -D / 2 + 0.05, -D / 2 + 0.35 + 0.2
	local x = math.max(-cx * 0.6, -W / 2 + 1.85)
	k.rbox("train", x, 0.12, z0, x + 0.9, H * 0.6, z1, 0.12, "x")
	k.rbox("train", x + 0.5, H * 0.6 - 0.05, z0, x + 0.9, H, z1, 0.08, "x")
	k.cyl("cars", x + 0.2, (z0 + z1) / 2, H * 0.6, H - 0.1, 0.18)
	for c = 0, 1 do
		local cx0 = x - 0.85 - c * 0.85
		k.rbox("cars", cx0, 0.12, z0, cx0 + 0.75, H * 0.55, z1, 0.1, "x")
	end
	for i = 0, 5 do
		k.cylZ("track", z0 - 0.0, z0 + 0.06, x - 1.55 + i * 0.45, 0.14, 0.2)
	end
end

B.teddy_giant = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bd = math.min(m * 0.9, H * 0.5)
	local hd = math.min(bd * 0.85, H - bd * 0.85)
	k.ball("body", 0, bd / 2, 0.02, bd)
	k.ball("belly", 0, bd * 0.48, -bd * 0.22, bd * 0.6)
	for _, sx in { -1, 1 } do
		k.ball("body", sx * bd * 0.28, bd * 0.15, -bd * 0.32, bd * 0.32) -- feet
		k.ball("belly", sx * bd * 0.28, bd * 0.15, -bd * 0.45, bd * 0.16)
		k.ball("body", sx * (m / 2 - bd * 0.18), bd * 0.6, 0, bd * 0.34) -- arms
		k.ball("body", sx * hd * 0.38, bd * 0.85 + hd * 0.92, 0, hd * 0.34) -- ears
		k.ball("belly", sx * hd * 0.38, bd * 0.85 + hd * 0.92, -hd * 0.06, hd * 0.18)
	end
	local hy = bd * 0.85 + hd / 2
	k.ball("body", 0, hy, 0, hd)
	k.ball("belly", 0, hy - hd * 0.12, -hd * 0.38, hd * 0.36)
	k.ball("body", 0, hy - hd * 0.05, -hd * 0.52, hd * 0.12, { fixed = "#2A1F2E" })
	k.ball("body", -hd * 0.18, hy + hd * 0.12, -hd * 0.44, hd * 0.1, { fixed = "#2A1F2E" })
	k.ball("body", hd * 0.18, hy + hd * 0.12, -hd * 0.44, hd * 0.1, { fixed = "#2A1F2E" })
	k.ball("bow", -0.25, bd * 0.86, -bd * 0.3, 0.35)
	k.ball("bow", 0.25, bd * 0.86, -bd * 0.3, 0.35)
	k.ball("bow", 0, bd * 0.86, -bd * 0.33, 0.18)
end

B.play_tent = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- teepee: stacked tapering discs (canvas) with poles poking out at the top
	local tiers = 6
	local top = H - 0.8
	for i = 0, tiers - 1 do
		local y0 = i * top / tiers
		k.cyl("canvas", 0, 0, y0, y0 + top / tiers + 0.02, m * (1 - i * 0.15))
	end
	k.wedge("frame", -0.45, 0, -m / 2, 0.45, top * 0.42, -m / 2 + 0.3, 2) -- door flap shadow
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		k.cyl("frame", math.cos(a) * 0.18, math.sin(a) * 0.18, top - 0.3, H - 0.25, 0.1)
	end
	k.cyl("frame", 0, 0, H - 0.3, H, 0.06)
	k.wedge("flag", 0.03, H - 0.45, -0.03, 0.55, H - 0.05, 0.03, 1)
	for i = 0, 2 do
		k.cyl(
			"flag",
			0,
			0,
			top * (0.2 + i * 0.25),
			top * (0.2 + i * 0.25) + 0.12,
			m * (1 - (0.2 + i * 0.25) * 0.88) + 0.02
		)
	end
end

B.ball_pit = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("tub", 0, 0, 0, H - 0.25, m)
	k.cyl("tub", 0, 0, H - 0.3, H - 0.1, m * 0.98)
	local rng = 7
	local n = 0
	for ring = 0, 2 do
		local r = (m / 2 - 0.45) * ring / 2
		local cnt = math.max(1, ring * 7)
		for i = 0, cnt - 1 do
			n += 1
			rng = (rng * 37 + 11) % 97
			local a = i * 2 * math.pi / cnt + ring
			local o: Kit.Opts? = if n % 3 == 0
				then { fixed = "#3FA7D6" }
				elseif n % 3 == 1 then { fixed = "#FFD166" }
				else nil
			k.ball("balls", math.cos(a) * r, H - 0.3 + (rng % 3) * 0.04, math.sin(a) * r, 0.5, o)
		end
	end
end

B.laptop = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("base", -W / 2, 0, -D / 2, W / 2, 0.1, D / 2 - 0.1, 0.06, "y")
	k.box("lid", -W / 2 + 0.15, 0.1, -D / 2 + 0.2, W / 2 - 0.15, 0.12, -0.05)
	k.rbox("lid", -W / 2, 0.05, D / 2 - 0.12, W / 2, H, D / 2, 0.08, "z")
	k.box("screen", -W / 2 + 0.08, 0.15, D / 2 - 0.15, W / 2 - 0.08, H - 0.08, D / 2 - 0.12, GLOW)
	k.box("base", -0.2, 0.1, -D / 2 + 0.05, 0.2, 0.12, -D / 2 + 0.2)
end

B.game_console = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("console", -W / 2, 0, -D / 2 + 0.3, W / 2 - 0.4, H, D / 2, 0.12, "z")
	k.box("light", -W / 2 + 0.15, H * 0.35, -D / 2 + 0.28, -W / 2 + 0.6, H * 0.45, -D / 2 + 0.3, GLOW)
	-- controller in front-right
	local cx = W / 2 - 0.4
	local cz = -D / 2 + 0.25
	k.rbox("controller", cx - 0.35, 0, cz - 0.2, cx + 0.35, 0.18, cz + 0.2, 0.15, "y")
	k.ball("controller", cx - 0.28, 0.1, cz + 0.08, 0.26)
	k.ball("controller", cx + 0.28, 0.1, cz + 0.08, 0.26)
	k.ball("light", cx + 0.12, 0.2, cz, 0.08, GLOW)
end

B.speaker_tower = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "cabinet", 0.1, 0.25, 0.15)
	k.rbox("cabinet", -W / 2, 0.12, -D / 2 + 0.1, W / 2, H, D / 2, 0.2, "y")
	local m = math.min(W, D)
	for _, c in { { 0.72, 0.85 }, { 0.42, 0.7 }, { 0.9, 0.35 } } do
		local y, d = H * c[1], m * c[2]
		k.cylZ("grille", -D / 2 + 0.05, -D / 2 + 0.1, 0, y, d)
		k.cylZ("cones", -D / 2, -D / 2 + 0.05, 0, y, d * 0.7)
		k.cylZ("grille", -D / 2 - 0, -D / 2 + 0.02, 0, y, d * 0.22)
	end
	k.cylZ("grille", -D / 2 + 0.05, -D / 2 + 0.1, 0, H * 0.18, m * 0.25)
end

B.food_platter = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("plate", -W / 2, 0, -D / 2, W / 2, 0.1, D / 2, math.min(W, D) * 0.45, "y")
	k.rbox(
		"plate",
		-W / 2 + 0.1,
		0.1,
		-D / 2 + 0.1,
		W / 2 - 0.1,
		0.14,
		D / 2 - 0.1,
		math.min(W, D) * 0.4,
		"y"
	)
	-- sandwiches, buns and a dip bowl
	k.wedge("food", -W / 2 + 0.25, 0.14, -0.25, -0.05, H - 0.15, 0.2, 1)
	local fd = math.min(0.38, W * 0.3, H - 0.15)
	k.ball("food", W * 0.12, 0.14 + fd / 2, -0.12, fd)
	k.ball("food", W / 2 - 0.12 - fd / 2, 0.14 + fd / 2, 0.15, fd * 0.9)
	k.cyl("plate", W / 2 - 0.35, -D / 2 + 0.3, 0.14, 0.35, 0.4)
	k.cyl("garnish", W / 2 - 0.35, -D / 2 + 0.3, 0.33, 0.36, 0.32)
	k.ball("garnish", -0.1, 0.2, 0.3, 0.2)
	k.ball("garnish", 0.3, 0.2, -D / 2 + 0.25, 0.18)
end

B.fruit_bowl = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("bowl", 0, 0, 0, 0.1, m * 0.45)
	k.cyl("bowl", 0, 0, 0.1, H * 0.35, m * 0.75)
	k.cyl("bowl", 0, 0, H * 0.35, H * 0.5, m)
	local f = m * 0.36
	k.ball("fruit", -m * 0.2, H * 0.5 + f * 0.25, 0, f)
	k.ball("fruit", m * 0.2, H * 0.5 + f * 0.2, -m * 0.08, f, { fixed = "#F2A43A" })
	k.ball("fruit", 0.02, H * 0.5 + f * 0.25, m * 0.2, f * 0.95, { fixed = "#7BC67B" })
	k.ball("fruit", 0, H - f / 2, -0.02, f * 0.9)
	k.cyl("bowl", 0, -0.02, H - 0.08, H, 0.05)
end

B.tea_set = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("tray", -W / 2, 0, -D / 2, W / 2, 0.08, D / 2, 0.2, "y")
	local pd = math.min(D * 0.6, H * 0.6)
	local px = -W / 2 + pd / 2 + 0.12
	k.ball("pot", px, 0.08 + pd / 2, 0, pd)
	k.cyl("pot", px, 0, 0.08 + pd * 0.9, H - 0.08, pd * 0.4)
	k.ball("pot", px, H - 0.08, 0, 0.16)
	k.cylX("pot", px + pd * 0.35, px + pd * 0.6, 0.08 + pd * 0.55, 0, 0.1)
	k.ball("pot", px - pd * 0.5, 0.08 + pd * 0.55, 0, 0.18)
	for _, c in { { 0.35, -0.2 }, { 0.6, 0.22 } } do
		local cx = math.min(c[1] * W / 2 + 0.1, W / 2 - 0.22)
		k.cyl("cups", cx, c[2], 0.08, 0.12, 0.42)
		k.cyl("cups", cx, c[2], 0.12, 0.38, 0.3)
	end
end

B.rubber_ducks = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	for i, p in { { -0.22, 0.12, 1.0 }, { 0.22, -0.1, 0.8 } } do
		local s = math.min(m * 0.5, H * 0.95) * p[3]
		local x, z = p[1] * m, p[2] * m
		k.ball("ducks", x, s * 0.35, z, s * 0.7)
		k.ball("ducks", x - s * 0.15, s * 0.8 - 0.02, z, s * 0.45)
		k.wedge("beaks", x - s * 0.6, s * 0.7, z - 0.05, x - s * 0.35, s * 0.82, z + 0.05, 1)
		k.ball("ducks", x + s * 0.32, s * 0.45, z, s * 0.25)
		local _ = i
	end
end

B.sports_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		k.box("rack", sx * (W / 2 - 0.12) - 0.1, 0, -D / 2, sx * (W / 2 - 0.12) + 0.1, H, D / 2)
	end
	-- two ball shelves (rails) and a bat holder at the top
	for _, y in { 0.15, H * 0.38 } do
		k.cylX("rack", -W / 2 + 0.2, W / 2 - 0.2, y, -D / 2 + 0.15, 0.1)
		k.cylX("rack", -W / 2 + 0.2, W / 2 - 0.2, y, D / 2 - 0.15, 0.1)
		local bd = math.min(D - 0.2, H * 0.28)
		local n = math.max(2, math.floor((W - 0.4) / bd))
		for i = 0, n - 1 do
			local o: Kit.Opts? = if i % 2 == 1 then { fixed = "#F4F1EA" } else nil
			k.ball("balls", -W / 2 + 0.2 + (i + 0.5) * (W - 0.4) / n, y + bd / 2 + 0.02, 0, bd * 0.92, o)
		end
	end
	k.box("rack", -W / 2 + 0.2, H - 0.25, D / 2 - 0.35, W / 2 - 0.2, H - 0.1, D / 2 - 0.05)
	for i = 0, 2 do
		local x = -W / 2 + 0.6 + i * (W - 1.2) / 2
		k.cyl("bats", x, D / 2 - 0.2, H * 0.62, H - 0.25, 0.22)
		k.cyl("bats", x, D / 2 - 0.2, H - 0.25, H - 0.02, 0.1)
	end
end

B.treadmill = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("deck", -W / 2 + 0.2, 0, -D / 2, W / 2 - 0.2, 0.45, D / 2 - 0.3, 0.2, "x")
	k.box("deck", -W / 2 + 0.35, 0.45, -D / 2 + 0.3, W / 2 - 0.35, 0.5, D / 2 - 0.6, { fixed = "#2A2A30" })
	-- uprights and console at the back (+Z)
	for _, sx in { -1, 1 } do
		k.rbox(
			"frame",
			sx * (W / 2 - 0.15) - 0.12,
			0,
			D / 2 - 0.6,
			sx * (W / 2 - 0.15) + 0.12,
			H - 0.4,
			D / 2 - 0.3,
			0.1,
			"z"
		)
		k.cylZ("frame", D / 2 - 1.6, D / 2 - 0.4, sx * (W / 2 - 0.15), H - 0.9, 0.18)
	end
	k.rbox("frame", -W / 2 + 0.05, H - 0.7, D / 2 - 0.8, W / 2 - 0.05, H, D / 2, 0.2, "y")
	k.box("screen", -W / 2 + 0.4, H - 0.55, D / 2 - 0.82, W / 2 - 0.4, H - 0.15, D / 2 - 0.78, GLOW)
end

B.sewing_machine = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("body", -W / 2, 0, -D / 2 + 0.1, W / 2, 0.25, D / 2 - 0.1, 0.1, "y")
	k.rbox("body", W / 2 - 0.45, 0.25, -D / 2 + 0.25, W / 2 - 0.05, H - 0.05, D / 2 - 0.25, 0.15, "z")
	k.rbox("body", -W / 2 + 0.15, H - 0.35, -D / 2 + 0.25, W / 2 - 0.05, H, D / 2 - 0.25, 0.15, "x")
	k.cyl("body", -W / 2 + 0.3, 0, 0.25, H - 0.35, 0.12)
	k.cylZ("wheel", D / 2 - 0.25, D / 2, W / 2 - 0.25, H * 0.6, 0.5)
	k.ball("wheel", -W / 2 + 0.3, 0.32, -D / 2 + 0.2, 0.12)
	k.cyl("wheel", 0, -D / 2 + 0.3, H, H, 0.05)
end

B.craft_cart = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (W / 2 - 0.2), sz * (D / 2 - 0.2)
			k.ball("wheels", x, 0.15, z, 0.3)
			k.cyl("cart", x, z, 0.25, H - 0.1, 0.14)
		end
	end
	local tiers = 3
	for i = 0, tiers - 1 do
		local y = 0.35 + i * (H - 0.6) / (tiers - 1)
		k.rbox("cart", -W / 2 + 0.1, y - 0.08, -D / 2 + 0.1, W / 2 - 0.1, y, D / 2 - 0.1, 0.12, "y")
		local bins = 2
		for j = 0, bins - 1 do
			local x0 = -W / 2 + 0.2 + j * (W - 0.4) / bins
			local bh = math.min(0.5, (H - 0.6) / (tiers - 1) - 0.15)
			if i < tiers - 1 then
				k.rbox(
					"bins",
					x0 + 0.04,
					y,
					-D / 2 + 0.2,
					x0 + (W - 0.4) / bins - 0.04,
					y + bh,
					D / 2 - 0.2,
					0.08,
					"y"
				)
			end
		end
	end
	k.cylX("cart", -W / 2 + 0.2, W / 2 - 0.2, H - 0.1, D / 2 - 0.2, 0.12)
end

B.pottery_wheel = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("base", -m / 2 + 0.05, 0, -m / 2 + 0.05, m / 2 - 0.05, H * 0.55, m / 2 - 0.05, 0.35, "y")
	k.cyl("base", 0, 0, H * 0.55, H * 0.6, m * 0.95)
	k.cyl("wheel", 0, 0, H * 0.6, H * 0.66, m * 0.6)
	-- a clay pot mid-throw
	k.cyl("clay", 0, 0, H * 0.66, H * 0.8, m * 0.38)
	k.ball("clay", 0, H * 0.82, 0, m * 0.36)
	k.cyl("clay", 0, 0, H * 0.82, H - 0.05, m * 0.18)
	k.cyl("clay", 0, 0, H - 0.08, H, m * 0.24)
end

B.model_rocket = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bd = m * 0.4
	for i = 0, 3 do
		local a = i * math.pi / 2
		local fx, fz = math.cos(a) * (bd / 2 + 0.12), math.sin(a) * (bd / 2 + 0.12)
		k.rbox(
			"fins",
			fx - 0.06 - math.abs(math.cos(a)) * 0.12,
			0,
			fz - 0.06 - math.abs(math.sin(a)) * 0.12,
			fx + 0.06 + math.abs(math.cos(a)) * 0.12,
			H * 0.3,
			fz + 0.06 + math.abs(math.sin(a)) * 0.12,
			0.05,
			"y"
		)
	end
	k.cyl("body", 0, 0, 0.1, H * 0.72, bd)
	k.cyl("fins", 0, 0, H * 0.45, H * 0.5, bd + 0.04)
	k.cylZ("nose", -bd / 2 - 0.02, -bd / 2 + 0.05, 0, H * 0.58, bd * 0.4)
	k.cyl("nose", 0, 0, H * 0.72, H * 0.82, bd * 0.85)
	k.cyl("nose", 0, 0, H * 0.82, H * 0.9, bd * 0.6)
	k.cyl("nose", 0, 0, H * 0.9, H - 0.08, bd * 0.35)
	k.ball("nose", 0, H - 0.08, 0, 0.16)
end

B.snow_globe = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.15, m * 0.85)
	k.cyl("base", 0, 0, 0.15, 0.3, m * 0.7)
	local gd = math.min(m * 0.85, H - 0.25)
	local gy = H - gd / 2
	k.cyl("scene", 0, 0, 0.3, 0.38, gd * 0.6, { fixed = "#FFFFFF" })
	k.cyl("scene", 0, 0, 0.38, 0.38 + gd * 0.18, gd * 0.25)
	k.cyl("scene", 0, 0, 0.38 + gd * 0.18, 0.38 + gd * 0.34, gd * 0.15)
	k.ball("scene", gd * 0.2, 0.45, 0.05, gd * 0.18, { fixed = "#FFFFFF" })
	k.ball("globe", 0, gy, 0, gd, { mat = "glass", alpha = 0.6 })
end

B.scarecrow = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cyl("straw", 0, 0, 0, H - 1.2, 0.2)
	k.cylX("straw", -W / 2 + 0.05, W / 2 - 0.05, H * 0.62, 0, 0.16)
	-- shirt body and arm sleeves
	k.rbox("body", -W * 0.25, H * 0.32, -D / 2 + 0.15, W * 0.25, H * 0.68, D / 2 - 0.15, 0.2, "y")
	for _, sx in { -1, 1 } do
		k.rbox(
			"body",
			math.min(sx * W * 0.22, sx * (W / 2 - 0.3)),
			H * 0.58,
			-0.22,
			math.max(sx * W * 0.22, sx * (W / 2 - 0.3)),
			H * 0.68,
			0.22,
			0.1,
			"x"
		)
		k.ball("straw", sx * (W / 2 - 0.2), H * 0.62, 0, 0.3)
		k.ball("straw", sx * W * 0.18, H * 0.3, 0, 0.26)
	end
	k.box("hat", -W * 0.26, H * 0.4, -D / 2 + 0.12, W * 0.26, H * 0.44, D / 2 - 0.12) -- belt
	local hd = math.min(0.9, W * 0.45)
	local hy = H * 0.68 + hd / 2
	k.ball("straw", 0, hy, 0, hd, { fixed = "#E8D9A8" })
	k.ball("hat", -hd * 0.18, hy + hd * 0.05, -hd * 0.45, 0.1)
	k.ball("hat", hd * 0.18, hy + hd * 0.05, -hd * 0.45, 0.1)
	k.box("hat", -hd * 0.2, hy - hd * 0.18, -hd * 0.48, hd * 0.2, hy - hd * 0.14, -hd * 0.44)
	k.cyl("hat", 0, 0, hy + hd * 0.32, hy + hd * 0.38, math.min(math.min(W, D) - 0.05, hd * 1.7))
	k.cyl("hat", 0, 0, hy + hd * 0.38, H, hd * 0.75)
end

B.egg_basket = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("basket", 0, 0, 0, H * 0.5, m * 0.8)
	k.cyl("basket", 0, 0, H * 0.45, H * 0.55, m * 0.9)
	k.arcZ("basket", 0, H * 0.5, math.min(m * 0.38, H * 0.45), 0.2, math.pi - 0.2, 9, 0.1, -0.05, 0.05)
	local cols = { nil, "#F2A7B5", "#A9D8F0", "#FFE08A", "#B8E3A0" }
	for i = 0, 4 do
		local a = i * 2 * math.pi / 5
		local o: Kit.Opts? = if cols[i + 1] then { fixed = cols[i + 1] } else nil
		k.ball("eggs", math.cos(a) * m * 0.2, H * 0.55, math.sin(a) * m * 0.2, math.min(0.36, H * 0.4), o)
	end
end

-- ------------------------------------------------------------------ pets

B.pet_bed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- a round-cornered bolster ring with a soft cushion inside
	k.rbox("base", -W / 2, 0, -D / 2, W / 2, 0.3, D / 2, math.min(W, D) * 0.35, "y")
	local t = math.min(0.55, math.min(W, D) * 0.2)
	k.rbox("base", -W / 2, 0.2, D / 2 - t, W / 2, H, D / 2, t / 2, "x")
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - t
		k.rbox("base", x0, 0.2, -D / 2 + 0.2, x0 + t, H * 0.85, D / 2 - t / 2, t / 2, "z")
	end
	k.rbox("base", -W / 2 + t, 0.2, -D / 2, W / 2 - t, H * 0.6, -D / 2 + t * 0.8, t * 0.35, "x")
	k.rbox(
		"cushion",
		-W / 2 + t - 0.05,
		0.25,
		-D / 2 + t * 0.7,
		W / 2 - t + 0.05,
		H * 0.55,
		D / 2 - t + 0.05,
		0.2,
		"y"
	)
end

B.fish_bowl = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bd = math.min(m * 0.95, H * 0.95)
	k.cyl("gravel", 0, 0, 0, 0.12, bd * 0.5)
	k.cyl("gravel", 0, 0, 0.06, 0.22, bd * 0.62)
	k.ball("fish", 0.08, bd * 0.5, -0.05, bd * 0.2)
	k.wedge("fish", 0.12 + bd * 0.08, bd * 0.42, -0.1, 0.12 + bd * 0.22, bd * 0.58, 0.0, 3)
	k.ball("bowl", 0, bd / 2, 0, bd, { mat = "glass", alpha = 0.6 })
	k.cyl("bowl", 0, 0, bd - 0.12, bd - 0.04, bd * 0.62, { mat = "glass", alpha = 0.4 })
	k.cyl("gravel", -bd * 0.15, bd * 0.1, 0.2, bd * 0.55, 0.06, { fixed = "#5E9B4A" })
end

B.cat_tower = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("platforms", -W / 2, 0, -D / 2, W / 2, 0.25, D / 2, 0.2, "y")
	-- posts at staggered heights with platforms, a cubby and a top bed
	local posts = {
		{ -W * 0.22, -D * 0.2, H * 0.45 },
		{ W * 0.22, D * 0.18, H - 0.5 },
		{ -W * 0.2, D * 0.22, H * 0.7 },
	}
	for _, p in posts do
		k.cyl("posts", p[1], p[2], 0.25, p[3], 0.36)
		for i = 1, 4 do
			k.cyl("posts", p[1], p[2], 0.25 + i * (p[3] - 0.25) / 5, 0.25 + i * (p[3] - 0.25) / 5 + 0.04, 0.4)
		end
	end
	local pw = math.min(W, D) * 0.55
	k.rbox(
		"platforms",
		-W / 2 + 0.05,
		H * 0.45,
		-D / 2 + 0.05,
		-W / 2 + 0.05 + pw,
		H * 0.45 + 0.18,
		-D / 2 + 0.05 + pw,
		0.15,
		"y"
	)
	k.rbox(
		"platforms",
		W / 2 - 0.05 - pw,
		H - 0.55,
		D / 2 - 0.05 - pw,
		W / 2 - 0.05,
		H - 0.4,
		D / 2 - 0.05,
		0.15,
		"y"
	)
	k.rbox(
		"platforms",
		W / 2 - 0.05 - pw,
		H - 0.4,
		D / 2 - 0.05 - pw,
		W / 2 - 0.05,
		H,
		D / 2 - 0.05,
		0.2,
		"y"
	)
	k.cyl("posts", W / 2 - 0.05 - pw / 2, D / 2 - 0.05 - pw / 2, H - 0.12, H, pw * 0.7)
	k.rbox(
		"platforms",
		-W / 2 + 0.05,
		H * 0.7,
		D / 2 - 0.05 - pw,
		-W / 2 + 0.05 + pw,
		H * 0.7 + pw * 0.8,
		D / 2 - 0.05,
		0.2,
		"y"
	)
	k.cylZ("posts", D / 2 - 0.1 - pw, D / 2 - 0.05 - pw, -W / 2 + 0.05 + pw / 2, H * 0.7 + pw * 0.4, pw * 0.5)
	k.cyl("toy", -W / 2 + 0.05 + pw * 0.8, -D / 2 + 0.05 + pw * 0.8, H * 0.3, H * 0.45, 0.03)
	k.ball("toy", -W / 2 + 0.05 + pw * 0.8, H * 0.28, -D / 2 + 0.05 + pw * 0.8, 0.25)
end

B.dog_house = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local eave = H * 0.55
	k.box("walls", -W / 2 + 0.15, 0, -D / 2 + 0.15, W / 2 - 0.15, eave, D / 2 - 0.15)
	k.wedge("roof", -W / 2, eave, -D / 2, 0, H, D / 2, 1)
	k.wedge("roof", 0, eave, -D / 2, W / 2, H, D / 2, 3)
	k.box("roof", -W / 2, eave - 0.12, -D / 2, W / 2, eave, D / 2)
	local dw = math.min(W * 0.45, 1.4)
	k.rbox("door", -dw / 2, 0, -D / 2 + 0.1, dw / 2, eave * 0.85, -D / 2 + 0.16, dw / 2, "z", nil, true)
	k.rbox(
		"walls",
		-dw / 2 - 0.12,
		0,
		-D / 2 + 0.12,
		dw / 2 + 0.12,
		eave * 0.85 + 0.12,
		-D / 2 + 0.15,
		dw / 2 + 0.12,
		"z",
		nil,
		true
	)
	k.rbox("roof", -0.45, eave + 0.1, -D / 2 + 0.05, 0.45, eave + 0.4, -D / 2 + 0.12, 0.1, "z") -- name plate
end

B.hamster_habitat = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local baseH = 0.5
	k.rbox("base", -W / 2, 0, -D / 2, W / 2, baseH, D / 2, 0.15, "y")
	-- wire cage: thin bars around, a rounded top
	local top = H * 0.8
	local n = math.max(4, math.floor(W / 0.3))
	for i = 0, n do
		local x = -W / 2 + 0.1 + i * (W - 0.2) / n
		k.cyl("cage", x, -D / 2 + 0.1, baseH, top, 0.05)
		k.cyl("cage", x, D / 2 - 0.1, baseH, top, 0.05)
	end
	k.rbox("cage", -W / 2 + 0.05, top, -D / 2 + 0.05, W / 2 - 0.05, top + 0.1, D / 2 - 0.05, 0.08, "y")
	-- tubes looping over the top and a wheel inside
	k.cylX("tubes", -W / 2 + 0.3, W / 2 - 0.3, H - 0.25, 0, 0.45, { mat = "glass", alpha = 0.3 })
	k.cyl("tubes", -W / 2 + 0.3, 0, top + 0.1, H - 0.25, 0.45, { mat = "glass", alpha = 0.3 })
	k.ball("tubes", W / 2 - 0.3, H - 0.25, 0, 0.5, { mat = "glass", alpha = 0.3 })
	local wd = math.min(top - baseH - 0.1, D - 0.4)
	k.cylZ("tubes", -0.1, 0.1, W * 0.18, baseH + wd / 2, wd)
	k.ball("base", -W * 0.2, baseH + 0.15, 0, 0.3, { fixed = "#E8B98A" })
end

B.pet_bowl = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("bowl", 0, 0, 0, 0.08, m)
	k.cyl("bowl", 0, 0, 0.08, H - 0.05, m * 0.82)
	k.cyl("bowl", 0, 0, H - 0.08, H, m * 0.9)
	k.cyl("food", 0, 0, H - 0.1, H - 0.02, m * 0.62)
	for i = 0, 4 do
		local a = i * 2 * math.pi / 5
		k.ball("food", math.cos(a) * m * 0.15, H - 0.05, math.sin(a) * m * 0.15, 0.14)
	end
end

-- ------------------------------------------------------------------ outdoor

B.patio_umbrella = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("pole", 0, 0, 0, 0.3, m * 0.3)
	k.cyl("pole", 0, 0, 0.3, H - 0.3, 0.18)
	local cy = H - 1.6
	k.cyl("canopy", 0, 0, cy, cy + 0.35, m * 0.98)
	k.cyl("canopy", 0, 0, cy + 0.35, cy + 0.75, m * 0.74)
	k.cyl("canopy", 0, 0, cy + 0.75, cy + 1.1, m * 0.46)
	k.cyl("canopy", 0, 0, cy + 1.1, cy + 1.3, m * 0.2)
	k.ball("pole", 0, H - 0.2, 0, 0.36)
	-- scalloped fringe around the rim
	local n = 16
	for i = 0, n - 1 do
		local a = i * 2 * math.pi / n
		k.ball("fringe", math.cos(a) * (m / 2 - 0.2), cy - 0.02, math.sin(a) * (m / 2 - 0.2), 0.38)
	end
	k.cyl("pole", 0, 0, cy - 0.6, cy - 0.45, 0.4)
end

B.garden_gnome = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("body", 0, 0, 0, H * 0.12, m * 0.8, { fixed = "#6E8B4E" })
	k.cyl("body", 0, 0, H * 0.1, H * 0.42, m * 0.7)
	k.ball("body", 0, H * 0.42, 0, m * 0.68)
	k.ball("beard", 0, H * 0.42, -m * 0.2, m * 0.48)
	k.ball("beard", 0, H * 0.58, -m * 0.12, m * 0.42, { fixed = "#F2C9A6" })
	k.ball("body", 0, H * 0.55, -m * 0.36, 0.18, { fixed = "#F28C6B" })
	-- pointy hat from stacked discs
	local hy = H * 0.62
	local tiers = 5
	for i = 0, tiers - 1 do
		local y0 = hy + i * (H - hy) / tiers
		k.cyl("hat", 0, 0, y0, y0 + (H - hy) / tiers + 0.01, m * 0.7 * (1 - i * 0.18))
	end
end

B.bird_bath = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("pedestal", 0, 0, 0, 0.25, m * 0.55)
	k.cyl("pedestal", 0, 0, 0.25, H - 0.45, m * 0.25)
	k.ball("pedestal", 0, H * 0.45, 0, m * 0.35)
	k.cyl("bowl", 0, 0, H - 0.5, H - 0.38, m * 0.55)
	k.cyl("bowl", 0, 0, H - 0.4, H - 0.12, m)
	-- water sits just below a raised lip ring
	k.cyl("bowl", 0, 0, H - 0.12, H - 0.06, m - 0.3, { mat = "glass", alpha = 0.2, fixed = "#7FC8E8" })
	for i = 0, 15 do
		local a = i * math.pi / 8
		k.ball("bowl", math.cos(a) * (m / 2 - 0.1), H - 0.1, math.sin(a) * (m / 2 - 0.1), 0.2)
	end
	k.ball("bowl", m * 0.25, H - 0.22 + 0.08, 0, 0.26, { fixed = "#3FA7D6" })
end

B.wind_chimes = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("top", 0, 0, H - 0.4, H, 0.06)
	k.cyl("top", 0, 0, H - 0.55, H - 0.4, m * 0.8)
	local n = 6
	for i = 0, n - 1 do
		local a = i * 2 * math.pi / n
		local len = math.min(0.8 + 0.25 * (i % 3), H - 1.35)
		local x, z = math.cos(a) * m * 0.3, math.sin(a) * m * 0.3
		k.cyl("top", x, z, H - 0.8, H - 0.55, 0.03)
		k.cyl("tubes", x, z, H - 0.8 - len, H - 0.8, 0.12)
	end
	k.cyl("top", 0, 0, 0.35, H - 0.55, 0.03)
	k.cyl("tubes", 0, 0, 0.0, 0.35, 0.4)
end

-- ------------------------------------------------------------------ kitchen & bath

B.pot_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		k.cyl("rack", sx * (W / 2 - 0.3), 0, H * 0.65, H, 0.06)
	end
	k.rbox("rack", -W / 2, H * 0.6, -D / 2, W / 2, H * 0.68, D / 2, 0.2, "y")
	k.rbox("rack", -W / 2 + 0.2, H * 0.58, -D / 2 + 0.2, W / 2 - 0.2, H * 0.7, D / 2 - 0.2, 0.15, "y")
	-- hanging pots and pans of different sizes
	local items = { { -0.35, 0.65 }, { -0.05, 0.5 }, { 0.22, 0.75 }, { 0.4, 0.55 } }
	for i, p in items do
		local x = p[1] * W
		local d = math.min(p[2] * D, D - 0.1)
		local hook = H * 0.58
		k.cyl("rack", x, 0, hook - 0.3, hook, 0.04)
		if i % 2 == 0 then
			k.cyl("pots", x, 0, hook - 0.3 - d * 0.55, hook - 0.3, d)
			k.cyl("pots", x, 0, hook - 0.32 - d * 0.55, hook - 0.3 - d * 0.55 + 0.02, d * 0.9)
		else
			k.cyl("pots", x, 0, hook - 0.35 - d * 0.6, hook - 0.3 - d * 0.6 + 0.12, d)
			k.cyl("pots", x, 0, hook - 0.3 - d * 0.6, hook - 0.3, 0.1)
		end
	end
end

B.spice_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("shelf", -W / 2, 0, D / 2 - 0.1, W / 2, H, D / 2)
	for _, sx in { -1, 1 } do
		k.box("shelf", sx * (W / 2 - 0.05) - 0.05, 0, -D / 2, sx * (W / 2 - 0.05) + 0.05, H, D / 2)
	end
	for row = 0, 1 do
		local y = 0.05 + row * H / 2
		k.box("shelf", -W / 2 + 0.1, y, -D / 2, W / 2 - 0.1, y + 0.08, D / 2 - 0.1)
		k.box("shelf", -W / 2 + 0.1, y + 0.25, -D / 2, W / 2 - 0.1, y + 0.3, -D / 2 + 0.05)
		local n = math.max(3, math.floor((W - 0.3) / 0.32))
		for i = 0, n - 1 do
			local x = -W / 2 + 0.25 + i * (W - 0.5) / (n - 1)
			local jh = math.min(H / 2 - 0.25, 0.6)
			k.cyl("jars", x, 0, y + 0.08, y + 0.08 + jh, 0.26)
			k.cyl("shelf", x, 0, y + 0.08 + jh, y + 0.08 + jh + 0.08, 0.28)
		end
	end
end

B.dish_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("rack", -W / 2, 0, -D / 2, W / 2, 0.12, D / 2, 0.08, "y")
	for _, sz in { -1, 1 } do
		k.cylX("rack", -W / 2 + 0.05, W / 2 - 0.05, H * 0.45, sz * (D / 2 - 0.06), 0.06)
	end
	local n = 4
	for i = 0, n - 1 do
		local x = -W / 2 + 0.3 + i * (W * 0.6 - 0.3) / (n - 1)
		local d = math.min(H - 0.15, D - 0.15)
		k.cylX("dishes", x - 0.04, x + 0.04, 0.12 + d / 2 - 0.02, 0, d)
	end
	k.cyl("dishes", W / 2 - 0.3, 0, 0.12, H, 0.3)
	k.cyl("rack", W / 2 - 0.3, 0, 0.12, 0.6, 0.34)
end

B.towel_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		k.cylZ("rail", -D / 2 + 0.1, D / 2, sx * (W / 2 - 0.1), H - 0.4, 0.16)
		k.cylZ("rail", D / 2 - 0.05, D / 2, sx * (W / 2 - 0.1), H - 0.4, 0.3)
	end
	k.cylX("rail", -W / 2 + 0.1, W / 2 - 0.1, H - 0.4, -D / 2 + 0.12, 0.14)
	-- a towel folded over the bar, hanging in front and behind
	local tw = W * 0.7
	k.cylX("towels", -tw / 2, tw / 2, H - 0.32, -D / 2 + 0.12, 0.22)
	k.rbox("towels", -tw / 2, H * 0.25, -D / 2 + 0.0, tw / 2, H - 0.32, -D / 2 + 0.1, 0.06, "x")
	k.rbox("towels", -tw / 2, H * 0.4, -D / 2 + 0.14, tw / 2, H - 0.32, -D / 2 + 0.24, 0.06, "x")
	k.box("rail", -tw / 2, H * 0.3, -D / 2 - 0, tw / 2, H * 0.34, -D / 2 + 0.01, { fixed = "#FFFFFF" })
end

B.laundry_basket = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("basket", 0, 0, 0, H * 0.85, m * 0.85)
	k.cyl("basket", 0, 0, H * 0.8, H * 0.88, m * 0.92)
	for i = 1, 3 do
		k.cyl("basket", 0, 0, H * (i * 0.2), H * (i * 0.2) + 0.06, m * 0.88)
	end
	for _, sx in { -1, 1 } do
		k.rbox(
			"basket",
			sx * (m * 0.46) - 0.04,
			H * 0.6,
			-0.25,
			sx * (m * 0.46) + 0.04,
			H * 0.75,
			0.25,
			0.04,
			"x"
		)
	end
	k.ball("laundry", -m * 0.12, H * 0.85, 0.05, m * 0.4)
	k.ball("laundry", m * 0.15, H * 0.88, -0.1, m * 0.32, { fixed = "#A9D8F0" })
	k.rbox("laundry", -m * 0.2, H * 0.85, -m * 0.48, m * 0.05, H, -m * 0.38, 0.05, "z")
end

B.bbq_grill = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- kettle-style body on a cart with side shelves
	for _, sx in { -1, 1 } do
		k.ball("body", sx * (W / 2 - 0.35), 0.2, D / 2 - 0.3, 0.4)
		k.cyl("body", sx * (W / 2 - 0.35), -D / 2 + 0.3, 0, H * 0.5, 0.16)
		k.cyl("body", sx * (W / 2 - 0.35), D / 2 - 0.3, 0.2, H * 0.5, 0.16)
	end
	k.box("body", -W / 2 + 0.3, H * 0.18, -D / 2 + 0.3, W / 2 - 0.3, H * 0.22, D / 2 - 0.3)
	local bw = W * 0.55
	k.rbox("body", -bw / 2, H * 0.48, -D / 2 + 0.1, bw / 2, H * 0.7, D / 2 - 0.1, 0.3, "x")
	k.rbox(
		"lid",
		-bw / 2,
		H * 0.7,
		-D / 2 + 0.1,
		bw / 2,
		H - 0.2,
		D / 2 - 0.1,
		math.min(D / 2 - 0.1, 0.8),
		"x",
		nil,
		true
	)
	k.cylX("handles", -0.4, 0.4, H - 0.6, -D / 2 + 0.08, 0.14)
	k.cyl("handles", 0, 0, H - 0.2, H, 0.2)
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else bw / 2
		local x1 = if sx < 0 then -bw / 2 else W / 2
		k.box("lid", x0, H * 0.6, -D / 2 + 0.2, x1, H * 0.65, D / 2 - 0.2)
		k.cylZ("handles", -D / 2 + 0.25, -D / 2 + 0.35, sx * (bw / 2 + 0.25), H * 0.55, 0.12)
	end
end

B.hot_tub = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local r = math.min(W, D) * 0.25
	k.rbox("shell", -W / 2, 0, -D / 2, W / 2, H - 0.3, D / 2, r, "y")
	k.rbox("trim", -W / 2, H - 0.35, -D / 2, W / 2, H - 0.05, D / 2, r, "y")
	k.rbox("water", -W / 2 + 0.5, H - 0.32, -D / 2 + 0.5, W / 2 - 0.5, H, D / 2 - 0.5, r - 0.3, "y")
	-- panel slats on the shell
	local n = math.max(6, math.floor(W / 0.6))
	for i = 1, n - 1 do
		local x = -W / 2 + i * W / n
		if math.abs(x) < W / 2 - r then
			k.box("trim", x - 0.04, 0.2, -D / 2 - 0, x + 0.04, H - 0.5, -D / 2 + 0.02)
		end
	end
	for i = 0, 4 do
		local a = i * 2 * math.pi / 5
		k.ball(
			"water",
			math.cos(a) * (W / 2 - 1.1),
			H - 0.05,
			math.sin(a) * (D / 2 - 1.1),
			0.1,
			{ fixed = "#FFFFFF" }
		)
	end
	k.box("trim", -0.8, 0, -D / 2 - 0, 0.8, 0.5, -D / 2 + 0.0 + 0.02)
end

-- ------------------------------------------------------------------ structure

B.stairs = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- climbs toward +Z (the back); stringers on both sides, a rail on the right
	local steps = math.max(4, math.floor(H / 0.6))
	local rise = H / steps
	local run = D / steps
	for i = 0, steps - 1 do
		local z0 = -D / 2 + i * run
		local y1 = (i + 1) * rise
		k.box("treads", -W / 2 + 0.2, y1 - rise, z0, W / 2 - 0.2, y1 - 0.1, D / 2)
		k.rbox("treads", -W / 2 + 0.2, y1 - 0.12, z0, W / 2 - 0.2, y1, z0 + run + 0.05, 0.05, "x")
		for _, sx in { -1, 1 } do
			k.box(
				"stringers",
				sx * (W / 2 - 0.1) - 0.1,
				0,
				z0,
				sx * (W / 2 - 0.1) + 0.1,
				math.min(H, y1 + 0.25),
				z0 + run
			)
		end
	end
	-- rail: posts and a stepped handrail
	local rx = W / 2 - 0.1
	for i = 0, steps - 1, 2 do
		local zc = -D / 2 + (i + 0.5) * run
		local yb = math.min(H, (i + 1) * rise + 0.25)
		local top = math.min(H, yb + 2.2)
		k.cyl("rail", rx, zc, yb, top, 0.14)
		k.ball("rail", rx, top - 0.1, zc, 0.24)
	end
end

B.half_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("wall", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, H - 0.25, D / 2 - 0.05)
	k.box("wall", -W / 2, 0, -D / 2, W / 2, 0.3, D / 2)
	k.rbox("cap", -W / 2, H - 0.28, -D / 2, W / 2, H, D / 2, math.min(0.14, D / 2), "x")
	local n = math.max(2, math.floor(W / 1.2))
	for i = 0, n - 1 do
		local x0 = -W / 2 + 0.2 + i * (W - 0.4) / n
		k.box("cap", x0 + 0.08, 0.5, -D / 2 - 0, x0 + (W - 0.4) / n - 0.08, H - 0.5, -D / 2 + 0.02)
	end
end

B.balustrade = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("rail", -W / 2, 0, -D / 2, W / 2, 0.3, D / 2, 0.1, "x")
	k.rbox("rail", -W / 2, H - 0.3, -D / 2, W / 2, H, D / 2, 0.15, "x")
	for _, sx in { -1, 1 } do
		k.box(
			"rail",
			sx * (W / 2 - 0.25) - 0.25,
			0.3,
			-D / 2 + 0.05,
			sx * (W / 2 - 0.25) + 0.25,
			H - 0.3,
			D / 2 - 0.05
		)
	end
	-- vase-shaped balusters: stacked cylinders and a ball
	local n = math.max(3, math.floor((W - 1.0) / 0.55))
	for i = 0, n - 1 do
		local x = -W / 2 + 0.5 + (i + 0.5) * (W - 1.0) / n
		local h = H - 0.6
		k.cyl("balusters", x, 0, 0.3, 0.3 + h * 0.15, 0.36)
		k.ball("balusters", x, 0.3 + h * 0.35, 0, 0.42)
		k.cyl("balusters", x, 0, 0.3 + h * 0.15, H - 0.3, 0.2)
		k.cyl("balusters", x, 0, H - 0.3 - h * 0.12, H - 0.3, 0.32)
	end
end

B.pillar_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("base", -W / 2, 0, -D / 2, W / 2, 0.4, D / 2, 0.08, "y")
	k.cyl("base", 0, 0, 0.4, 0.6, m * 0.9)
	k.cyl("shaft", 0, 0, 0.6, H - 0.7, m * 0.72)
	-- flutes: thin darker grooves read as vertical lines
	for i = 0, 7 do
		local a = i * math.pi / 4
		k.cyl("base", math.cos(a) * m * 0.35, math.sin(a) * m * 0.35, 0.8, H - 0.9, 0.06)
	end
	k.cyl("capital", 0, 0, H - 0.7, H - 0.5, m * 0.85)
	k.cyl("capital", 0, 0, H - 0.5, H - 0.35, m * 0.95)
	k.rbox("capital", -W / 2, H - 0.35, -D / 2, W / 2, H, D / 2, 0.08, "y")
end

B.arch_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local pw = math.min(1.0, W * 0.18)
	local r = W / 2 - pw / 2
	local cy = H - pw / 2 - r
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - pw
		k.box("trim", x0, 0, -D / 2, x0 + pw, 0.45, D / 2)
		k.box("frame", x0 + 0.05, 0.45, -D / 2 + 0.08, x0 + pw - 0.05, cy, D / 2 - 0.08)
		k.box("trim", x0, cy - 0.3, -D / 2, x0 + pw, cy, D / 2)
	end
	k.arcZ("frame", 0, cy, r, 0, math.pi, 22, pw, -D / 2 + 0.08, D / 2 - 0.08)
	k.arcZ("trim", 0, cy, r - pw / 2 + 0.06, 0.05, math.pi - 0.05, 18, 0.12, -D / 2, D / 2)
	k.rbox("trim", -0.35, H - pw - 0.2, -D / 2, 0.35, H, D / 2, 0.12, "z")
end

B.pergola = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = 0.45
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (W / 2 - t / 2 - 0.1), sz * (D / 2 - t / 2 - 0.1)
			k.box("posts", x - t / 2, 0, z - t / 2, x + t / 2, H - 0.6, z + t / 2)
			k.box("posts", x - t / 2 - 0.1, 0, z - t / 2 - 0.1, x + t / 2 + 0.1, 0.3, z + t / 2 + 0.1)
		end
	end
	for _, sz in { -1, 1 } do
		k.rbox(
			"posts",
			-W / 2,
			H - 0.9,
			sz * (D / 2 - t / 2 - 0.1) - 0.15,
			W / 2,
			H - 0.6,
			sz * (D / 2 - t / 2 - 0.1) + 0.15,
			0.1,
			"x"
		)
	end
	local n = math.max(5, math.floor(W / 0.9))
	for i = 0, n - 1 do
		local x = -W / 2 + 0.3 + i * (W - 0.6) / (n - 1)
		k.box("slats", x - 0.1, H - 0.6, -D / 2, x + 0.1, H - 0.2, D / 2)
	end
	-- climbing vines up two posts and along the top
	for _, sx in { -1, 1 } do
		local x, z = sx * (W / 2 - t / 2 - 0.1), -(D / 2 - t / 2 - 0.1)
		for j = 0, 6 do
			k.ball("vines", x - sx * (0.25 + (j % 2) * 0.15), 0.6 + j * (H - 1.4) / 6, z + 0.35, 0.55)
		end
	end
	for i = 0, 8 do
		local x = -W / 2 + 0.6 + i * (W - 1.2) / 8
		k.ball("vines", x, H - 0.25, -D / 2 + 0.6 + (i % 3) * 0.4, 0.5)
	end
end

B.step_platform = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("deck", -W / 2 + 0.1, 0, -D / 2 + 0.1, W / 2 - 0.1, H, D / 2 - 0.1, 0.12, "y")
	k.box("edge", -W / 2, 0, -D / 2, W / 2, H - 0.12, -D / 2 + 0.2)
	-- a front step
	k.rbox("deck", -W * 0.3, 0, -D / 2, W * 0.3, H / 2, -D / 2 + 0.6, 0.1, "x")
	local n = math.max(3, math.floor(W / 0.8))
	for i = 1, n - 1 do
		local x = -W / 2 + i * W / n
		k.box("edge", x - 0.03, H - 0.01, -D / 2 + 0.6, x + 0.03, H, D / 2 - 0.15)
	end
end

B.fence_picket = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, y in { H * 0.25, H * 0.7 } do
		k.box("rails", -W / 2, y - 0.1, D / 2 - 0.2, W / 2, y + 0.1, D / 2)
	end
	local n = math.max(4, math.floor(W / 0.5))
	for i = 0, n - 1 do
		local x = -W / 2 + (i + 0.5) * W / n
		local pw = math.min(0.32, W / n - 0.08)
		k.box("pickets", x - pw / 2, 0, -D / 2 + 0.05, x + pw / 2, H - pw / 2, D / 2 - 0.2)
		k.wedge("pickets", x - pw / 2, H - pw / 2, -D / 2 + 0.05, x, H, D / 2 - 0.2, 1)
		k.wedge("pickets", x, H - pw / 2, -D / 2 + 0.05, x + pw / 2, H, D / 2 - 0.2, 3)
	end
end

B.trellis = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = D / 2 - 0.25, D / 2
	-- lattice of crossing laths (axis aligned grid) on a frame
	k.box("frame", -W / 2, 0, z0, -W / 2 + 0.2, H, z1)
	k.box("frame", W / 2 - 0.2, 0, z0, W / 2, H, z1)
	k.rbox("frame", -W / 2, H - 0.25, z0 - 0.1, W / 2, H, z1, 0.1, "x")
	local nx, ny = math.max(3, math.floor(W / 0.7)), math.max(5, math.floor(H / 0.7))
	for i = 1, nx - 1 do
		local x = -W / 2 + i * W / nx
		k.box("frame", x - 0.05, 0.2, z0 + 0.05, x + 0.05, H - 0.25, z1 - 0.05)
	end
	for j = 1, ny - 1 do
		local y = j * H / ny
		k.box("frame", -W / 2 + 0.2, y - 0.05, z0, W / 2 - 0.2, y + 0.05, z0 + 0.1)
	end
	-- vine: leafy clusters climbing in an S
	local steps = 10
	for s = 0, steps do
		local t = s / steps
		local x = math.sin(t * math.pi * 2) * W * 0.28
		k.ball("vines", x, 0.3 + t * (H - 0.8), -D / 2 + 0.35, 0.6)
		if s % 2 == 0 then
			k.ball("vines", x + 0.4, 0.5 + t * (H - 0.8), -D / 2 + 0.3, 0.35, { fixed = "#F2A7B5" })
		end
	end
end

-- ------------------------------------------------------------------ storage

B.bookshelf_builtin = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local base = 0.4
	k.box("frame", -W / 2, 0, -D / 2, -W / 2 + 0.25, H, D / 2)
	k.box("frame", W / 2 - 0.25, 0, -D / 2, W / 2, H, D / 2)
	k.box("frame", -W / 2 + 0.25, 0, -D / 2 + 0.05, W / 2 - 0.25, base, D / 2)
	k.rbox("frame", -W / 2, H - 0.4, -D / 2, W / 2, H, D / 2, 0.15, "x", nil, true)
	k.box("frame", -W / 2 + 0.25, base, D / 2 - 0.1, W / 2 - 0.25, H - 0.4, D / 2)
	k.box("frame", -0.12, base, -D / 2 + 0.05, 0.12, H - 0.4, D / 2 - 0.1)
	local n = math.clamp(math.floor((H - 0.8) / 1.5), 3, 5)
	local inner = H - base - 0.4
	for i = 0, n - 1 do
		local y = base + i * inner / n
		if i > 0 then
			k.box("shelves", -W / 2 + 0.25, y - 0.08, -D / 2 + 0.02, W / 2 - 0.25, y + 0.06, D / 2 - 0.1)
		end
		for _, side in { -1, 1 } do
			local x0 = if side < 0 then -W / 2 + 0.3 else 0.17
			local x1 = if side < 0 then -0.17 else W / 2 - 0.3
			local stop = x1 - (if (i + side) % 3 == 0 then 0.8 else 0.2)
			local x = x0
			local j = 0
			while x + 0.28 < stop do
				local bh = math.min(inner / n - 0.3, 1.2) * (0.72 + 0.09 * ((i * 3 + j + side) % 4))
				local bw = 0.3 + 0.06 * ((i + j) % 3)
				k.box("books", x, y + 0.06, -D / 2 + 0.22, x + bw, y + 0.06 + bh, D / 2 - 0.15)
				x += bw + 0.02
				j += 1
			end
		end
	end
end

B.cubby_shelf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local cols = math.max(2, math.floor(W / 1.3))
	local rows = math.max(2, math.floor(H / 1.3))
	k.rbox("frame", -W / 2, 0, -D / 2, W / 2, H, D / 2, 0.12, "y")
	local cw, rh = (W - 0.2) / cols, (H - 0.2) / rows
	for i = 0, cols - 1 do
		for j = 0, rows - 1 do
			local x0, y0 = -W / 2 + 0.1 + i * cw + 0.06, 0.1 + j * rh + 0.06
			local x1, y1 = x0 + cw - 0.12, y0 + rh - 0.12
			k.box("frame", x0, y0, -D / 2 - 0, x1, y1, -D / 2 + 0.02, { fixed = "#3A2E2A" })
			if (i + j) % 3 ~= 2 then
				local o: Kit.Opts? = if (i + j) % 3 == 1 then { fixed = "#FFD166" } else nil
				k.rbox("bins", x0 + 0.05, y0, -D / 2 - 0, x1 - 0.05, y1 - 0.08, -D / 2 + 0.06, 0.1, "z", o)
				k.rbox(
					"frame",
					(x0 + x1) / 2 - 0.2,
					y1 - 0.35,
					-D / 2 - 0,
					(x0 + x1) / 2 + 0.2,
					y1 - 0.2,
					-D / 2 + 0.01,
					0.07,
					"z",
					{ fixed = "#2A1F2E" }
				)
			end
		end
	end
end

B.locker = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("body", -W / 2, 0, -D / 2 + 0.1, W / 2, H, D / 2)
	k.rbox("body", -W / 2 + 0.05, 0.25, -D / 2, W / 2 - 0.05, H - 0.15, -D / 2 + 0.1, 0.12, "z")
	k.box("vents", -W / 2, 0, -D / 2, W / 2, 0.2, -D / 2 + 0.1)
	for i = 0, 4 do
		local y = H - 0.6 - i * 0.18
		k.box("vents", -W / 2 + 0.4, y, -D / 2 - 0, W / 2 - 0.4, y + 0.08, -D / 2 + 0.02)
	end
	for i = 0, 2 do
		local y = 0.5 + i * 0.18
		k.box("vents", -W / 2 + 0.4, y, -D / 2 - 0, W / 2 - 0.4, y + 0.08, -D / 2 + 0.02)
	end
	k.rbox("vents", W / 2 - 0.45, H * 0.45, -D / 2 - 0, W / 2 - 0.25, H * 0.58, -D / 2 + 0.02, 0.06, "z")
	k.box(
		"vents",
		-W / 2 + 0.5,
		H * 0.75,
		-D / 2 - 0,
		-W / 2 + 0.9,
		H * 0.8,
		-D / 2 + 0.01,
		{ fixed = "#F4F1EA" }
	)
end

-- ------------------------------------------------------------------ seating

B.window_seat = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("base", -W / 2, 0, -D / 2, W / 2, H - 0.45, D / 2, 0.15, "y")
	local n = math.max(2, math.floor(W / 1.6))
	for i = 0, n - 1 do
		local x0 = -W / 2 + 0.2 + i * (W - 0.4) / n
		k.rbox(
			"base",
			x0 + 0.06,
			0.2,
			-D / 2 - 0,
			x0 + (W - 0.4) / n - 0.06,
			H - 0.65,
			-D / 2 + 0.05,
			0.12,
			"z"
		)
		k.ball("base", x0 + (W - 0.4) / n / 2, H - 0.85, -D / 2 + 0.02, 0.16)
	end
	k.rbox("cushion", -W / 2 + 0.05, H - 0.5, -D / 2 + 0.05, W / 2 - 0.05, H - 0.15, D / 2 - 0.05, 0.16, "x")
	local pw = math.min(1.2, W * 0.22)
	k.rbox("pillows", -W / 2 + 0.2, H - 0.2, D / 2 - 0.55, -W / 2 + 0.2 + pw, H, D / 2 - 0.1, 0.1, "z")
	k.rbox("pillows", W / 2 - 0.2 - pw, H - 0.2, D / 2 - 0.55, W / 2 - 0.2, H, D / 2 - 0.1, 0.1, "z")
end

B.lounge_chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- sun lounger: low frame, raised back section at +Z
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("frame", sx * (W / 2 - 0.2), sz * (D / 2 - 0.4), 0, 0.6, 0.2)
		end
		k.rbox(
			"frame",
			sx * (W / 2 - 0.2) - 0.1,
			0.5,
			-D / 2 + 0.1,
			sx * (W / 2 - 0.2) + 0.1,
			0.7,
			D / 2 - 0.1,
			0.08,
			"z"
		)
	end
	k.rbox("cushion", -W / 2 + 0.3, 0.6, -D / 2 + 0.1, W / 2 - 0.3, 0.85, D / 2 - 1.8, 0.12, "x")
	-- reclined back from stepped blocks
	local steps = 5
	for i = 0, steps - 1 do
		local t0 = i / steps
		local z0 = D / 2 - 1.8 + t0 * 1.6
		local y = 0.6 + t0 * (H - 0.85)
		k.rbox("cushion", -W / 2 + 0.3, y, z0, W / 2 - 0.3, y + 0.4, z0 + 1.6 / steps + 0.05, 0.12, "x")
	end
	k.rbox("frame", -W / 2 + 0.25, H - 0.35, D / 2 - 0.3, W / 2 - 0.25, H, D / 2 - 0.1, 0.1, "x")
end

B.deck_chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- Adirondack: wide flat arms, slatted seat and fan back
	local seatY = H * 0.3
	for _, sx in { -1, 1 } do
		local x = sx * (W / 2 - 0.2)
		k.box("frame", x - 0.1, 0, -D / 2 + 0.2, x + 0.1, H * 0.55, -D / 2 + 0.4)
		k.box("frame", x - 0.1, 0, D / 2 - 0.9, x + 0.1, seatY, D / 2 - 0.7)
		k.rbox("frame", x - 0.22, H * 0.55, -D / 2, x + 0.22, H * 0.55 + 0.1, D / 2 - 0.6, 0.1, "y")
	end
	local n = 5
	for i = 0, n - 1 do
		local z = -D / 2 + 0.3 + i * (D - 1.4) / n
		k.rbox(
			"slats",
			-W / 2 + 0.35,
			seatY - 0.08 - i * 0.04,
			z,
			W / 2 - 0.35,
			seatY - i * 0.04,
			z + (D - 1.4) / n - 0.05,
			0.03,
			"x"
		)
	end
	local m = 6
	local bw = (W - 0.7) / m
	for i = 0, m - 1 do
		local x0 = -W / 2 + 0.35 + i * bw
		local top = H - 0.2 * math.abs(i - (m - 1) / 2) / ((m - 1) / 2)
		k.rbox(
			"slats",
			x0 + 0.03,
			seatY,
			D / 2 - 0.35,
			x0 + bw - 0.03,
			top,
			D / 2 - 0.15,
			math.min(0.15, bw / 2 - 0.03),
			"z",
			nil,
			true
		)
	end
	k.box("frame", -W / 2 + 0.3, H * 0.55, D / 2 - 0.4, W / 2 - 0.3, H * 0.55 + 0.12, D / 2 - 0.1)
end

-- ------------------------------------------------------------------ beds

B.daybed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "frame", 0.1, 0.35, 0.3)
	k.rbox("frame", -W / 2, 0.25, -D / 2, W / 2, 0.75, D / 2, 0.2, "y")
	k.rbox("mattress", -W / 2 + 0.35, 0.7, -D / 2 + 0.1, W / 2 - 0.35, 1.25, D / 2 - 0.35, 0.18, "x")
	-- back and arms with rounded tops
	k.rbox("frame", -W / 2, 0.25, D / 2 - 0.35, W / 2, H, D / 2, 0.17, "x", nil, true)
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - 0.35
		k.rbox("frame", x0, 0.25, -D / 2, x0 + 0.35, H * 0.85, D / 2 - 0.3, 0.17, "z", nil, true)
		k.cylZ("bolsters", -D / 2 + 0.3, D / 2 - 0.45, sx * (W / 2 - 0.75), 1.5, 0.7)
	end
	k.rbox("bolsters", -1.0, 1.2, D / 2 - 0.85, 1.0, math.min(H, 2.1), D / 2 - 0.35, 0.2, "x")
end

B.loft_bed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("frame", sx * (W / 2 - 0.22), sz * (D / 2 - 0.22), 0, H - 0.2, 0.44)
			k.ball("frame", sx * (W / 2 - 0.22), H - 0.25, sz * (D / 2 - 0.22), 0.5)
		end
	end
	local up = H * 0.6
	k.rbox("frame", -W / 2 + 0.1, up, -D / 2 + 0.1, W / 2 - 0.1, up + 0.4, D / 2 - 0.1, 0.18, "y")
	k.rbox(
		"mattress",
		-W / 2 + 0.25,
		up + 0.35,
		-D / 2 + 0.25,
		W / 2 - 0.25,
		up + 0.95,
		D / 2 - 0.25,
		0.2,
		"z"
	)
	k.rbox("blanket", -W / 2 + 0.2, up + 0.85, -D / 2 + 0.2, W / 2 - 0.2, up + 1.05, D / 8, 0.08, "x")
	k.rbox("frame", -W / 2 + 0.3, up + 0.4, D / 2 - 0.32, W / 2 - 0.3, H - 0.4, D / 2 - 0.12, 0.1, "x")
	k.rbox(
		"frame",
		-W / 2 + 0.3,
		up + 0.4,
		-D / 2 + 0.12,
		W / 2 - 0.3,
		up + 1.4,
		-D / 2 + 0.32,
		0.1,
		"x",
		nil,
		true
	)
	-- desk underneath along the back half, with a chair-height top
	local dt = math.min(2.75, up - 0.8)
	k.rbox("desk", -W / 2 + 0.45, dt - 0.2, 0, W / 2 - 0.45, dt, D / 2 - 0.45, 0.15, "y")
	k.rbox("desk", W / 2 - 1.4, 0, 0.1, W / 2 - 0.45, dt - 0.2, D / 2 - 0.5, 0.1, "y")
	k.ball("frame", W / 2 - 0.92, dt * 0.6, 0.05, 0.2)
	-- ladder at the front left
	local lx0, lx1 = -W / 2 + 0.3, -W / 2 + 0.5
	local lz = -D / 2 + 0.5
	k.box("frame", lx0, 0, lz, lx1, up + 1.4, lz + 0.2)
	k.box("frame", lx0, 0, lz + 1.0, lx1, up + 1.4, lz + 1.2)
	for i = 1, 5 do
		k.cylZ("frame", lz + 0.2, lz + 1.0, (lx0 + lx1) / 2, i * (up + 0.4) / 5.4, 0.16)
	end
end

-- ------------------------------------------------------------------ tables

B.console_table = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("top", -W / 2, H - 0.22, -D / 2, W / 2, H, D / 2, math.min(0.4, D / 3), "y")
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("legs", sx * (W / 2 - 0.3), sz * (D / 2 - 0.28), 0.1, H - 0.22, 0.22)
			k.bun("legs", sx * (W / 2 - 0.3), sz * (D / 2 - 0.28), 0, 0.2, 0.28)
		end
	end
	k.rbox("top", -W / 2 + 0.25, 0.45, -D / 2 + 0.2, W / 2 - 0.25, 0.6, D / 2 - 0.2, 0.15, "y")
	k.rbox("legs", -W / 2 + 0.4, H - 0.6, -D / 2 + 0.05, W / 2 - 0.4, H - 0.22, -D / 2 + 0.15, 0.08, "z")
	k.ball("top", 0, H - 0.41, -D / 2 + 0.05, 0.14)
end

B.nesting_tables = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- a tall table with a lower one tucked half underneath
	local function tbl(x0: number, x1: number, z0: number, z1: number, h: number)
		k.rbox("tops", x0, h - 0.16, z0, x1, h, z1, 0.15, "y")
		for _, x in { x0 + 0.15, x1 - 0.15 } do
			for _, z in { z0 + 0.15, z1 - 0.15 } do
				k.cyl("legs", x, z, 0, h - 0.16, 0.12)
			end
		end
	end
	tbl(-W / 2, W / 2 - 0.6, -D / 2 + 0.3, D / 2, H)
	tbl(-W / 2 + 0.7, W / 2, -D / 2, D / 2 - 0.35, H * 0.7)
end

B.bar_cart = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- two wheels at one end, a curved handle at the other
	for _, sz in { -1, 1 } do
		k.cylZ("frame", sz * (D / 2 - 0.05) - 0.05, sz * (D / 2 - 0.05) + 0.05, -W / 2 + 0.4, 0.38, 0.75)
		k.cylZ("frame", sz * (D / 2 - 0.15) - 0.05, sz * (D / 2 - 0.15) + 0.05, -W / 2 + 0.4, 0.38, 0.2)
	end
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("frame", sx * (W / 2 - 0.4), sz * (D / 2 - 0.2), if sx < 0 then 0.38 else 0, H - 0.5, 0.1)
		end
	end
	for _, sz in { -1, 1 } do
		k.cyl("frame", W / 2 - 0.4, sz * (D / 2 - 0.2), H - 0.5, H - 0.1, 0.1)
	end
	k.cylZ("frame", -D / 2 + 0.15, D / 2 - 0.15, W / 2 - 0.4, H - 0.1, 0.16)
	for _, y in { 0.75, H - 0.6 } do
		k.rbox("trays", -W / 2 + 0.3, y - 0.08, -D / 2 + 0.1, W / 2 - 0.5, y, D / 2 - 0.1, 0.12, "y")
		k.rbox("trays", -W / 2 + 0.3, y, -D / 2 + 0.1, W / 2 - 0.5, y + 0.12, -D / 2 + 0.16, 0.05, "x")
	end
	-- bottles and a teapot on top, glasses below
	local ty = H - 0.6
	for i = 0, 2 do
		local x = -W / 2 + 0.55 + i * 0.4
		k.cyl("bottles", x, 0.1, ty, ty + 0.4 - (i % 2) * 0.1, 0.22, { mat = "glass", alpha = 0.3 })
		k.cyl("bottles", x, 0.1, ty + 0.4 - (i % 2) * 0.1, H - 0.02 - (i % 2) * 0.1, 0.08)
	end
	k.ball("bottles", W / 2 - 0.85, 0.95, 0, 0.35)
	k.cyl("bottles", -W / 2 + 0.6, 0, 0.75, 1.05, 0.25, { mat = "glass", alpha = 0.3 })
end

B.picnic_table = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local tw = D * 0.42
	-- plank top
	local planks = 4
	for i = 0, planks - 1 do
		local z0 = -tw / 2 + i * tw / planks
		k.rbox("top", -W / 2 + 0.2, H - 0.2, z0 + 0.02, W / 2 - 0.2, H, z0 + tw / planks - 0.02, 0.06, "x")
	end
	-- A-frame legs (stepped) and the benches either side
	for _, sx in { -1, 1 } do
		local x = sx * (W / 2 - 0.8)
		for i = 0, 3 do
			local t = i / 4
			local zz = tw / 2 * (1 - t) + 0.1 + (D / 2 - 0.4) * t * 0.5
			k.box("benches", x - 0.1, t * (H - 0.2), zz - 0.12, x + 0.1, (t + 0.27) * (H - 0.2), zz + 0.12)
			k.box("benches", x - 0.1, t * (H - 0.2), -zz - 0.12, x + 0.1, (t + 0.27) * (H - 0.2), -zz + 0.12)
		end
		k.box("benches", x - 0.1, H * 0.45 - 0.1, -D / 2 + 0.1, x + 0.1, H * 0.45 + 0.05, D / 2 - 0.1)
	end
	for _, sz in { -1, 1 } do
		local z = sz * (D / 2 - 0.45)
		k.rbox("benches", -W / 2, H * 0.45, z - 0.4, W / 2, H * 0.45 + 0.2, z + 0.4, 0.08, "x")
	end
end

-- ------------------------------------------------------------------ rugs

B.rug_shape = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- a cloud: overlapping round lobes over a flat base
	local m = math.min(W, D)
	local lobes = {
		{ -0.3, 0.05, 0.45 },
		{ 0.0, 0.15, 0.55 },
		{ 0.3, 0.05, 0.45 },
		{ -0.15, -0.15, 0.45 },
		{ 0.17, -0.15, 0.45 },
	}
	for _, l in lobes do
		local d =
			math.min(l[3] * m * 1.25, 2 * (W / 2 - math.abs(l[1] * W)), 2 * (D / 2 - math.abs(l[2] * D)))
		k.cyl("border", l[1] * W, l[2] * D, 0, H * 0.6, d)
		k.cyl("field", l[1] * W, l[2] * D, 0, H, d - 0.4)
	end
end

B.rug_oval = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local r = math.min(W, D) / 2
	k.rbox("border", -W / 2, 0, -D / 2, W / 2, H * 0.5, D / 2, r, "y")
	k.rbox("field", -W / 2 + 0.3, 0, -D / 2 + 0.3, W / 2 - 0.3, H * 0.8, D / 2 - 0.3, r - 0.3, "y")
	k.rbox(
		"pattern",
		-W / 2 + 0.9,
		0,
		-D / 2 + 0.9,
		W / 2 - 0.9,
		H * 0.9,
		D / 2 - 0.9,
		math.max(0.1, r - 0.9),
		"y"
	)
	k.rbox("field", -W / 2 + 1.2, 0, -D / 2 + 1.2, W / 2 - 1.2, H, D / 2 - 1.2, math.max(0.1, r - 1.2), "y")
end

return B
