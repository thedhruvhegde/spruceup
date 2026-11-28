--!strict
-- Rugs, wall decor, plants and textiles. Wall items hang with their back at +Z.
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

-- ------------------------------------------------------------------ rugs

B.rug_rect = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("border", -W / 2, 0, -D / 2, W / 2, H * 0.6, D / 2, math.min(0.5, m * 0.15), "y")
	local inset = math.min(0.35, m * 0.12)
	k.rbox(
		"field",
		-W / 2 + inset,
		0,
		-D / 2 + inset,
		W / 2 - inset,
		if k.med then H * 0.85 else H,
		D / 2 - inset,
		math.min(0.35, m * 0.1),
		"y"
	)
	-- medium: an inner border band; high: a knotted fringe along both short ends
	k.at(2, function()
		local b = inset + math.min(0.5, m * 0.15)
		if m > 2 then
			for _, sz in { -1, 1 } do
				k.box(
					"border",
					-W / 2 + b,
					H * 0.8,
					sz * (D / 2 - b) - 0.06,
					W / 2 - b,
					H,
					sz * (D / 2 - b) + 0.06
				)
			end
			for _, sx in { -1, 1 } do
				k.box(
					"border",
					sx * (W / 2 - b) - 0.06,
					H * 0.8,
					-D / 2 + b,
					sx * (W / 2 - b) + 0.06,
					H,
					D / 2 - b
				)
			end
		end
	end)
	k.at(3, function()
		local n = math.clamp(math.floor((D - 0.4) / 0.25), 3, 18)
		for _, sx in { -1, 1 } do
			for i = 0, n - 1 do
				local z = -D / 2 + 0.2 + (i + 0.5) * (D - 0.4) / n
				k.cylX("border", sx * (W / 2 - 0.3), sx * (W / 2 - 0.02), H * 0.3, z, 0.06)
			end
		end
	end)
end

B.rug_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("border", 0, 0, 0, H * 0.6, m)
	k.cyl("field", 0, 0, 0, if k.med then H * 0.85 else H, m - 0.6)
	-- medium: a medallion; high: a ring of rosettes
	k.at(2, function()
		k.cyl("border", 0, 0, H * 0.5, H, math.max(0.3, m * 0.28))
	end)
	k.at(3, function()
		for i = 0, 7 do
			local a = i * math.pi / 4
			k.cyl("border", math.cos(a) * (m / 2 - 0.65), math.sin(a) * (m / 2 - 0.65), H * 0.5, H, 0.3)
		end
	end)
end

-- ------------------------------------------------------------------ wall decor

local function frameBars(k: Kit, slot: string, bar: number)
	local W, D, H = k.W, k.D, k.H
	k.box(slot, -W / 2, 0, -D / 2 + 0.1, W / 2, bar, D / 2)
	k.box(slot, -W / 2, H - bar, -D / 2 + 0.1, W / 2, H, D / 2)
	k.box(slot, -W / 2, bar, -D / 2 + 0.1, -W / 2 + bar, H - bar, D / 2)
	k.box(slot, W / 2 - bar, bar, -D / 2 + 0.1, W / 2, H - bar, D / 2)
end

B.mirror = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	frameBars(k, "frame", 0.25)
	k.box("frame", -W / 2 + 0.25, 0.25, D / 2 - 0.1, W / 2 - 0.25, H - 0.25, D / 2)
	k.box(
		"glass",
		-W / 2 + 0.25,
		0.25,
		-D / 2 + 0.2,
		W / 2 - 0.25,
		H - 0.25,
		D / 2 - 0.1,
		{ mat = "glass", alpha = 0.1 }
	)
	k.cylZ("frame", -D / 2 + 0.1, D / 2, 0, H - 0.15, 0.3)
end

B.frame = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	frameBars(k, "frame", 0.2)
	k.box("canvas", -W / 2 + 0.2, 0.2, D / 2 - 0.15, W / 2 - 0.2, H - 0.2, D / 2)
	-- a simple landscape: rolling hill and a sun disc
	k.box("paint", -W / 2 + 0.2, 0.2, -D / 2 + 0.2, W / 2 - 0.2, H * 0.45, D / 2 - 0.15)
	k.cylZ("paint", -D / 2 + 0.2, D / 2 - 0.15, W * 0.15, H * 0.68, math.min(W, H) * 0.25)
