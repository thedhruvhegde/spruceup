--!strict
-- Wave-2 furniture: seating, beds, storage, tables, kitchen & bath, lighting.
-- Slot names follow Procedural/Families.luau (the contract with Content).
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local GLOW: Kit.Opts = { emissive = true }
local GLASS: Kit.Opts = { mat = "glass", alpha = 0.55 }

local function feet(k: Kit, slot: string, inset: number, diam: number, y1: number)
	local x = k.W / 2 - inset - diam / 2
	local z = k.D / 2 - inset - diam / 2
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.bun(slot, sx * x, sz * z, 0, y1, diam)
		end
	end
end

-- a mattress + blanket + pillows deck between y0 (frame bottom) and the mattress top
local function bedDeck(k: Kit, y0: number, fh: number, mt: number, inset: number)
	local W, D = k.W, k.D
	k.rbox("frame", -W / 2 + inset, y0, -D / 2 + inset, W / 2 - inset, fh, D / 2 - inset, 0.2, "y")
	k.rbox(
		"mattress",
		-W / 2 + inset + 0.12,
		fh - 0.05,
		-D / 2 + inset + 0.1,
		W / 2 - inset - 0.12,
		mt,
		D / 2 - inset - 0.1,
		0.2,
		"z"
	)
	k.rbox(
		"blanket",
		-W / 2 + inset + 0.06,
		mt - 0.1,
		-D / 2 + inset + 0.06,
		W / 2 - inset - 0.06,
		mt + 0.06,
		D / 8,
		0.08,
		"x"
	)
	k.cylX("blanket", -W / 2 + inset + 0.08, W / 2 - inset - 0.08, mt + 0.03, D / 8, 0.28)
	local n = if W - 2 * inset >= 5 then 2 else 1
	local pw = (W - 2 * inset - 0.6 - (n - 1) * 0.2) / n
	for i = 0, n - 1 do
		local x0 = -W / 2 + inset + 0.3 + i * (pw + 0.2)
		k.rbox(
			"pillow",
			x0,
			mt - 0.05,
			D / 2 - inset - 1.5,
			x0 + pw,
			mt + 0.36,
			D / 2 - inset - 0.3,
			0.18,
			"x"
		)
	end
	-- high: a stitched band around the mattress
	k.at(3, function()
		local my = (fh + mt) / 2
		local x0, x1 = -W / 2 + inset + 0.1, W / 2 - inset - 0.1
		k.box("mattress", x0, my - 0.03, -D / 2 + inset + 0.08, x1, my + 0.03, -D / 2 + inset + 0.12)
		k.box("mattress", x0, my - 0.03, -D / 2 + inset + 0.12, x0 + 0.04, my + 0.03, D / 2 - inset - 0.12)
		k.box("mattress", x1 - 0.04, my - 0.03, -D / 2 + inset + 0.12, x1, my + 0.03, D / 2 - inset - 0.12)
	end)
end

-- ------------------------------------------------------------------ seating

B.egg_chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.18, m * 0.7)
	k.cyl("base", 0, 0, 0.18, 0.3, m * 0.45)
	k.cyl("base", 0, 0, 0.3, 1.0, 0.4)
	local sy = 0.95
	-- the egg: a rounded tub, a tall rounded back and wrap-around wings
	k.rbox("shell", -W / 2 + 0.1, sy, -D / 2 + 0.15, W / 2 - 0.1, sy + 0.75, D / 2 - 0.05, m * 0.42, "y")
	local br = math.min(W / 2 - 0.05, (H - sy) / 2)
	k.rbox("shell", -W / 2 + 0.05, sy + 0.3, D / 2 - 0.75, W / 2 - 0.05, H, D / 2, br, "z")
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 + 0.05 else W / 2 - 0.5
		k.rbox("shell", x0, sy + 0.4, -D / 2 + 0.35, x0 + 0.45, H * 0.72, D / 2 - 0.5, 0.22, "z", nil, true)
	end
	k.rbox("cushion", -W / 2 + 0.55, sy + 0.6, -D / 2 + 0.3, W / 2 - 0.55, sy + 0.95, D / 2 - 0.75, 0.16, "x")
	k.rbox(
		"cushion",
		-W / 2 + 0.6,
		sy + 0.9,
		D / 2 - 1.05,
		W / 2 - 0.6,
		H - 0.55,
		D / 2 - 0.7,
		math.min(0.6, (W - 1.2) / 2),
		"z"
	)
end

B.swing_chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- stand: weighted disc, back pole, arching arm over the seat
	k.cyl("stand", 0, 0, 0, 0.22, m * 0.9)
	k.cyl("stand", 0, D / 2 - 0.35, 0.22, H - 0.35, 0.32)
	k.cylZ("stand", 0, D / 2 - 0.2, 0, H - 0.35, 0.32)
	k.ball("stand", 0, H - 0.35, D / 2 - 0.35, 0.46)
	k.ball("stand", 0, H - 0.35, 0, 0.4)
	-- a big egg pod: a bowl of stacked rings, a tall rounded back and a hood
	local bd = math.min(m * 0.9, 3.2)
	local podTop = H - 0.9
	local y0 = math.max(0.55, podTop - bd * 1.45)
	k.cyl("stand", 0, 0, podTop, H - 0.5, 0.1)
	k.cyl("basket", 0, -0.05, y0, y0 + 0.2, bd * 0.45)
	k.cyl("basket", 0, -0.05, y0 + 0.2, y0 + 0.45, bd * 0.75)
	k.cyl("basket", 0, -0.05, y0 + 0.45, y0 + 0.9, bd * 0.95)
	k.rbox("basket", -bd / 2 + 0.05, y0 + 0.6, 0.0, bd / 2 - 0.05, podTop, bd / 2 - 0.1, bd / 2 - 0.1, "z")
	k.cyl("basket", 0, 0.1, podTop - 0.25, podTop, bd * 0.55)
	-- weave bands
	k.cyl("basket", 0, -0.05, y0 + 0.62, y0 + 0.7, bd * 0.97)
	k.cyl("cushion", 0, -0.05, y0 + 0.9, y0 + 1.15, bd * 0.82)
	k.rbox("cushion", -bd * 0.3, y0 + 1.1, bd * 0.05, bd * 0.3, y0 + 1.1 + bd * 0.45, bd * 0.3, 0.25, "z")
