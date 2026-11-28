--!strict
-- Seating, beds, tables and storage. Chunky, toy-like proportions (style bible):
-- rounded cushions and tops (Kit.rbox), bun feet, big knobs.
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local function clamp(v: number, lo: number, hi: number): number
	return math.max(lo, math.min(hi, v))
end

-- four round feet just inside the corners
local function feet(k: Kit, slot: string, inset: number, diam: number, y1: number)
	local x = k.W / 2 - inset - diam / 2
	local z = k.D / 2 - inset - diam / 2
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.bun(slot, sx * x, sz * z, 0, y1, diam)
		end
	end
end

-- ------------------------------------------------------------------ seating

local function lounge(k: Kit, cushions: number)
	local W, D, H = k.W, k.D, k.H
	local lh = math.min(0.35, H * 0.12)
	local aw = clamp(W * 0.15, 0.5, 0.85)
	local bt = clamp(D * 0.24, 0.5, 0.85)
	local baseTop = 0.4 * H
	local seatTop = 0.55 * H
	local armTop = 0.72 * H
	feet(k, "legs", 0.2, 0.35, lh)
	-- plinth with rounded corners seen from above
	k.rbox("frame", -W / 2 + 0.05, lh, -D / 2 + 0.05, W / 2 - 0.05, baseTop, D / 2 - 0.05, 0.3, "y")
	-- back with a fully rounded top
	k.rbox("frame", -W / 2 + 0.05, lh, D / 2 - bt, W / 2 - 0.05, H, D / 2, bt / 2, "x", nil, true)
	-- arms: rolled tops
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - aw
		k.rbox("frame", x0, lh, -D / 2, x0 + aw, armTop, D / 2 - 0.1, aw / 2, "z", nil, true)
	end
	local inner = W - 2 * aw
	local cw = inner / cushions
	for i = 0, cushions - 1 do
		local x0 = -W / 2 + aw + i * cw
		-- seat cushion: soft rounded front and back edges
		k.rbox(
			"cushion",
			x0 + 0.04,
			baseTop - 0.05,
			-D / 2 + 0.08,
			x0 + cw - 0.04,
			seatTop,
			D / 2 - bt + 0.05,
			0.22,
			"x"
		)
		-- back cushion: plump, rounded all round
		k.rbox(
			"cushion",
			x0 + 0.08,
			seatTop - 0.05,
			D / 2 - bt - 0.6,
			x0 + cw - 0.08,
			0.94 * H,
			D / 2 - bt + 0.05,
			0.28,
			"x"
		)
	end
	-- medium: welted plinth edge and rolled-arm scroll discs
	k.at(2, function()
		k.cylX("frame", -W / 2 + aw, W / 2 - aw, baseTop - 0.05, -D / 2 + 0.09, 0.09)
		for _, sx in { -1, 1 } do
			local ax = sx * (W / 2 - aw / 2)
			k.cylZ("frame", -D / 2, -D / 2 + 0.06, ax, armTop - aw * 0.55, aw * 0.78)
		end
	end)
	-- high: nailhead trim down the arm fronts, a plinth seam, collars on the feet
	k.at(3, function()
		for _, sx in { -1, 1 } do
			local ax = sx * (W / 2 - aw / 2)
			local n = math.max(3, math.floor((armTop - aw - lh) / 0.22))
			for i = 0, n - 1 do
				k.ball("legs", ax, lh + 0.18 + i * (armTop - aw - lh - 0.2) / n, -D / 2 + 0.03, 0.08)
			end
		end
		k.cylX("frame", -W / 2 + 0.2, W / 2 - 0.2, (lh + baseTop) / 2, -D / 2 + 0.06, 0.05)
		local x = k.W / 2 - 0.2 - 0.35 / 2
		local z = k.D / 2 - 0.2 - 0.35 / 2
		for _, fx in { -1, 1 } do
			for _, fz in { -1, 1 } do
				k.cyl("legs", fx * x, fz * z, lh - 0.07, lh, 0.42)
			end
		end
	end)
