--!strict
--[[
	Decor/Windows — pure window specs (wave 3): frame, mullions, glass panes,
	fillers and treatments for every Types.WindowStyle, fitted to an opening.
	`cfg` is data/windows.json (styles, frame sizes, treatments). Glass looks
	come ONLY from data/materials.json -> glass, through Catalog/MaterialMap
	(`matCfg` below); nothing here defines a glass look.

	Opening-local space (studs): x across the opening, 0 = centre, + = the
	viewer's right seen from inside the room; y up from the opening bottom
	(0..height); z through the wall, 0 = wall centre plane, + = OUTWARD.
	A skylight uses the same frame lying in the ceiling: x across, y along the
	slot's depth, z = up (out of the room).

	  Windows.STYLES / GLASS / TREATMENTS          ordered id lists (data mirror)
	  Windows.default(cfg, isSkylight?) -> WindowFinish
	  Windows.validate(f, cfg, isSkylight?) -> (WindowFinish?, reason?)
	  Windows.slots(geometry) -> { SlotInfo }      window slot numbering (see below)
	  Windows.finishFor(room, info, cfg) -> WindowFinish   stored > template > default
	  Windows.glass(matCfg, glass, tint?) -> GlassLook     via MaterialMap
	  Windows.spec(finish, opening, cfg, matCfg) -> Spec
	      opening = { width, height, sill?, wallThickness } studs
	  Windows.extents(part) -> { x0, x1, y0, y1, z0, z1 }   rotated AABB (tests, Render)

	Slot numbering (RoomState.windows keys, SetWindowFinish.slot): walls in
	geometry order, each wall's window openings in ascending template-direction
	offset (Room/Geometry's order), numbered 1..n; skylights (geometry.skylights,
	Rooms) continue at n+1.

	Part = { role, shape = "block"|"disc"|"rod", cx, cy, cz, sx, sy, sz,
	         rotZ? (deg, in the opening plane), rotY? (deg, about the vertical, bay),
	         color?, wallColored? (filler: use the wall paint), glass? (GlassType),
	         transparency?, reflectance?, enum? (Enum.Material name), material? (MaterialKey) }
	Roles: "frame", "mullion", "lead", "glass", "filler", "sill", "shutter", "treatment".
	Spec = { parts = { Part }, inner = { x0, x1, y0, y1 }, frame = number, depth = number }
]]

local Color = require("./Color")
local MaterialMap = require("../Catalog/MaterialMap")

export type Part = {
	role: string,
	shape: string,
	cx: number,
	cy: number,
	cz: number,
	sx: number,
	sy: number,
	sz: number,
	rotZ: number?,
	rotY: number?,
	color: string?,
	wallColored: boolean?,
	glass: string?,
	transparency: number?,
	reflectance: number?,
	enum: string?,
	material: string?,
}
export type Spec = {
	parts: { Part },
	inner: { x0: number, x1: number, y0: number, y1: number },
	frame: number,
	depth: number,
}
export type Opening = { width: number, height: number, sill: number?, wallThickness: number }
export type SlotInfo = {
	slot: number,
	kind: string, -- "wall" | "ceiling"
	wallIndex: number?,
	opening: any, -- Decor/Walls Opening (grid units) or skylight { x, z, width, depth, height }
}
export type GlassLook = {
	glass: string,
	enum: string,
	transparency: number,
	reflectance: number,
	color: string,
}

local Windows = {}

Windows.STYLES = {
	"classic",
	"grid",
	"arched",
	"round",
	"bay",
	"french",
	"stained",
	"shuttered",
	"slim_modern",
	"gothic",
	"skylight",
}
Windows.GLASS = { "clear", "frosted", "tinted", "stained", "rippled", "mirror", "smoked", "rainbow" }
Windows.TREATMENTS = { "none", "curtains", "blinds", "shutters", "valance" }

local LEAD_COLOR = "#2A2A2E"
local HANDLE_COLOR = "#B8A26A"

local function styleCfg(cfg: any, id: string): any
	for _, s in cfg.styles do
		if s.id == id then
			return s
		end
	end
	return nil
end

function Windows.default(cfg: any, isSkylight: boolean?): any
	local d = if isSkylight then cfg.defaults.skylight else cfg.defaults.window
	return table.clone(d)
end