end

B.hammock = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- end frames: posts on sleds, joined by a floor rail
	for _, sx in { -1, 1 } do
		local x = sx * (W / 2 - 0.25)
		k.rbox("stand", x - 0.22, 0, -D / 2 + 0.1, x + 0.22, 0.3, D / 2 - 0.1, 0.12, "x")
		k.cyl("stand", x, 0, 0.3, H - 0.25, 0.32)
		k.ball("stand", x, H - 0.25, 0, 0.42)
	end
	k.cylX("stand", -W / 2 + 0.25, W / 2 - 0.25, 0.16, 0, 0.26)
	-- the net: a smooth sagging sheet made of overlapping depth-wise rolls
	local x0, x1 = -W / 2 + 0.9, W / 2 - 0.9
	local hi, lo = H - 0.9, math.max(1.0, H * 0.4)
	local nd = math.min(D - 0.4, 2.0)
	local n = 22
	for i = 0, n do
		local t = i / n
		local y = lo + (hi - lo) * (2 * t - 1) ^ 2
		k.cylZ("net", -nd / 2, nd / 2, x0 + (x1 - x0) * t, y, 0.3)
	end
	-- spreader bars and ropes to the posts
	for _, sx in { -1, 1 } do
		local xe = sx * (W / 2 - 0.9)
		k.cylZ("stand", -nd / 2 - 0.05, nd / 2 + 0.05, xe, hi + 0.05, 0.18)
		k.cylX("net", math.min(xe, sx * (W / 2 - 0.3)), math.max(xe, sx * (W / 2 - 0.3)), hi + 0.25, 0, 0.1)
	end
	local pt = 0.12
	local py = lo + (hi - lo) * (2 * pt - 1) ^ 2
	k.rbox("pillow", x0 + 0.15, py, -nd / 2 + 0.2, x0 + 1.25, py + 0.6, nd / 2 - 0.2, 0.22, "z")
end

B.villain_chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- swivel base: a cross of feet with casters
	k.box("base", -m / 2 + 0.25, 0.15, -0.18, m / 2 - 0.25, 0.4, 0.18)
	k.box("base", -0.18, 0.15, -m / 2 + 0.25, 0.18, 0.4, m / 2 - 0.25)
	for _, p in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
		k.ball("base", p[1] * (m / 2 - 0.3), 0.15, p[2] * (m / 2 - 0.3), 0.3)
	end
	k.cyl("base", 0, 0, 0.4, 1.3, 0.45)
	-- shell: tall wraparound back with flared horns
	local sy = 1.25
	k.rbox("shell", -W / 2 + 0.25, sy, -D / 2 + 0.3, W / 2 - 0.25, sy + 0.5, D / 2 - 0.2, 0.3, "y")
	k.rbox(
		"shell",
		-W / 2 + 0.3,
		sy,
		D / 2 - 0.8,
		W / 2 - 0.3,
		H - 0.5,
		D / 2 - 0.1,
		math.min(1.1, (W - 0.6) / 2),
		"z"
	)
	for _, sx in { -1, 1 } do
		local xo = sx * (W / 2 - 0.3)
		k.wedge(
			"trim",
			math.min(xo, xo - sx * 0.6),
			H - 1.3,
			D / 2 - 0.6,
			math.max(xo, xo - sx * 0.6),
			H,
			D / 2 - 0.2,
			if sx < 0 then 3 else 1
		)
		local ax0 = if sx < 0 then -W / 2 else W / 2 - 0.55
		k.rbox(
			"shell",
			ax0,
			sy + 0.4,
			-D / 2 + 0.25,
			ax0 + 0.55,
			sy + 1.05,
			D / 2 - 0.7,
			0.27,
			"z",
			nil,
			true
		)
		k.box("trim", ax0 + 0.1, sy + 1.0, -D / 2 + 0.3, ax0 + 0.45, sy + 1.12, -D / 2 + 0.6)
	end
	k.rbox("cushion", -W / 2 + 0.6, sy + 0.45, -D / 2 + 0.4, W / 2 - 0.6, sy + 0.8, D / 2 - 0.75, 0.15, "x")
	k.rbox("cushion", -W / 2 + 0.65, sy + 0.8, D / 2 - 1.05, W / 2 - 0.65, H - 0.9, D / 2 - 0.75, 0.4, "z")
	k.box("trim", -0.12, sy + 0.9, D / 2 - 1.1, 0.12, H - 1.0, D / 2 - 1.0)
end

B.pouf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("body", 0, 0, 0, 0.15, m * 0.8)
	k.cyl("body", 0, 0, 0.15, H - 0.18, m * 0.96)
	k.cyl("body", 0, 0, H - 0.18, H, m * 0.82)
	k.cyl("band", 0, 0, H * 0.42, H * 0.58, m)
	k.cyl("band", 0, 0, H - 0.04, H, 0.22)
end

B.ottoman_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		k.bun("legs", math.cos(a) * m * 0.32, math.sin(a) * m * 0.32, 0, 0.3, 0.3)
	end
	k.cyl("base", 0, 0, 0.25, H - 0.45, m * 0.94)
	k.cyl("top", 0, 0, H - 0.5, H - 0.15, m)
	k.cyl("top", 0, 0, H - 0.15, H, m * 0.84)
	k.ball("legs", 0, H - 0.04, 0, 0.12)
end

