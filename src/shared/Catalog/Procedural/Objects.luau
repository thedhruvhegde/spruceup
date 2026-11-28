--!strict
-- Kitchen & bath, props and structure pieces.
local Kit = require("./Kit")
local Playthings = require("./Playthings")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local DARK: Kit.Opts = { fixed = "#2A1F2E" }
local GLOWY: Kit.Opts = { emissive = true }

-- reuse a builder under another slot naming (wave-1 keys keep their slots)
local function remap(k: Kit, from: number, map: { [string]: string })
	for i = from, #k.parts do
		local p = k.parts[i]
		p.slot = map[p.slot] or p.slot
	end
end

-- ------------------------------------------------------------------ kitchen & bath

B.counter = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("base", -W / 2 + 0.1, 0, -D / 2 + 0.35, W / 2 - 0.1, 0.25, D / 2) -- toe kick
	k.box("base", -W / 2, 0.25, -D / 2 + 0.2, W / 2, H - 0.25, D / 2)
	k.rbox("top", -W / 2, H - 0.25, -D / 2, W / 2, H, D / 2, 0.12, "x")
	local doors = math.max(1, math.floor(W / 2))
	local dw = W / doors
	for i = 0, doors - 1 do
		local x0 = -W / 2 + i * dw
		k.rbox("base", x0 + 0.08, 0.35, -D / 2 + 0.1, x0 + dw - 0.08, H - 0.95, -D / 2 + 0.2, 0.12, "z")
		k.rbox("base", x0 + 0.08, H - 0.85, -D / 2 + 0.1, x0 + dw - 0.08, H - 0.35, -D / 2 + 0.2, 0.1, "z")
		k.cylX("handles", x0 + dw * 0.3, x0 + dw * 0.7, H - 0.6, -D / 2 + 0.06, 0.12)
		k.ball("handles", x0 + dw * 0.5, H - 1.3, -D / 2 + 0.1, 0.2)
		-- medium: raised door panels; high: hinge knuckles
		k.at(2, function()
			k.rbox("base", x0 + 0.25, 0.55, -D / 2 + 0.07, x0 + dw - 0.25, H - 1.15, -D / 2 + 0.1, 0.08, "z")
		end)
		k.at(3, function()
			for _, y in { 0.6, H - 1.2 } do
				k.cyl("handles", x0 + 0.14, -D / 2 + 0.1, y - 0.1, y + 0.1, 0.07)
			end
		end)
	end
	k.at(2, function()
		k.cylX("top", -W / 2 + 0.05, W / 2 - 0.05, H - 0.27, -D / 2 + 0.06, 0.08) -- worktop nosing
	end)
end

B.fridge = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local split = H * 0.66
	-- a retro fridge: rounded top, two doors, chunky chrome handles, little feet
	for _, sx in { -1, 1 } do
		k.bun("handle", sx * (W / 2 - 0.35), -D / 2 + 0.5, 0, 0.2, 0.3)
	end
	k.box("body", -W / 2 + 0.05, 0.15, -D / 2 + 0.2, W / 2 - 0.05, H - 0.6, D / 2)
	k.rbox("body", -W / 2 + 0.05, H - 1.0, -D / 2 + 0.2, W / 2 - 0.05, H, D / 2, 0.55, "x", nil, true)
	k.rbox("body", -W / 2, 0.2, -D / 2 + 0.05, W / 2, split - 0.04, -D / 2 + 0.22, 0.2, "z")
	k.rbox("body", -W / 2, split + 0.04, -D / 2 + 0.05, W / 2, H - 0.3, -D / 2 + 0.22, 0.2, "z")
	k.cyl("handle", W / 2 - 0.4, -D / 2 + 0.05, split - 1.6, split - 0.3, 0.16)
	k.cyl("handle", W / 2 - 0.4, -D / 2 + 0.05, split + 0.3, split + 1.0, 0.16)
	k.box("handle", -W / 2 + 0.3, split - 0.04, -D / 2 + 0.03, W / 2 - 0.3, split + 0.04, -D / 2 + 0.2)
end

