--!strict
-- Wave-2 props: music, games, toys, plants, tech, magic and fun pieces.
-- Slot names follow Procedural/Families.luau (the contract with Content).
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local GLOW: Kit.Opts = { emissive = true }
local SOIL: Kit.Opts = { fixed = "#4A3424" }

-- a round pot with a rolled rim and soil, returns its top
local function pot(k: Kit, slot: string, d: number, h: number): number
	k.cyl(slot, 0, 0, 0, 0.12, d * 0.78)
	k.cyl(slot, 0, 0, 0.1, h - 0.16, d * 0.88)
	k.cyl(slot, 0, 0, h - 0.18, h, d)
	k.cyl(slot, 0, 0, h, h + 0.03, d * 0.8, SOIL)
	return h
end

-- ------------------------------------------------------------------ music & games

B.arcade_cabinet = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local deck = H * 0.45
	-- chunky side panels with a rounded top, back box, kick plate
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - 0.25
		k.rbox("cabinet", x0, 0, -D / 2 + 0.35, x0 + 0.25, H, D / 2, 0.45, "x", nil, true)
		k.rbox("cabinet", x0, 0, -D / 2, x0 + 0.25, deck + 0.15, -D / 2 + 0.4, 0.15, "x", nil, true)
	end
	k.box("cabinet", -W / 2 + 0.25, 0, -D / 2 + 0.6, W / 2 - 0.25, H - 0.2, D / 2)
	k.box("trim", -W / 2 + 0.25, 0, -D / 2 + 0.3, W / 2 - 0.25, 0.4, -D / 2 + 0.6)
	k.box("cabinet", -W / 2 + 0.25, 0.4, -D / 2 + 0.2, W / 2 - 0.25, deck, -D / 2 + 0.6)
	-- coin door
	k.rbox("trim", -0.45, deck * 0.35, -D / 2 + 0.12, 0.45, deck * 0.75, -D / 2 + 0.2, 0.1, "z")
	k.box("buttons", -0.25, deck * 0.6, -D / 2 + 0.1, -0.1, deck * 0.68, -D / 2 + 0.12, GLOW)
	k.box("buttons", 0.1, deck * 0.6, -D / 2 + 0.1, 0.25, deck * 0.68, -D / 2 + 0.12, GLOW)
	-- sloped control deck with joystick and buttons
	k.wedge("cabinet", -W / 2 + 0.25, deck, -D / 2 + 0.05, W / 2 - 0.25, deck + 0.4, -D / 2 + 0.6, 0)
	k.cyl("buttons", -W * 0.18, -D / 2 + 0.45, deck + 0.3, deck + 0.65, 0.1)
	k.ball("buttons", -W * 0.18, deck + 0.7, -D / 2 + 0.45, 0.3)
	for i = 0, 2 do
		k.cyl("buttons", W * 0.02 + i * 0.3, -D / 2 + 0.45, deck + 0.3, deck + 0.42, 0.2, GLOW)
	end
	-- screen in a bezel, marquee on top
	local sy0, sy1 = deck + 0.55, H - 1.1
	k.rbox("trim", -W / 2 + 0.25, sy0, -D / 2 + 0.55, W / 2 - 0.25, sy1, -D / 2 + 0.65, 0.1, "z")
	k.rbox(
		"screen",
		-W / 2 + 0.45,
		sy0 + 0.2,
		-D / 2 + 0.5,
		W / 2 - 0.45,
		sy1 - 0.2,
		-D / 2 + 0.55,
		0.15,
		"z",
		GLOW
	)
	k.box("cabinet", -W / 2 + 0.25, H - 1.1, -D / 2 + 0.45, W / 2 - 0.25, H - 0.95, D / 2)
	k.rbox(
		"screen",
		-W / 2 + 0.3,
		H - 0.95,
		-D / 2 + 0.35,
		W / 2 - 0.3,
		H - 0.2,
		-D / 2 + 0.5,
		0.15,
		"z",
		GLOW
	)
end

B.piano = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local kb = math.min(2.5, H * 0.52)
	local back = D / 2 - math.min(1.2, D * 0.5)
	-- upright case with rounded top
	k.box("body", -W / 2, 0.2, back, W / 2, H - 0.4, D / 2)
	k.rbox("body", -W / 2 - 0, H - 0.45, back - 0.1, W / 2, H, D / 2, 0.2, "x", nil, true)
	k.box("trim", -W / 2 + 0.1, 0, back + 0.1, W / 2 - 0.1, 0.2, D / 2 - 0.05)
	-- side cheeks and the keybed
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - 0.3
		k.rbox("body", x0, 0.2, -D / 2 + 0.3, x0 + 0.3, kb + 0.25, back + 0.05, 0.14, "x", nil, true)
		k.cyl("body", sx * (W / 2 - 0.15), -D / 2 + 0.5, 0, kb - 0.3, 0.3)
		k.ball("body", sx * (W / 2 - 0.15), 0.15, -D / 2 + 0.5, 0.36)
	end
	k.box("body", -W / 2 + 0.3, kb - 0.4, -D / 2 + 0.3, W / 2 - 0.3, kb - 0.1, back)
	k.box("keys", -W / 2 + 0.3, kb - 0.1, -D / 2 + 0.3, W / 2 - 0.3, kb + 0.02, back - 0.15)
	-- black keys in groups of 2 and 3
	local n = math.floor((W - 0.6) / 0.17)
	local kw = (W - 0.6) / n
	local pattern = { 1, 1, 0, 1, 1, 1, 0 }
	for i = 0, n - 2 do
		if pattern[(i % 7) + 1] == 1 then
			local x = -W / 2 + 0.3 + (i + 1) * kw
			k.box("sharps", x - kw * 0.3, kb + 0.02, back - 0.55, x + kw * 0.3, kb + 0.14, back - 0.15)
		end
	end
	k.box("body", -W / 2 + 0.3, kb + 0.02, back - 0.15, W / 2 - 0.3, kb + 0.3, back)
	-- music stand and pedals
	k.rbox("trim", -W * 0.25, kb + 0.5, back - 0.12, W * 0.25, kb + 1.2, back, 0.1, "z")
	for i = -1, 1 do
		k.box("trim", i * 0.3 - 0.08, 0.2, back - 0.35, i * 0.3 + 0.08, 0.3, back)
	end
end

