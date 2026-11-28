--!strict
-- Seating, beds, tables and storage. Chunky, toy-like proportions (style bible).
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local function lounge(k: Kit, cushions: number)
	local W, D, H = k.W, k.D, k.H
	local lh = math.min(0.4, H * 0.15)
	local aw = math.min(0.8, W * 0.14)
	local bt = math.min(0.8, D * 0.25)
	local seatTop = 0.53 * H
	k.legs4("legs", 0.25, 0.35, lh, true)
	k.box("frame", -W / 2, lh, -D / 2, W / 2, 0.42 * H, D / 2) -- plinth
	k.box("frame", -W / 2, lh, D / 2 - bt, W / 2, H, D / 2) -- back
	k.box("frame", -W / 2, lh, -D / 2, -W / 2 + aw, 0.72 * H, D / 2 - bt) -- arms
	k.box("frame", W / 2 - aw, lh, -D / 2, W / 2, 0.72 * H, D / 2 - bt)
	local inner = W - 2 * aw
	local cw = inner / cushions
	for i = 0, cushions - 1 do
		local x0 = -W / 2 + aw + i * cw
		k.box("cushion", x0 + 0.04, 0.42 * H, -D / 2 + 0.1, x0 + cw - 0.04, seatTop, D / 2 - bt)
		k.box("cushion", x0 + 0.06, seatTop, D / 2 - bt - 0.55, x0 + cw - 0.06, 0.92 * H, D / 2 - bt)
	end
	-- rounded arm caps
	k.cylZ("frame", -D / 2, D / 2 - bt, -W / 2 + aw / 2, 0.72 * H, aw)
	k.cylZ("frame", -D / 2, D / 2 - bt, W / 2 - aw / 2, 0.72 * H, aw)
end

B.sofa_box = function(k: Kit)
	lounge(k, if k.W >= 5 then 2 else 1)
end

B.armchair = function(k: Kit)
	lounge(k, 1)
end

B.throne = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local seatY = 0.3 * H
	k.box("frame", -W / 2 + 0.2, 0, -D / 2 + 0.2, W / 2 - 0.2, seatY, D / 2) -- base
	k.box("cushion", -W / 2 + 0.6, seatY, -D / 2 + 0.2, W / 2 - 0.6, 0.35 * H, D / 2 - 0.6)
	k.box("frame", -W / 2 + 0.3, seatY, D / 2 - 0.6, W / 2 - 0.3, H - 0.6, D / 2) -- tall back
	k.box("cushion", -W / 2 + 0.7, 0.35 * H, D / 2 - 0.8, W / 2 - 0.7, H - 1.1, D / 2 - 0.6)
	k.box("frame", -W / 2, 0, -D / 2, -W / 2 + 0.6, 0.5 * H, D / 2 - 0.6) -- arms
	k.box("frame", W / 2 - 0.6, 0, -D / 2, W / 2, 0.5 * H, D / 2 - 0.6)
	k.box("trim", -W / 2, 0.5 * H, -D / 2, -W / 2 + 0.6, 0.5 * H + 0.15, D / 2 - 0.6)
	k.box("trim", W / 2 - 0.6, 0.5 * H, -D / 2, W / 2, 0.5 * H + 0.15, D / 2 - 0.6)
	k.ball("trim", -W / 2 + 0.6, H - 0.3, D / 2 - 0.3, 0.6)
	k.ball("trim", W / 2 - 0.6, H - 0.3, D / 2 - 0.3, 0.6)
	k.wedge("trim", -0.5, H - 0.6, D / 2 - 0.3, 0.5, H, D / 2, 0)
end

B.chair = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local seatY = 0.45 * H
	k.legs4("legs", 0.1, 0.3, seatY)
	k.box("seat", -W / 2 + 0.05, seatY, -D / 2 + 0.05, W / 2 - 0.05, seatY + 0.3, D / 2 - 0.05)
	k.box("frame", -W / 2 + 0.1, seatY + 0.3, D / 2 - 0.35, -W / 2 + 0.4, H - 0.1, D / 2 - 0.05)
	k.box("frame", W / 2 - 0.4, seatY + 0.3, D / 2 - 0.35, W / 2 - 0.1, H - 0.1, D / 2 - 0.05)
	k.box("frame", -W / 2 + 0.1, H - 0.9, D / 2 - 0.35, W / 2 - 0.1, H, D / 2 - 0.05)
	k.box("frame", -W / 2 + 0.4, seatY + 0.9, D / 2 - 0.3, W / 2 - 0.4, seatY + 1.1, D / 2 - 0.1)