-- ------------------------------------------------------------------ beds

B.bunk_bed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("frame", sx * (W / 2 - 0.22), sz * (D / 2 - 0.22), 0, H - 0.2, 0.44)
			k.ball("frame", sx * (W / 2 - 0.22), H - 0.25, sz * (D / 2 - 0.22), 0.5)
		end
	end
	local lowTop = 1.1
	bedDeck(k, 0.35, lowTop, lowTop + 0.55, 0.15)
	local up = H * 0.56
	bedDeck(k, up, up + 0.4, up + 0.95, 0.15)
	-- safety rails on the upper bunk (back and head), ladder at the front right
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
	local lx0, lx1 = W / 2 - 0.5, W / 2 - 0.3
	local lz = -D / 2 + 0.5
	k.box("frame", lx0, 0, lz, lx1, up + 1.4, lz + 0.2)
	k.box("frame", lx0, 0, lz + 1.0, lx1, up + 1.4, lz + 1.2)
	local rungs = math.max(3, math.floor((up + 0.4) / 0.9))
	for i = 1, rungs do
		local y = i * (up + 0.4) / (rungs + 0.3)
		k.cylZ("frame", lz + 0.2, lz + 1.0, (lx0 + lx1) / 2, y, 0.16)
	end
end

B.canopy_bed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local fh = math.min(1.3, 0.2 * H)
	local mt = fh + 0.75
	feet(k, "frame", 0.05, 0.45, 0.35)
	bedDeck(k, 0.3, fh, mt, 0.12)
	k.rbox(
		"frame",
		-W / 2 + 0.35,
		fh,
		D / 2 - 0.4,
		W / 2 - 0.35,
		math.min(H - 1.5, mt + 2.0),
		D / 2 - 0.12,
		0.7,
		"z"
	)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (W / 2 - 0.22), sz * (D / 2 - 0.22)
			k.cyl("frame", x, z, 0, H - 0.3, 0.36)
			k.ball("frame", x, H - 0.25, z, 0.48)
		end
	end
	-- top frame and a scalloped valance
	k.box("frame", -W / 2 + 0.2, H - 0.55, D / 2 - 0.35, W / 2 - 0.2, H - 0.3, D / 2 - 0.1)
	k.box("frame", -W / 2 + 0.2, H - 0.55, -D / 2 + 0.1, W / 2 - 0.2, H - 0.3, -D / 2 + 0.35)
	k.box("frame", -W / 2 + 0.1, H - 0.55, -D / 2 + 0.35, -W / 2 + 0.35, H - 0.3, D / 2 - 0.35)
	k.box("frame", W / 2 - 0.35, H - 0.55, -D / 2 + 0.35, W / 2 - 0.1, H - 0.3, D / 2 - 0.35)
	k.box("drape", -W / 2 + 0.45, H - 1.0, -D / 2 + 0.05, W / 2 - 0.45, H - 0.55, -D / 2 + 0.2)
	local n = math.max(3, math.floor((W - 0.9) / 0.9))
	local step = (W - 0.9) / n
	for i = 0, n - 1 do
		k.cylZ("drape", -D / 2 + 0.05, -D / 2 + 0.2, -W / 2 + 0.45 + step * (i + 0.5), H - 1.0, step)
	end
	-- gathered curtains at the four posts
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x = sx * (W / 2 - 0.62)
			local z = sz * (D / 2 - 0.25)
			k.rbox("drape", x - 0.32, 0.6, z - 0.12, x + 0.32, H - 0.55, z + 0.12, 0.12, "y")
			k.cyl("frame", x, sz * (D / 2 - 0.3), H * 0.42, H * 0.42 + 0.18, 0.56)
		end
	end
end

B.crib_nook = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local railTop = math.min(H - 0.9, 2.6)
	feet(k, "frame", 0.05, 0.35, 0.3)
	k.rbox("frame", -W / 2 + 0.05, 0.25, -D / 2 + 0.05, W / 2 - 0.05, 0.75, D / 2 - 0.05, 0.2, "y")
	k.rbox("mattress", -W / 2 + 0.3, 0.7, -D / 2 + 0.3, W / 2 - 0.3, 1.15, D / 2 - 0.3, 0.18, "z")
	-- corner posts, top rails and rows of round bars
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("frame", sx * (W / 2 - 0.15), sz * (D / 2 - 0.15), 0.3, railTop + 0.1, 0.3)
			k.ball("frame", sx * (W / 2 - 0.15), railTop + 0.15, sz * (D / 2 - 0.15), 0.34)
		end
	end
	k.rbox(
		"frame",
		-W / 2 + 0.05,
		railTop - 0.2,
		-D / 2 + 0.05,
		W / 2 - 0.05,
		railTop,
		-D / 2 + 0.25,
		0.09,
		"x"
	)
	k.rbox(
		"frame",
		-W / 2 + 0.05,
		railTop - 0.2,
		D / 2 - 0.25,
		W / 2 - 0.05,
		railTop,
		D / 2 - 0.05,
		0.09,
		"x"
	)
	k.rbox(
		"frame",
		-W / 2 + 0.05,
		railTop - 0.2,
		-D / 2 + 0.25,
		-W / 2 + 0.25,
		railTop,
		D / 2 - 0.25,
		0.09,
		"z"
	)
	k.rbox(
		"frame",
		W / 2 - 0.25,
		railTop - 0.2,
		-D / 2 + 0.25,
		W / 2 - 0.05,
		railTop,
		D / 2 - 0.25,
		0.09,
		"z"
	)
	local nx = math.max(2, math.floor((W - 0.6) / 0.45))
	for i = 1, nx do
		local x = -W / 2 + 0.3 + i * (W - 0.6) / (nx + 1)
		for _, sz in { -1, 1 } do
			k.cyl("bars", x, sz * (D / 2 - 0.15), 0.75, railTop - 0.2, 0.14)
		end
	end
	local nz = math.max(2, math.floor((D - 0.6) / 0.45))
	for i = 1, nz do
		local z = -D / 2 + 0.3 + i * (D - 0.6) / (nz + 1)
		for _, sx in { -1, 1 } do
			k.cyl("bars", sx * (W / 2 - 0.15), z, 0.75, railTop - 0.2, 0.14)
		end
	end
	-- mobile over the head end
	local mz = D / 2 - 0.15
	k.cyl("mobile", 0, mz, railTop, H - 0.1, 0.12)
	k.cylZ("mobile", mz - 1.0, mz, 0, H - 0.12, 0.1)
	k.cylX("mobile", -0.6, 0.6, H - 0.12, mz - 1.0, 0.1)
	for _, p in { { -0.55, 0.0 }, { 0.55, 0.0 }, { 0, -0.5 } } do
		local bx = p[1]
		local bz = mz - 1.0 + p[2] * 0.6
		k.cyl("mobile", bx, bz, H - 0.65, H - 0.12, 0.05)
		k.ball("mobile", bx, H - 0.7, bz, 0.3)
	end