B.stove = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("body", -W / 2, 0, -D / 2 + 0.15, W / 2, H - 0.2, D / 2)
	k.box("top", -W / 2, H - 0.2, -D / 2 + 0.15, W / 2, H - 0.08, D / 2)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cyl("top", sx * W / 4, sz * D / 5, H - 0.08, H, 0.7)
		end
	end
	k.box("top", -W / 2 + 0.3, 0.4, -D / 2 + 0.1, W / 2 - 0.3, H * 0.6, -D / 2 + 0.15) -- oven window
	k.box("knobs", -W / 2 + 0.3, H * 0.66, -D / 2 + 0.1, W / 2 - 0.3, H * 0.7, -D / 2 + 0.15) -- door bar
	for i = 0, 3 do
		local x = -W / 2 + 0.5 + i * (W - 1) / 3
		k.cylZ("knobs", -D / 2, -D / 2 + 0.15, x, H - 0.45, 0.25)
	end
end

B.sink = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stand", 0, 0, 0, H - 0.7, m * 0.35)
	k.cyl("stand", 0, 0, 0, 0.15, m * 0.55)
	k.box("basin", -W / 2 + 0.05, H - 0.75, -D / 2 + 0.05, W / 2 - 0.05, H - 0.35, D / 2 - 0.35)
	k.box(
		"basin",
		-W / 2 + 0.3,
		H - 0.35,
		-D / 2 + 0.05,
		W / 2 - 0.3,
		H - 0.3,
		D / 2 - 0.35,
		{ fixed = "#9FD8F0", mat = "glass", alpha = 0.3 }
	)
	k.cyl("faucet", 0, D / 2 - 0.2, H - 0.75, H, 0.2)
	k.box("faucet", -0.08, H - 0.15, -0.2, 0.08, H, D / 2 - 0.2)
	k.cyl("faucet", -0.4, D / 2 - 0.2, H - 0.35, H - 0.2, 0.2)
	k.cyl("faucet", 0.4, D / 2 - 0.2, H - 0.35, H - 0.2, 0.2)
end

B.bathtub = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local fh = 0.4
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.ball("feet", sx * (W / 2 - 0.5), 0.2, sz * (D / 2 - 0.4), 0.4)
		end
	end
	local r = math.min(0.8, D / 3)
	k.rbox("tub", -W / 2 + 0.1, fh - 0.05, -D / 2 + 0.1, W / 2 - 0.1, H - 0.3, D / 2 - 0.1, r, "y")
	k.rbox("tub", -W / 2, H - 0.32, -D / 2, W / 2, H - 0.04, D / 2, r + 0.1, "y")
	k.rbox(
		"water",
		-W / 2 + 0.3,
		H - 0.3,
		-D / 2 + 0.3,
		W / 2 - 0.3,
		H,
		D / 2 - 0.3,
		math.max(0.1, r - 0.2),
		"y"
	)
	k.ball("water", -W / 4, H - 0.15, 0, 0.3, { fixed = "#FFFFFF" })
	k.ball("water", W / 5, H - 0.15, 0.2, 0.3, { fixed = "#FFFFFF" })
end

-- ------------------------------------------------------------------ props

B.books = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- three chunky books: rounded spines, cream page blocks, slightly offset
	local h = H / 3
	local PAGES: Kit.Opts = { fixed = "#F4ECD8" }
	local slots = { "cover_a", "cover_b", "cover_c" }
	local specs: { { number } } = {
		{ -W / 2, W / 2 - 0.1, -D / 2, D / 2 },
		{ -W / 2 + 0.15, W / 2, -D / 2 + 0.05, D / 2 - 0.1 },
		{ -W / 2 + 0.05, W / 2 - 0.2, -D / 2 + 0.1, D / 2 - 0.05 },
	}
	for i, sp in specs do
		local y0 = (i - 1) * h
		local slot = slots[i]
		local x0, x1, z0, z1 = sp[1], sp[2], sp[3], sp[4]
		k.box(slot, x0 + 0.08, y0, z0, x1, y0 + 0.06, z1)
		k.box(slot, x0 + 0.08, y0 + h - 0.06, z0, x1, y0 + h, z1)
		k.rbox(slot, x0, y0, z0, x0 + 0.2, y0 + h, z1, math.min(0.1, h / 2), "z")
		k.box(slot, x0 + 0.1, y0 + 0.06, z0 + 0.05, x1 - 0.06, y0 + h - 0.06, z1 - 0.05, PAGES)
		k.box(
			slot,
			x0 + 0.02,
			y0 + h * 0.3,
			z0 - 0,
			x0 + 0.06,
			y0 + h * 0.7,
			z0 + 0.02,
			{ fixed = "#E8C25A" }
		)
	end
	-- high: raised bands across every spine
	k.at(3, function()
		for i, sp in specs do
			local y0 = (i - 1) * h
			for _, f in { 0.25, 0.75 } do
				k.box(
					slots[i],
					sp[1] - 0.01,
					y0 + h * f - 0.02,
					sp[3] + 0.02,
					sp[1] + 0.03,
					y0 + h * f + 0.02,
					sp[4] - 0.02
				)
			end
		end
	end)