B.guitar_stand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("stand", -m / 2 + 0.1, 0, -D / 2 + 0.2, m / 2 - 0.1, 0.18, D / 2 - 0.1, 0.09, "x")
	k.cyl("stand", 0, D / 2 - 0.3, 0.18, H - 0.6, 0.18)
	k.cylZ("stand", -0.05, D / 2 - 0.2, 0, H - 0.7, 0.14)
	k.box("stand", -m / 2 + 0.2, 0.18, -D / 2 + 0.25, m / 2 - 0.2, 0.4, -D / 2 + 0.5)
	-- guitar: a figure-eight body, neck and headstock
	local b1 = math.min(m - 0.15, H * 0.32)
	local b2 = b1 * 0.78
	local z0, z1 = -0.25, 0.15
	k.cylZ("body", z0, z1, 0, 0.3 + b1 / 2, b1)
	k.cylZ("body", z0, z1, 0, 0.3 + b1 * 0.92 + b2 / 2 - 0.1, b2)
	k.cylZ("stand", z0 - 0.05, z0, 0, 0.3 + b1 * 0.62, b1 * 0.3)
	k.box("stand", -b1 * 0.25, 0.3 + b1 * 0.22, z0 - 0.05, b1 * 0.25, 0.3 + b1 * 0.3, z0)
	k.box("neck", -0.12, 0.3 + b1 + b2 * 0.5, z0 + 0.05, 0.12, H - 0.45, z1 - 0.05)
	k.rbox("neck", -0.2, H - 0.5, z0 + 0.05, 0.2, H, z1 - 0.05, 0.1, "z")
end

B.drum_kit = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- bass drum on its side, front head facing the viewer
	local bd = math.min(1.9, H * 0.55, W * 0.42)
	local bz0, bz1 = -D / 2 + 0.6, -D / 2 + 0.6 + math.min(1.3, D * 0.4)
	k.cylZ("shells", bz0 + 0.1, bz1, 0, bd / 2, bd)
	k.cylZ("heads", bz0, bz0 + 0.1, 0, bd / 2, bd - 0.1)
	k.cylZ("shells", bz0 - 0.05, bz0, 0, bd / 2, bd * 0.35)
	-- toms on the bass drum, floor tom right, snare left on a stand
	for _, sx in { -1, 1 } do
		local x = sx * bd * 0.28
		k.cyl("shells", x, bz1 - 0.2, bd, bd + 0.55, 0.75)
		k.cyl("heads", x, bz1 - 0.2, bd + 0.55, bd + 0.6, 0.72)
	end
	local fx = W / 2 - 0.65
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("stands", fx + sx * 0.4, -0.1 + sz * 0.4, 0, 0.5, 0.08)
		end
	end
	k.cyl("shells", fx, -0.1, 0.4, 1.6, 1.1)
	k.cyl("heads", fx, -0.1, 1.6, 1.66, 1.06)
	local sx0 = -W / 2 + 0.8
	k.cyl("stands", sx0, -0.2, 0, 1.4, 0.1)
	k.cyl("stands", sx0, -0.2, 0, 0.08, 0.8)
	k.cyl("shells", sx0, -0.2, 1.4, 1.85, 0.95)
	k.cyl("heads", sx0, -0.2, 1.85, 1.9, 0.92)
	-- cymbals on tall stands
	for _, c in { { -W / 2 + 0.75, D / 2 - 0.75, H - 0.15 }, { W / 2 - 0.75, D / 2 - 0.7, H - 0.4 } } do
		k.cyl("stands", c[1], c[2], 0, c[3] - 0.05, 0.1)
		k.cyl("stands", c[1], c[2], 0, 0.08, 0.7)
		k.cyl("cymbals", c[1], c[2], c[3] - 0.08, c[3], 1.3)
		k.cyl("cymbals", c[1], c[2], c[3], c[3] + 0.08 - 0.08, 0.3)
	end
	k.cyl("stands", W / 2 - 0.4, -D / 2 + 0.45, 0, 1.9, 0.08) -- hi-hat
	k.cyl("cymbals", W / 2 - 0.4, -D / 2 + 0.45, 1.8, 1.9, 0.75)
	k.cyl("cymbals", W / 2 - 0.4, -D / 2 + 0.45, 1.95, 2.05, 0.75)
end

B.jukebox = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local r = W / 2
	-- arched body: a rounded-top slab, a glowing arch band, a grille
	k.rbox("cabinet", -W / 2, 0.15, -D / 2 + 0.3, W / 2, H, D / 2, r, "z", nil, true)
	k.rbox("trim", -W / 2 + 0.05, 0, -D / 2 + 0.25, W / 2 - 0.05, 0.25, D / 2 - 0.05, 0.12, "y")
	k.rbox(
		"glow",
		-W / 2 + 0.12,
		0.3,
		-D / 2 + 0.2,
		W / 2 - 0.12,
		H - 0.12,
		-D / 2 + 0.3,
		r - 0.12,
		"z",
		nil,
		true
	)
	k.rbox(
		"cabinet",
		-W / 2 + 0.38,
		0.35,
		-D / 2 + 0.15,
		W / 2 - 0.38,
		H - 0.38,
		-D / 2 + 0.25,
		r - 0.38,
		"z",
		nil,
		true
	)
	k.box("glow", -W / 2 + 0.12, 0.3, -D / 2 + 0.12, -W / 2 + 0.38, H - r, -D / 2 + 0.2, GLOW)
	k.box("glow", W / 2 - 0.38, 0.3, -D / 2 + 0.12, W / 2 - 0.12, H - r, -D / 2 + 0.2, GLOW)
	-- record window (dome) and speaker grille with bars
	local wy = H - r - 0.1
	k.rbox("trim", -W / 2 + 0.5, wy - 0.8, -D / 2 + 0.08, W / 2 - 0.5, wy + 0.5, -D / 2 + 0.15, 0.4, "z")
	k.cylZ("glow", -D / 2 + 0.05, -D / 2 + 0.08, 0, wy - 0.15, 0.7, GLOW)
	k.rbox("grille", -W / 2 + 0.5, 0.55, -D / 2 + 0.1, W / 2 - 0.5, wy - 1.0, -D / 2 + 0.15, 0.15, "z")
	local bars = 4
	for i = 1, bars do
		local x = -W / 2 + 0.5 + i * (W - 1.0) / (bars + 1)
		k.cyl("trim", x, -D / 2 + 0.09, 0.65, wy - 1.1, 0.08)
	end
	k.cylX("trim", -W / 2 + 0.5, W / 2 - 0.5, wy - 0.9, -D / 2 + 0.09, 0.12)
end

B.tv_retro = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local legH = math.min(0.8, H * 0.28)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("legs", sx * (W / 2 - 0.35), sz * (D / 2 - 0.35), 0, legH + 0.1, 0.16)
		end
	end
	local top = H - 0.55
	k.rbox("cabinet", -W / 2, legH, -D / 2 + 0.05, W / 2, top, D / 2 - 0.1, 0.35, "z")
	k.rbox("cabinet", -W / 2 + 0.35, legH + 0.2, D / 2 - 0.3, W / 2 - 0.35, top - 0.2, D / 2, 0.3, "z")
	local sw = W * 0.66
	k.rbox(
		"legs",
		-W / 2 + 0.15,
		legH + 0.15,
		-D / 2,
		-W / 2 + 0.15 + sw,
		top - 0.15,
		-D / 2 + 0.06,
		0.3,
		"z"
	)
	k.rbox(
		"screen",
		-W / 2 + 0.25,
		legH + 0.25,
		-D / 2 - 0,
		-W / 2 + 0.05 + sw,
		top - 0.25,
		-D / 2 + 0.03,
		0.28,
		"z",
		GLOW
	)
	local kx = (W / 2 - 0.15 + -W / 2 + 0.15 + sw) / 2
	k.cylZ("knobs", -D / 2, -D / 2 + 0.12, kx, top - 0.5, 0.3)
	k.cylZ("knobs", -D / 2, -D / 2 + 0.12, kx, top - 1.0, 0.3)
	for i = 0, 2 do
		k.box(
			"legs",
			kx - 0.18,
			legH + 0.3 + i * 0.12,
			-D / 2 + 0.03,
			kx + 0.18,
			legH + 0.36 + i * 0.12,
			-D / 2 + 0.06
		)
	end
	-- rabbit-ear antenna
	k.cyl("legs", 0, 0, top, top + 0.15, 0.5)
	for _, sx in { -1, 1 } do
		k.box("legs", math.min(0, sx * 0.25), top + 0.1, -0.03, math.max(0, sx * 0.25), top + 0.16, 0.03)
		k.cyl("legs", sx * 0.25, 0, top + 0.1, H - 0.08, 0.05)
		k.ball("knobs", sx * 0.25, H - 0.08, 0, 0.14)
	end