end

-- ------------------------------------------------------------------ storage

B.toy_chest = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local split = 0.66 * H
	feet(k, "trim", 0.08, 0.3, 0.25)
	k.rbox("body", -W / 2 + 0.05, 0.2, -D / 2 + 0.05, W / 2 - 0.05, split, D / 2 - 0.05, 0.25, "y")
	k.rbox("lid", -W / 2, split - 0.02, -D / 2, W / 2, H, D / 2, math.min(0.35, (H - split) / 2), "x")
	-- alphabet-block squares on the front
	local n = if W >= 2.5 then 3 else 2
	local s = math.min(0.6, (W - 0.6) / n - 0.15, split - 0.5)
	for i = 0, n - 1 do
		local x = -W / 2 + 0.3 + (W - 0.6) * (i + 0.5) / n
		k.rbox(
			"trim",
			x - s / 2,
			(split + 0.2) / 2 - s / 2,
			-D / 2,
			x + s / 2,
			(split + 0.2) / 2 + s / 2,
			-D / 2 + 0.08,
			0.1,
			"z"
		)
	end
	k.cylX("trim", -W / 2 + 0.3, W / 2 - 0.3, split + 0.02, -D / 2 + 0.06, 0.12)
end

B.treasure_chest = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local split = 0.55 * H
	local dz = math.min(D - 0.1, 2 * (H - split))
	k.rbox("body", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, split, D / 2 - 0.05, 0.12, "y")
	-- gold spilling out of the seam
	k.box("treasure", -W / 2 + 0.25, split - 0.02, -D / 2 + 0.2, W / 2 - 0.25, split + 0.12, D / 2 - 0.2)
	for i = 0, 4 do
		local x = -W / 2 + 0.45 + i * (W - 0.9) / 4
		k.cylZ("treasure", -D / 2 + 0.02, -D / 2 + 0.12, x, split + 0.03 + 0.05 * (i % 2), 0.3)
	end
	local ly = split + 0.12
	local top = math.max(ly + 0.1, H - dz / 2)
	k.box("body", -W / 2 + 0.05, ly, -D / 2 + 0.05, W / 2 - 0.05, top, D / 2 - 0.05)
	k.rbox(
		"body",
		-W / 2 + 0.05,
		top - 0.01,
		-D / 2 + 0.05,
		W / 2 - 0.05,
		H,
		D / 2 - 0.05,
		dz / 2,
		"x",
		nil,
		true
	)
	for _, sx in { -1, 1 } do
		local x = sx * (W / 2 - 0.35)
		k.box("bands", x - 0.13, 0, -D / 2, x + 0.13, top, D / 2)
		k.rbox("bands", x - 0.13, top - 0.01, -D / 2, x + 0.13, H, D / 2, dz / 2 + 0.05, "x", nil, true)
	end
	k.box("bands", -W / 2, 0, -D / 2, W / 2, 0.18, D / 2)
	k.rbox("lock", -0.28, split - 0.35, -D / 2, 0.28, split + 0.25, -D / 2 + 0.1, 0.12, "z")
	k.ball("lock", 0, split - 0.08, -D / 2 + 0.03, 0.14)
end

local function bottle(k: Kit, x: number, z: number, y: number, h: number, round: boolean)
	if round then
		local d = math.min(h * 0.65, 0.5)
		k.ball("bottles", x, y + d / 2, z, d, GLOW)
		k.cyl("bottles", x, z, y + d * 0.8, y + h - 0.1, d * 0.32, GLOW)
		k.cyl("corks", x, z, y + h - 0.12, y + h, d * 0.38)
	else
		k.cyl("bottles", x, z, y, y + h * 0.7, 0.34, GLOW)
		k.cyl("bottles", x, z, y + h * 0.7, y + h - 0.1, 0.16, GLOW)
		k.cyl("corks", x, z, y + h - 0.12, y + h, 0.2)
	end
end

B.potion_shelf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local n = math.max(2, math.floor(H / 1.5))
	k.box("frame", -W / 2, 0, -D / 2, -W / 2 + 0.2, H - 0.3, D / 2)
	k.box("frame", W / 2 - 0.2, 0, -D / 2, W / 2, H - 0.3, D / 2)
	k.box("frame", -W / 2 + 0.2, 0, D / 2 - 0.12, W / 2 - 0.2, H - 0.3, D / 2)
	-- crooked crown: a rounded arch with a little peak
	k.rbox("frame", -W / 2, H - 0.35, -D / 2, W / 2, H - 0.1, D / 2, 0.12, "x", nil, true)
	k.wedge("frame", -0.5, H - 0.12, -D / 2 + 0.1, 0, H, D / 2 - 0.1, 3)
	k.wedge("frame", 0, H - 0.12, -D / 2 + 0.1, 0.5, H, D / 2 - 0.1, 1)
	local inner = H - 0.45
	for i = 0, n - 1 do
		local y = 0.15 + i * inner / n
		k.box("frame", -W / 2 + 0.2, y - 0.15, -D / 2 + 0.02, W / 2 - 0.2, y, D / 2 - 0.12)
		local avail = math.min(inner / n - 0.2, 1.1)
		local x = -W / 2 + 0.5
		local j = 0
		while x < W / 2 - 0.45 do
			bottle(k, x, -0.05 + 0.12 * (j % 2), y, avail * (0.65 + 0.15 * ((i + j) % 3)), (i + j) % 2 == 0)
			x += 0.55
			j += 1
		end
	end