end

B.sofa_box = function(k: Kit)
	lounge(k, if k.W >= 5 then (if k.W >= 8 then 3 else 2) else 1)
end

B.armchair = function(k: Kit)
	lounge(k, 1)
end

B.throne = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local seatY = 0.3 * H
	feet(k, "frame", 0.15, 0.45, 0.3)
	k.rbox("frame", -W / 2 + 0.2, 0.3, -D / 2 + 0.2, W / 2 - 0.2, seatY, D / 2, 0.2, "y")
	k.rbox("cushion", -W / 2 + 0.6, seatY - 0.05, -D / 2 + 0.2, W / 2 - 0.6, 0.36 * H, D / 2 - 0.6, 0.2, "x")
	-- tall back with an arched (rounded) top and a plush pad
	local bw = W - 0.6
	k.rbox("frame", -bw / 2, seatY, D / 2 - 0.6, bw / 2, H - 0.45, D / 2, math.min(bw / 2, 1.2), "z")
	k.rbox("cushion", -W / 2 + 0.75, 0.36 * H, D / 2 - 0.8, W / 2 - 0.75, H - 1.3, D / 2 - 0.55, 0.35, "z")
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - 0.6
		k.rbox("frame", x0, 0.3, -D / 2 + 0.1, x0 + 0.6, 0.5 * H, D / 2 - 0.6, 0.3, "z", nil, true)
		k.ball("trim", x0 + 0.3, 0.5 * H, -D / 2 + 0.35, 0.5)
		k.ball("trim", sx * (W / 2 - 0.45), H - 0.45, D / 2 - 0.3, 0.6)
	end
	k.cyl("trim", 0, D / 2 - 0.3, H - 0.6, H - 0.45, 0.5)
	k.ball("trim", 0, H - 0.3, D / 2 - 0.3, 0.5)
end

B.chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local seatY = 0.45 * H
	local legD = clamp(math.min(W, D) * 0.16, 0.22, 0.35)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("legs", sx * (W / 2 - 0.15 - legD / 2), sz * (D / 2 - 0.15 - legD / 2), 0, seatY, legD)
		end
	end
	k.rbox("frame", -W / 2 + 0.05, seatY, -D / 2 + 0.05, W / 2 - 0.05, seatY + 0.2, D / 2 - 0.05, 0.25, "y")
	k.rbox(
		"seat",
		-W / 2 + 0.12,
		seatY + 0.2,
		-D / 2 + 0.1,
		W / 2 - 0.12,
		seatY + 0.42,
		D / 2 - 0.35,
		0.1,
		"x"
	)
	-- back posts and a rounded-top backrest
	for _, sx in { -1, 1 } do
		k.cbox(
			"frame",
			sx * (W / 2 - 0.25),
			(seatY + 0.2 + H * 0.62) / 2,
			D / 2 - 0.2,
			0.22,
			H * 0.62 - seatY - 0.2,
			0.22
		)
	end
	local r = math.min(0.5, (W - 0.2) / 2)
	k.rbox("frame", -W / 2 + 0.1, H * 0.6, D / 2 - 0.35, W / 2 - 0.1, H, D / 2 - 0.05, r, "z")
	k.rbox(
		"seat",
		-W / 2 + 0.3,
		H * 0.64,
		D / 2 - 0.42,
		W / 2 - 0.3,
		H - 0.15,
		D / 2 - 0.3,
		math.max(0.05, r - 0.2),
		"z"
	)
	-- high: spindles in the backrest opening and a seat-front welt
	k.at(3, function()
		for _, x in { -0.25, 0, 0.25 } do
			if math.abs(x) < W / 2 - 0.45 then
				k.cyl("frame", x * (W / 2) / 0.6, D / 2 - 0.2, seatY + 0.42, H * 0.6, 0.1)
			end
		end
	end)