end

B.globe = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stand", 0, 0, 0, 0.12, m * 0.7)
	k.cyl("stand", 0, 0, 0.12, 0.35, 0.15)
	local b = math.min(m * 0.85, H - 0.4)
	k.ball("sphere", 0, 0.35 + b / 2, 0, b)
	k.box("stand", -0.04, 0.3, b / 2 + 0.02, 0.04, 0.4 + b, b / 2 + 0.1)
	k.box(
		"sphere",
		-b * 0.25,
		0.35 + b * 0.55,
		-b / 2,
		b * 0.1,
		0.35 + b * 0.8,
		-b / 2 + 0.06,
		{ fixed = "#6E9B4A" }
	)
end

B.crystal = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("rock", 0, 0, 0, 0.25, m * 0.9)
	local spots = {
		{ 0, 0, 1.0, 0.3 },
		{ -0.25, 0.12, 0.6, 0.22 },
		{ 0.25, -0.1, 0.7, 0.22 },
		{ 0.05, 0.28, 0.45, 0.18 },
	}
	for _, s in spots do
		local top = 0.25 + (H - 0.25) * s[3]
		local w = s[4] * m
		local x, z = s[1] * m, s[2] * m
		k.box("crystals", x - w / 2, 0.2, z - w / 2, x + w / 2, top - w, z + w / 2, GLOWY)
		k.wedge("crystals", x - w / 2, top - w, z - w / 2, x + w / 2, top, z, 0, GLOWY)
		k.wedge("crystals", x - w / 2, top - w, z, x + w / 2, top, z + w / 2, 2, GLOWY)
	end
end

B.bones = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local s = math.min(W * 0.55, D, H)
	k.ball("bone", -W / 2 + s / 2, H - s / 2 - 0.05, 0, s * 0.85)
	k.box("bone", -W / 2 + s * 0.2, 0, -s * 0.3, -W / 2 + s * 0.8, H - s * 0.6, s * 0.3)
	k.cbox("bone", -W / 2 + s * 0.35, H - s * 0.5, -s * 0.42, s * 0.18, s * 0.18, 0.06, DARK)
	k.cbox("bone", -W / 2 + s * 0.65, H - s * 0.5, -s * 0.42, s * 0.18, s * 0.18, 0.06, DARK)
	-- crossed bones (axis-aligned pair) with knobbly ends
	local x0 = -W / 2 + s + 0.05
	k.cylX("bone", x0 + 0.1, W / 2 - 0.1, 0.12, -0.15, 0.16)
	k.cylZ("bone", -D / 2 + 0.1, D / 2 - 0.1, (x0 + W / 2) / 2, 0.3, 0.16)
	for _, x in { x0 + 0.1, W / 2 - 0.1 } do
		k.ball("bone", x, 0.12, -0.15, 0.24)
	end
end

B.pumpkin = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local b = math.min(m, H - 0.3)
	if W >= 2 then
		local s = math.min(W / 2, D, H - 0.3)
		k.ball("pumpkin", -W / 2 + s / 2, s / 2, 0, s)
		k.ball("pumpkin", W / 2 - s * 0.4, s * 0.4, -D / 2 + s * 0.4, s * 0.8)
		k.cyl("stem", -W / 2 + s / 2, 0, s - 0.05, s + 0.2, 0.15)
		return
	end
	k.ball("pumpkin", 0, b / 2, 0, b)
	k.ball("pumpkin", -b * 0.18, b / 2, 0, b * 0.75)
	k.ball("pumpkin", b * 0.18, b / 2, 0, b * 0.75)
	k.cyl("stem", 0, 0, b - 0.05, H, 0.18)