end

B.poster = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("paper", -W / 2, 0, D / 2 - 0.1, W / 2, H, D / 2)
	k.box("print", -W / 2 + 0.15, H * 0.3, D / 2 - 0.15, W / 2 - 0.15, H - 0.15, D / 2 - 0.1)
	k.box("accent", -W / 2 + 0.15, 0.15, D / 2 - 0.15, W / 2 - 0.15, H * 0.22, D / 2 - 0.1)
	k.cylZ("accent", D / 2 - 0.2, D / 2 - 0.15, 0, H * 0.62, math.min(W, H) * 0.45)
end

B.clock_wall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, H)
	local cy = H / 2
	k.cylZ("rim", -D / 2 + 0.15, D / 2, 0, cy, m)
	k.cylZ("face", -D / 2 + 0.1, -D / 2 + 0.15, 0, cy, m - 0.25)
	k.box("hands", -0.04, cy, -D / 2, 0.04, cy + m * 0.32, -D / 2 + 0.1)
	k.box("hands", 0, cy - 0.04, -D / 2, m * 0.24, cy + 0.04, -D / 2 + 0.1)
	k.cylZ("hands", -D / 2, -D / 2 + 0.1, 0, cy, 0.14)
end

B.tapestry = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cylX("rod", -W / 2, W / 2, H - 0.15, D / 2 - 0.15, 0.3)
	k.box("fabric", -W / 2 + 0.25, 0.4, D / 2 - 0.12, W / 2 - 0.25, H - 0.3, D / 2)
	k.box("pattern", -W / 2 + 0.25, H * 0.65, D / 2 - 0.2, W / 2 - 0.25, H * 0.72, D / 2 - 0.12)
	k.box("pattern", -W / 2 + 0.25, H * 0.25, D / 2 - 0.2, W / 2 - 0.25, H * 0.32, D / 2 - 0.12)
	k.box("pattern", -0.4, H * 0.38, D / 2 - 0.2, 0.4, H * 0.58, D / 2 - 0.12)
	-- fringe
	local n = math.max(3, math.floor((W - 0.5) / 0.4))
	local step = (W - 0.5) / n
	for i = 0, n - 1 do
		local x = -W / 2 + 0.25 + step * (i + 0.5)
		k.cbox("pattern", x, 0.2, D / 2 - 0.06, 0.12, 0.4, 0.12)
	end
end

B.wall_shelf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("board", -W / 2, H - 0.25, -D / 2, W / 2, H, D / 2)
	for _, sx in { -1, 1 } do
		local x = sx * (W / 2 - 0.5)
		k.box("brackets", x - 0.08, 0, D / 2 - 0.15, x + 0.08, H - 0.25, D / 2)
		k.box("brackets", x - 0.08, H - 0.4, -D / 2 + 0.2, x + 0.08, H - 0.25, D / 2 - 0.15)
	end
end

-- ------------------------------------------------------------------ plants

local SOIL: Kit.Opts = { fixed = "#4A3424" }

B.plant_pot = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local potH = math.min(0.6, H * 0.4)
	k.cyl("pot", 0, 0, 0, 0.1, m * 0.62)
	k.cyl("pot", 0, 0, 0.08, potH - 0.1, m * 0.76)
	k.cyl("pot", 0, 0, potH - 0.12, potH, m * 0.88)
	k.cyl("pot", 0, 0, potH, potH + 0.04, m * 0.72, SOIL)
	local b = math.min(m * 0.8, (H - potH) * 0.85)
	k.ball("leaves", 0, H - b / 2, 0, b)
	local s = math.min(b * 0.62, m * 0.45)
	k.ball("leaves", -m / 2 + s / 2, potH + s * 0.55, 0.05, s)
	k.ball("leaves", m / 2 - s / 2, potH + s * 0.6, -0.05, s)
	k.ball("leaves", 0, potH + s * 0.5, -m / 2 + s / 2, s * 0.9)
	if H - potH > b + 0.2 then
		k.cyl("leaves", 0, 0, potH, H - b * 0.5, 0.12)
	end
	-- medium: a saucer; high: a rolled lip ring and pebbles on the soil
	k.at(2, function()
		k.cyl("pot", 0, 0, 0, 0.05, m * 0.86)
	end)
	k.at(3, function()
		k.cyl("pot", 0, 0, potH - 0.14, potH - 0.1, m * 0.92)
		for i = 0, 2 do
			local a = i * 2.1 + 0.4
			k.ball(
				"pot",
				math.cos(a) * m * 0.22,
				potH + 0.04,
				math.sin(a) * m * 0.22,
				0.09,
				{ fixed = "#9A8A78" }
			)
		end
	end)