end

B.stool = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local r = m / 2 - 0.25
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.cyl("legs", math.cos(a) * r, math.sin(a) * r, 0, H - 0.3, 0.25)
	end
	k.cyl("legs", 0, 0, 0.35 * H, 0.35 * H + 0.12, m - 0.45)
	k.cyl("seat", 0, 0, H - 0.4, H - 0.12, m)
	k.cyl("seat", 0, 0, H - 0.12, H, m - 0.24)
end

B.bench = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 + 0.25 else W / 2 - 0.65
		k.rbox("legs", x0, 0, -D / 2 + 0.15, x0 + 0.4, 0.78 * H, D / 2 - 0.15, 0.15, "x")
	end
	k.cylX("legs", -W / 2 + 0.65, W / 2 - 0.65, 0.3 * H, 0, 0.22)
	k.rbox("seat", -W / 2, 0.74 * H, -D / 2, W / 2, H, D / 2, 0.14, "x")
end

B.bean_bag = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	-- a blobby slumped sack: a ring of plump lobes, a sunken seat and a raised back
	local d = math.min(H * 0.7, m * 0.42)
	local r = m / 2 - d / 2
	for i = 0, 5 do
		local a = i * math.pi / 3 + math.pi / 6
		k.ball("bag", math.cos(a) * r, d / 2, math.sin(a) * r, d)
	end
	k.cyl("bag", 0, 0, 0, d * 0.8, m - d * 0.5)
	local back = math.min(m * 0.62, H * 0.95)
	k.ball("bag", 0, H - back / 2, D / 2 - back / 2 - 0.05, back)
	local seat = math.min(m * 0.55, H * 0.6)
	k.ball("bag", 0, seat / 2 + 0.2, -0.15, seat)
	k.rbox("patch", -0.35, d * 0.25, -m / 2 + 0.02, 0.35, d * 0.25 + 0.4, -m / 2 + 0.14, 0.12, "z")
end

B.ottoman = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "legs", 0.12, 0.3, 0.3)
	k.rbox("base", -W / 2 + 0.05, 0.25, -D / 2 + 0.05, W / 2 - 0.05, H - 0.45, D / 2 - 0.05, 0.35, "y")
	k.rbox("top", -W / 2, H - 0.55, -D / 2, W / 2, H - 0.12, D / 2, 0.4, "y")
	k.rbox("top", -W / 2 + 0.15, H - 0.2, -D / 2 + 0.15, W / 2 - 0.15, H, D / 2 - 0.15, 0.35, "y")
	k.ball("legs", 0, H - 0.05, 0, 0.1)
end

-- ------------------------------------------------------------------ beds

local function bedBody(k: Kit, fh: number, mt: number, y0: number, slotFrame: string)
	local W, D = k.W, k.D
	k.rbox(slotFrame, -W / 2, y0, -D / 2, W / 2, fh, D / 2, 0.25, "y")
	k.rbox("mattress", -W / 2 + 0.15, fh - 0.05, -D / 2 + 0.15, W / 2 - 0.15, mt, D / 2 - 0.45, 0.25, "z")
	-- blanket over the front two thirds, rolled over the foot
	k.rbox("blanket", -W / 2 + 0.08, mt - 0.12, -D / 2 + 0.08, W / 2 - 0.08, mt + 0.08, D / 6, 0.1, "x")
	k.rbox("blanket", -W / 2 + 0.08, fh - 0.25, -D / 2 + 0.02, W / 2 - 0.08, mt, -D / 2 + 0.22, 0.09, "z")
	k.cylX("blanket", -W / 2 + 0.1, W / 2 - 0.1, mt + 0.05, D / 6, 0.32) -- fold
	local py = mt + 0.4
	local n = if W >= 5 then 2 else 1
	local pw = (W - 0.8 - (n - 1) * 0.25) / n
	for i = 0, n - 1 do
		local x0 = -W / 2 + 0.4 + i * (pw + 0.25)
		k.rbox("pillow", x0, mt - 0.05, D / 2 - 1.7, x0 + pw, py, D / 2 - 0.55, 0.22, "x")
	end