end

B.gift = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local bh = H - 0.3
	k.box("box", -W / 2 + 0.05, 0, -D / 2 + 0.05, W / 2 - 0.05, bh, D / 2 - 0.05)
	k.box("ribbon", -0.08, 0, -D / 2, 0.08, bh + 0.02, D / 2)
	k.box("ribbon", -W / 2, 0, -0.08, W / 2, bh + 0.02, 0.08)
	k.ball("ribbon", -0.15, bh + 0.15, 0, 0.3)
	k.ball("ribbon", 0.15, bh + 0.15, 0, 0.3)
end

B.snowman = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local d1 = math.min(W, D, (H - 0.6) / 2.0)
	local d2, d3 = d1 * 0.72, d1 * 0.52
	local y1 = d1 / 2
	local y2 = d1 * 0.9 + d2 / 2
	local y3 = d1 * 0.9 + d2 * 0.9 + d3 / 2
	k.ball("snow", 0, y1, 0, d1)
	k.ball("snow", 0, y2, 0, d2)
	k.ball("snow", 0, y3, 0, d3)
	local top = y3 + d3 / 2
	k.cyl("scarf", 0, 0, y3 - d3 / 2 - 0.05, y3 - d3 / 2 + 0.2, d2 * 0.75)
	k.box("scarf", d2 * 0.1, y2 - 0.2, -d2 * 0.42, d2 * 0.3, y3 - d3 / 2, -d2 * 0.3)
	k.cyl("hat", 0, 0, top - 0.15, top - 0.05, d3 * 1.1)
	k.cyl("hat", 0, 0, top - 0.05, math.min(H, top + 0.5), d3 * 0.7)
	k.cylZ("snow", -d3 / 2 - 0.2, -d3 / 2 + 0.1, 0, y3, 0.12, { fixed = "#F28C2B" }) -- carrot
	k.ball("hat", -d3 * 0.18, y3 + d3 * 0.12, -d3 * 0.44, 0.1)
	k.ball("hat", d3 * 0.18, y3 + d3 * 0.12, -d3 * 0.44, 0.1)
end

B.cauldron = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.cyl("legs", math.cos(a) * m * 0.3, math.sin(a) * m * 0.3, 0, 0.4, 0.2)
	end
	k.cyl("pot", 0, 0, 0.3, H - 0.4, m * 0.92)
	k.ball("pot", 0, 0.55, 0, math.min(m * 0.8, 0.9))
	k.cyl("pot", 0, 0, H - 0.5, H - 0.3, m)
	k.cyl("brew", 0, 0, H - 0.45, H - 0.3, m * 0.8, GLOWY)
	k.ball("brew", -m * 0.15, H - 0.2, 0.1, 0.25, GLOWY)
	k.ball("brew", m * 0.2, H - 0.15, -0.15, 0.3, GLOWY)
end

B.aquarium = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("frame", -W / 2, 0, -D / 2, W / 2, 0.3, D / 2)
	k.box("frame", -W / 2, H - 0.2, -D / 2, W / 2, H, D / 2)
	k.box(
		"water",
		-W / 2 + 0.05,
		0.3,
		-D / 2 + 0.05,
		W / 2 - 0.05,
		H - 0.2,
		D / 2 - 0.05,
		{ mat = "glass", alpha = 0.45 }
	)
	k.box("sand", -W / 2 + 0.1, 0.3, -D / 2 + 0.1, W / 2 - 0.1, 0.55, D / 2 - 0.1)
	k.box("fish", -0.6, H * 0.55, -0.15, -0.2, H * 0.55 + 0.25, 0.1)
	k.wedge("fish", -0.2, H * 0.55, -0.15, 0.0, H * 0.55 + 0.25, 0.1, 1)
	k.box("fish", 0.3, H * 0.4, 0.0, 0.6, H * 0.4 + 0.2, 0.2)
	k.cyl("sand", W / 2 - 0.5, 0, 0.55, H * 0.6, 0.15, { fixed = "#5E9B4A" })
end