end

B.rocking_horse = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- two smooth curved rockers (bent tubes) joined by a dowel
	local half = W / 2 - 0.15
	local R = math.max(half * 1.6, 2.5)
	local span = math.asin(math.min(0.99, half / R))
	for _, sz in { -1, 1 } do
		local z = sz * (D / 2 - 0.15)
		k.arcZ(
			"rockers",
			0,
			R + 0.12,
			R,
			-math.pi / 2 - span,
			-math.pi / 2 + span,
			18,
			0.24,
			z - 0.12,
			z + 0.12
		)
	end
	local legTop = H * 0.45
	for _, sx in { -1, 1 } do
		k.cylZ("rockers", -D / 2 + 0.15, D / 2 - 0.15, sx * W * 0.28, 0.35, 0.14)
		for _, sz in { -1, 1 } do
			k.cyl("body", sx * W * 0.25, sz * (D / 2 - 0.2), 0.25, legTop + 0.1, 0.2)
		end
	end
	-- plump pill body, raised neck and a round-snouted head
	local bodyH = math.min(0.9, H * 0.3)
	k.rbox("body", -W * 0.32, legTop, -D * 0.27, W * 0.3, legTop + bodyH, D * 0.27, bodyH / 2, "x")
	local nx = -W / 2 + 0.9
	k.rbox("body", nx - 0.3, legTop + bodyH * 0.4, -0.22, nx + 0.2, H - 0.55, 0.22, 0.2, "z")
	local hx0 = math.max(-W / 2 + 0.05, nx - 0.8)
	k.rbox("body", hx0, H - 0.85, -0.25, nx + 0.15, H - 0.25, 0.25, 0.26, "z")
	k.ball("mane", hx0 + 0.15, H - 0.65, -0.18, 0.08)
	k.ball("mane", hx0 + 0.15, H - 0.65, 0.18, 0.08)
	k.ball("mane", hx0 + 0.45, H - 0.42, -0.26, 0.12)
	k.ball("mane", hx0 + 0.45, H - 0.42, 0.26, 0.12)
	-- mane as a row of tufts down the neck, ears, tail, saddle, handle
	for i = 0, 3 do
		k.ball("mane", nx + 0.12 - i * 0.02, H - 0.3 - i * 0.3, 0, 0.3)
	end
	k.wedge("mane", nx - 0.15, H - 0.25, -0.2, nx + 0.05, H, -0.06, 1)
	k.wedge("mane", nx - 0.15, H - 0.25, 0.06, nx + 0.05, H, 0.2, 1)
	k.rbox("mane", W * 0.26, legTop - 0.1, -0.12, W * 0.38, legTop + bodyH, 0.12, 0.06, "z")
	k.rbox(
		"saddle",
		-W * 0.12,
		legTop + bodyH - 0.06,
		-D * 0.29,
		W * 0.12,
		legTop + bodyH + 0.16,
		D * 0.29,
		0.1,
		"z"
	)
	k.cylZ("rockers", -0.4, 0.4, nx - 0.1, H - 0.6, 0.12)
end

B.dollhouse = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local eave = H * 0.6
	k.box("trim", -W / 2, 0, -D / 2, W / 2, 0.2, D / 2)
	k.box("walls", -W / 2 + 0.1, 0.2, -D / 2 + 0.1, W / 2 - 0.1, eave, D / 2 - 0.05)
	-- gable roof from two wedges, chimney
	k.wedge("roof", -W / 2, eave, -D / 2, 0, H, D / 2, 1)
	k.wedge("roof", 0, eave, -D / 2, W / 2, H, D / 2, 3)
	k.box("trim", W * 0.22, eave + (H - eave) * 0.35, -0.2, W * 0.22 + 0.3, H - 0.25, 0.2)
	k.box("trim", -W / 2 + 0.1, eave - 0.1, -D / 2 + 0.05, W / 2 - 0.1, eave, D / 2 - 0.05)
	-- door and windows on the front
	k.rbox("trim", -0.3, 0.2, -D / 2 + 0.03, 0.3, eave * 0.5, -D / 2 + 0.1, 0.25, "z", nil, true)
	for _, sx in { -1, 1 } do
		for _, row in { 0.3, 0.68 } do
			local x, y = sx * W * 0.28, eave * row
			if not (row < 0.5 and math.abs(x) < 0.5) then
				k.rbox("trim", x - 0.3, y - 0.3, -D / 2 + 0.04, x + 0.3, y + 0.3, -D / 2 + 0.1, 0.08, "z")
				k.box("windows", x - 0.2, y - 0.2, -D / 2 + 0.02, x + 0.2, y + 0.2, -D / 2 + 0.04, GLOW)
			end
		end
	end
	k.cylZ("windows", -D / 2 + 0.02, -D / 2 + 0.06, 0, eave + (H - eave) * 0.35, 0.45, GLOW)
end

B.sculpture_abstract = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local ph = math.min(1.2, H * 0.3)
	k.rbox("plinth", -m / 2 + 0.05, 0, -m / 2 + 0.05, m / 2 - 0.05, ph, m / 2 - 0.05, 0.12, "y")
	k.rbox("plinth", -m / 2, ph - 0.12, -m / 2, m / 2, ph, m / 2, 0.15, "y")
	-- balanced pebble stack, alternately offset
	local y = ph
	local sizes = { 0.95, 0.75, 0.85, 0.6, 0.45 }
	local avail = H - ph - 0.35
	local sum = 0
	for _, s in sizes do
		sum += s
	end
	for i, s in sizes do
		local ht = avail * s / sum
		local off = (if i % 2 == 0 then 0.1 else -0.1) * m
		local wd = math.min(m - 0.05 - 2 * math.abs(off), (m - 0.2) * (1.15 - i * 0.12))
		k.rbox(
			"form",
			off - wd / 2,
			y,
			-wd * 0.4,
			off + wd / 2,
			y + ht,
			wd * 0.4,
			math.min(ht / 2, wd / 2) * 0.95,
			"z"
		)
		y += ht
	end
	k.ball("accent", 0, H - 0.18, 0, 0.36)
	k.arcZ("accent", 0, ph + avail * 0.5, m * 0.42, -math.pi * 0.25, math.pi * 0.6, 10, 0.12, -0.06, 0.06)