end

B.bed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local fh = math.min(1.2, 0.35 * H)
	local mt = math.min(H - 0.45, fh + 0.8)
	local lh = math.min(0.35, fh * 0.35)
	feet(k, "frame", 0.1, 0.4, lh)
	bedBody(k, fh, mt, lh, "frame")
	if H >= 5 then
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				k.cyl("frame", sx * (W / 2 - 0.2), sz * (D / 2 - 0.2), 0, H - 0.4, 0.4)
				k.ball("frame", sx * (W / 2 - 0.2), H - 0.25, sz * (D / 2 - 0.2), 0.5)
			end
		end
		k.box("frame", -W / 2 + 0.4, H - 0.5, D / 2 - 0.35, W / 2 - 0.4, H - 0.25, D / 2 - 0.05)
		k.box("frame", -W / 2 + 0.4, H - 0.5, -D / 2 + 0.05, W / 2 - 0.4, H - 0.25, -D / 2 + 0.35)
		k.box("frame", -W / 2 + 0.05, H - 0.5, -D / 2 + 0.4, -W / 2 + 0.35, H - 0.25, D / 2 - 0.4)
		k.box("frame", W / 2 - 0.35, H - 0.5, -D / 2 + 0.4, W / 2 - 0.05, H - 0.25, D / 2 - 0.4)
		k.rbox(
			"frame",
			-W / 2 + 0.4,
			fh,
			D / 2 - 0.4,
			W / 2 - 0.4,
			math.min(H - 0.6, mt + 1.6),
			D / 2 - 0.1,
			0.5,
			"z"
		)
	else
		-- headboard: a big rounded slab with a padded panel
		local hr = math.min(0.9, (H - lh) / 2)
		k.rbox("frame", -W / 2, lh, D / 2 - 0.45, W / 2, H, D / 2, hr, "z")
		k.rbox("frame", -W / 2 + 0.1, lh, -D / 2, W / 2 - 0.1, fh + 0.35, -D / 2 + 0.3, 0.15, "z", nil, true)
		-- medium: an upholstered inner panel on the headboard; high: deep buttons
		k.at(2, function()
			local py0 = math.max(lh + 0.3, k.H * 0.55)
			k.rbox(
				"pillow",
				-W / 2 + 0.35,
				py0,
				D / 2 - 0.55,
				W / 2 - 0.35,
				H - 0.3,
				D / 2 - 0.45,
				math.max(0.05, hr - 0.3),
				"z"
			)
			k.at(3, function()
				local cols = math.max(2, math.floor((W - 1.2) / 0.8))
				for i = 0, cols - 1 do
					for j = 0, 1 do
						local x = -W / 2 + 0.6 + (i + 0.5) * (W - 1.2) / cols
						local y = py0 + (j + 0.5) * (H - 0.3 - py0) / 2
						k.ball("frame", x, y, D / 2 - 0.55, 0.12)
					end
				end
			end)
		end)
	end
	-- high: a stitched band around the mattress and a footboard rail
	k.at(3, function()
		local my = (fh + mt) / 2
		k.box("mattress", -W / 2 + 0.13, my - 0.03, -D / 2 + 0.13, W / 2 - 0.13, my + 0.03, -D / 2 + 0.17)
		k.box("mattress", -W / 2 + 0.13, my - 0.03, -D / 2 + 0.17, -W / 2 + 0.17, my + 0.03, D / 2 - 0.47)
		k.box("mattress", W / 2 - 0.17, my - 0.03, -D / 2 + 0.17, W / 2 - 0.13, my + 0.03, D / 2 - 0.47)
		k.cylX("frame", -W / 2 + 0.1, W / 2 - 0.1, fh - 0.06, -D / 2 + 0.03, 0.08)
	end)