B.cake_stand = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("stand", 0, 0, 0, 0.1, m * 0.6)
	k.cyl("stand", 0, 0, 0.1, 0.35, 0.15)
	k.cyl("stand", 0, 0, 0.35, 0.42, m)
	local tiers = 2
	local th = (H - 0.42 - 0.2) / tiers
	for i = 0, tiers - 1 do
		local y0 = 0.42 + i * th
		local dd = m * (0.85 - i * 0.25)
		k.cyl("cake", 0, 0, y0, y0 + th - 0.06, dd)
		k.cyl("frosting", 0, 0, y0 + th - 0.06, y0 + th, dd + 0.02)
	end
	k.ball("frosting", 0, H - 0.1, 0, 0.2, { fixed = "#D7263D" })
end

B.surfboard = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local r = W / 2
	k.box("board", -W / 2, 0.2, -D / 2 + 0.1, W / 2, H - r, D / 2 - 0.1)
	k.cylZ("board", -D / 2 + 0.1, D / 2 - 0.1, 0, H - r, W)
	k.cylZ("board", -D / 2 + 0.1, D / 2 - 0.1, 0, 0.5, math.min(W, 1.0))
	k.box("stripe", -0.15, 0.5, -D / 2, 0.15, H - 0.4, -D / 2 + 0.1)
end

B.guitar = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local b1 = math.min(W, H * 0.35)
	local b2 = b1 * 0.75
	k.cylZ("body", -D / 2 + 0.05, D / 2, 0, b1 / 2, b1)
	k.cylZ("body", -D / 2 + 0.05, D / 2, 0, b1 * 0.9 + b2 / 2 - 0.1, b2)
	k.cylZ("neck", -D / 2, -D / 2 + 0.05, 0, b1 * 0.55, b1 * 0.3, DARK)
	k.box("neck", -0.12, b1 + b2 * 0.6, -D / 2 + 0.1, 0.12, H - 0.5, D / 2 - 0.1)
	k.box("neck", -0.2, H - 0.5, -D / 2 + 0.1, 0.2, H, D / 2 - 0.1)
end

B.trophy = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("base", -m * 0.4, 0, -m * 0.4, m * 0.4, 0.3, m * 0.4, 0.08, "y")
	k.cyl("cup", 0, 0, 0.3, 0.4, m * 0.45)
	k.cyl("cup", 0, 0, 0.4, 0.75, 0.15)
	k.ball("cup", 0, 0.6, 0, 0.26)
	local cd = m * 0.58
	k.cyl("cup", 0, 0, 0.75, 0.9, cd * 0.5)
	k.cyl("cup", 0, 0, 0.9, H - 0.08, cd)
	k.cyl("cup", 0, 0, H - 0.08, H, cd + 0.06)
	local hy = 0.9 + (H - 0.9) * 0.55
	k.arcZ("cup", -cd / 2, hy, (H - 0.9) * 0.22, math.pi * 0.5, math.pi * 1.5, 7, 0.1, -0.05, 0.05)
	k.arcZ("cup", cd / 2, hy, (H - 0.9) * 0.22, -math.pi * 0.5, math.pi * 0.5, 7, 0.1, -0.05, 0.05)
end

B.easel = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("frame", -W / 2 + 0.1, 0, -D / 2 + 0.3, -W / 2 + 0.3, H - 0.3, -D / 2 + 0.5)
	k.box("frame", W / 2 - 0.3, 0, -D / 2 + 0.3, W / 2 - 0.1, H - 0.3, -D / 2 + 0.5)
	k.box("frame", -0.1, 0, D / 2 - 0.3, 0.1, H - 0.8, D / 2 - 0.1)
	k.box("frame", -W / 2 + 0.1, H * 0.35, -D / 2 + 0.2, W / 2 - 0.1, H * 0.35 + 0.15, -D / 2 + 0.6) -- ledge
	k.box("frame", -0.1, H - 0.3, -D / 2 + 0.3, 0.1, H, -D / 2 + 0.5)
	k.box("canvas", -W / 2 + 0.2, H * 0.35 + 0.15, -D / 2 + 0.15, W / 2 - 0.2, H - 0.4, -D / 2 + 0.3)
	k.box("paint", -W / 2 + 0.4, H * 0.45, -D / 2 + 0.1, 0, H * 0.6, -D / 2 + 0.15)
	k.cylZ("paint", -D / 2 + 0.05, -D / 2 + 0.15, W * 0.15, H * 0.7, 0.5)