end

B.trophy_case = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "cabinet", 0.08, 0.35, 0.3)
	k.box("cabinet", -W / 2 + 0.05, 0.25, -D / 2 + 0.05, W / 2 - 0.05, 0.7, D / 2)
	k.box("cabinet", -W / 2, 0.25, -D / 2 + 0.05, -W / 2 + 0.2, H - 0.35, D / 2)
	k.box("cabinet", W / 2 - 0.2, 0.25, -D / 2 + 0.05, W / 2, H - 0.35, D / 2)
	k.box("cabinet", -W / 2 + 0.2, 0.7, D / 2 - 0.12, W / 2 - 0.2, H - 0.35, D / 2)
	k.rbox("cabinet", -W / 2, H - 0.4, -D / 2, W / 2, H, D / 2, 0.18, "x", nil, true)
	local n = math.max(2, math.floor((H - 1.1) / 1.6))
	local sh = (H - 1.1) / n
	for i = 0, n - 1 do
		local y = 0.7 + i * sh
		if i > 0 then
			k.box("shelves", -W / 2 + 0.2, y - 0.08, -D / 2 + 0.15, W / 2 - 0.2, y, D / 2 - 0.12)
		end
		-- a cup trophy and a star-topped column on each shelf
		local th = math.min(sh - 0.4, 1.1)
		k.cyl("trophies", -W * 0.18, 0, y, y + 0.15, 0.45)
		k.cyl("trophies", -W * 0.18, 0, y + 0.15, y + th * 0.45, 0.12)
		k.cyl("trophies", -W * 0.18, 0, y + th * 0.45, y + th, math.min(0.6, th * 0.6))
		k.cyl("trophies", W * 0.18, 0, y, y + th * 0.6, 0.3)
		k.ball("trophies", W * 0.18, y + th * 0.6 + 0.15, 0, 0.3)
	end
	k.box(
		"glass",
		-W / 2 + 0.2,
		0.7,
		-D / 2 + 0.05,
		W / 2 - 0.2,
		H - 0.4,
		-D / 2 + 0.12,
		{ mat = "glass", alpha = 0.75 }
	)
end

B.room_divider = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- folding screen: zig-zag panels with arched tops on little feet
	local n = math.max(3, math.floor(W / 1.6))
	local pw = W / n
	for i = 0, n - 1 do
		local x0 = -W / 2 + i * pw
		local z0 = if i % 2 == 0 then -D / 2 else -D / 2 + math.min(0.4, D - 0.35)
		local z1 = z0 + 0.3
		local r = pw / 2 - 0.02
		k.rbox("frame", x0 + 0.02, 0.2, z0, x0 + pw - 0.02, H, z1, r, "z", nil, true)
		k.rbox(
			"panel",
			x0 + 0.17,
			0.45,
			z0 - 0,
			x0 + pw - 0.17,
			H - 0.15,
			z0 + 0.02,
			math.max(0.05, r - 0.15),
			"z",
			nil,
			true
		)
		k.rbox(
			"panel",
			x0 + 0.17,
			0.45,
			z1 - 0.02,
			x0 + pw - 0.17,
			H - 0.15,
			z1,
			math.max(0.05, r - 0.15),
			"z",
			nil,
			true
		)
		k.box("trim", x0 + 0.17, H * 0.35, z0 - 0, x0 + pw - 0.17, H * 0.35 + 0.1, z1)
		for _, fx in { x0 + 0.25, x0 + pw - 0.25 } do
			k.bun("trim", fx, (z0 + z1) / 2, 0, 0.25, 0.3)
		end
	end
end

-- ------------------------------------------------------------------ tables