end

-- ------------------------------------------------------------------ tables

B.desk = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = 0.3
	k.rbox("top", -W / 2, H - t, -D / 2, W / 2, H, D / 2, 0.25, "y")
	local pw = math.min(1.5, W * 0.36)
	k.rbox("body", W / 2 - pw, 0.15, -D / 2 + 0.15, W / 2 - 0.08, H - t, D / 2 - 0.1, 0.15, "y")
	k.box("body", W / 2 - pw + 0.1, 0, -D / 2 + 0.3, W / 2 - 0.18, 0.15, D / 2 - 0.25)
	local rows = 2
	local rh = (H - t - 0.35) / rows
	for i = 0, rows - 1 do
		local y = 0.25 + i * rh
		k.rbox(
			"body",
			W / 2 - pw + 0.1,
			y + 0.05,
			-D / 2 + 0.08,
			W / 2 - 0.18,
			y + rh - 0.05,
			-D / 2 + 0.16,
			0.08,
			"z"
		)
		k.ball("handles", W / 2 - pw / 2 - 0.05, y + rh / 2, -D / 2 + 0.08, 0.22)
	end
	-- round legs on the open side
	for _, sz in { -1, 1 } do
		k.cyl("legs", -W / 2 + 0.35, sz * (D / 2 - 0.4), 0, H - t, 0.32)
	end
	k.cylZ("legs", -D / 2 + 0.4, D / 2 - 0.4, -W / 2 + 0.35, 0.45, 0.2)
	-- medium: a bead under the top; high: rosettes behind the knobs and a keyhole
	k.at(2, function()
		k.cylX("top", -W / 2 + 0.3, W / 2 - 0.3, H - t - 0.02, -D / 2 + 0.06, 0.07)
	end)
	k.at(3, function()
		for i = 0, rows - 1 do
			local y = 0.25 + i * rh
			k.cylZ("handles", -D / 2 + 0.06, -D / 2 + 0.08, W / 2 - pw / 2 - 0.05, y + rh / 2, 0.3)
		end
		k.box(
			"handles",
			W / 2 - pw / 2 - 0.09,
			H - t - 0.5,
			-D / 2 + 0.06,
			W / 2 - pw / 2 - 0.01,
			H - t - 0.36,
			-D / 2 + 0.08,
			{ fixed = "#2A1F2E" }
		)
	end)
end

B.table = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = math.min(0.3, H * 0.2)
	k.rbox("top", -W / 2, H - t, -D / 2, W / 2, H, D / 2, math.min(0.4, math.min(W, D) / 4), "y")
	local legD = clamp(math.min(W, D) * 0.12, 0.3, 0.45)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x, z = sx * (W / 2 - 0.3 - legD / 2), sz * (D / 2 - 0.3 - legD / 2)
			k.cyl("legs", x, z, 0.15, H - t, legD)
			k.bun("legs", x, z, 0, 0.3, legD + 0.08)
		end
	end
	if H > 2 then
		k.rbox("top", -W / 2 + 0.3, H - t - 0.3, -D / 2 + 0.3, W / 2 - 0.3, H - t, D / 2 - 0.3, 0.2, "y")
		k.at(2, function()
			for _, sz in { -1, 1 } do
				k.cylX("top", -W / 2 + 0.55, W / 2 - 0.55, H - t - 0.3, sz * (D / 2 - 0.3), 0.08)
			end
		end)
	end
	k.at(3, function()
		-- an edge bead under the tabletop
		k.cylX("top", -W / 2 + 0.4, W / 2 - 0.4, H - t - 0.02, -D / 2 + 0.06, 0.07)
		k.cylX("top", -W / 2 + 0.4, W / 2 - 0.4, H - t - 0.02, D / 2 - 0.06, 0.07)
	end)
end