end

-- ------------------------------------------------------------------ plants

B.terrarium = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.25, m * 0.9)
	k.cyl("base", 0, 0, 0.25, 0.32, m * 0.8, SOIL)
	local gr = math.min(m * 0.85, H - 0.3)
	k.cyl("glass", 0, 0, 0.32, H - gr / 2, gr, { mat = "glass", alpha = 0.6 })
	k.ball("glass", 0, H - gr / 2, 0, gr, { mat = "glass", alpha = 0.6 })
	k.ball("plants", -gr * 0.18, 0.55, 0.05, gr * 0.35)
	k.ball("plants", gr * 0.2, 0.48, -0.1, gr * 0.25)
	k.cyl("plants", gr * 0.05, gr * 0.15, 0.32, 0.32 + gr * 0.55, 0.12)
	k.ball("plants", gr * 0.05, 0.32 + gr * 0.55, gr * 0.15, 0.2)
	k.ball("base", gr * 0.2, 0.36, gr * 0.2, 0.15)
	k.cyl("base", 0, 0, H - 0.08, H, 0.18)
end

B.bonsai = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- shallow rectangular pot on little feet
	k.rbox("pot", -W / 2 + 0.05, 0.05, -D / 2 + 0.1, W / 2 - 0.05, 0.4, D / 2 - 0.1, 0.12, "y")
	k.box("pot", -W / 2 + 0.15, 0, -D / 2 + 0.2, -W / 2 + 0.35, 0.05, D / 2 - 0.2)
	k.box("pot", W / 2 - 0.35, 0, -D / 2 + 0.2, W / 2 - 0.15, 0.05, D / 2 - 0.2)
	k.box("pot", -W / 2 + 0.15, 0.4, -D / 2 + 0.2, W / 2 - 0.15, 0.42, D / 2 - 0.2, SOIL)
	-- twisting trunk and cloud pads
	k.cyl("trunk", -0.1, 0, 0.4, H * 0.5, 0.22)
	k.cylX("trunk", -0.1, W * 0.25, H * 0.5, 0, 0.18)
	k.cyl("trunk", W * 0.25, 0, H * 0.5, H * 0.72, 0.16)
	k.cylX("trunk", -W * 0.3, -0.1, H * 0.62, 0, 0.14)
	local ph = math.min(0.35, H * 0.2)
	local hw = math.min(0.42, W * 0.24)
	local cx = math.min(W * 0.25, W / 2 - hw - 0.02)
	local lz = math.min(0.35, D / 2 - 0.05)
	k.rbox("leaves", cx - hw, H - ph, -lz, cx + hw, H, lz, ph / 2, "x")
	local lx = math.max(-W * 0.3, -W / 2 + hw * 0.8 + 0.02)
	k.rbox(
		"leaves",
		lx - hw * 0.8,
		H * 0.62,
		-lz * 0.85,
		lx + hw * 0.8,
		H * 0.62 + ph * 0.9,
		lz * 0.85,
		ph * 0.45,
		"x"
	)
	k.rbox(
		"leaves",
		cx - 0.1,
		H * 0.55,
		-lz * 0.8,
		W / 2 - 0.05,
		H * 0.55 + ph * 0.8,
		lz * 0.8,
		ph * 0.4,
		"x"
	)
	k.ball("trunk", W * 0.3, 0.45, D * 0.2, 0.14)
end

B.cactus = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local ph = math.min(0.7, H * 0.28)
	pot(k, "pot", m * 0.9, ph)
	local cd = m * 0.45
	local top = H - 0.25
	k.cyl("cactus", 0, 0, ph, top - cd / 2, cd)
	k.ball("cactus", 0, top - cd / 2, 0, cd)
	-- two arms at different heights
	local ad = cd * 0.6
	for i, sx in { -1, 1 } do
		local ay = ph + (top - ph) * (if i == 1 then 0.35 else 0.5)
		local ax = sx * (cd / 2 + ad * 0.5)
		k.cylX("cactus", math.min(0, ax), math.max(0, ax), ay, 0, ad)
		k.cyl("cactus", ax, 0, ay, ay + (top - ay) * 0.55, ad)
		k.ball("cactus", ax, ay + (top - ay) * 0.55, 0, ad)
	end
	k.ball("flower", 0, H - 0.18, 0, 0.36)
	k.ball("flower", 0.12, H - 0.25, -0.1, 0.18)
end

B.tree_indoor = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local ph = math.min(1.5, H * 0.18)
	pot(k, "pot", m * 0.55, ph)
	k.cyl("trunk", 0, 0, ph, H * 0.7, 0.4)
	k.cylX("trunk", 0, m * 0.25, H * 0.5, 0, 0.24)
	k.cyl("trunk", m * 0.25, 0, H * 0.5, H * 0.62, 0.22)
	-- a lumpy canopy of overlapping leaf balls
	local cb = math.min(m * 0.78, H * 0.5)
	local cy = H - cb / 2
	k.ball("leaves", 0, cy, 0, cb)
	local so = m / 2 - cb * 0.36 - 0.03
	k.ball("leaves", -so, cy - cb * 0.25, m * 0.04, cb * 0.72)
	k.ball("leaves", so, cy - cb * 0.3, -m * 0.04, cb * 0.72)
	k.ball("leaves", 0, cy - cb * 0.2, -m * 0.24, cb * 0.62)
	k.ball("leaves", m * 0.05, cy - cb * 0.15, m * 0.26, cb * 0.62)
	k.ball("leaves", m * 0.28, H * 0.66, 0, cb * 0.45)
end

B.holiday_tree = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local ph = math.min(1.0, H * 0.12)
	k.cyl("pot", 0, 0, 0, ph, m * 0.32)
	k.cyl("pot", 0, 0, ph - 0.15, ph, m * 0.36)
	k.cyl("tree", 0, 0, ph, ph + 0.5, 0.4)
	-- tiers of stacked discs that taper to a point
	local starH = math.min(0.9, H * 0.1)
	local tiers = 5
	local y0 = ph + 0.3
	local th = (H - starH - y0) / tiers
	local o: Kit.Opts = { emissive = true }
	for i = 0, tiers - 1 do
		local yb = y0 + i * th
		local d0 = m * (1 - i * 0.17)
		k.cyl("tree", 0, 0, yb, yb + th * 0.5, d0)
		k.cyl("tree", 0, 0, yb + th * 0.5, yb + th * 1.05, d0 * 0.72)
		local r = d0 / 2 - 0.12
		for j = 0, 3 do
			local a = j * math.pi / 2 + i * 0.7
			k.ball("ornaments", math.cos(a) * r, yb + 0.1, math.sin(a) * r, 0.3, o)
		end
	end
	k.cyl("tree", 0, 0, H - starH - 0.1, H - starH + 0.05, 0.3)
	-- star: a ball with four points
	local sy = H - starH / 2
	k.ball("star", 0, sy, 0, starH * 0.55, o)
	k.cbox("star", 0, sy, 0, starH, starH * 0.25, starH * 0.25, o)
	k.cbox("star", 0, sy, 0, starH * 0.25, starH, starH * 0.25, o)
	k.light(0, H * 0.5, 0)