function Windows.validate(f: any, cfg: any, isSkylight: boolean?): (any?, string?)
	if type(f) ~= "table" then
		return nil, "bad_finish"
	end
	if type(f.style) ~= "string" or styleCfg(cfg, f.style) == nil then
		return nil, "bad_style"
	end
	if (f.style == "skylight") ~= (isSkylight == true) then
		return nil, "bad_style" -- skylights only in ceiling slots, and only skylights there
	end
	if type(f.glass) ~= "string" or not table.find(cfg.glassTypes, f.glass) then
		return nil, "bad_glass"
	end
	local frame = Color.normalize(f.frameColor)
	if not frame then
		return nil, "bad_color"
	end
	local out: any = { style = f.style, glass = f.glass, frameColor = frame }
	if f.tint ~= nil then
		out.tint = Color.normalize(f.tint)
		if not out.tint then
			return nil, "bad_color"
		end
	end
	local t = f.treatment
	if t ~= nil and (type(t) ~= "string" or not table.find(cfg.treatments, t)) then
		return nil, "bad_treatment"
	end
	if isSkylight and t ~= nil and t ~= "none" then
		return nil, "bad_treatment"
	end
	out.treatment = t or "none"
	if f.treatmentColor ~= nil then
		out.treatmentColor = Color.normalize(f.treatmentColor)
		if not out.treatmentColor then
			return nil, "bad_color"
		end
	end
	return out, nil
end