end

B.plant_tall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local ph = math.min(1.2, H * 0.25)
	k.cyl("pot", 0, 0, 0, 0.12, m * 0.5)
	k.cyl("pot", 0, 0, 0.1, ph - 0.12, m * 0.6)
	k.cyl("pot", 0, 0, ph - 0.15, ph, m * 0.7)
	k.cyl("pot", 0, 0, ph, ph + 0.04, m * 0.58, SOIL)
	k.cyl("trunk", 0, 0, ph, H * 0.72, 0.25)
	-- bushy crown: one big ball and a ring of smaller ones
	local b = m * 0.8
	k.ball("leaves", 0, H - b / 2, 0, b)
	for i = 0, 3 do
		local a = i * math.pi / 2 + 0.4
		k.ball("leaves", math.cos(a) * m * 0.25, H - b * 0.75, math.sin(a) * m * 0.25, m * 0.5)
	end
	k.ball("leaves", m * 0.2, H * 0.5, 0, m * 0.32)
	k.at(2, function()
		k.cyl("pot", 0, 0, 0, 0.06, m * 0.66) -- saucer
	end)
	k.at(3, function()
		k.cyl("pot", 0, 0, ph * 0.5, ph * 0.5 + 0.06, m * 0.63) -- band
		k.cyl("trunk", 0, 0, H * 0.4, H * 0.42, 0.32) -- a node on the trunk
	end)
end

B.tree_cone = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local potH = math.min(1.0, H * 0.15)
	k.cyl("pot", 0, 0, 0, potH, m * 0.4)
	local tiers = 4
	local th = (H - potH - 0.4) / tiers
	for i = 0, tiers - 1 do
		local y0 = potH + i * th
		k.cyl("tree", 0, 0, y0, y0 + th + 0.1, m * (1 - i * 0.22))
		local r = m * (1 - i * 0.22) / 2 - 0.15
		k.ball("ornaments", r, y0 + th * 0.3, 0, 0.3, { emissive = true })
		k.ball("ornaments", -r * 0.7, y0 + th * 0.5, -r * 0.7, 0.3, { emissive = true })
	end
	k.ball("ornaments", 0, H - 0.2, 0, 0.4, { emissive = true })
end

B.hanging_plant = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local py = math.max(0.9, H * 0.4)
	local ph = math.min(0.7, H * 0.25)
	-- three hanger cords meeting at a hook, a round pot, trailing vines
	k.cyl("cord", 0, 0, py + ph + 0.4, H, 0.08)
	k.ball("cord", 0, py + ph + 0.4, 0, 0.16)
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3
		k.cyl("cord", math.cos(a) * m * 0.22, math.sin(a) * m * 0.22, py + ph, py + ph + 0.4, 0.05)
	end
	k.cyl("pot", 0, 0, py + 0.12, py + ph, m * 0.55)
	k.cyl("pot", 0, 0, py, py + 0.14, m * 0.4)
	k.cyl("pot", 0, 0, py + ph - 0.12, py + ph, m * 0.6)
	k.ball("leaves", 0, py + ph + 0.05, 0, m * 0.55)
	local vines = { { -0.32, 0.0, 0.0 }, { 0.3, 0.1, 0.35 }, { 0.05, -0.32, 0.6 }, { 0.0, 0.3, 0.2 } }
	for _, v in vines do
		local x, z = v[1] * m, v[2] * m
		local y = py + ph * 0.6
		local bottom = 0.18 + v[3] * py
		local n = math.max(2, math.floor((y - bottom) / 0.3))
		for j = 0, n do
			local t = j / n
			k.ball("leaves", x * (1 + 0.15 * t), y - (y - bottom) * t, z * (1 + 0.15 * t), 0.32 - 0.1 * t)
		end
	end
end

