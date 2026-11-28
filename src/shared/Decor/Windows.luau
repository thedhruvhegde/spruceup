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
local Detail = require("./Detail")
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
	lod: number?, -- 1 always, 2 med+, 3 high only (wave 4)
	corner: string?, -- wedge only: the solid right-angle corner "tl"|"tr"|"bl"|"br"
	arch: boolean?, -- frame chord along an arch (tests measure its deviation)
}
export type Spec = {
	parts: { Part },
	inner: { x0: number, x1: number, y0: number, y1: number },
	frame: number,
	depth: number,
	arch: any?, -- arched / gothic: { pointed, spring, halfWidth, rise, segments }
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
	lvl: number, -- 1 low, 2 med, 3 high (Decor/Detail)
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

-- Glazing beads (high detail): four thin strips just inside a pane's edges,
-- on the room side of the glass.
local function beads(c: Ctx, x0: number, y0: number, x1: number, y1: number)
	local b = c.cfg.lod.beadStuds
	if c.lvl < 3 or x1 - x0 < 4 * b or y1 - y0 < 4 * b then
		return
	end
	local z = -(c.cfg.frame.glassDepthStuds / 2 + b / 2)
	local rects = {
		{ x0, y0, x1, y0 + b },
		{ x0, y1 - b, x1, y1 },
		{ x0, y0 + b, x0 + b, y1 - b },
		{ x1 - b, y0 + b, x1, y1 - b },
	}
	for _, r in rects do
		local p = block(c, "bead", r[1], r[2], r[3], r[4], z, b, c.frameColor)
		if p then
			p.lod = 3
		end
	end
end

local function glassPart(
	c: Ctx,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	color: string?,
	noBeads: boolean?
): Part?
	local p = block(c, "glass", x0, y0, x1, y1, 0, c.cfg.frame.glassDepthStuds, color or c.look.color)
	if p then
		p.glass = c.look.glass
		p.transparency = c.look.transparency
		p.reflectance = c.look.reflectance
		p.enum = c.look.enum
		p.material = "glass"
		if not noBeads then
			beads(c, x0, y0, x1, y1)
		end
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
	-- high detail: a narrower, deeper profile fillet down each bar's middle
	local profile = c.lvl >= 3 and r == "mullion"
	for k = 1, cols - 1 do
		local x = x0 + (x1 - x0) * k / cols
		block(c, r, x - m / 2, y0, x + m / 2, y1, 0, c.fd * 0.6, color or c.frameColor)
		if profile then
			local p = block(c, r, x - m / 4, y0, x + m / 4, y1, 0, c.fd * 0.9, color or c.frameColor)
			if p then
				p.lod = 3
			end
		end
	end
	for k = 1, rows - 1 do
		local y = y0 + (y1 - y0) * k / rows
		block(c, r, x0, y - m / 2, x1, y + m / 2, 0, c.fd * 0.6, color or c.frameColor)
		if profile then
			local p = block(c, r, x0, y - m / 4, x1, y + m / 4, 0, c.fd * 0.9, color or c.frameColor)
			if p then
				p.lod = 3
			end
		end
	end
end

local function sill(c: Ctx)
	local fc = c.cfg.frame
	local h = math.min(fc.sillHeightStuds, c.f)
	-- an interior ledge from the wall face into the room; deeper, with a nose, at high
	local depth = fc.sillDepthStuds * (if c.lvl >= 3 then c.cfg.lod.highSillDepthScale else 1)
	block(c, "sill", -c.W / 2, 0, c.W / 2, h, -(c.d / 2 + depth / 2), depth, c.frameColor)
	if c.lvl >= 3 then
		local nose = block(
			c,
			"sill",
			-c.W / 2,
			0,
			c.W / 2,
			math.min(h * 1.6, c.H * 0.25),
			-(c.d / 2 + depth - 0.03),
			0.06,
			c.frameColor
		)
		if nose then
			nose.lod = 3
		end
	end
end

-- Arch profiles (right half, opening-local x, y above the spring line), t = 0
-- at the spring point (hw, 0) .. 1 at the apex (0, h).
--   round ("arched"): quarter ellipse with half-width hw and rise h
--   pointed ("gothic"): an equilateral two-centred arch (each arc centred on the
--   opposite spring point, radius 2*hw), scaled vertically to rise h
function Windows.archPoint(pointed: boolean, hw: number, h: number, t: number): (number, number)
	if pointed then
		local th = t * math.pi / 3
		local x = -hw + 2 * hw * math.cos(th)
		local y0 = 2 * hw * math.sin(th)
		return math.max(0, x), y0 * h / (math.sqrt(3) * hw)
	end
	local a = t * math.pi / 2
	return hw * math.cos(a), h * math.sin(a)
end

local function pointSegDist(px: number, py: number, ax: number, ay: number, bx: number, by: number): number
	local dx, dy = bx - ax, by - ay
	local L2 = dx * dx + dy * dy
	local u = if L2 > 0 then math.clamp(((px - ax) * dx + (py - ay) * dy) / L2, 0, 1) else 0
	return math.sqrt((px - ax - u * dx) ^ 2 + (py - ay - u * dy) ^ 2)
end

-- Largest distance between the true arc and a chain of n chords (sampled).
function Windows.archDeviation(pointed: boolean, hw: number, h: number, n: number): number
	local worst = 0
	for k = 0, n - 1 do
		local ax, ay = Windows.archPoint(pointed, hw, h, k / n)
		local bx, by = Windows.archPoint(pointed, hw, h, (k + 1) / n)
		for s = 1, 7 do
			local px, py = Windows.archPoint(pointed, hw, h, (k + s / 8) / n)
			worst = math.max(worst, pointSegDist(px, py, ax, ay, bx, by))
		end
	end
	return worst
end

-- Fewest chords per half (within cfg.lod.arcSegments[detail]) that keep the
-- frame within cfg.lod.arcTolerance[detail] of the true arc.
function Windows.archSegments(pointed: boolean, hw: number, h: number, cfg: any, lvl: number): number
	local name = Detail.NAMES[lvl]
	local range = cfg.lod.arcSegments[name]
	local tol = cfg.lod.arcTolerance[name]
	for n = range[1], range[2] do
		if Windows.archDeviation(pointed, hw, h, n) <= tol then
			return n
		end
	end
	return range[2]
end

-- The arch above the spring line `yb`: per chord (each half) a frame chord, a
-- wall-coloured rect filler from the chord up to the top of the inner area and
-- a wall-coloured wedge filling exactly the triangle between chord and rect.
-- Glass behind (one pane, from the caller) shows only inside the chord chain.
local function archTop(c: Ctx, yb: number, archH: number, pointed: boolean): number
	local W, f = c.W, c.f
	local hw = W / 2 - f
	local top = yb + archH
	local fillerDepth = c.fd * 0.9 -- frame chords stand proud of the fillers
	-- wall strips beside the arch, above the side frames
	filler(c, -W / 2, yb, -hw, top, fillerDepth)
	filler(c, hw, yb, W / 2, top, fillerDepth)
	local n = Windows.archSegments(pointed, hw, archH, c.cfg, c.lvl)
	for k = 0, n - 1 do
		local x0, y0 = Windows.archPoint(pointed, hw, archH, k / n) -- lower, outer end
		local x1, y1 = Windows.archPoint(pointed, hw, archH, (k + 1) / n) -- upper, inner end
		for _, sgn in { 1, -1 } do
			local lo, hi = math.min(sgn * x0, sgn * x1), math.max(sgn * x0, sgn * x1)
			filler(c, lo, yb + y1, hi, top, fillerDepth)
			if hi - lo > 1e-4 and y1 - y0 > 1e-4 then
				add(c, {
					role = "filler",
					shape = "wedge",
					corner = if sgn > 0 then "tr" else "tl", -- the outer, upper corner is solid
					cx = (lo + hi) / 2,
					cy = yb + (y0 + y1) / 2,
					cz = 0,
					sx = hi - lo,
					sy = y1 - y0,
					sz = fillerDepth,
					wallColored = true,
				})
			end
			local dx, dy = sgn * (x1 - x0), y1 - y0
			add(c, {
				role = "frame",
				shape = "block",
				cx = sgn * (x0 + x1) / 2,
				cy = yb + (y0 + y1) / 2,
				cz = 0,
				sx = math.sqrt(dx * dx + dy * dy) + f * 0.25, -- slight overlap closes the joints
				sy = f * 0.8,
				sz = c.fd,
				rotZ = -math.deg(math.atan2(dy, dx)),
				color = c.frameColor,
				arch = true,
			})
		end
	end
	return n
end

local function shade(color: string, t: number): string
	return Color.lerp(color, "#000000", t)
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
		local pleats = Detail.budget(c.cfg.lod.pleats, Detail.NAMES[c.lvl])
		local fold = shade(color, 0.12)
		for _, x0 in { -W / 2 - ov, W / 2 + ov - cw } do
			-- slim pleats alternating in depth read as folds
			local pw = cw / pleats
			for k = 0, pleats - 1 do
				local px0 = x0 + k * pw
				local deep = k % 2 == 1
				local p = block(
					c,
					"treatment",
					px0,
					0,
					px0 + pw,
					top,
					z - (if deep then tc.fabricDepthStuds * 0.6 else 0),
					tc.fabricDepthStuds,
					if deep then fold else color
				)
				if p and k > 0 then
					p.lod = 2
				end
			end
			if c.lvl >= 3 then -- tie-back band gathering the curtain
				local p = block(
					c,
					"treatment",
					x0,
					H * 0.4,
					x0 + cw,
					H * 0.4 + c.cfg.lod.tieBackStuds,
					z - tc.fabricDepthStuds * 0.6,
					tc.fabricDepthStuds * 2.2,
					shade(color, 0.3)
				)
				if p then
					p.lod = 3
				end
			end
		end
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
		if c.lvl <= 1 then
			-- low detail: one lowered blind panel
			block(c, "treatment", -W / 2 + c.f, H - span, W / 2 - c.f, H - pitch * 0.4, z, 0.04, color)
		else
			-- med: every other slat (wider); high: every individual slat plus a bottom rail
			local stride = if c.lvl >= 3 then 1 else 2
			for k = 1, n - 1, stride do
				local y = H - k * pitch
				local h = pitch * (if stride == 2 then 0.7 else 0.36)
				local p =
					block(c, "treatment", -W / 2 + c.f, y - h / 2, W / 2 - c.f, y + h / 2, z, 0.04, color)
				if p then
					p.lod = 2
				end
			end
			if c.lvl >= 3 then
				local rail = block(
					c,
					"treatment",
					-W / 2 + c.f,
					H - span,
					W / 2 - c.f,
					H - span + 0.08,
					z,
					0.06,
					shade(color, 0.2)
				)
				if rail then
					rail.lod = 3
				end
			end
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

function Windows.spec(finish: any, opening: Opening, cfg: any, matCfg: any, detail: string?): Spec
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
		lvl = Detail.level(detail),
	}
	local ix0, ix1, iy0, iy1 = -W / 2 + f, W / 2 - f, f, H - f
	local arch: any = nil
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
		-- one pane for the whole inner area; the arch fillers hide it outside the curve
		glassPart(c, ix0, iy0, ix1, spring)
		glassPart(c, ix0, spring, ix1, iy1, nil, true)
		local segments = archTop(c, spring, archH, pointed)
		arch = { pointed = pointed, spring = spring, halfWidth = ix1, rise = archH, segments = segments }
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
		local N = if c.lvl <= 1 then 2 else (style.fillerSlices or 5)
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
		local p = glassPart(c, cx0, iy0, cx1, iy1, nil, true)
		if p then
			p.cz = b
		end
		-- angled side panes (45°)
		local L = b * math.sqrt(2) - m
		for _, sgn in { -1, 1 } do
			local g = glassPart(c, -L / 2, iy0, L / 2, iy1, nil, true)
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
	-- hard cap per LOD: shed high-only extras first, then med extras
	local cap = Detail.budget(cfg.lod.maxParts, detail)
	for _, drop in { 3, 2 } do
		if #c.parts > cap then
			local kept: { Part } = {}
			for _, p in c.parts do
				if (p.lod or 1) < drop then
					table.insert(kept, p)
				end
			end
			c.parts = kept
		end
	end
	return {
		parts = c.parts,
		inner = { x0 = ix0, x1 = ix1, y0 = iy0, y1 = iy1 },
		frame = f,
		depth = d,
		arch = arch,
	}
end

return Windows