end

B.stool = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local r = m / 2 - 0.25
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3
		k.cyl("legs", math.cos(a) * r, math.sin(a) * r, 0, H - 0.3, 0.25)
	end
	k.cyl("legs", 0, 0, 0.35 * H, 0.35 * H + 0.12, m - 0.4)
	k.cyl("seat", 0, 0, H - 0.35, H, m)
end

B.bench = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("legs", -W / 2 + 0.2, 0, -D / 2 + 0.15, -W / 2 + 0.6, 0.75 * H, D / 2 - 0.15)
	k.box("legs", W / 2 - 0.6, 0, -D / 2 + 0.15, W / 2 - 0.2, 0.75 * H, D / 2 - 0.15)
	k.box("legs", -W / 2 + 0.6, 0.25 * H, -0.15, W / 2 - 0.6, 0.25 * H + 0.25, 0.15)
	k.box("seat", -W / 2, 0.75 * H, -D / 2, W / 2, 0.9 * H, D / 2)
end

B.bean_bag = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("bag", 0, 0, 0, H * 0.5, m)
	local b = math.min(m * 0.9, H)
	k.ball("bag", 0, H - b / 2, 0.1 * (D - b), b)
	k.box("patch", -0.4, 0.3 * H, -D / 2, 0.4, 0.3 * H + 0.5, -D / 2 + 0.1)
end

B.ottoman = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.legs4("legs", 0.15, 0.25, 0.3, true)
	k.box("base", -W / 2 + 0.05, 0.3, -D / 2 + 0.05, W / 2 - 0.05, H - 0.4, D / 2 - 0.05)
	k.box("top", -W / 2, H - 0.4, -D / 2, W / 2, H, D / 2)
	k.ball("top", 0, H - 0.1, 0, 0.2)
end

-- ------------------------------------------------------------------ beds

B.bed = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local fh = math.min(1.2, 0.35 * H)
	local mt = math.min(H, fh + 0.8)
	local lh = math.min(0.4, fh * 0.4)
	k.legs4("frame", 0.1, 0.4, lh)
	k.box("frame", -W / 2, lh, -D / 2, W / 2, fh, D / 2) -- rails
	k.box("mattress", -W / 2 + 0.15, fh, -D / 2 + 0.15, W / 2 - 0.15, mt - 0.1, D / 2 - 0.5)
	-- blanket over the front two thirds, draped over the foot
	local by = math.min(H, mt)
	k.box("blanket", -W / 2 + 0.1, by - 0.2, -D / 2 + 0.1, W / 2 - 0.1, by, D / 6)
	k.box("blanket", -W / 2 + 0.1, fh - 0.3, -D / 2 + 0.05, W / 2 - 0.1, by - 0.2, -D / 2 + 0.15)
	-- pillows at the head (+Z)
	local py = math.min(H, mt + 0.35)
	if W >= 5 then
		k.box("pillow", -W / 2 + 0.4, mt - 0.1, D / 2 - 1.6, -0.15, py, D / 2 - 0.6)
		k.box("pillow", 0.15, mt - 0.1, D / 2 - 1.6, W / 2 - 0.4, py, D / 2 - 0.6)
	else
		k.box("pillow", -W / 2 + 0.4, mt - 0.1, D / 2 - 1.6, W / 2 - 0.4, py, D / 2 - 0.6)
	end
	-- headboard (rounded top) or canopy
	if H >= 5 then
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				k.cyl("frame", sx * (W / 2 - 0.2), sz * (D / 2 - 0.2), 0, H - 0.2, 0.4)
				k.ball("frame", sx * (W / 2 - 0.2), H - 0.2, sz * (D / 2 - 0.2), 0.4)
			end
		end
		k.box("frame", -W / 2 + 0.4, H - 0.35, D / 2 - 0.35, W / 2 - 0.4, H - 0.05, D / 2 - 0.05)
		k.box("frame", -W / 2 + 0.4, H - 0.35, -D / 2 + 0.05, W / 2 - 0.4, H - 0.05, -D / 2 + 0.35)
		k.box("frame", -W / 2 + 0.05, H - 0.35, -D / 2 + 0.4, -W / 2 + 0.35, H - 0.05, D / 2 - 0.4)
		k.box("frame", W / 2 - 0.35, H - 0.35, -D / 2 + 0.4, W / 2 - 0.05, H - 0.05, D / 2 - 0.4)
		k.box("frame", -W / 2 + 0.4, fh, D / 2 - 0.4, W / 2 - 0.4, math.min(H - 0.5, mt + 1.5), D / 2 - 0.1)
	else
		local hb = math.max(mt, H - 0.25) -- headboard slab; a rounded cap brings it to H
		k.box("frame", -W / 2, 0, D / 2 - 0.5, W / 2, hb, D / 2)
		k.cylX("frame", -W / 2, W / 2, hb, D / 2 - 0.25, math.min(0.5, 2 * (H - hb)))
	end