end

B.pumpkin_stack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- three pumpkins, each a cluster of ribs, getting smaller
	local sizes = { 1.0, 0.75, 0.55 }
	local total = 0
	for _, s in sizes do
		total += s * 0.85
	end
	local unit = math.min(m, (H - 0.3) / total)
	local y = 0
	local top = 0
	for i, s in sizes do
		local d = unit * s
		local hgt = d * 0.85
		local cy = y + hgt / 2
		local off = (if i == 2 then 0.06 else 0) * m
		k.ball("pumpkin", off, cy, 0, hgt)
		k.ball("pumpkin", off - d * 0.2, cy, 0, hgt * 0.95)
		k.ball("pumpkin", off + d * 0.2, cy, 0, hgt * 0.95)
		k.ball("pumpkin", off, cy, -d * 0.18, hgt * 0.92)
		y += hgt * 0.92
		top = y
	end
	k.cyl("stem", 0.06 * m, 0, top - 0.05, math.min(H, top + 0.28), 0.18)
	k.wedge("leaves", 0.06 * m + 0.05, top - 0.05, -0.15, 0.06 * m + 0.45, top + 0.1, 0.15, 3)
	k.ball("leaves", -unit * 0.42, unit * 0.4, -unit * 0.3, 0.2)
end

B.snowman_plush = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bd = math.min(m * 0.95, H * 0.5)
	local hd = math.min(bd * 0.78, H - bd * 0.85 - 0.35)
	local hy = bd * 0.85 + hd / 2
	k.ball("snow", 0, bd / 2, 0, bd)
	k.ball("snow", 0, hy, 0, hd)
	for _, sx in { -1, 1 } do
		k.ball("snow", sx * (m / 2 - bd * 0.15), bd * 0.6, -0.05, bd * 0.3)
		k.ball("snow", sx * bd * 0.22, bd * 0.13, -bd * 0.3, bd * 0.26)
	end
	-- scarf ring and tail, beanie with pompom
	k.cyl("scarf", 0, 0, bd * 0.82, bd * 0.82 + 0.22, hd * 0.9)
	k.rbox("scarf", hd * 0.15, bd * 0.4, -bd * 0.48, hd * 0.4, bd * 0.85, -bd * 0.36, 0.06, "z")
	k.cyl("hat", 0, 0, hy + hd * 0.2, hy + hd * 0.32, hd * 0.92)
	k.ball("hat", 0, hy + hd * 0.32, 0, hd * 0.82)
	k.ball("buttons", 0, math.min(H - 0.15, hy + hd * 0.75), 0, 0.3)
	k.ball("buttons", 0, bd * 0.62, -bd * 0.47, 0.16)
	k.ball("buttons", 0, bd * 0.38, -bd * 0.49, 0.16)
	k.ball("hat", -hd * 0.18, hy + hd * 0.05, -hd * 0.44, 0.1)
	k.ball("hat", hd * 0.18, hy + hd * 0.05, -hd * 0.44, 0.1)
	k.cylZ("snow", -hd / 2 - 0.15, -hd / 2 + 0.1, 0, hy - hd * 0.06, 0.14, { fixed = "#F28C2B" })
end

-- ------------------------------------------------------------------ magic & tech

B.crystal_ball = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stand", 0, 0, 0, 0.12, m * 0.85)
	k.cyl("stand", 0, 0, 0.12, 0.32, m * 0.55)
	k.cyl("trim", 0, 0, 0.32, 0.4, m * 0.7)
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.ball("trim", math.cos(a) * m * 0.3, 0.45, math.sin(a) * m * 0.3, 0.18)
	end
	local od = math.min(m * 0.82, H - 0.32)
	k.ball("orb", 0, H - od / 2, 0, od, { emissive = true, mat = "glass", alpha = 0.2 })
	k.ball("trim", od * 0.1, H - od * 0.55, -od * 0.05, od * 0.35, GLOW)
end

B.robot_buddy = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- tread feet, a rounded body, a big head with a face screen
	for _, sx in { -1, 1 } do
		k.rbox("face", sx * m * 0.22 - 0.22, 0, -m * 0.38, sx * m * 0.22 + 0.22, 0.4, m * 0.38, 0.18, "x")
	end
	local bh = H * 0.38
	k.cyl("accent", 0, 0, 0.4, 0.55, 0.4)
	k.rbox("body", -m * 0.36, 0.5, -m * 0.3, m * 0.36, 0.5 + bh, m * 0.3, 0.25, "z")
	k.rbox("accent", -m * 0.15, 0.5 + bh * 0.3, -m * 0.32, m * 0.15, 0.5 + bh * 0.7, -m * 0.28, 0.08, "z")
	k.ball("eyes", 0, 0.5 + bh * 0.5, -m * 0.33, 0.14, GLOW)
	for _, sx in { -1, 1 } do
		k.cylX("accent", sx * m * 0.36, sx * (m / 2 - 0.12), 0.5 + bh * 0.75, 0, 0.18)
		k.ball("body", sx * (m / 2 - 0.15), 0.5 + bh * 0.45, 0, 0.3)
		k.cyl("accent", sx * (m / 2 - 0.15), 0, 0.5 + bh * 0.45, 0.5 + bh * 0.75, 0.14)
	end
	local hy0 = 0.5 + bh + 0.1
	local hh = math.min(H - hy0 - 0.45, m * 0.6)
	k.cyl("accent", 0, 0, hy0 - 0.1, hy0, 0.3)
	k.rbox("body", -m * 0.42, hy0, -m * 0.34, m * 0.42, hy0 + hh, m * 0.34, 0.3, "z")
	k.rbox("face", -m * 0.32, hy0 + 0.12, -m * 0.37, m * 0.32, hy0 + hh - 0.12, -m * 0.33, 0.2, "z")
	for _, sx in { -1, 1 } do
		k.ball("eyes", sx * m * 0.14, hy0 + hh * 0.55, -m * 0.37, math.min(0.24, hh * 0.3), GLOW)
		k.cylX("accent", sx * m * 0.42, sx * (m / 2 - 0.02), hy0 + hh / 2, 0, 0.26)
	end
	k.box("eyes", -m * 0.1, hy0 + hh * 0.25, -m * 0.38, m * 0.1, hy0 + hh * 0.3, -m * 0.36, GLOW)
	k.cyl("accent", 0, 0, hy0 + hh, H - 0.2, 0.08)
	k.ball("eyes", 0, H - 0.15, 0, 0.3, GLOW)
end

