--!strict
-- Light fixtures. Parts flagged `emissive` turn Neon while the light is on;
-- k.light() records where Decor.Render should parent the Light instance.
local Kit = require("./Kit")

type Kit = Kit.Kit

local B: { [string]: Kit.Builder } = {}

local GLOW: Kit.Opts = { emissive = true, mat = "glass" }
local FLAME: Kit.Opts = { emissive = true, fixed = "#FFB25A", mat = "neon" }

B.floor_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.18, m * 0.8)
	k.cyl("base", 0, 0, 0.18, 0.32, m * 0.55)
	k.cyl("pole", 0, 0, 0.32, H - 1.3, 0.2)
	k.ball("pole", 0, H * 0.45, 0, 0.32)
	k.ball("bulb", 0, H - 1.5, 0, 0.5, GLOW)
	-- tapered drum shade, stacked so it reads soft
	k.cyl("shade", 0, 0, H - 1.6, H - 1.0, m)
	k.cyl("shade", 0, 0, H - 1.0, H - 0.45, m * 0.88)
	k.cyl("shade", 0, 0, H - 0.45, H - 0.12, m * 0.76)
	k.cyl("pole", 0, 0, H - 0.12, H, 0.25)
	-- medium: a pull-chain switch under the shade; high: finial, cord to the wall, inline switch
	k.at(2, function()
		k.cyl("pole", m * 0.22, 0, H - 2.1, H - 1.6, 0.04)
		k.ball("pole", m * 0.22, H - 2.15, 0, 0.12)
	end)
	k.at(3, function()
		k.ball("pole", 0, H - 0.05, 0, 0.1)
		k.cylZ("pole", 0, D / 2 - 0.05, 0, 0.04, 0.06)
		k.cbox("base", 0, 0.06, D / 4, 0.16, 0.1, 0.24)
		k.cyl("base", 0, 0, 0.18, 0.22, m * 0.82)
	end)
	k.light(0, H - 1.5, 0)
end

B.table_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	local b = math.min(m * 0.75, H * 0.4)
	k.cyl("base", 0, 0, 0, 0.12, m * 0.7)
	k.ball("base", 0, 0.1 + b / 2, 0, b)
	k.cyl("base", 0, 0, 0.1 + b * 0.9, H * 0.6, 0.12)
	k.ball("bulb", 0, H * 0.58, 0, 0.3, GLOW)
	k.cyl("shade", 0, 0, H * 0.52, H * 0.78, m)
	k.cyl("shade", 0, 0, H * 0.78, H - 0.05, m * 0.82)
	k.cyl("base", 0, 0, H - 0.05, H, m * 0.2)
	-- medium: a turn switch on the neck; high: a cord to the back and a base ring
	k.at(2, function()
		k.cylX("base", 0, m * 0.22, H * 0.5, 0, 0.06)
		k.ball("base", m * 0.24, H * 0.5, 0, 0.1)
	end)
	k.at(3, function()
		k.cylZ("base", 0, D / 2 - 0.02, 0, 0.03, 0.05)
		k.cyl("base", 0, 0, 0.1, 0.14, m * 0.76)
	end)
	k.light(0, H * 0.6, 0)
end

B.ceiling_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("canopy", 0, 0, H - 0.15, H, 0.8)
	k.cyl("canopy", 0, 0, H - 0.25, H - 0.15, 0.45)
	k.cyl("cord", 0, 0, 1.2, H - 0.25, 0.1)
	-- dome: stacked rings closing to a cap
	k.cyl("shade", 0, 0, 0.45, 0.7, m * 0.92)
	k.cyl("shade", 0, 0, 0.7, 0.95, m * 0.78)
	k.cyl("shade", 0, 0, 0.95, 1.12, m * 0.56)
	k.cyl("shade", 0, 0, 1.12, 1.25, m * 0.3)
	k.ball("bulb", 0, 0.35, 0, 0.5, GLOW)
	k.light(0, 0.35, 0)
end

B.chandelier = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("frame", 0, 0, H - 0.12, H, 0.6)
	k.cyl("frame", 0, 0, 1.0, H - 0.12, 0.16)
	k.ball("frame", 0, 1.0, 0, 0.45)
	k.cyl("frame", 0, 0, 0.55, 0.8, m * 0.82)
	k.cyl("frame", 0, 0, 0.8, 0.9, m * 0.6)
	k.ball("frame", 0, 0.45, 0, 0.55)
	k.ball("frame", 0, 0.12, 0, 0.24)
	local r = m * 0.34
	for i = 0, 5 do
		local a = i * math.pi / 3
		local x, z = math.cos(a) * r, math.sin(a) * r
		k.cyl("frame", x, z, 0.9, 0.98, 0.34)
		k.cyl("candles", x, z, 0.98, 1.42, 0.18)
		k.ball("flames", x, 1.55, z, 0.24, FLAME)
	end
	k.light(0, 1.2, 0)
end