end

-- ------------------------------------------------------------------ tables

B.desk = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = 0.25
	k.box("top", -W / 2, H - t, -D / 2, W / 2, H, D / 2)
	local pw = math.min(1.4, W * 0.35)
	k.box("body", W / 2 - pw, 0, -D / 2 + 0.15, W / 2 - 0.05, H - t, D / 2 - 0.05)
	local rows = 2
	local rh = (H - t - 0.2) / rows
	for i = 0, rows - 1 do
		local y = 0.1 + i * rh + rh / 2
		k.cbox("handles", W / 2 - pw / 2, y, -D / 2 + 0.075, 0.5, 0.15, 0.15)
	end
	k.box("legs", -W / 2 + 0.1, 0, -D / 2 + 0.15, -W / 2 + 0.45, H - t, -D / 2 + 0.5)
	k.box("legs", -W / 2 + 0.1, 0, D / 2 - 0.5, -W / 2 + 0.45, H - t, D / 2 - 0.15)
	k.box("legs", -W / 2 + 0.1, 0.3, -D / 2 + 0.5, -W / 2 + 0.35, 0.55, D / 2 - 0.5)
end

B.table = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local t = math.min(0.3, H * 0.2)
	k.box("top", -W / 2, H - t, -D / 2, W / 2, H, D / 2)
	k.legs4("legs", 0.25, 0.4, H - t)
	if H > 2 then
		k.box("legs", -W / 2 + 0.45, H - t - 0.35, -D / 2 + 0.45, W / 2 - 0.45, H - t, -D / 2 + 0.6)
		k.box("legs", -W / 2 + 0.45, H - t - 0.35, D / 2 - 0.6, W / 2 - 0.45, H - t, D / 2 - 0.45)
	end
end

B.table_round = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("top", 0, 0, H - 0.25, H, m)
	k.cyl("pedestal", 0, 0, 0.15, H - 0.25, math.max(0.3, m * 0.15))
	k.cyl("pedestal", 0, 0, 0, 0.15, m * 0.55)
end

-- ------------------------------------------------------------------ storage

B.bookshelf = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local n = math.max(2, math.floor(H / 1.6))
	local inner = H - 0.3
	k.box("frame", -W / 2, 0, -D / 2, -W / 2 + 0.2, H, D / 2)
	k.box("frame", W / 2 - 0.2, 0, -D / 2, W / 2, H, D / 2)
	k.box("frame", -W / 2, H - 0.15, -D / 2, W / 2, H, D / 2)
	k.box("frame", -W / 2 + 0.2, 0, D / 2 - 0.1, W / 2 - 0.2, H - 0.15, D / 2)
	for i = 0, n - 1 do
		local y0 = 0.15 + i * inner / n
		k.box("shelves", -W / 2 + 0.2, y0, -D / 2, W / 2 - 0.2, y0 + 0.15, D / 2 - 0.1)
		local top = y0 + 0.15
		local avail = math.min(inner / n - 0.25, 1.2)
		-- a row of books, deterministic heights, leaving a gap on the right
		local x = -W / 2 + 0.3
		local j = 0
		while x + 0.3 < W / 2 - 0.6 do
			local bh = avail * (0.7 + 0.1 * ((i + j) % 3))
			local bw = 0.25 + 0.05 * ((i * 3 + j) % 3)
			k.box("books", x, top, -D / 2 + 0.25, x + bw, top + bh, D / 2 - 0.2)
			x += bw + 0.03
			j += 1
		end
	end