B.server_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("cabinet", -W / 2, 0.15, -D / 2 + 0.1, W / 2, H, D / 2, 0.15, "y")
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.bun("cabinet", sx * (W / 2 - 0.25), sz * (D / 2 - 0.3), 0, 0.2, 0.3)
		end
	end
	k.rbox("cabinet", -W / 2 + 0.05, H - 0.3, -D / 2, W / 2 - 0.05, H, D / 2, 0.12, "x", nil, true)
	-- stacked server units, each with a status LED row and vents
	local units = math.max(3, math.floor((H - 0.8) / 0.75))
	local uh = (H - 0.8) / units
	for i = 0, units - 1 do
		local y = 0.4 + i * uh
		k.box("panels", -W / 2 + 0.15, y + 0.04, -D / 2 + 0.02, W / 2 - 0.15, y + uh - 0.04, -D / 2 + 0.1)
		for j = 0, 2 do
			local c = if (i + j) % 3 == 0 then "#FF6B6B" else nil
			k.cbox(
				"leds",
				-W / 2 + 0.35 + j * 0.22,
				y + uh / 2,
				-D / 2 + 0.01,
				0.12,
				0.12,
				0.04,
				{ emissive = true, fixed = c }
			)
		end
		k.box(
			"cabinet",
			W / 2 - 0.95,
			y + uh / 2 - 0.12,
			-D / 2 + 0.0,
			W / 2 - 0.3,
			y + uh / 2 - 0.06,
			-D / 2 + 0.02
		)
		k.box(
			"cabinet",
			W / 2 - 0.95,
			y + uh / 2 + 0.06,
			-D / 2 + 0.0,
			W / 2 - 0.3,
			y + uh / 2 + 0.12,
			-D / 2 + 0.02
		)
	end
end

B.control_console = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local deskH = math.min(2.6, H * 0.62)
	k.rbox("body", -W / 2, 0, -D / 2 + 0.3, W / 2, deskH - 0.4, D / 2, 0.25, "y")
	k.box("panel", -W / 2 + 0.3, 0.15, -D / 2 + 0.25, W / 2 - 0.3, 0.3, -D / 2 + 0.3)
	k.wedge("body", -W / 2, deskH - 0.4, -D / 2, W / 2, deskH, 0, 0)
	k.box("body", -W / 2, deskH - 0.4, 0, W / 2, deskH, D / 2)
	k.wedge("panel", -W / 2 + 0.3, deskH - 0.35, -D / 2 + 0.25, W / 2 - 0.3, deskH + 0.03, -0.15, 0)
	-- button bank on the slope
	local cols = math.max(4, math.floor((W - 1) / 0.5))
	for i = 0, cols - 1 do
		local x = -W / 2 + 0.6 + i * (W - 1.2) / (cols - 1)
		local o: Kit.Opts = if i % 3 == 0 then { emissive = true, fixed = "#FF5A5A" } else GLOW
		k.cyl("buttons", x, -D / 2 + 0.7, deskH - 0.2, deskH - 0.05, 0.22, o)
	end
	k.cyl("buttons", W / 2 - 0.6, 0.3, deskH, deskH + 0.45, 0.1)
	k.ball("buttons", W / 2 - 0.6, deskH + 0.5, 0.3, 0.3, { fixed = "#D7263D" })
	-- three screens on a back riser
	k.rbox("body", -W / 2 + 0.1, deskH, D / 2 - 0.5, W / 2 - 0.1, H, D / 2, 0.25, "z", nil, true)
	local sw = (W - 0.8) / 3
	for i = 0, 2 do
		local x0 = -W / 2 + 0.3 + i * (sw + 0.1)
		k.rbox("panel", x0, deskH + 0.15, D / 2 - 0.55, x0 + sw, H - 0.25, D / 2 - 0.5, 0.12, "z")
		k.rbox(
			"screens",
			x0 + 0.1,
			deskH + 0.25,
			D / 2 - 0.58,
			x0 + sw - 0.1,
			H - 0.35,
			D / 2 - 0.55,
			0.1,
			"z",
			GLOW
		)
	end
end

B.ship_wheel = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, H)
	local cy = H / 2
	local r = m / 2 - 0.42
	local z0, z1 = -D / 2 + 0.1, D / 2 - 0.1
	-- rim as a bent tube, eight spokes with turned handles, a hub
	k.arcZ("wheel", 0, cy, r, 0, 2 * math.pi, 28, 0.28, z0, z1)
	k.box("wheel", -m / 2 + 0.4, cy - 0.08, z0 + 0.05, m / 2 - 0.4, cy + 0.08, z1 - 0.05)
	k.box("wheel", -0.08, cy - m / 2 + 0.4, z0 + 0.05, 0.08, cy + m / 2 - 0.4, z1 - 0.05)
	for i = 0, 7 do
		local a = i * math.pi / 4
		local c, s = math.cos(a), math.sin(a)
		if i % 2 == 1 then
			for t = 1, 5 do
				local rr = r * t / 5.5
				k.cylZ("wheel", z0 + 0.05, z1 - 0.05, c * rr, cy + s * rr, 0.16)
			end
		end
		k.cylZ("wheel", z0 + 0.05, z1 - 0.05, c * (r + 0.22), cy + s * (r + 0.22), 0.22)
		k.ball("hub", c * (m / 2 - 0.13), cy + s * (m / 2 - 0.13), 0, 0.26)
	end
	k.cylZ("hub", -D / 2, D / 2, 0, cy, math.min(0.75, m * 0.25))
	k.cylZ("wheel", -D / 2, D / 2 - 0.15, 0, cy, math.min(0.45, m * 0.15))
end

B.pinball = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local legH = math.min(2.0, H * 0.45)
	local bodyTop = legH + 0.7
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (W / 2 - 0.2), sz * (D / 2 - 0.35)
			k.box("legs", x - 0.12, 0.05, z - 0.12, x + 0.12, legH, z + 0.12)
			k.ball("legs", x, 0.1, z, 0.22)
		end
	end
	-- body sloping up to the back, glass playfield, backbox
	k.rbox("cabinet", -W / 2, legH, -D / 2, W / 2, legH + 0.45, D / 2 - 0.4, 0.15, "z")
	k.wedge("cabinet", -W / 2, legH + 0.45, -D / 2, W / 2, bodyTop, D / 2 - 0.4, 0)
	k.wedge(
		"playfield",
		-W / 2 + 0.15,
		legH + 0.46,
		-D / 2 + 0.25,
		W / 2 - 0.15,
		bodyTop - 0.06,
		D / 2 - 0.55,
		0
	)
	k.ball("legs", -0.35, legH + 0.65, -D / 2 + 0.95, 0.22)
	k.ball("legs", 0.35, legH + 0.65, -D / 2 + 0.95, 0.22)
	for _, p in { { 0, 0.5 }, { -0.45, 0.65 }, { 0.45, 0.7 } } do
		local z = -D / 2 + 0.25 + p[2] * (D - 0.8)
		local y = legH + 0.46 + (z + D / 2 - 0.25) / (D - 0.8) * (bodyTop - legH - 0.52)
		k.cyl("backglass", p[1], z, y, y + 0.25, 0.4, GLOW)
	end
	k.rbox("cabinet", -W / 2, legH + 0.2, D / 2 - 0.6, W / 2, H, D / 2, 0.2, "z", nil, true)
	k.rbox(
		"backglass",
		-W / 2 + 0.2,
		bodyTop + 0.15,
		D / 2 - 0.65,
		W / 2 - 0.2,
		H - 0.2,
		D / 2 - 0.6,
		0.15,
		"z",
		GLOW
	)
	k.cyl("legs", 0, -D / 2 + 0.05, legH + 0.15, legH + 0.35, 0.18)