B.table_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("top", 0, 0, H - 0.18, H, m)
	k.cyl("top", 0, 0, H - 0.3, H - 0.18, m - 0.2)
	k.cyl("pedestal", 0, 0, 0.2, H - 0.3, math.max(0.35, m * 0.16))
	k.ball("pedestal", 0, H * 0.4, 0, math.max(0.5, m * 0.22))
	k.cyl("pedestal", 0, 0, 0, 0.2, m * 0.55)
	k.cyl("pedestal", 0, 0, 0.2, 0.3, m * 0.35)
end

-- ------------------------------------------------------------------ storage

B.bookshelf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local n = math.max(2, math.floor(H / 1.6))
	local base = 0.3
	local inner = H - base - 0.3
	k.box("frame", -W / 2 + 0.05, 0, -D / 2 + 0.1, W / 2 - 0.05, base, D / 2) -- plinth
	k.box("frame", -W / 2, 0, -D / 2, -W / 2 + 0.22, H - 0.3, D / 2)
	k.box("frame", W / 2 - 0.22, 0, -D / 2, W / 2, H - 0.3, D / 2)
	k.rbox("frame", -W / 2, H - 0.32, -D / 2, W / 2, H, D / 2, 0.16, "x", nil, true) -- rounded crown
	k.box("frame", -W / 2 + 0.22, base, D / 2 - 0.12, W / 2 - 0.22, H - 0.3, D / 2)
	for i = 0, n - 1 do
		local y0 = base + i * inner / n
		if i > 0 then
			k.box("shelves", -W / 2 + 0.22, y0 - 0.08, -D / 2 + 0.02, W / 2 - 0.22, y0 + 0.08, D / 2 - 0.12)
			k.at(2, function()
				k.cylX("frame", -W / 2 + 0.22, W / 2 - 0.22, y0 + 0.02, -D / 2 + 0.04, 0.1) -- rounded shelf lip
			end)
		end
		local top = y0 + (if i > 0 then 0.08 else 0)
		local avail = math.min(inner / n - 0.3, 1.25)
		local x = -W / 2 + 0.3
		local j = 0
		local stop = W / 2 - 0.3 - (if (i % 2) == 0 then 0.7 else 0.2)
		while x + 0.28 < stop do
			local bh = avail * (0.72 + 0.09 * ((i * 2 + j) % 4))
			local bw = 0.24 + 0.06 * ((i * 3 + j) % 3)
			k.box("books", x, top, -D / 2 + 0.22, x + bw, top + bh, D / 2 - 0.15)
			-- high: gilt bands across each spine
			k.at(3, function()
				for _, f in { 0.15, 0.82 } do
					k.box(
						"shelves",
						x + 0.01,
						top + bh * f,
						-D / 2 + 0.2,
						x + bw - 0.01,
						top + bh * f + 0.05,
						-D / 2 + 0.22
					)
				end
			end)
			x += bw + 0.02
			j += 1
		end
		-- a small stack lying flat in the gap on even shelves
		if (i % 2) == 0 and stop + 0.6 < W / 2 - 0.25 then
			k.box("books", stop + 0.05, top, -D / 2 + 0.25, stop + 0.62, top + 0.16, D / 2 - 0.2)
			k.box("books", stop + 0.09, top + 0.16, -D / 2 + 0.3, stop + 0.58, top + 0.3, D / 2 - 0.25)
		end
	end
end