end

B.toy_blocks = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local s = math.min(W / 2.2, D / 2, H / 2)
	k.box("block_a", -W / 2 + 0.05, 0, -D / 2 + 0.1, -W / 2 + 0.05 + s, s, -D / 2 + 0.1 + s)
	k.box("block_b", W / 2 - 0.05 - s, 0, -0.1, W / 2 - 0.05, s, -0.1 + s)
	k.box("block_c", -s * 0.6, s, -s * 0.5, s * 0.4, 2 * s, s * 0.5)
	k.cyl("block_b", -W / 2 + 0.3, D / 2 - 0.3, 0, s * 0.8, s * 0.6)
end

B.record_player = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("base", -W / 2, 0, -D / 2, W / 2, H * 0.6, D / 2)
	k.cyl("record", -0.15, 0.05, H * 0.6, H * 0.7, math.min(W, D) * 0.75)
	k.cyl("arm", W / 2 - 0.25, D / 2 - 0.25, H * 0.6, H, 0.2)
	k.box("arm", W / 2 - 0.3, H * 0.85, -0.2, W / 2 - 0.2, H * 0.92, D / 2 - 0.25)
	k.cyl("record", -0.15, 0.05, H * 0.7, H * 0.75, 0.2, { fixed = "#E8C25A" })
end

B.arcade = function(k: Kit)
	local n = #k.parts + 1
	Playthings.arcade_cabinet(k)
	remap(k, n, { trim = "cabinet" })
end

B.computer = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	-- a chunky monitor on a neck, a rounded keyboard and a mouse
	local mz0, mz1 = 0.05, math.min(0.45, D / 2 - 0.05)
	k.rbox("monitor", -W / 2 + 0.05, 0.45, mz0, W / 2 - 0.05, H, mz1, 0.18, "z")
	k.rbox("screen", -W / 2 + 0.2, 0.6, mz0 - 0.05, W / 2 - 0.2, H - 0.15, mz0, 0.12, "z", GLOWY)
	k.cyl("monitor", 0, (mz0 + mz1) / 2 + 0.05, 0.08, 0.5, 0.22)
	k.rbox("monitor", -0.45, 0, mz0 - 0.1, 0.45, 0.1, mz1 + 0.05, 0.2, "y")
	k.rbox("keyboard", -W / 2 + 0.25, 0, -D / 2 + 0.05, W / 2 - 0.55, 0.14, -D / 2 + 0.55, 0.08, "y")
	for r = 0, 2 do
		k.box(
			"keyboard",
			-W / 2 + 0.35,
			0.14,
			-D / 2 + 0.12 + r * 0.13,
			W / 2 - 0.65,
			0.17,
			-D / 2 + 0.2 + r * 0.13,
			{ fixed = "#E8E4DE" }
		)
	end
	k.rbox("keyboard", W / 2 - 0.42, 0, -D / 2 + 0.15, W / 2 - 0.12, 0.14, -D / 2 + 0.5, 0.13, "y")
end

B.console = function(k: Kit)
	local n = #k.parts + 1
	Playthings.control_console(k)
	-- wave-1 slots: the dark panel becomes body trim, the screens become the glowing panel
	remap(k, n, { panel = "body", screens = "panel" })
end

B.telescope = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local hub = H * 0.6
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + math.pi / 2
		k.cyl("tripod", math.cos(a) * m * 0.35, math.sin(a) * m * 0.35, 0, hub, 0.15)
	end
	k.cyl("tripod", 0, 0, hub - 0.2, hub + 0.1, m * 0.8)
	k.cyl("tube", 0, 0, hub + 0.1, H - 0.3, 0.2)
	k.cylX("tube", -W / 2 + 0.1, W / 2 - 0.1, H - 0.3, 0, 0.55)
	k.cylX("trim", -W / 2, -W / 2 + 0.25, H - 0.3, 0, 0.6)
	k.cylX("trim", W / 2 - 0.4, W / 2 - 0.15, H - 0.3, 0, 0.6)
end