B.paper_lantern = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local b = math.min(W, D, H - 0.4)
	k.ball("shade", 0, b / 2, 0, b, { emissive = true })
	k.cyl("ribs", 0, 0, b - 0.15, b + 0.05, b * 0.45)
	k.cyl("ribs", 0, 0, 0, 0.15, b * 0.45)
	k.cyl("cord", 0, 0, b + 0.05, H, 0.1)
	k.light(0, b / 2, 0)
end

B.sconce = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.rbox("plate", -W * 0.25, 0.05, D / 2 - 0.15, W * 0.25, H * 0.55, D / 2, 0.2, "z")
	k.box("arm", -0.08, 0.3, -0.05, 0.08, 0.44, D / 2 - 0.15)
	k.cyl("arm", 0, -0.05, 0.3, 0.45, 0.3)
	k.ball("bulb", 0, 0.55, -0.05, 0.3, GLOW)
	k.cyl("shade", 0, -0.05, H * 0.45, H * 0.75, m * 0.62)
	k.cyl("shade", 0, -0.05, H * 0.75, H, m * 0.8)
	k.light(0, 0.55, -0.05)
end

B.light_strip = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.box("housing", -W / 2, 0, -D / 2 + 0.15, W / 2, H, D / 2)
	k.box(
		"glow",
		-W / 2 + 0.1,
		H * 0.2,
		-D / 2,
		W / 2 - 0.1,
		H * 0.8,
		-D / 2 + 0.15,
		{ emissive = true, mat = "neon" }
	)
	k.light(0, H / 2, -D / 2)
end

B.neon_sign = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local z0, z1 = -D / 2, -D / 2 + 0.2
	local o: Kit.Opts = { emissive = true, mat = "neon" }
	k.box("backing", -W / 2, 0, D / 2 - 0.15, W / 2, H, D / 2)
	local t = 0.15
	-- rounded border
	k.box("tube", -W / 2 + 0.2, H - 0.2 - t, z0, W / 2 - 0.2, H - 0.2, z1, o)
	k.box("tube", -W / 2 + 0.2, 0.2, z0, W / 2 - 0.2, 0.2 + t, z1, o)
	k.box("tube", -W / 2 + 0.1, 0.3, z0, -W / 2 + 0.1 + t, H - 0.3, z1, o)
	k.box("tube", W / 2 - 0.1 - t, 0.3, z0, W / 2 - 0.1, H - 0.3, z1, o)
	-- stepped zig-zag bolt
	local steps = 4
	local sw = (W - 1.2) / steps
	for i = 0, steps - 1 do
		local x = -W / 2 + 0.6 + i * sw
		local yA = if i % 2 == 0 then H * 0.35 else H * 0.55
		k.box("tube", x, yA, z0, x + sw, yA + t, z1, o)
		k.box("tube", x + sw - t, H * 0.35, z0, x + sw, H * 0.55 + t, z1, o)
	end
	k.light(0, H / 2, -D / 2)
end

B.string_lights = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local n = math.max(4, math.floor(W / 0.8))
	local step = (W - 0.4) / (n - 1)
	local prevX: number?, prevY: number? = nil, nil
	for i = 0, n - 1 do
		local t = i / (n - 1)
		local x = -W / 2 + 0.2 + i * step
		local y = H - 0.2 - (H - 0.55) * math.sin(math.pi * t)
		k.ball("bulbs", x, y - 0.15, 0, 0.3, { emissive = true })
		if prevX and prevY then
			k.box("wire", prevX, math.min(prevY, y) - 0.03, -0.03, x, math.max(prevY, y) + 0.03, 0.03)
		end
		prevX, prevY = x, y
	end
	k.box("wire", -W / 2, H - 0.25, D / 2 - 0.1, -W / 2 + 0.2, H, D / 2)
	k.box("wire", W / 2 - 0.2, H - 0.25, D / 2 - 0.1, W / 2, H, D / 2)
	k.light(0, H * 0.4, 0)
end

B.candle_cluster = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("holder", 0, 0, 0, 0.12, m * 0.95)
	local spots = { { -0.18, 0.1, 1.0 }, { 0.2, 0.12, 0.75 }, { 0.0, -0.2, 0.55 } }
	for _, s in spots do
		local top = 0.12 + (H - 0.4) * s[3]
		k.cyl("wax", s[1] * m, s[2] * m, 0.12, top, m * 0.28)
		k.ball("wax", s[1] * m, top + 0.12, s[2] * m, 0.18, FLAME)
	end
	k.light(0, H - 0.2, 0)
end

B.candelabra = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	k.cyl("stand", 0, 0, 0, 0.15, math.min(W, D) * 0.8)
	k.cyl("stand", 0, 0, 0.15, H - 0.9, 0.18)
	k.box("stand", -W / 2 + 0.15, H - 1.0, -0.08, W / 2 - 0.15, H - 0.88, 0.08)
	for _, x in { -W / 2 + 0.25, 0, W / 2 - 0.25 } do
		local top = if x == 0 then H - 0.3 else H - 0.42
		k.cyl("stand", x, 0, H - 0.88, H - 0.8, 0.3)
		k.cyl("candles", x, 0, H - 0.8, top, 0.16)
		k.ball("flames", x, top + 0.1, 0, 0.18, FLAME)
	end
	k.light(0, H - 0.2, 0)