end

local function drawerFront(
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
	k.box(slotBody, -W / 2, y0 - 0.05, -D / 2 + 0.25, W / 2, y1 + 0.05, D / 2)
	for i = 0, rows - 1 do
		local a = y0 + i * rh
		k.box(slotDrawer, -W / 2 + 0.1, a + 0.05, -D / 2 + 0.1, W / 2 - 0.1, a + rh - 0.05, -D / 2 + 0.25)
		if W >= 3 then
			k.cbox(slotHandle, -W / 4, a + rh / 2, -D / 2 + 0.05, 0.5, 0.15, 0.1)
			k.cbox(slotHandle, W / 4, a + rh / 2, -D / 2 + 0.05, 0.5, 0.15, 0.1)
		else
			k.cbox(slotHandle, 0, a + rh / 2, -D / 2 + 0.05, 0.4, 0.15, 0.1)
		end
	end
end

B.dresser = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.legs4("body", 0.1, 0.35, 0.3)
	local rows = math.max(2, math.floor((H - 0.6) / 1.0))
	drawerFront(k, "body", "drawers", "handles", rows, 0.35, H - 0.25)
	k.box("body", -W / 2, H - 0.2, -D / 2, W / 2, H, D / 2)
end

B.nightstand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.legs4("body", 0.1, 0.25, 0.35)
	drawerFront(k, "body", "drawer", "handle", 1, H * 0.5, H - 0.25)
	k.box("body", -W / 2, 0.35, -D / 2 + 0.25, W / 2, H * 0.5, D / 2)
	k.box("body", -W / 2, H - 0.2, -D / 2, W / 2, H, D / 2)
end

B.wardrobe = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("body", -W / 2 + 0.1, 0, -D / 2 + 0.2, W / 2 - 0.1, 0.35, D / 2 - 0.1)
	k.box("body", -W / 2, 0.35, -D / 2 + 0.2, W / 2, H - 0.4, D / 2)
	k.box("body", -W / 2, H - 0.4, -D / 2, W / 2, H, D / 2) -- crown
	k.box("doors", -W / 2 + 0.1, 0.45, -D / 2 + 0.1, -0.04, H - 0.5, -D / 2 + 0.2)
	k.box("doors", 0.04, 0.45, -D / 2 + 0.1, W / 2 - 0.1, H - 0.5, -D / 2 + 0.2)
	k.cbox("handles", -0.25, H * 0.5, -D / 2 + 0.05, 0.12, 0.8, 0.1)
	k.cbox("handles", 0.25, H * 0.5, -D / 2 + 0.05, 0.12, 0.8, 0.1)
end

B.chest = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("body", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, 0.62 * H, D / 2 - 0.05)
	local dz = math.min(D - 0.1, 0.36 * H)
	k.box("lid", -W / 2 + 0.05, 0.62 * H, -D / 2 + 0.05, W / 2 - 0.05, H - dz / 2, D / 2 - 0.05)
	k.cylX("lid", -W / 2 + 0.05, W / 2 - 0.05, H - dz / 2, 0, dz)
	for _, sx in { -1, 1 } do
		k.box("bands", sx * W / 3 - 0.1, 0, -D / 2, sx * W / 3 + 0.1, H - dz / 2, D / 2)
	end
	k.cbox("bands", 0, 0.62 * H, -D / 2 + 0.05, 0.4, 0.4, 0.1)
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
	end
end

return B