B.gaming_desk = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local top = math.min(2.75, H * 0.6)
	k.rbox("top", -W / 2, top - 0.25, -D / 2, W / 2, top, D / 2, 0.3, "y")
	-- angular side legs with glowing accent inlay
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 + 0.2 else W / 2 - 0.55
		k.box("frame", x0, 0, -D / 2 + 0.2, x0 + 0.35, top - 0.25, -D / 2 + 0.55)
		k.box("frame", x0, 0, D / 2 - 0.55, x0 + 0.35, top - 0.25, D / 2 - 0.2)
		k.box("frame", x0, 0, -D / 2 + 0.2, x0 + 0.35, 0.3, D / 2 - 0.2)
		k.box("frame", x0, top - 0.55, -D / 2 + 0.55, x0 + 0.35, top - 0.25, D / 2 - 0.55)
		k.box("accent", x0 + 0.1, 0.3, -D / 2 + 0.17, x0 + 0.25, top - 0.4, -D / 2 + 0.2, GLOW)
	end
	k.box("accent", -W / 2 + 0.3, top - 0.32, -D / 2 - 0, W / 2 - 0.3, top - 0.25, -D / 2 + 0.06, GLOW)
	-- three monitors: a centre screen and two set-back wings
	local mh = math.min(1.3, H - top - 0.4)
	local my0 = top + 0.4
	local cw = math.min(2.2, W * 0.4)
	k.box("frame", -0.15, top, D / 2 - 0.7, 0.15, my0, D / 2 - 0.45)
	k.rbox("frame", -0.6, top, D / 2 - 0.95, 0.6, top + 0.08, D / 2 - 0.25, 0.15, "y")
	k.rbox("frame", -cw / 2, my0, D / 2 - 0.55, cw / 2, my0 + mh, D / 2 - 0.4, 0.12, "z")
	k.box("screen", -cw / 2 + 0.1, my0 + 0.1, D / 2 - 0.6, cw / 2 - 0.1, my0 + mh - 0.1, D / 2 - 0.55, GLOW)
	for _, sx in { -1, 1 } do
		local xa = sx * (cw / 2 + 0.05)
		local xb = sx * (cw / 2 + 0.05 + cw * 0.7)
		k.rbox(
			"frame",
			math.min(xa, xb),
			my0,
			D / 2 - 0.3,
			math.max(xa, xb),
			my0 + mh,
			D / 2 - 0.15,
			0.12,
			"z"
		)
		k.box(
			"screen",
			math.min(xa, xb) + 0.1,
			my0 + 0.1,
			D / 2 - 0.35,
			math.max(xa, xb) - 0.1,
			my0 + mh - 0.1,
			D / 2 - 0.3,
			GLOW
		)
	end
	k.rbox("frame", -0.9, top, -D / 2 + 0.3, 0.9, top + 0.1, -D / 2 + 0.85, 0.08, "y") -- keyboard
	k.rbox("accent", 1.15, top, -D / 2 + 0.4, 1.55, top + 0.14, -D / 2 + 0.85, 0.15, "y") -- mouse
end

B.hologram_table = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local top = math.min(2.4, H * 0.58)
	k.cyl("base", 0, 0, 0, 0.25, m * 0.7)
	k.cyl("base", 0, 0, 0.25, top - 0.3, m * 0.35)
	k.cyl("base", 0, 0, top * 0.45, top * 0.55, m * 0.5)
	k.cyl("top", 0, 0, top - 0.3, top, m)
	k.cyl("holo", 0, 0, top, top + 0.06, m * 0.78, GLOW)
	k.cyl("top", 0, 0, top, top + 0.1, m * 0.4)
	-- a light cone and a floating planet with a ring
	local hh = H - top
	k.cyl("holo", 0, 0, top + 0.1, top + hh * 0.3, m * 0.35, { emissive = true, alpha = 0.55 })
	k.cyl("holo", 0, 0, top + hh * 0.3, top + hh * 0.5, m * 0.5, { emissive = true, alpha = 0.65 })
	local pd = math.min(m * 0.42, hh * 0.45)
	k.ball("holo", 0, H - pd / 2 - 0.05, 0, pd, { emissive = true, alpha = 0.25 })
	k.cyl("holo", 0, 0, H - pd / 2 - 0.08, H - pd / 2 - 0.02, pd * 1.6, { emissive = true, alpha = 0.4 })
end

-- ------------------------------------------------------------------ kitchen & bath

B.kitchen_island = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = 0.25
	k.rbox("base", -W / 2 + 0.25, 0, -D / 2 + 0.15, W / 2 - 0.25, H - t, D / 2 - 0.7, 0.2, "y")
	k.box("base", -W / 2 + 0.35, 0, -D / 2 + 0.1, W / 2 - 0.35, 0.25, D / 2 - 0.8) -- toe kick
	k.rbox("top", -W / 2, H - t, -D / 2, W / 2, H, D / 2, 0.3, "y")
	-- two drawer-door columns per 2 studs, with bar handles
	local cols = math.max(2, math.floor((W - 0.5) / 1.8))
	local cw = (W - 0.7) / cols
	for i = 0, cols - 1 do
		local x0 = -W / 2 + 0.35 + i * cw
		k.rbox("base", x0 + 0.06, 0.35, -D / 2 + 0.07, x0 + cw - 0.06, H - t - 0.8, -D / 2 + 0.15, 0.1, "z")
		k.rbox(
			"base",
			x0 + 0.06,
			H - t - 0.7,
			-D / 2 + 0.07,
			x0 + cw - 0.06,
			H - t - 0.1,
			-D / 2 + 0.15,
			0.1,
			"z"
		)
		k.cylX("handles", x0 + cw * 0.3, x0 + cw * 0.7, H - t - 0.4, -D / 2 + 0.05, 0.12)
		k.cyl("handles", x0 + cw / 2, -D / 2 + 0.05, H - t - 1.4, H - t - 1.0, 0.12)
	end
	-- breakfast-bar overhang brackets at the back
	for _, sx in { -1, 1 } do
		k.box(
			"handles",
			sx * (W / 2 - 0.6) - 0.08,
			H - t - 0.5,
			D / 2 - 0.7,
			sx * (W / 2 - 0.6) + 0.08,
			H - t,
			D / 2 - 0.2
		)
	end
end

B.coffee_machine = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("trim", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, 0.18, D / 2 - 0.05, 0.12, "y")
	k.rbox("body", -W / 2 + 0.05, 0.18, D / 2 - 0.5, W / 2 - 0.05, H - 0.25, D / 2 - 0.02, 0.18, "y")
	k.rbox("body", -W / 2 + 0.02, H - 0.55, -D / 2 + 0.08, W / 2 - 0.02, H, D / 2, 0.22, "x", nil, true)
	k.cyl("trim", 0, -D / 2 + 0.38, H - 0.75, H - 0.55, 0.35)
	k.cyl("trim", 0, -D / 2 + 0.38, H - 0.85, H - 0.75, 0.15)
	k.cyl("cup", 0, -D / 2 + 0.38, 0.18, 0.55, 0.36)
	k.cylX("cup", 0.15, 0.3, 0.38, -D / 2 + 0.38, 0.16)
	k.cylZ("accent", -D / 2 + 0.06, -D / 2 + 0.1, -W / 2 + 0.3, H - 0.3, 0.2)
	k.cylZ("accent", -D / 2 + 0.06, -D / 2 + 0.1, W / 2 - 0.3, H - 0.3, 0.2)
	k.ball("accent", 0, H - 0.08, D / 2 - 0.35, 0.22)