end

B.ice_cream_cart = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local wd = math.min(1.6, D * 0.65)
	local bodyBot = wd * 0.35
	local bodyTop = math.min(3.0, H * 0.48)
	-- big spoked wheels on the sides at one end, a caster at the other
	for _, sz in { -1, 1 } do
		local z0 = if sz < 0 then -D / 2 else D / 2 - 0.25
		k.cylZ("wheels", z0, z0 + 0.25, -W / 2 + wd / 2 + 0.1, wd / 2, wd)
		k.cylZ("cart", z0 - 0.02 * sz, z0 + 0.25 + 0.02 * sz, -W / 2 + wd / 2 + 0.1, wd / 2, wd * 0.35)
	end
	k.cyl("wheels", W / 2 - 0.5, 0, 0.4, bodyBot + 0.1, 0.18)
	k.ball("wheels", W / 2 - 0.5, 0.25, 0, 0.5)
	-- rounded cart body with a striped band and a lid
	k.rbox("cart", -W / 2 + 0.1, bodyBot, -D / 2 + 0.3, W / 2 - 0.3, bodyTop, D / 2 - 0.3, 0.35, "z")
	k.box("umbrella", -W / 2 + 0.1, bodyTop - 0.5, -D / 2 + 0.28, W / 2 - 0.3, bodyTop - 0.3, D / 2 - 0.28)
	k.rbox(
		"cart",
		-W / 2 + 0.05,
		bodyTop - 0.05,
		-D / 2 + 0.25,
		W / 2 - 0.25,
		bodyTop + 0.15,
		D / 2 - 0.25,
		0.1,
		"y"
	)
	k.cylZ("wheels", -D / 2 + 0.4, D / 2 - 0.4, W / 2 - 0.12, bodyTop - 0.3, 0.2) -- push bar
	-- three scoop tubs on top
	for i = -1, 1 do
		local x = -0.2 + i * 0.75
		k.cyl("cart", x, -0.1, bodyTop + 0.15, bodyTop + 0.3, 0.6)
		k.ball("scoops", x, bodyTop + 0.4, -0.1, 0.55)
	end
	-- umbrella: pole and a scalloped tiered canopy
	local px = 0.15
	local pz = D / 2 - 0.5
	local uy = H - 0.85
	k.cyl("wheels", px, pz, bodyTop + 0.15, uy, 0.12)
	k.cylZ("wheels", 0, pz, px, uy - 0.05, 0.1)
	k.cyl("wheels", px, 0, uy - 0.1, uy, 0.14)
	local um = math.min(W - 2 * math.abs(px) - 0.1, D - 0.05)
	k.cyl("umbrella", px, 0, uy, uy + 0.25, um)
	k.cyl("umbrella", px, 0, uy + 0.25, uy + 0.5, um * 0.7)
	k.cyl("umbrella", px, 0, uy + 0.5, uy + 0.7, um * 0.38)
	k.ball("scoops", px, H - 0.12, 0, 0.24)
end

B.monitor_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("frame", -W * 0.2, H * 0.3, D / 2 - 0.15, W * 0.2, H * 0.7, D / 2)
	local cols = math.max(2, math.floor(W / 2))
	local rows = math.max(1, math.floor(H / 1.8))
	local cw, rh = W / cols, H / rows
	for i = 0, cols - 1 do
		for j = 0, rows - 1 do
			local x0, y0 = -W / 2 + i * cw, j * rh
			k.rbox(
				"frame",
				x0 + 0.04,
				y0 + 0.04,
				-D / 2 + 0.25,
				x0 + cw - 0.04,
				y0 + rh - 0.04,
				D / 2 - 0.15,
				0.12,
				"z"
			)
			k.box(
				"screens",
				x0 + 0.16,
				y0 + 0.16,
				-D / 2 + 0.2,
				x0 + cw - 0.16,
				y0 + rh - 0.16,
				-D / 2 + 0.25,
				GLOW
			)
		end
	end
	k.cylZ(
		"frame",
		-D / 2 + 0.15,
		-D / 2 + 0.2,
		W / 2 - 0.25,
		0.25,
		0.12,
		{ emissive = true, fixed = "#5CFF8A" }
	)
end

B.fountain = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- round basin with a thick rim, water inside, tiered spout
	k.cyl("basin", 0, 0, 0, 0.2, m * 0.92)
	k.cyl("basin", 0, 0, 0.2, 0.75, m)
	k.cyl("water", 0, 0, 0.75, 0.8, m - 0.5, { mat = "glass", alpha = 0.3 })
	k.cyl("basin", 0, 0, 0.7, 0.78, m - 0.4)
	local ph = H - 1.0
	k.cyl("spout", 0, 0, 0.75, 0.75 + ph * 0.55, m * 0.14)
	k.ball("spout", 0, 0.75 + ph * 0.3, 0, m * 0.2)
	k.cyl("basin", 0, 0, 0.75 + ph * 0.55, 0.75 + ph * 0.55 + 0.25, m * 0.5)
	k.cyl(
		"water",
		0,
		0,
		0.75 + ph * 0.55 + 0.25,
		0.75 + ph * 0.55 + 0.3,
		m * 0.42,
		{ mat = "glass", alpha = 0.3 }
	)
	k.cyl("spout", 0, 0, 0.75 + ph * 0.55 + 0.25, H - 0.45, m * 0.08)
	k.ball("spout", 0, H - 0.45, 0, m * 0.16)
	k.ball("water", 0, H - 0.15, 0, 0.3, { mat = "glass", alpha = 0.35 })
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		k.ball(
			"water",
			math.cos(a) * m * 0.2,
			0.75 + ph * 0.55 + 0.1,
			math.sin(a) * m * 0.2,
			0.25,
			{ mat = "glass", alpha = 0.35 }
		)
	end
end