-- drawer fronts with rounded faces and ball knobs
local function drawers(
	k: Kit,
	slotBody: string,
	slotDrawer: string,
	slotHandle: string,
	rows: number,
	y0: number,
	y1: number
)
	local W, D = k.W, k.D
	local rh = (y1 - y0) / rows
	k.box(slotBody, -W / 2, y0 - 0.05, -D / 2 + 0.2, W / 2, y1 + 0.05, D / 2)
	for i = 0, rows - 1 do
		local a = y0 + i * rh
		k.rbox(
			slotDrawer,
			-W / 2 + 0.12,
			a + 0.05,
			-D / 2 + 0.08,
			W / 2 - 0.12,
			a + rh - 0.05,
			-D / 2 + 0.2,
			0.12,
			"z"
		)
		-- medium: a raised field on each drawer front; high: knob rosettes and a keyhole
		k.at(2, function()
			if rh > 0.5 and W > 1.2 then
				k.rbox(
					slotDrawer,
					-W / 2 + 0.28,
					a + 0.18,
					-D / 2 + 0.05,
					W / 2 - 0.28,
					a + rh - 0.18,
					-D / 2 + 0.08,
					0.08,
					"z"
				)
			end
		end)
		local knob = math.min(0.3, rh * 0.35)
		local kz = -D / 2 + knob / 2
		k.at(3, function()
			local xs = if W >= 3 then { -W / 4, W / 4 } else { 0 }
			for _, x in xs do
				k.cylZ(slotHandle, -D / 2 + 0.04, -D / 2 + 0.05, x, a + rh / 2, knob * 1.2)
			end
			if i == rows - 1 then
				k.box(
					slotHandle,
					-0.04,
					a + rh * 0.7 - 0.08,
					-D / 2 + 0.03,
					0.04,
					a + rh * 0.7 + 0.04,
					-D / 2 + 0.05,
					{ fixed = "#2A1F2E" }
				)
			end
		end)
		if W >= 3 then
			k.ball(slotHandle, -W / 4, a + rh / 2, kz, knob)
			k.ball(slotHandle, W / 4, a + rh / 2, kz, knob)
		else
			k.ball(slotHandle, 0, a + rh / 2, kz, knob)
		end
	end
end

B.dresser = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "body", 0.12, 0.35, 0.3)
	local rows = math.max(2, math.floor((H - 0.6) / 1.0))
	drawers(k, "body", "drawers", "handles", rows, 0.35, H - 0.3)
	k.rbox("body", -W / 2, H - 0.25, -D / 2, W / 2, H, D / 2, 0.2, "y")
	k.at(2, function()
		k.cylX("body", -W / 2 + 0.2, W / 2 - 0.2, H - 0.28, -D / 2 + 0.1, 0.08) -- bead under the top
		k.box("body", -W / 2 + 0.05, 0.3, -D / 2 + 0.12, W / 2 - 0.05, 0.4, D / 2 - 0.05) -- plinth band
	end)
end

B.nightstand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "body", 0.1, 0.3, 0.3)
	drawers(k, "body", "drawer", "handle", 1, H * 0.5, H - 0.28)
	k.box("body", -W / 2 + 0.05, 0.3, -D / 2 + 0.2, W / 2 - 0.05, H * 0.5, D / 2)
	k.rbox("body", -W / 2, H - 0.25, -D / 2, W / 2, H, D / 2, 0.2, "y")
end