end

B.clawfoot_tub = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local r = (D - 0.3) / 2
	local fh = 0.55
	-- clawed feet: a ball claw under a short leg
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (W / 2 - r * 0.9), sz * (D / 2 - 0.45)
			k.ball("feet", x, 0.17, z, 0.34)
			k.cyl("feet", x, z, 0.17, fh + 0.1, 0.26)
		end
	end
	-- pill-shaped shell, rolled rim, water level with the rim
	k.rbox("shell", -W / 2 + 0.15, fh, -D / 2 + 0.15, W / 2 - 0.15, H - 0.3, D / 2 - 0.15, r, "y")
	k.rbox("tub", -W / 2 + 0.05, H - 0.32, -D / 2 + 0.05, W / 2 - 0.05, H - 0.04, D / 2 - 0.05, r + 0.1, "y")
	k.rbox("water", -W / 2 + 0.35, H - 0.3, -D / 2 + 0.35, W / 2 - 0.35, H, D / 2 - 0.35, r - 0.2, "y")
	-- tap at the foot end
	k.cyl("feet", W / 2 - 0.35, 0, H - 0.04, H, 0.3)
end

B.shower_glass = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("tray", -W / 2, 0, -D / 2, W / 2, 0.3, D / 2, 0.2, "y")
	k.cyl("frame", 0, 0, 0.3, 0.33, 0.35)
	-- corner posts, top rails, glass on the front and left
	for _, p in { { -1, -1 }, { 1, -1 }, { -1, 1 } } do
		k.cyl("frame", p[1] * (W / 2 - 0.1), p[2] * (D / 2 - 0.1), 0.3, H - 0.15, 0.16)
	end
	k.cylX("frame", -W / 2 + 0.1, W / 2 - 0.1, H - 0.15, -D / 2 + 0.1, 0.16)
	k.cylZ("frame", -D / 2 + 0.1, D / 2 - 0.1, -W / 2 + 0.1, H - 0.15, 0.16)
	k.box("glass", -W / 2 + 0.18, 0.3, -D / 2 + 0.06, W / 2 - 0.18, H - 0.23, -D / 2 + 0.14, GLASS)
	k.box("glass", -W / 2 + 0.06, 0.3, -D / 2 + 0.18, -W / 2 + 0.14, H - 0.23, D / 2 - 0.18, GLASS)
	k.box("frame", W / 2 - 0.5, H * 0.4, -D / 2 + 0.02, W / 2 - 0.42, H * 0.55, -D / 2 + 0.06) -- door pull
	-- riser on the back wall and a big round rain head
	k.cyl("frame", W / 4, D / 2 - 0.1, 0.3, H - 0.6, 0.14)
	k.cylZ("frame", -0.2, D / 2 - 0.1, W / 4, H - 0.6, 0.14)
	k.cyl("frame", W / 4, -0.2, H - 0.75, H - 0.55, 0.9)
end

B.vanity = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local ct = math.min(3.0, H * 0.45)
	feet(k, "cabinet", 0.08, 0.3, 0.25)
	k.rbox("cabinet", -W / 2 + 0.05, 0.22, -D / 2 + 0.1, W / 2 - 0.05, ct - 0.2, D / 2, 0.15, "y")
	for _, sx in { -1, 1 } do
		local x0, x1 = if sx < 0 then -W / 2 + 0.15 else 0.05, if sx < 0 then -0.05 else W / 2 - 0.15
		k.rbox("cabinet", x0, 0.35, -D / 2 + 0.03, x1, ct - 0.35, -D / 2 + 0.12, 0.12, "z")
		k.ball("trim", sx * 0.25, (ct + 0.35) / 2, -D / 2 + 0.05, 0.2)
	end
	k.rbox("top", -W / 2, ct - 0.2, -D / 2, W / 2, ct, D / 2, 0.15, "y")
	k.cyl("top", 0, -0.05, ct, ct + 0.3, math.min(1.4, D - 0.5))
	k.cyl("trim", 0, D / 2 - 0.25, ct, ct + 0.55, 0.16)
	k.cylZ("trim", -0.25, D / 2 - 0.25, 0, ct + 0.5, 0.14)
	-- rounded mirror in a frame, with three bulbs on top
	local my0 = ct + 0.8
	local mr = math.min((W - 0.4) / 2, (H - my0 - 0.4) / 2)
	k.rbox("trim", -W / 2 + 0.2, my0, D / 2 - 0.2, W / 2 - 0.2, H - 0.3, D / 2, mr, "z")
	k.rbox(
		"mirror",
		-W / 2 + 0.4,
		my0 + 0.2,
		D / 2 - 0.26,
		W / 2 - 0.4,
		H - 0.5,
		D / 2 - 0.2,
		math.max(0.05, mr - 0.2),
		"z",
		{ mat = "glass", alpha = 0.15 }
	)
	for i = -1, 1 do
		k.ball("trim", i * (W / 2 - 0.6), H - 0.18, D / 2 - 0.15, 0.32, GLOW)
	end
end