function Windows.slots(geo: any): { SlotInfo }
	local out: { SlotInfo } = {}
	if geo == nil then
		return out
	end
	local walls = table.clone(geo.walls or {})
	table.sort(walls, function(a: any, b: any): boolean
		return a.index < b.index
	end)
	for _, w in walls do
		local list: { any } = {}
		for _, o in w.openings or {} do
			if o.kind == "window" then
				table.insert(list, o)
			end
		end
		table.sort(list, function(a: any, b: any): boolean
			return (a.offset or a.along) < (b.offset or b.along)
		end)
		for _, o in list do
			table.insert(out, { slot = #out + 1, kind = "wall", wallIndex = w.index, opening = o })
		end
	end
	for _, s in geo.skylights or {} do
		table.insert(out, { slot = #out + 1, kind = "ceiling", opening = s })
	end
	return out
end

function Windows.finishFor(room: any, info: SlotInfo, cfg: any): any
	local stored = room.windows and room.windows[info.slot]
	if stored then
		return stored
	end
	local tmpl = info.opening and info.opening.finish
	if tmpl then
		local ok = Windows.validate(tmpl, cfg, info.kind == "ceiling")
		if ok then
			return ok
		end
	end
	return Windows.default(cfg, info.kind == "ceiling")
end

function Windows.glass(matCfg: any, glass: string, tint: string?): GlassLook
	local r = MaterialMap.resolve(matCfg, { material = "glass", glass = glass } :: any)
	local base = tint or "#FFFFFF"
	return {
		glass = r.glass or glass,
		enum = r.enum,
		transparency = r.transparency,
		reflectance = r.reflectance or 0,
		color = MaterialMap.glassColor(r, base),
	}
end

-- ------------------------------------------------------------------ geometry helpers

function Windows.extents(p: Part): { x0: number, x1: number, y0: number, y1: number, z0: number, z1: number }
	local hx, hy, hz = p.sx / 2, p.sy / 2, p.sz / 2
	if p.rotZ and p.rotZ % 180 ~= 0 then
		local a = math.rad(p.rotZ)
		local c, s = math.abs(math.cos(a)), math.abs(math.sin(a))
		hx, hy = hx * c + hy * s, hx * s + hy * c
	end
	if p.rotY and p.rotY % 180 ~= 0 then
		local a = math.rad(p.rotY)
		local c, s = math.abs(math.cos(a)), math.abs(math.sin(a))
		hx, hz = hx * c + hz * s, hx * s + hz * c
	end
	return { x0 = p.cx - hx, x1 = p.cx + hx, y0 = p.cy - hy, y1 = p.cy + hy, z0 = p.cz - hz, z1 = p.cz + hz }
end

type Ctx = {
	parts: { Part },
	W: number,
	H: number,
	d: number,
	f: number,
	fd: number,
	frameColor: string,
	look: GlassLook,
	cfg: any,
}

local function add(c: Ctx, p: Part)
	table.insert(c.parts, p)
end

local function block(
	c: Ctx,
	role: string,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	z: number,
	depth: number,
	color: string?
): Part?
	if x1 - x0 <= 1e-4 or y1 - y0 <= 1e-4 then
		return nil
	end
	local p: Part = {
		role = role,
		shape = "block",
		cx = (x0 + x1) / 2,
		cy = (y0 + y1) / 2,
		cz = z,
		sx = x1 - x0,
		sy = y1 - y0,
		sz = depth,
		color = color,
	}
	add(c, p)
	return p
end

local function filler(c: Ctx, x0: number, y0: number, x1: number, y1: number, depth: number?)
	local p = block(c, "filler", x0, y0, x1, y1, 0, depth or c.d, nil)
	if p then
		p.wallColored = true
	end
end

local function glassPart(c: Ctx, x0: number, y0: number, x1: number, y1: number, color: string?): Part?
	local p = block(c, "glass", x0, y0, x1, y1, 0, c.cfg.frame.glassDepthStuds, color or c.look.color)
	if p then
		p.glass = c.look.glass
		p.transparency = c.look.transparency
		p.reflectance = c.look.reflectance
		p.enum = c.look.enum
		p.material = "glass"
	end
	return p
end

local function frameBox(c: Ctx, withTop: boolean)
	local W, H, f = c.W, c.H, c.f
	block(c, "frame", -W / 2, 0, W / 2, f, 0, c.fd, c.frameColor)
	if withTop then
		block(c, "frame", -W / 2, H - f, W / 2, H, 0, c.fd, c.frameColor)
	end
	local top = if withTop then H - f else H
	block(c, "frame", -W / 2, f, -W / 2 + f, top, 0, c.fd, c.frameColor)
	block(c, "frame", W / 2 - f, f, W / 2, top, 0, c.fd, c.frameColor)
end

local function mullions(
	c: Ctx,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	cols: number,
	rows: number,
	role: string?,
	width: number?,
	color: string?
)
	local m = width or c.cfg.frame.mullionStuds
	local r = role or "mullion"
	for k = 1, cols - 1 do
		local x = x0 + (x1 - x0) * k / cols
		block(c, r, x - m / 2, y0, x + m / 2, y1, 0, c.fd * 0.6, color or c.frameColor)
	end
	for k = 1, rows - 1 do
		local y = y0 + (y1 - y0) * k / rows
		block(c, r, x0, y - m / 2, x1, y + m / 2, 0, c.fd * 0.6, color or c.frameColor)
	end
end

local function sill(c: Ctx)
	local fc = c.cfg.frame
	local h = math.min(fc.sillHeightStuds, c.f)
	-- an interior ledge: from the wall face into the room
	block(
		c,
		"sill",
		-c.W / 2,
		0,
		c.W / 2,
		h,
		-(c.d / 2 + fc.sillDepthStuds / 2),
		fc.sillDepthStuds,
		c.frameColor
	)
end

-- Rounded / pointed tops: glass slices + wall-coloured fillers + frame segments.
local function archTop(c: Ctx, yb: number, archH: number, segments: number, pointed: boolean)
	local W, f = c.W, c.f
	local hwMax = W / 2 - f
	local function halfWidth(t: number): number -- t = 0 at the spring line .. 1 at the apex
		if pointed then
			return hwMax * (1 - t)
		end
		return hwMax * math.sqrt(math.max(0, 1 - t * t))
	end
	for i = 0, segments - 1 do
		local t0, t1 = i / segments, (i + 1) / segments
		local y0, y1 = yb + archH * t0, yb + archH * t1
		local hw = halfWidth(t1) -- narrower edge: glass never pokes past the curve
		if hw > 1e-3 then
			glassPart(c, -hw, y0, hw, y1)
		end
		filler(c, -W / 2, y0, -hw, y1)
		filler(c, hw, y0, W / 2, y1)
	end
	-- frame along the curve (chords), thickness f, kept inside the opening
	if pointed then
		local L = math.sqrt(hwMax * hwMax + archH * archH)
		local ang = math.deg(math.atan2(archH, hwMax))
		for _, sgn in { -1, 1 } do
			add(c, {
				role = "frame",
				shape = "block",
				cx = sgn * hwMax / 2,
				cy = yb + archH / 2,
				cz = 0,
				sx = L,
				sy = f,
				sz = c.fd,
				rotZ = -sgn * ang,
				color = c.frameColor,
			})
		end
	else
		local n = segments
		for i = 0, n - 1 do
			local a0, a1 = math.pi * i / n, math.pi * (i + 1) / n
			local p0x, p0y = hwMax * math.cos(a0), archH * math.sin(a0)
			local p1x, p1y = hwMax * math.cos(a1), archH * math.sin(a1)
			local L = math.sqrt((p1x - p0x) ^ 2 + (p1y - p0y) ^ 2)
			add(c, {
				role = "frame",
				shape = "block",
				cx = (p0x + p1x) / 2,
				cy = yb + (p0y + p1y) / 2,
				cz = 0,
				sx = L,
				sy = f * 0.8,
				sz = c.fd,
				rotZ = -math.deg(math.atan2(p1y - p0y, p1x - p0x)),
				color = c.frameColor,
			})
		end
	end
end

local function treatments(c: Ctx, finish: any)
	local t = finish.treatment
	if t == nil or t == "none" then
		return
	end
	local tc = c.cfg.treatment
	local color = finish.treatmentColor or c.cfg.defaults.treatmentColor
	local W, H = c.W, c.H
	local z = -(c.d / 2 + tc.gapStuds + tc.fabricDepthStuds / 2)
	local ov = tc.overhangStuds
	local top = H + tc.rodRiseStuds
	if t == "curtains" then
		local cw = W * tc.curtainFraction + ov
		block(c, "treatment", -W / 2 - ov, 0, -W / 2 - ov + cw, top, z, tc.fabricDepthStuds, color)
		block(c, "treatment", W / 2 + ov - cw, 0, W / 2 + ov, top, z, tc.fabricDepthStuds, color)
		add(c, {
			role = "treatment",
			shape = "rod",
			cx = 0,
			cy = top,
			cz = z,
			sx = W + 2 * ov,
			sy = tc.rodDiameterStuds,
			sz = tc.rodDiameterStuds,
			color = c.frameColor,
		})
	elseif t == "blinds" then
		local span = H * tc.blindsCover
		local n = math.clamp(math.floor(span / tc.slatStuds), 2, tc.maxSlats)
		local pitch = span / n
		block(c, "treatment", -W / 2, H - pitch * 0.4, W / 2, H, z, tc.fabricDepthStuds * 1.5, color)
		for k = 1, n - 1 do
			local y = H - k * pitch
			block(
				c,
				"treatment",
				-W / 2 + c.f,
				y - pitch * 0.18,
				W / 2 - c.f,
				y + pitch * 0.18,
				z,
				0.04,
				color
			)
		end
	elseif t == "shutters" then
		local h = H * tc.shutterCover
		block(c, "treatment", -W / 2, 0, -0.01, h, z, tc.fabricDepthStuds, color)
		block(c, "treatment", 0.01, 0, W / 2, h, z, tc.fabricDepthStuds, color)
	elseif t == "valance" then
		block(
			c,
			"treatment",
			-W / 2 - ov,
			top - H * tc.valanceFraction,
			W / 2 + ov,
			top,
			z,
			tc.fabricDepthStuds,
			color
		)
	end
end

function Windows.spec(finish: any, opening: Opening, cfg: any, matCfg: any): Spec
	local style = styleCfg(cfg, finish.style) or styleCfg(cfg, "classic")
	local fc = cfg.frame
	local W, H = opening.width, opening.height
	local d = opening.wallThickness
	local f = math.clamp(
		fc.thicknessStuds * (style.frameScale or 1),
		fc.minThicknessStuds,
		math.max(fc.minThicknessStuds, math.min(W, H) * fc.maxThicknessFraction)
	)
	local c: Ctx = {
		parts = {},
		W = W,
		H = H,
		d = d,
		f = f,
		fd = d * fc.depthFraction,
		frameColor = finish.frameColor or cfg.defaults.window.frameColor,
		look = Windows.glass(matCfg, finish.glass, finish.tint or cfg.defaults.tint),
		cfg = cfg,
	}
	local ix0, ix1, iy0, iy1 = -W / 2 + f, W / 2 - f, f, H - f
	local id = style.id
	if id == "classic" or id == "shuttered" or id == "skylight" or id == "grid" or id == "slim_modern" then
		frameBox(c, true)
		glassPart(c, ix0, iy0, ix1, iy1)
		local cols, rows = style.cols or 1, style.rows or 1
		if id == "grid" then
			cols = math.clamp(math.floor((ix1 - ix0) / style.paneStuds + 0.5), 2, style.maxCols)
			rows = math.clamp(math.floor((iy1 - iy0) / style.paneStuds + 0.5), 2, style.maxRows)
		end
		mullions(c, ix0, iy0, ix1, iy1, cols, rows)
		if id ~= "skylight" then
			sill(c)
		end
		if id == "shuttered" then
			local sw = W * style.shutterFraction
			local z = -(d / 2 + cfg.treatment.gapStuds)
			block(c, "shutter", -W / 2 - sw, 0, -W / 2, H, z, cfg.treatment.fabricDepthStuds, c.frameColor)
			block(c, "shutter", W / 2, 0, W / 2 + sw, H, z, cfg.treatment.fabricDepthStuds, c.frameColor)
		end
	elseif id == "french" then
		frameBox(c, true)
		glassPart(c, ix0, iy0, ix1, iy1)
		local m = fc.mullionStuds
		block(c, "mullion", -m, iy0, m, iy1, 0, c.fd, c.frameColor) -- meeting stiles
		mullions(c, ix0, iy0, ix1, iy1, 1, style.rows or 3)
		local hs = math.min(0.12, (ix1 - ix0) * 0.05)
		for _, sgn in { -1, 1 } do
			block(
				c,
				"frame",
				sgn * (m + hs * 0.5),
				H * 0.45,
				sgn * (m + hs * 1.5),
				H * 0.45 + hs * 2,
				-c.fd / 2,
				hs,
				HANDLE_COLOR
			)
		end
	elseif id == "stained" then
		frameBox(c, true)
		local cols, rows = style.cols or 3, style.rows or 3
		local colors = cfg.stainedColors
		local useTint = finish.glass == "stained" or finish.glass == "tinted" or finish.glass == "clear"
		local k = 0
		for j = 0, rows - 1 do
			for i = 0, cols - 1 do
				k += 1
				local x0 = ix0 + (ix1 - ix0) * i / cols
				local x1 = ix0 + (ix1 - ix0) * (i + 1) / cols
				local y0 = iy0 + (iy1 - iy0) * j / rows
				local y1 = iy0 + (iy1 - iy0) * (j + 1) / rows
				local tint = colors[(k - 1) % #colors + 1]
				local look = if useTint then Windows.glass(matCfg, "stained", tint) else c.look
				local p = glassPart(c, x0, y0, x1, y1, look.color)
				if p then
					p.transparency, p.reflectance, p.enum, p.glass =
						look.transparency, look.reflectance, look.enum, look.glass
				end
			end
		end
		mullions(c, ix0, iy0, ix1, iy1, cols, rows, "lead", fc.leadStuds, LEAD_COLOR)
	elseif id == "arched" or id == "gothic" then
		local pointed = id == "gothic"
		local innerW = ix1 - ix0
		local archH = math.min(if pointed then innerW * 0.75 else innerW / 2, (iy1 - iy0) * 0.5)
		local spring = iy1 - archH
		-- frame: bottom + sides up to the spring line + a top strip that closes the arch
		block(c, "frame", -W / 2, 0, W / 2, f, 0, c.fd, c.frameColor)
		block(c, "frame", -W / 2, f, ix0, spring, 0, c.fd, c.frameColor)
		block(c, "frame", ix1, f, W / 2, spring, 0, c.fd, c.frameColor)
		filler(c, -W / 2, iy1, W / 2, H)
		glassPart(c, ix0, iy0, ix1, spring)
		archTop(c, spring, archH, style.archSegments or 5, pointed)
		mullions(c, ix0, iy0, ix1, spring, style.cols or 1, 1)
		if pointed then
			local m = fc.mullionStuds
			block(c, "mullion", -m / 2, iy0, m / 2, spring + archH * 0.85, 0, c.fd * 0.6, c.frameColor)
		end
		sill(c)
	elseif id == "round" then
		-- Porthole: wall fillers outside the circle (side/top/bottom of the square
		-- that holds it, plus horizontal slices hugging the curve), one glass disc
		-- spanning the whole circle, and a ring of 8 chords in front of its edge.
		local D = math.min(W, H)
		local cy = H / 2
		local R = D / 2
		local fd = c.fd * 0.9 -- fillers sit just behind the ring
		if W > D + 1e-4 then
			filler(c, -W / 2, 0, -R, H, fd)
			filler(c, R, 0, W / 2, H, fd)
		end
		if H > D + 1e-4 then
			filler(c, -R, 0, R, cy - R, fd)
			filler(c, -R, cy + R, R, H, fd)
		end
		-- slices: boundaries at R*sin(k*pi/2N) so every slice hugs the curve
		-- equally; each filler reaches the circle's NARROWER edge in its slice,
		-- so nothing outside the circle is left open.
		local N = style.fillerSlices or 5
		for k = 0, N - 1 do
			local a, b = R * math.sin(math.pi / 2 * k / N), R * math.sin(math.pi / 2 * (k + 1) / N)
			local hw = math.sqrt(math.max(0, R * R - b * b))
			for _, sgn in { 1, -1 } do
				local y0, y1 = if sgn > 0 then cy + a else cy - b, if sgn > 0 then cy + b else cy - a
				if hw < 1e-3 then
					filler(c, -R, y0, R, y1, fd)
				elseif R - hw > 1e-3 then
					filler(c, -R, y0, -hw, y1, fd)
					filler(c, hw, y0, R, y1, fd)
				end
			end
		end
		add(c, {
			role = "glass",
			shape = "disc",
			cx = 0,
			cy = cy,
			cz = 0,
			sx = D,
			sy = D,
			sz = fc.glassDepthStuds,
			color = c.look.color,
			glass = c.look.glass,
			transparency = c.look.transparency,
			reflectance = c.look.reflectance,
			enum = c.look.enum,
			material = "glass",
		})
		-- ring: chords whose OUTER edge touches the circle at their midpoints
		-- (on the axes and diagonals), so they stay inside the opening.
		local n = 8
		local t = f
		local m0 = R - t / 2
		local L = 2 * m0 * math.tan(math.pi / n) + t * 0.4
		for i = 0, n - 1 do
			local a = 2 * math.pi * i / n
			add(c, {
				role = "frame",
				shape = "block",
				cx = m0 * math.cos(a),
				cy = cy + m0 * math.sin(a),
				cz = 0,
				sx = L,
				sy = t,
				sz = c.fd,
				rotZ = -(math.deg(a) + 90),
				color = c.frameColor,
			})
		end
		ix0, ix1, iy0, iy1 = -R, R, cy - R, cy + R
	elseif id == "bay" then
		local b = math.min(style.depthStuds, W * style.depthFraction)
		local m = f
		-- posts at the wall line and at the projecting corners
		for _, sgn in { -1, 1 } do
			block(
				c,
				"frame",
				sgn * (W / 2 - m / 2) - m / 2,
				0,
				sgn * (W / 2 - m / 2) + m / 2,
				H,
				m / 2,
				m,
				c.frameColor
			)
			block(c, "frame", sgn * (W / 2 - b) - m / 2, 0, sgn * (W / 2 - b) + m / 2, H, b, m, c.frameColor)
		end
		-- seat board and roof over the projection
		block(c, "sill", -W / 2, 0, W / 2, f, b / 2, b + m, c.frameColor)
		block(c, "frame", -W / 2, H - f, W / 2, H, b / 2, b + m, c.frameColor)
		-- centre pane (parallel to the wall, b outward)
		local cx0, cx1 = -(W / 2 - b) + m / 2, (W / 2 - b) - m / 2
		local p = glassPart(c, cx0, iy0, cx1, iy1)
		if p then
			p.cz = b
		end
		-- angled side panes (45°)
		local L = b * math.sqrt(2) - m
		for _, sgn in { -1, 1 } do
			local g = glassPart(c, -L / 2, iy0, L / 2, iy1)
			if g then
				g.cx = sgn * (W / 2 - b / 2)
				g.cz = b / 2
				g.rotY = sgn * 45
			end
		end
		ix0, ix1 = -W / 2, W / 2
	end
	if id ~= "skylight" then
		treatments(c, finish)
	end
	return { parts = c.parts, inner = { x0 = ix0, x1 = ix1, y0 = iy0, y1 = iy1 }, frame = f, depth = d }
end

return Windows