B.wardrobe = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	feet(k, "body", 0.12, 0.4, 0.35)
	k.box("body", -W / 2 + 0.05, 0.3, -D / 2 + 0.2, W / 2 - 0.05, H - 0.4, D / 2)
	k.rbox("body", -W / 2, H - 0.45, -D / 2, W / 2, H, D / 2, 0.22, "x", nil, true) -- crown
	k.box("body", -W / 2, 0.3, -D / 2 + 0.05, W / 2, 0.55, D / 2) -- plinth band
	for _, sx in { -1, 1 } do
		local x0, x1 = if sx < 0 then -W / 2 + 0.12 else 0.04, if sx < 0 then -0.04 else W / 2 - 0.12
		k.rbox("doors", x0, 0.65, -D / 2 + 0.08, x1, H - 0.55, -D / 2 + 0.2, 0.18, "z")
		k.cyl("handles", sx * 0.25, -D / 2 + 0.1, H * 0.42, H * 0.58, 0.16)
		-- medium: two raised panels per door; high: hinges and a keyhole
		k.at(2, function()
			local mid = (0.65 + H - 0.55) / 2
			k.rbox("doors", x0 + 0.2, 0.85, -D / 2 + 0.05, x1 - 0.2, mid - 0.15, -D / 2 + 0.08, 0.12, "z")
			k.rbox("doors", x0 + 0.2, mid + 0.1, -D / 2 + 0.05, x1 - 0.2, H - 0.75, -D / 2 + 0.08, 0.12, "z")
		end)
		k.at(3, function()
			local hx = if sx < 0 then x0 + 0.04 else x1 - 0.04
			for _, y in { 1.0, H - 1.0 } do
				k.cyl("handles", hx, -D / 2 + 0.08, y - 0.18, y + 0.18, 0.1)
			end
		end)
	end
	k.at(2, function()
		-- stepped crown moulding
		k.box("body", -W / 2 + 0.06, H - 0.58, -D / 2 + 0.03, W / 2 - 0.06, H - 0.45, D / 2 - 0.05)
	end)
	k.at(3, function()
		k.box(
			"handles",
			-0.05,
			H * 0.5 - 0.12,
			-D / 2 + 0.05,
			0.05,
			H * 0.5 + 0.02,
			-D / 2 + 0.08,
			{ fixed = "#2A1F2E" }
		)
	end)
end

B.chest = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.rbox("body", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, 0.6 * H, D / 2 - 0.05, 0.12, "y")
	local dz = math.min(D - 0.1, 0.8 * H)
	local ly = math.max(0.6 * H, H - dz / 2)
	k.box("lid", -W / 2 + 0.05, 0.6 * H, -D / 2 + 0.05, W / 2 - 0.05, ly, D / 2 - 0.05)
	k.rbox(
		"lid",
		-W / 2 + 0.05,
		ly - 0.01,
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
		k.box("bands", sx * W / 3 - 0.12, 0, -D / 2, sx * W / 3 + 0.12, 0.6 * H, D / 2)
		k.rbox(
			"bands",
			sx * W / 3 - 0.12,
			0.6 * H,
			-D / 2,
			sx * W / 3 + 0.12,
			H,
			D / 2,
			dz / 2 + 0.05,
			"x",
			nil,
			true
		)
	end
	k.rbox("bands", -0.25, 0.42 * H, -D / 2, 0.25, 0.72 * H, -D / 2 + 0.1, 0.1, "z")
	k.at(2, function()
		for _, sx in { -1, 1 } do
			for i = 0, 3 do
				k.ball("bands", sx * W / 3, 0.12 + i * (0.6 * H - 0.24) / 3, -D / 2 + 0.01, 0.08)
			end
		end
	end)
	k.at(3, function()
		k.box("lid", -0.05, 0.5 * H, -D / 2 - 0, 0.05, 0.62 * H, -D / 2 + 0.02, { fixed = "#2A1F2E" })
		for _, sx in { -1, 1 } do
			k.cylX("bands", sx * W / 4 - 0.2, sx * W / 4 + 0.2, 0.6 * H, D / 2 - 0.06, 0.1)
		end
	end)
end

B.crate = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("box", -W / 2 + 0.1, 0, -D / 2 + 0.1, W / 2 - 0.1, H, D / 2 - 0.1)
	for _, sz in { -1, 1 } do
		local z0 = if sz < 0 then -D / 2 else D / 2 - 0.1
		for i = 0, 2 do
			local y = 0.15 + i * (H - 0.3) / 2
			k.box("slats", -W / 2, y - 0.12, z0, W / 2, y + 0.12, z0 + 0.1)
		end
		k.box("slats", -W / 2, 0, z0, -W / 2 + 0.25, H, z0 + 0.1)
		k.box("slats", W / 2 - 0.25, 0, z0, W / 2, H, z0 + 0.1)
	end
end

return B