B.bird_cage = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.25, m * 0.92)
	k.cyl("base", 0, 0, 0.25, 0.35, m * 0.82)
	local top = H - 0.7
	local n = 12
	local r = m * 0.4
	for i = 0, n - 1 do
		local a = i * 2 * math.pi / n
		k.cyl("cage", math.cos(a) * r, math.sin(a) * r, 0.35, top, 0.07)
	end
	k.cyl("cage", 0, 0, top * 0.5, top * 0.5 + 0.06, m * 0.84)
	k.cyl("cage", 0, 0, top - 0.05, top + 0.1, m * 0.86)
	k.cyl("cage", 0, 0, top + 0.1, top + 0.3, m * 0.62)
	k.cyl("cage", 0, 0, top + 0.3, top + 0.45, m * 0.34)
	k.arcZ("cage", 0, top + 0.6, 0.12, 0, 2 * math.pi, 10, 0.06, -0.03, 0.03)
	k.cyl("cage", 0, 0, top + 0.45, top + 0.5, 0.1)
	-- perch and a round little bird
	k.cylX("base", -r, r, top * 0.42, 0, 0.08)
	local bd = math.min(0.55, m * 0.3)
	k.ball("bird", 0, top * 0.42 + bd / 2, 0, bd)
	k.ball("bird", -bd * 0.35, top * 0.42 + bd * 0.95, 0, bd * 0.6)
	k.wedge("bird", bd * 0.3, top * 0.42 + bd * 0.4, -0.06, bd * 0.75, top * 0.42 + bd * 0.65, 0.06, 1)
	k.cbox("bird", -bd * 0.7, top * 0.42 + bd * 0.95, 0, 0.14, 0.08, 0.1, { fixed = "#F2A43A" })
end

B.wall_shelf_floating = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("board", -W / 2, 0, -D / 2 + 0.05, W / 2, H, D / 2, math.min(0.15, H / 2), "x")
	k.box("edge", -W / 2 + 0.1, H * 0.3, -D / 2, W / 2 - 0.1, H * 0.7, -D / 2 + 0.05)
end

B.pegboard = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("board", -W / 2, 0, D / 2 - 0.15, W / 2, H, D / 2, 0.25, "z")
	-- a grid of peg holes
	local cols = math.max(3, math.floor(W / 0.5))
	local rows = math.max(3, math.floor(H / 0.5))
	for i = 1, cols - 1 do
		for j = 1, rows - 1 do
			if (i + j) % 2 == 0 then
				k.cylZ("pegs", D / 2 - 0.17, D / 2 - 0.15, -W / 2 + i * W / cols, j * H / rows, 0.08)
			end
		end
	end
	-- hanging bits: a hammer, a mug, a ruler, a small shelf with jars
	local z0 = -D / 2 + 0.05
	local function peg(x: number, y: number)
		k.cylZ("pegs", z0, D / 2 - 0.15, x, y, 0.1)
	end
	peg(-W * 0.32, H * 0.78)
	k.box("tools", -W * 0.32 - 0.07, H * 0.35, z0, -W * 0.32 + 0.07, H * 0.75, z0 + 0.14)
	k.rbox("tools", -W * 0.32 - 0.3, H * 0.62, z0, -W * 0.32 + 0.3, H * 0.75, z0 + 0.16, 0.06, "z")
	peg(-W * 0.08, H * 0.72)
	k.cyl("tools", -W * 0.08, z0 + 0.15, H * 0.4, H * 0.68, 0.35)
	k.box("tools", W * 0.1, H * 0.25, z0 + 0.05, W * 0.1 + 0.18, H * 0.85, z0 + 0.1)
	peg(W * 0.1 + 0.09, H * 0.88)
	k.box("pegs", W * 0.22, H * 0.38, z0, W / 2 - 0.25, H * 0.42, D / 2 - 0.15)
	local jars = math.max(1, math.min(3, math.floor((W / 2 - 0.25 - W * 0.22) / 0.35)))
	for i = 0, jars - 1 do
		k.cyl("tools", W * 0.22 + 0.2 + i * 0.35, -0.05, H * 0.42, H * 0.42 + 0.35 + 0.08 * i, 0.26)
	end
end

B.coat_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.bun("base", math.cos(a) * m * 0.32, math.sin(a) * m * 0.32, 0, 0.25, 0.32)
	end
	k.cyl("base", 0, 0, 0.12, 0.35, m * 0.6)
	k.cyl("pole", 0, 0, 0.35, H - 0.25, 0.26)
	k.cyl("pole", 0, 0, H * 0.45, H * 0.45 + 0.15, 0.45)
	k.ball("pole", 0, H - 0.25, 0, 0.45)
	-- four hooks curling up, with round ends
	local hy = H - 0.8
	local reach = m / 2 - 0.15
	k.cylX("hooks", -reach, reach, hy, 0, 0.14)
	k.cylZ("hooks", -reach, reach, 0, hy, 0.14)
	for _, p in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
		local x, z = p[1] * reach, p[2] * reach
		k.cyl("hooks", x, z, hy, hy + 0.3, 0.14)
		k.ball("hooks", x, hy + 0.32, z, 0.24)
	end
	k.cyl("hooks", 0, 0, hy - 0.1, hy + 0.1, 0.36)
end

B.umbrella_stand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local sh = math.min(H * 0.6, 1.6)
	k.cyl("stand", 0, 0, 0, sh, m * 0.86)
	k.cyl("stand", 0, 0, 0, 0.12, m * 0.94)
	k.cyl("stand", 0, 0, sh - 0.12, sh, m * 0.94)
	k.cyl("handles", 0, 0, sh * 0.45, sh * 0.55, m * 0.9)
	-- three furled umbrellas with hooked handles
	local spots = { { -0.18, -0.1, 1.0 }, { 0.2, -0.05, 0.85 }, { 0.0, 0.2, 0.92 } }
	for i, s in spots do
		local x, z = s[1] * m, s[2] * m
		local top = sh + (H - sh - 0.25) * s[3]
		k.cyl("umbrellas", x, z, sh - 0.6, top - 0.3, 0.3)
		k.cyl("umbrellas", x, z, top - 0.3, top, 0.18)
		k.cyl("handles", x, z, top, top + 0.15, 0.08)
		local hx = x + (if i == 2 then -0.18 else 0.18)
		k.cylX("handles", math.min(x, hx), math.max(x, hx), top + 0.15, z, 0.12)
		k.ball("handles", hx, top + 0.08, z, 0.14)
	end
end

B.magazine_rack = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - 0.15
		k.rbox("frame", x0, 0, -D / 2, x0 + 0.15, H, D / 2, math.min(0.4, D / 2), "x", nil, true)
	end
	k.box("frame", -W / 2 + 0.15, 0.1, -D / 2 + 0.1, W / 2 - 0.15, 0.22, D / 2 - 0.1)
	k.box("frame", -W / 2 + 0.15, 0.22, -0.04, W / 2 - 0.15, H * 0.7, 0.04)
	k.cylX("frame", -W / 2 + 0.15, W / 2 - 0.15, H - 0.2, 0, 0.1)
	-- magazines standing in both pockets
	local n = math.max(2, math.floor((W - 0.4) / 0.18))
	local step = (W - 0.4) / n
	for i = 0, n - 1 do
		local x0 = -W / 2 + 0.2 + i * step
		for _, sz in { -1, 1 } do
			local h = H * (0.62 + 0.12 * ((i + (if sz > 0 then 1 else 0)) % 3))
			local z0 = if sz < 0 then -D / 2 + 0.12 else 0.06
			k.box("magazines", x0, 0.22, z0, x0 + step - 0.03, h, z0 + D / 2 - 0.2)
		end
	end
end

return B