B.plush = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local bd = math.min(m * 0.85, H * 0.55)
	local hd = math.min(m * 0.65, H - bd * 0.85 - 0.12)
	k.ball("body", 0, bd / 2, 0.05, bd)
	k.ball("body", 0, bd * 0.85 + hd / 2, 0, hd)
	k.ball("body", -hd * 0.4, bd * 0.85 + hd * 0.9, 0, hd * 0.35)
	k.ball("body", hd * 0.4, bd * 0.85 + hd * 0.9, 0, hd * 0.35)
	k.ball("body", -bd * 0.45, bd * 0.55, -0.05, bd * 0.3)
	k.ball("body", bd * 0.45, bd * 0.55, -0.05, bd * 0.3)
	k.ball("belly", 0, bd * 0.45, -bd * 0.25, bd * 0.45)
	k.ball("eyes", -hd * 0.2, bd * 0.85 + hd * 0.58, -hd * 0.42, 0.1)
	k.ball("eyes", hd * 0.2, bd * 0.85 + hd * 0.58, -hd * 0.42, 0.1)
end

B.ball = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D, H)
	k.ball("ball", 0, m / 2, 0, m * 0.96)
	k.cylX("stripe", -0.08, 0.08, m / 2, 0, m)
	k.cylZ("stripe", -0.08, 0.08, 0, m / 2, m)
end

B.dumbbell = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cylX("bar", -W / 2 + 0.2, W / 2 - 0.2, H / 2, 0, 0.15)
	k.cylX("plates", -W / 2, -W / 2 + 0.3, H / 2, 0, math.min(D, H))
	k.cylX("plates", W / 2 - 0.3, W / 2, H / 2, 0, math.min(D, H))
end

B.tombstone = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local w = W * 0.75
	k.box("stone", -W / 2, 0, -D / 2, W / 2, 0.3, D / 2)
	k.box("stone", -w / 2, 0.3, -D / 4, w / 2, H - w / 2, D / 4)
	k.cylZ("stone", -D / 4, D / 4, 0, H - w / 2, w)
	k.box("stone", -0.08, H * 0.4, -D / 4 - 0.05, 0.08, H * 0.75, -D / 4, DARK)
	k.box("stone", -0.25, H * 0.6, -D / 4 - 0.05, 0.25, H * 0.66, -D / 4, DARK)
	k.box("moss", -W / 2, 0.3, -D / 2 + 0.05, -W / 2 + 0.6, 0.45, -D / 2 + 0.5)
	k.box("moss", w / 2 - 0.35, 0.3, -D / 4 - 0.05, w / 2, 0.8, D / 4)
end

B.clock_tall = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("case", -W / 2, 0, -D / 2, W / 2, 1.2, D / 2)
	k.box("case", -W / 2 + 0.25, 1.2, -D / 2 + 0.2, W / 2 - 0.25, H - 2.0, D / 2)
	k.box("case", -W / 2, H - 2.0, -D / 2, W / 2, H - 0.3, D / 2)
	k.wedge("case", -W / 2, H - 0.3, -D / 2, W / 2, H, D / 2, 0)
	k.cylZ("face", -D / 2 - 0.0, -D / 2 + 0.1, 0, H - 1.15, math.min(W - 0.3, 1.5))
	k.box("pendulum", -0.05, 2.0, -D / 2 + 0.1, 0.05, H - 2.2, -D / 2 + 0.2)
	k.cylZ("pendulum", -D / 2 + 0.1, -D / 2 + 0.2, 0, 2.1, 0.5)
	k.box("pendulum", -0.04, H - 1.5, -D / 2 - 0.0, 0.04, H - 1.15, -D / 2 + 0.05, DARK)
end

-- ------------------------------------------------------------------ structure

B.column = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.box("base", -W / 2, 0, -D / 2, W / 2, 0.5, D / 2)
	k.cyl("shaft", 0, 0, 0.5, H - 0.5, m * 0.75)
	k.cyl("base", 0, 0, 0.5, 0.7, m * 0.9)
	k.cyl("capital", 0, 0, H - 0.7, H - 0.5, m * 0.9)
	k.box("capital", -W / 2, H - 0.5, -D / 2, W / 2, H, D / 2)
end