end

B.lantern = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local w, d = W * 0.8, D * 0.8
	k.box("frame", -w / 2, 0, -d / 2, w / 2, 0.15, d / 2)
	k.box("frame", -w / 2, H - 0.45, -d / 2, w / 2, H - 0.3, d / 2)
	k.wedge("frame", -w / 2, H - 0.3, -d / 2, w / 2, H - 0.15, 0, 2)
	k.wedge("frame", -w / 2, H - 0.3, 0, w / 2, H - 0.15, d / 2, 0)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			k.cbox("frame", sx * (w / 2 - 0.05), (H - 0.3) / 2, sz * (d / 2 - 0.05), 0.1, H - 0.6, 0.1)
		end
	end
	k.box(
		"glass",
		-w / 2 + 0.1,
		0.15,
		-d / 2 + 0.1,
		w / 2 - 0.1,
		H - 0.45,
		d / 2 - 0.1,
		{ emissive = true, alpha = 0.2 }
	)
	k.box("handle", -0.25, H - 0.15, -0.04, 0.25, H, 0.04)
	k.light(0, (H - 0.3) / 2, 0)
end

B.fireplace = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local pw = math.min(1.0, W * 0.2)
	local openH = H * 0.55
	k.box("surround", -W / 2 + 0.1, 0, -D / 2 + 0.2, -W / 2 + 0.1 + pw, H - 0.3, D / 2)
	k.box("surround", W / 2 - 0.1 - pw, 0, -D / 2 + 0.2, W / 2 - 0.1, H - 0.3, D / 2)
	k.box("surround", -W / 2 + 0.1 + pw, openH, -D / 2 + 0.2, W / 2 - 0.1 - pw, H - 0.3, D / 2)
	k.box("surround", -W / 2 + 0.1, 0, -D / 2, W / 2 - 0.1, 0.25, -D / 2 + 0.2) -- hearth lip
	k.box("mantel", -W / 2, H - 0.3, -D / 2, W / 2, H, D / 2)
	k.box("firebox", -W / 2 + 0.1 + pw, 0, D / 2 - 0.4, W / 2 - 0.1 - pw, openH, D / 2)
	k.box("firebox", -W / 2 + 0.1 + pw, 0, -D / 2 + 0.2, W / 2 - 0.1 - pw, 0.15, D / 2 - 0.4)
	local f: Kit.Opts = { emissive = true, fixed = "#FF8A3A", mat = "neon" }
	k.box("fire", -0.8, 0.15, -0.1, 0.8, 0.35, 0.3, { fixed = "#5A3B28" }) -- logs
	k.wedge("fire", -0.6, 0.35, -0.1, -0.05, 1.3, 0.3, 0, f)
	k.wedge("fire", 0.05, 0.35, -0.1, 0.6, 1.0, 0.3, 0, f)
	k.ball("fire", 0, 0.55, 0.1, 0.5, f)
	k.light(0, 0.8, 0)
	-- medium: corbels under the mantel and a hearth slab; high: brick courses inside the firebox
	k.at(2, function()
		for _, sx in { -1, 1 } do
			k.box(
				"mantel",
				sx * (W / 2 - 0.35) - 0.15,
				H - 0.6,
				-D / 2 + 0.05,
				sx * (W / 2 - 0.35) + 0.15,
				H - 0.3,
				-D / 2 + 0.3
			)
		end
		k.box("surround", -W / 2 + 0.2, 0.25, -D / 2 + 0.02, W / 2 - 0.2, 0.32, -D / 2 + 0.2)
	end)
	k.at(3, function()
		local bx0, bx1 = -W / 2 + 0.1 + pw, W / 2 - 0.1 - pw
		local rows = math.max(3, math.floor(openH / 0.35))
		for r = 1, rows - 1 do
			local y = r * openH / rows
			k.box("firebox", bx0, y - 0.025, D / 2 - 0.43, bx1, y + 0.025, D / 2 - 0.4, { fixed = "#3A2418" })
		end
		k.cylX("fire", -0.7, 0.7, 0.42, 0.25, 0.25, { fixed = "#6B4630" })
	end)
end

B.lava_lamp = function(k: Kit)
	local W, D, H = k.W, k.D, k.H
	local m = math.min(W, D)
	k.cyl("base", 0, 0, 0, 0.5, m * 0.8)
	k.cyl("glass", 0, 0, 0.5, H - 0.25, m * 0.55, { alpha = 0.35 })
	k.cyl("base", 0, 0, H - 0.25, H, m * 0.35)
	k.ball("blobs", 0, 0.75, 0, m * 0.35, { emissive = true })
	k.ball("blobs", 0.05, H * 0.55, 0, m * 0.25, { emissive = true })
	k.ball("blobs", -0.04, H - 0.5, 0, m * 0.2, { emissive = true })
	k.light(0, H * 0.5, 0)
end

return B