B.bakery_display = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local base = math.min(2.1, H * 0.5)
	k.rbox("case", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, base, D / 2 - 0.05, 0.2, "y")
	k.box("trim", -W / 2, base - 0.18, -D / 2, W / 2, base, D / 2)
	k.rbox("case", -W / 2 + 0.2, 0.3, -D / 2 + 0.02, W / 2 - 0.2, base - 0.35, -D / 2 + 0.07, 0.15, "z")
	-- scalloped skirt
	local n = math.max(4, math.floor(W / 0.7))
	local step = (W - 0.3) / n
	for i = 0, n - 1 do
		k.cylZ("trim", -D / 2 + 0.03, -D / 2 + 0.1, -W / 2 + 0.15 + step * (i + 0.5), base - 0.2, step * 0.9)
	end
	-- glass vitrine with a rounded top rail and corner posts
	local gt = H - 0.2
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("trim", sx * (W / 2 - 0.12), sz * (D / 2 - 0.12), base, gt, 0.18)
		end
	end
	k.rbox("trim", -W / 2, gt, -D / 2, W / 2, H, D / 2, 0.1, "x")
	k.box("glass", -W / 2 + 0.2, base, -D / 2 + 0.05, W / 2 - 0.2, gt, -D / 2 + 0.12, GLASS)
	k.box("glass", -W / 2 + 0.05, base, -D / 2 + 0.2, -W / 2 + 0.12, gt, D / 2 - 0.2, GLASS)
	k.box("glass", W / 2 - 0.12, base, -D / 2 + 0.2, W / 2 - 0.05, gt, D / 2 - 0.2, GLASS)
	k.box(
		"trim",
		-W / 2 + 0.2,
		base + (gt - base) * 0.5 - 0.05,
		-D / 2 + 0.2,
		W / 2 - 0.2,
		base + (gt - base) * 0.5,
		D / 2 - 0.2
	)
	-- cupcakes on both tiers, a cake in the middle of the lower one
	for tier = 0, 1 do
		local y = base + tier * (gt - base) * 0.5
		local cnt = math.max(3, math.floor((W - 0.8) / 0.75))
		for i = 0, cnt - 1 do
			local x = -W / 2 + 0.6 + i * (W - 1.2) / math.max(1, cnt - 1)
			if not (tier == 0 and math.abs(x) < 0.6) then
				k.cyl("case", x, 0, y, y + 0.22, 0.36)
				k.ball("treats", x, y + 0.32, 0, 0.42)
			end
		end
	end
	k.cyl("treats", 0, 0, base, base + 0.5, 1.0)
	k.cyl("trim", 0, 0, base + 0.5, base + 0.58, 1.04)
	k.ball("treats", 0, base + 0.7, 0, 0.25, { fixed = "#D7263D" })
end

-- ------------------------------------------------------------------ lighting

B.disco_ball = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local b = math.min(W, D, H - 0.6) * 0.92
	k.cyl("cap", 0, 0, H - 0.12, H, 0.6)
	k.cyl("cord", 0, 0, b + 0.2, H - 0.12, 0.1)
	k.cyl("cap", 0, 0, b + 0.05, b + 0.25, 0.3)
	k.ball("ball", 0, b / 2 + 0.05, 0, b, { mat = "metal" })
	-- mirror tiles: glowing facets on three rings
	for ring = -1, 1 do
		local yy = b / 2 + 0.05 + ring * b * 0.28
		local rr = b * (if ring == 0 then 0.47 else 0.39)
		for i = 0, 7 do
			local a = i * math.pi / 4 + ring * 0.4
			k.cbox(
				"ball",
				math.cos(a) * rr,
				yy,
				math.sin(a) * rr,
				0.18,
				0.18,
				0.18,
				{ emissive = true, mat = "glass" }
			)
		end
	end
	k.light(0, b / 2, 0)
end

B.neon_arch = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = math.min(0.7, W * 0.12)
	local r = W / 2 - t / 2
	local cy = H - t / 2 - r
	k.rbox("frame", -W / 2, 0, -D / 2, -W / 2 + t * 1.6, 0.3, D / 2, 0.12, "y")
	k.rbox("frame", W / 2 - t * 1.6, 0, -D / 2, W / 2, 0.3, D / 2, 0.12, "y")
	k.box("frame", -W / 2, 0.3, -D / 2 + 0.1, -W / 2 + t, cy, D / 2)
	k.box("frame", W / 2 - t, 0.3, -D / 2 + 0.1, W / 2, cy, D / 2)
	k.arcZ("frame", 0, cy, r, 0, math.pi, 24, t, -D / 2 + 0.1, D / 2)
	-- glowing tube along the inner edge
	local tr = r - t / 2 - 0.05
	local tube: Kit.Opts = { emissive = true, mat = "neon" }
	k.arcZ("tube", 0, cy, r, 0, math.pi, 26, 0.24, -D / 2, -D / 2 + 0.1, tube)
	k.box("tube", -r - 0.12, 0.45, -D / 2, -r + 0.12, cy, -D / 2 + 0.1, tube)
	k.box("tube", r - 0.12, 0.45, -D / 2, r + 0.12, cy, -D / 2 + 0.1, tube)
	k.arcZ("tube", 0, cy, tr * 0.55, math.pi * 0.15, math.pi * 0.85, 12, 0.16, -D / 2, -D / 2 + 0.1, tube)
	k.light(0, cy, -D / 2)
end

B.pendant_cluster = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("canopy", 0, 0, H - 0.15, H, m * 0.5)
	local spots = {
		{ 0, 0, 0.0 },
		{ -0.3, -0.2, 0.35 },
		{ 0.32, -0.12, 0.2 },
		{ 0.05, 0.32, 0.5 },
		{ -0.25, 0.25, 0.15 },
	}
	local sd = math.min(0.8, m * 0.3)
	for _, s in spots do
		local x, z = s[1] * m, s[2] * m
		local y0 = 0.35 + s[3] * (H - 1.6)
		k.cyl("cord", x, z, y0 + sd * 0.8, H - 0.15, 0.07)
		k.cyl("shade", x, z, y0 + 0.1, y0 + sd * 0.55, sd)
		k.cyl("shade", x, z, y0 + sd * 0.55, y0 + sd * 0.8, sd * 0.55)
		k.ball("bulb", x, y0 + 0.12, z, sd * 0.42, { emissive = true, mat = "glass" })
	end
	k.light(0, 0.5, 0)
end

return B