B.partition = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local panels = 3
	local pw = W / panels
	for i = 0, panels - 1 do
		local x0 = -W / 2 + i * pw
		local zoff = if i % 2 == 0 then -D / 2 else -D / 2 + 0.1
		k.box("frame", x0, 0, zoff, x0 + 0.12, H, zoff + 0.4)
		k.box("frame", x0 + pw - 0.12, 0, zoff, x0 + pw, H, zoff + 0.4)
		k.box("frame", x0 + 0.12, H - 0.15, zoff, x0 + pw - 0.12, H, zoff + 0.4)
		k.box("frame", x0 + 0.12, 0.3, zoff, x0 + pw - 0.12, 0.45, zoff + 0.4)
		k.box("panel", x0 + 0.12, 0.45, zoff + 0.15, x0 + pw - 0.12, H - 0.15, zoff + 0.25)
		for j = 1, 3 do
			local y = 0.45 + j * (H - 0.6) / 4
			k.box("frame", x0 + 0.12, y - 0.04, zoff + 0.1, x0 + pw - 0.12, y + 0.04, zoff + 0.3)
		end
	end
end

B.platform = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("deck", -W / 2 + 0.15, 0, -D / 2 + 0.15, W / 2 - 0.15, H, D / 2 - 0.15)
	k.box("edge", -W / 2, 0, -D / 2, W / 2, H - 0.05, -D / 2 + 0.15)
	k.box("edge", -W / 2, 0, D / 2 - 0.15, W / 2, H - 0.05, D / 2)
	k.box("edge", -W / 2, 0, -D / 2 + 0.15, -W / 2 + 0.15, H - 0.05, D / 2 - 0.15)
	k.box("edge", W / 2 - 0.15, 0, -D / 2 + 0.15, W / 2, H - 0.05, D / 2 - 0.15)
end

B.arch = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local pw = math.min(1.0, W * 0.18)
	local r = W / 2 - pw / 2
	local cy = H - pw / 2 - r
	for _, sx in { -1, 1 } do
		local x0 = if sx < 0 then -W / 2 else W / 2 - pw
		k.box("pillars", x0 - 0, 0, -D / 2, x0 + pw, 0.4, D / 2)
		k.box("pillars", x0 + 0.05, 0.4, -D / 2 + 0.1, x0 + pw - 0.05, cy, D / 2 - 0.1)
	end
	k.arcZ("pillars", 0, cy, r, 0, math.pi, 22, pw, -D / 2 + 0.1, D / 2 - 0.1)
	k.rbox("keystone", -0.4, H - pw - 0.25, -D / 2, 0.4, H, D / 2, 0.15, "z")
end

B.railing = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local n = math.max(2, math.floor(W / 1.0) + 1)
	for i = 0, n - 1 do
		local x = -W / 2 + 0.1 + i * (W - 0.2) / (n - 1)
		k.cbox("posts", x, (H - 0.2) / 2, 0, 0.2, H - 0.2, 0.2)
	end
	k.box("rail", -W / 2, H - 0.2, -D / 2, W / 2, H, D / 2)
	k.box("rail", -W / 2, H * 0.4, -0.08, W / 2, H * 0.4 + 0.15, 0.08)
end

B.pipe_column = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local dd = math.min(0.5, D * 0.5)
	for _, x in { -W / 4, W / 4 } do
		k.cyl("pipes", x, 0, 0, H, dd)
		for j = 0, 2 do
			local y = 0.5 + j * (H - 1) / 2
			k.cyl("joints", x, 0, y - 0.15, y + 0.15, math.min(D, dd + 0.25, W / 2))
		end
	end
	k.box("pipes", -W / 4, H * 0.45 - dd / 2, -dd / 2, W / 4, H * 0.45 + dd / 2, dd / 2)
	k.cylZ("valve", -D / 2, -D / 2 + 0.12, 0, H * 0.45, math.min(W * 0.5, 0.8))
	k.cylZ("valve", -D / 2 + 0.12, -dd / 2, 0, H * 0.45, 0.15)
end

B.beam = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("beam", -W / 2, H * 0.2, -D / 2 + 0.05, W / 2, H, D / 2 - 0.05)
	for _, sx in { -1, 1 } do
		k.box("brackets", sx * (W / 2 - 0.4) - 0.2, 0, -D / 2, sx * (W / 2 - 0.4) + 0.2, H, D / 2)
	end
end

-- Generic fallback for unknown builder keys: a rounded box in the first slot.
B.box = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("main", -W / 2, 0, -D / 2, W / 2, H, D / 2)
end

return B