B.coral = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("rock", 0, 0, 0, 0.4, m * 0.9)
	local spots = { { 0, 0, 1.0 }, { -0.25, 0.15, 0.7 }, { 0.28, -0.1, 0.8 }, { 0.05, 0.3, 0.55 } }
	for _, s in spots do
		local top = 0.4 + (H - 0.65) * s[3]
		k.cyl("branches", s[1] * m, s[2] * m, 0.4, top, 0.22)
		k.ball("branches", s[1] * m, top, s[2] * m, 0.45)
	end
end

B.flower_vase = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("vase", 0, 0, 0, H * 0.45, m * 0.55)
	k.ball("vase", 0, H * 0.18, 0, math.min(m * 0.75, H * 0.36))
	for _, s in { { 0, 0 }, { -0.2, 0.1 }, { 0.2, -0.08 } } do
		k.cyl("stems", s[1] * m, s[2] * m, H * 0.4, H - 0.3, 0.07)
		k.ball("blooms", s[1] * m, H - 0.2, s[2] * m, 0.4)
	end
end

-- ------------------------------------------------------------------ textiles

B.pillow = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- a plump square cushion standing up, rounded on every long edge, with a tuft
	local d = math.min(D - 0.2, H * 0.55)
	k.rbox("fabric", -W / 2 + 0.05, 0, -d / 2, W / 2 - 0.05, H - 0.05, d / 2, d / 2 * 0.9, "z")
	k.rbox("fabric", -W / 2 + 0.2, 0.15, -d / 2 - 0.05, W / 2 - 0.2, H - 0.2, d / 2 + 0.05, 0.3, "z")
	k.cylZ("trim", -d / 2 - 0.1, -d / 2 - 0.02, 0, H / 2, 0.22)
	for _, sx in { -1, 1 } do
		k.ball("trim", sx * (W / 2 - 0.12), H - 0.15, 0, 0.2)
		k.ball("trim", sx * (W / 2 - 0.12), 0.12, 0, 0.2)
	end
end

B.throw = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("fabric", -W / 2, 0, -D / 2, W / 2, H * 0.6, D / 2)
	k.box("fabric", -W / 2 + 0.2, H * 0.6, -D / 2 + 0.2, W / 2 - 0.2, H, -D / 2 + 0.6) -- fold
	k.box("stripe", -W / 2, H * 0.6, D / 2 - 0.5, W / 2, H * 0.7, D / 2 - 0.3)
	k.box("stripe", -W / 2, H * 0.6, D / 2 - 0.2, W / 2, H * 0.7, D / 2 - 0.05)
end

B.curtain = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cylX("rod", -W / 2, W / 2, H - 0.15, D / 2 - 0.15, 0.25)
	k.ball("rod", -W / 2 + 0.15, H - 0.15, D / 2 - 0.15, 0.3)
	k.ball("rod", W / 2 - 0.15, H - 0.15, D / 2 - 0.15, 0.3)
	local panel = W * 0.32
	for _, sx in { -1, 1 } do
		local xOuter = sx * (W / 2 - 0.1)
		local xInner = sx * (W / 2 - 0.1 - panel)
		local folds = 3
		for i = 0, folds - 1 do
			local a = xInner + (xOuter - xInner) * i / folds
			local b = xInner + (xOuter - xInner) * (i + 1) / folds
			local zf = if i % 2 == 0 then -D / 2 + 0.05 else -D / 2 + 0.15
			k.box("fabric", a, 0.2, zf, b, H - 0.3, D / 2 - 0.05)
		end
		k.box(
			"tieback",
			math.min(xInner, xOuter) - 0.02,
			H * 0.42,
			-D / 2,
			math.max(xInner, xOuter) + 0.02,
			H * 0.46,
			-D / 2 + 0.08
		)
	end
end

B.floor_cushion = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("fabric", -W / 2, 0, -D / 2, W / 2, H * 0.55, D / 2, math.min(0.5, m * 0.25), "y")
	k.rbox(
		"fabric",
		-W / 2 + 0.12,
		H * 0.45,
		-D / 2 + 0.12,
		W / 2 - 0.12,
		H * 0.9,
		D / 2 - 0.12,
		math.min(0.45, m * 0.22),
		"y"
	)
	k.cyl("tuft", 0, 0, H * 0.85, H, 0.3)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.ball("tuft", sx * (W / 2 - 0.15), H * 0.3, sz * (D / 2 - 0.15), math.min(0.25, H * 0.5))
		end
	end
end

return B
