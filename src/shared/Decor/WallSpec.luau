--!strict
--[[
	Decor/WallSpec — pure render specs for wave-2 wall and floor finishes.
	Render turns a Spec into ONE SurfaceGui per panel/part: a Frame per shape
	(UICorner for circles) and at most one UIGradient Frame. All maths and the
	instance budget live here so they are testable.

	Face coordinates (studs): u runs left -> right as seen from inside the room
	(walls) or along +X (floors); v runs top -> bottom (walls) or along +Z
	(floors). Shapes are centre-anchored boxes { cx, cy, w, h } with an
	optional clockwise rotation (degrees), transparency and z order.

	  WallSpec.pattern(kind, W, H, tile, colors, budget, seed) -> ({ Shape }, tile)
	      tile is coarsened (x1.25 steps) until the shape count fits `budget`.
	  WallSpec.stencil(stamp, W, H, pixel, spacing, color, budget) -> { Shape }
	  WallSpec.clip(shapes, rect) -> { FracShape }    shapes overlapping rect, in rect fractions
	  WallSpec.wall(finish, W, H, panel, rc, stamps?) -> Spec
	      panel = { along, bottom, w, h } studs inside the W x H wall face
	  WallSpec.floor(finish, bbox, part, rc) -> Spec   bbox/part = { x0, z0, x1, z1 } studs
	  WallSpec.border(polygon, border) -> { Strip }    polygon in studs (XZ), one strip per edge
	  WallSpec.PATTERNS                               every pattern this module draws

	Spec = { shapes = { FracShape }, gradient = { top = hex, bottom = hex }? }
	FracShape = { kind = "rect"|"circle", x, y, w, h (fractions of the face rect), color,
	              rotation?, transparency?, z? }
	Strip = { cx, cz, length, width, angle (radians about +Y, 0 = along +X) }
]]

local Canvas = require("./Canvas")
local Color = require("./Color")
local Detail = require("./Detail")
local Walls = require("./Walls")

export type Shape = {
	kind: string,
	cx: number,
	cy: number,
	w: number,
	h: number,
	color: string,
	rotation: number?,
	transparency: number?,
	z: number?,
}
export type FracShape = {
	kind: string,
	x: number,
	y: number,
	w: number,
	h: number,
	color: string,
	rotation: number?,
	transparency: number?,
	z: number?,
}
export type Spec = { shapes: { FracShape }, gradient: { top: string, bottom: string }?, material: string? }
export type Colors = { base: string, pattern: string, second: string }
export type Rect = { u0: number, v0: number, u1: number, v1: number }
export type Strip = { cx: number, cz: number, length: number, width: number, angle: number }

local WallSpec = {}

WallSpec.PATTERNS = {
	"stripes",
	"damask",
	"geometric",
	"floral",
	"checker",
	"herringbone",
	"plaid",
	"polka",
	"chevron",
	"scallop",
	"terrazzo",
	"brick_print",
	"wood_panel",
}

local function rect(
	out: { Shape },
	kind: string,
	cx: number,
	cy: number,
	w: number,
	h: number,
	color: string,
	rotation: number?,
	transparency: number?,
	z: number?
)
	table.insert(out, {
		kind = kind,
		cx = cx,
		cy = cy,
		w = w,
		h = h,
		color = color,
		rotation = rotation,
		transparency = transparency,
		z = z,
	})
end

local function rng(seed: number): () -> number
	local s = math.floor(math.abs(seed)) % 2147483647
	if s == 0 then
		s = 1
	end
	return function(): number
		s = (s * 48271) % 2147483647
		return (s - 1) / 2147483646
	end
end

local function cells(W: number, H: number, cw: number, ch: number): (number, number)
	return math.max(1, math.floor(W / cw + 0.5)), math.max(1, math.floor(H / ch + 0.5))
end

-- Floral / damask motifs (wave 4): real petals and medallions, detail-scaled.
local function motif(out: { Shape }, kind: string, cx: number, cy: number, cw: number, c: Colors, lvl: number)
	local pc = c.pattern
	if kind == "floral" then
		local s = cw * 0.28
		if lvl <= 1 then
			rect(out, "circle", cx, cy, s, s, pc)
			return
		end
		local petals = if lvl >= 3 then 5 else 4
		local pr = s * 0.55
		for k = 0, petals - 1 do
			local a = 2 * math.pi * k / petals - math.pi / 2
			rect(
				out,
				"circle",
				cx + math.cos(a) * pr * 0.75,
				cy + math.sin(a) * pr * 0.75,
				pr,
				pr,
				pc,
				nil,
				nil,
				1
			)
		end
		rect(out, "circle", cx, cy, pr * 0.7, pr * 0.7, c.second, nil, nil, 2)
		if lvl >= 3 then
			local leaf = Color.lerp(pc, "#3E8E4E", 0.55)
			rect(out, "circle", cx - s * 0.62, cy + s * 0.62, s * 0.5, s * 0.22, leaf, 35, nil, 0)
			rect(out, "circle", cx + s * 0.62, cy + s * 0.62, s * 0.5, s * 0.22, leaf, -35, nil, 0)
		end
	else -- damask medallion
		local sx = cw * 0.3
		local sy = sx * 1.6
		rect(out, "circle", cx, cy, sx, sy, pc, nil, nil, 1)
		if lvl <= 1 then
			return
		end
		rect(out, "circle", cx - sx * 0.62, cy, sx * 0.42, sx * 0.42, pc, nil, nil, 1)
		rect(out, "circle", cx + sx * 0.62, cy, sx * 0.42, sx * 0.42, pc, nil, nil, 1)
		rect(out, "rect", cx, cy - sy * 0.62, sx * 0.32, sx * 0.32, pc, 45, nil, 1)
		if lvl >= 3 then
			rect(out, "rect", cx, cy + sy * 0.62, sx * 0.32, sx * 0.32, pc, 45, nil, 1)
			rect(out, "circle", cx, cy, sx * 0.45, sy * 0.5, c.base, nil, nil, 2) -- cut-out
			rect(out, "circle", cx, cy, sx * 0.18, sy * 0.24, pc, nil, nil, 3)
			rect(out, "rect", cx, cy, sx * 0.08, sy * 0.95, pc, nil, 0.35, 0) -- stem
		end
	end
end

local function generate(
	kind: string,
	W: number,
	H: number,
	t: number,
	c: Colors,
	seed: number,
	lvl: number
): { Shape }
	local out: { Shape } = {}
	local pc = c.pattern
	if kind == "stripes" then
		local nx = cells(W, H, t, t)
		local cw = W / nx
		for i = 0, nx - 1 do
			rect(out, "rect", (i + 0.5) * cw, H / 2, cw * 0.4, H, pc)
			if lvl >= 3 then -- pinstripe between the bands
				rect(out, "rect", i * cw, H / 2, cw * 0.04, H, c.second, nil, 0.2)
			end
		end
	elseif kind == "checker" or kind == "geometric" or kind == "damask" or kind == "floral" then
		local nx, ny = cells(W, H, t, t)
		local cw, ch = W / nx, H / ny
		for j = 0, ny - 1 do
			for i = 0, nx - 1 do
				local cx, cy = (i + 0.5) * cw, (j + 0.5) * ch
				if kind == "checker" then
					if (i + j) % 2 == 0 then
						rect(out, "rect", cx, cy, cw, ch, pc)
					end
				elseif kind == "geometric" then
					local s = math.min(cw, ch) * 0.5
					rect(out, "rect", cx, cy, s, s, pc, 45)
				else
					local ox = if j % 2 == 1 then cw * 0.5 else 0
					if cx + ox < W then
						motif(out, kind, cx + ox, cy, cw, c, lvl)
					end
				end
			end
		end
	elseif kind == "herringbone" then
		local nx, ny = cells(W, H, t * 0.5, t * 0.5)
		local cw, ch = W / nx, H / ny
		for j = 0, ny - 1 do
			for i = 0, nx - 1 do
				local rot = if i % 2 == 0 then 45 else -45
				rect(out, "rect", (i + 0.5) * cw, (j + 0.5) * ch, cw * 1.25, ch * 0.32, pc, rot)
			end
		end
	elseif kind == "plaid" then
		local nx, ny = cells(W, H, t * 2, t * 2)
		local cw, ch = W / nx, H / ny
		for j = 0, ny - 1 do
			rect(out, "rect", W / 2, (j + 0.5) * ch, W, ch * 0.35, pc, nil, 0.55, 1)
			rect(out, "rect", W / 2, j * ch, W, ch * 0.04, c.second, nil, 0.2, 3)
		end
		for i = 0, nx - 1 do
			rect(out, "rect", (i + 0.5) * cw, H / 2, cw * 0.35, H, pc, nil, 0.55, 2)
			rect(out, "rect", i * cw, H / 2, cw * 0.04, H, c.second, nil, 0.2, 3)
		end
	elseif kind == "polka" then
		local nx, ny = cells(W, H, t, t)
		local cw, ch = W / nx, H / ny
		local d = math.min(cw, ch) * 0.35
		for j = 0, ny - 1 do
			for i = 0, nx - 1 do
				local ox = if j % 2 == 1 then cw * 0.5 else 0
				rect(out, "circle", (i + 0.5) * cw + ox, (j + 0.5) * ch, d, d, pc)
			end
		end
	elseif kind == "chevron" then
		local nx, ny = cells(W, H, t, t * 0.8)
		local cw, ch = W / nx, H / ny
		local arm = math.sqrt((cw / 2) ^ 2 + (ch * 0.5) ^ 2)
		local thick = math.min(cw, ch) * 0.18
		local ang = math.deg(math.atan2(ch * 0.5, cw / 2))
		for j = 0, ny - 1 do
			local cy = j * ch + ch * 0.5
			for i = 0, nx - 1 do
				local x0 = i * cw
				rect(out, "rect", x0 + cw * 0.25, cy, arm, thick, pc, ang)
				rect(out, "rect", x0 + cw * 0.75, cy, arm, thick, pc, -ang)
			end
		end
	elseif kind == "scallop" then
		local nx, ny = cells(W, H, t, t * 0.5)
		local cw, ch = W / nx, H / ny
		for j = 0, ny - 1 do
			local ox = if j % 2 == 1 then cw * 0.5 else 0
			for i = 0, nx - (if ox > 0 then 0 else 1) do
				local cx = i * cw + cw * 0.5 - ox
				rect(out, "circle", cx, (j + 0.5) * ch, cw, cw, pc, nil, nil, j * 2 + 1)
				rect(out, "circle", cx, (j + 0.5) * ch, cw * 0.72, cw * 0.72, c.base, nil, nil, j * 2 + 2)
			end
		end
	elseif kind == "terrazzo" then
		local area = W * H / (t * t)
		local n = math.max(1, math.floor(area * 1.5 + 0.5))
		local rand = rng(seed + 977)
		local palette = { pc, c.second, Color.lerp(pc, "#FFFFFF", 0.4), Color.lerp(c.base, "#000000", 0.25) }
		for k = 1, n do
			local s = t * (0.1 + rand() * 0.18)
			local kindK = if k % 3 == 0 then "circle" else "rect"
			rect(
				out,
				kindK,
				rand() * W,
				rand() * H,
				s,
				s * (0.6 + rand() * 0.6),
				palette[(k - 1) % #palette + 1],
				math.floor(rand() * 180)
			)
		end
	elseif kind == "brick_print" then
		local bw, bh = t, t * 0.45
		local nx, ny = cells(W, H, bw, bh)
		bw, bh = W / nx, H / ny
		local m = math.min(bw, bh) * 0.12
		for j = 0, ny - 1 do
			rect(out, "rect", W / 2, j * bh, W, m, pc) -- one merged mortar run per row
			local off = if j % 2 == 1 then bw * 0.5 else 0
			for i = 0, nx do
				local u = i * bw + off
				if u > 0 and u < W then
					rect(out, "rect", u, (j + 0.5) * bh, m, bh, pc)
				end
			end
		end
	elseif kind == "wood_panel" then
		local nx = cells(W, H, t * 1.2, t)
		local bw = W / nx
		local rand = rng(seed + 31)
		for i = 0, nx - 1 do
			if i > 0 then
				rect(out, "rect", i * bw, H / 2, bw * 0.05, H, pc) -- seam: full-height run
			end
			-- one staggered butt joint per board
			rect(out, "rect", (i + 0.5) * bw, H * (0.2 + rand() * 0.6), bw, bw * 0.04, pc, nil, 0.3)
		end
	end
	return out
end

function WallSpec.pattern(
	kind: string,
	W: number,
	H: number,
	tile: number,
	colors: Colors,
	budget: number,
	seed: number,
	detail: string?
): ({ Shape }, number)
	local lvl = Detail.level(detail)
	if W <= 0 or H <= 0 or not table.find(WallSpec.PATTERNS, kind) then
		return {}, tile
	end
	local t = math.max(0.05, tile)
	local shapes = generate(kind, W, H, t, colors, seed, lvl)
	for _ = 1, 40 do
		if #shapes <= budget then
			break
		end
		t *= 1.25
		shapes = generate(kind, W, H, t, colors, seed, lvl)
	end
	if #shapes > budget then
		-- pathological budget: keep the first `budget` shapes
		local cut: { Shape } = {}
		for i = 1, math.max(0, budget) do
			cut[i] = shapes[i]
		end
		shapes = cut
	end
	return shapes, t
end

-- Merged rects of a stamp silhouette, repeated on a half-drop grid.
function WallSpec.stencil(
	stamp: Canvas.Stamp,
	W: number,
	H: number,
	pixel: number,
	spacing: number,
	color: string,
	budget: number
): { Shape }
	local n = math.max(stamp.w, stamp.h)
	local g = Canvas.new(n)
	for _, c in stamp.cells do
		g.px[c[2] * n + c[1] + 1] = 1
	end
	local motif = Canvas.toRects(g)
	if #motif == 0 or budget <= 0 then
		return {}
	end
	local pu, pv = (stamp.w + spacing) * pixel, (stamp.h + spacing) * pixel
	local function reps(): (number, number)
		return math.max(1, math.floor(W / pu)), math.max(1, math.floor(H / pv))
	end
	local nx, ny = reps()
	while nx * ny * #motif > budget and (nx > 1 or ny > 1) do
		pu *= 1.25
		pv *= 1.25
		nx, ny = reps()
	end
	local out: { Shape } = {}
	if nx * ny * #motif > budget then
		return out
	end
	local mw, mh = stamp.w * pixel, stamp.h * pixel
	local gx, gy = (W - nx * pu) / 2, (H - ny * pv) / 2
	for j = 0, ny - 1 do
		for i = 0, nx - 1 do
			local ox = gx + i * pu + (pu - mw) / 2
			local oy = gy + j * pv + (pv - mh) / 2 + (if i % 2 == 1 then pv * 0.5 else 0)
			if oy + mh <= H + 1e-6 then
				for _, r in motif do
					rect(
						out,
						"rect",
						ox + (r.x + r.w / 2) * pixel,
						oy + (r.y + r.h / 2) * pixel,
						r.w * pixel,
						r.h * pixel,
						color,
						nil,
						nil,
						50
					)
				end
			end
		end
	end
	return out
end

function WallSpec.clip(shapes: { Shape }, r: Rect): { FracShape }
	local pw, ph = r.u1 - r.u0, r.v1 - r.v0
	local out: { FracShape } = {}
	if pw <= 0 or ph <= 0 then
		return out
	end
	for _, s in shapes do
		local ex, ey = s.w / 2, s.h / 2
		if s.rotation and s.rotation % 180 ~= 0 then
			local e = math.sqrt(ex * ex + ey * ey)
			ex, ey = e, e
		end
		if s.cx + ex > r.u0 and s.cx - ex < r.u1 and s.cy + ey > r.v0 and s.cy - ey < r.v1 then
			table.insert(out, {
				kind = s.kind,
				x = (s.cx - r.u0) / pw,
				y = (s.cy - r.v0) / ph,
				w = s.w / pw,
				h = s.h / ph,
				color = s.color,
				rotation = s.rotation,
				transparency = s.transparency,
				z = s.z,
			})
		end
	end
	return out
end

local function colorsOf(finish: any): Colors
	local base = finish.paint or finish.color or "#FFFFFF"
	local pc = finish.patternColor or Color.lerp(base, "#000000", 0.25)
	return {
		base = base,
		pattern = pc,
		second = finish.secondColor or Color.lerp(pc, "#FFFFFF", 0.35),
	}
end

local function seedOf(s: string): number
	local h = 7
	for i = 1, #s do
		h = (h * 31 + string.byte(s, i)) % 1000003
	end
	return h
end

-- W x H wall face (studs); panel = { along, bottom, w, h } (studs).
function WallSpec.wall(
	finish: any,
	W: number,
	H: number,
	panel: any,
	rc: any,
	stamps: { [string]: any }?,
	detail: string?
): Spec
	local c = colorsOf(finish)
	local face: Rect = {
		u0 = panel.along,
		v0 = H - (panel.bottom + panel.h),
		u1 = panel.along + panel.w,
		v1 = H - panel.bottom,
	}
	local all: { Shape } = {}
	local spec: Spec = { shapes = {} }
	if finish.treatment == "split" then
		local splitV = H * (1 - (finish.splitHeight or 0.4))
		rect(all, "rect", W / 2, splitV / 2, W, splitV, c.second, nil, nil, 0)
		rect(all, "rect", W / 2, splitV, W, math.min(0.15, H * 0.02), c.pattern, nil, nil, 60)
	elseif finish.treatment == "ombre" then
		local function at(v: number): string
			return Color.lerp(c.base, c.second, 1 - math.clamp(v / H, 0, 1))
		end
		spec.gradient = { top = at(face.v0), bottom = at(face.v1) }
	end
	local pattern = finish.pattern
	spec.material = WallSpec.wallMaterial(finish)
	-- brick_print uses the real Brick material: its texture is the brickwork
	if pattern ~= nil and pattern ~= "plain" and pattern ~= "brick_print" then
		local tile = rc.patternBaseStuds * (finish.patternScale or 1)
		local shapes = WallSpec.pattern(
			pattern,
			W,
			H,
			tile,
			c,
			rc.wallPatternBudget or rc.maxPatternFrames or 120,
			seedOf(pattern) + math.floor(W * 10 + H),
			detail
		)
		for _, s in shapes do
			table.insert(all, s)
		end
	end
	local st = finish.stencil and stamps and stamps[finish.stencil]
	if st then
		local pixel = (rc.stencilPixelStuds or 0.12) * (finish.stencilScale or 1)
		local color = if finish.treatment ~= nil then c.pattern else (finish.secondColor or c.pattern)
		for _, s in
			WallSpec.stencil(st, W, H, pixel, finish.stencilSpacing or 10, color, rc.stencilBudget or 200)
		do
			table.insert(all, s)
		end
	end
	spec.shapes = WallSpec.clip(all, face)
	return spec
end

function WallSpec.floor(finish: any, bbox: any, part: any, rc: any): Spec
	local spec: Spec = { shapes = {} }
	if finish.pattern == nil or finish.pattern == "none" then
		return spec
	end
	local W, H = bbox.x1 - bbox.x0, bbox.z1 - bbox.z0
	local c = colorsOf(finish)
	local tile = (rc.tileSize or 2) * (finish.patternScale or 1)
	local shapes = WallSpec.pattern(
		finish.pattern,
		W,
		H,
		tile,
		c,
		rc.floorPatternBudget or 200,
		seedOf(finish.pattern) + math.floor(W * 10 + H)
	)
	spec.shapes = WallSpec.clip(shapes, {
		u0 = part.x0 - bbox.x0,
		v0 = part.z0 - bbox.z0,
		u1 = part.x1 - bbox.x0,
		v1 = part.z1 - bbox.z0,
	})
	return spec
end

-- Inlay border: one strip per polygon edge, `inset` studs in from the wall,
-- `width` studs wide, spanning the edge minus the inset at both ends.
function WallSpec.border(polygon: { { number } }, border: any): { Strip }
	local out: { Strip } = {}
	local n = #polygon
	local inset, width = border.inset or 0, border.width or 0.75
	for i = 1, n do
		local p, q = polygon[i], polygon[i % n + 1]
		local dx, dz = q[1] - p[1], q[2] - p[2]
		local len = math.sqrt(dx * dx + dz * dz)
		if len > 1e-6 then
			local ux, uz = dx / len, dz / len
			local nx, nz = -uz, ux
			local mx, mz = (p[1] + q[1]) / 2, (p[2] + q[2]) / 2
			if not Walls.pointInPolygon(polygon, mx + nx * 0.01, mz + nz * 0.01) then
				nx, nz = -nx, -nz
			end
			local L = len - 2 * inset
			if L > width then
				local off = inset + width / 2
				table.insert(out, {
					cx = mx + nx * off,
					cz = mz + nz * off,
					length = L,
					width = width,
					angle = math.atan2(-dz, dx),
				})
			end
		end
	end
	return out
end

-- ------------------------------------------------------------------ wave 4: surfaces

--[[
	WallSpec.wallMaterial(finish) -> Enum.Material name for a wall panel
	    paint / wallpaper "Plaster", brick_print "Brick", wood_panel "Wood".
	WallSpec.trimProfile(kind "baseboard"|"crown", rc, detail?) -> { Step }
	    Step = { y0, y1, depth }: baseboard y from the floor up; crown y measured
	    DOWN from the top of the wall. 1 / 2 / 3 steps at low / med / high.
	WallSpec.wainscot(width, height, rc, detail?) -> { FacePart }
	    FacePart = { x0, x1, y0, y1, depth, role, lod } in panel space (x from the
	    panel's left edge as seen from inside, y from the floor), depth in studs
	    out of the wall face. Backing board + cap always; rails and stiles from
	    med; raised panels and a cap lip at high; stile pitch grows to respect
	    rc.lod.wainscotParts.
	WallSpec.floorDetail(finish, polygon, rc, detail?) -> FloorPlan
	    polygon in studs (XZ). FloorPlan = { baseMaterial, baseColor, parts = { FloorPart } }
	    FloorPart = { cx, cz, sx, sz, angle?, color, material, role } (studs, angle radians
	    about +Y). planks: staggered boards with per-board tone; herringbone: real
	    2:1 blocks; tiles / stone: tiles over grout; carpet: border band; concrete:
	    panel joints. Bounded by rc.lod.floorParts (coarsened until it fits).
]]

export type Step = { y0: number, y1: number, depth: number }
export type FacePart = {
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	depth: number,
	role: string,
	lod: number,
}
export type FloorPart = {
	cx: number,
	cz: number,
	sx: number,
	sz: number,
	angle: number?,
	color: string,
	material: string,
	role: string,
}
export type FloorPlan = { baseMaterial: string, baseColor: string, parts: { FloorPart } }

function WallSpec.wallMaterial(finish: any): string
	if finish.pattern == "brick_print" then
		return "Brick"
	elseif finish.pattern == "wood_panel" then
		return "Wood"
	end
	return "Plaster"
end

function WallSpec.trimProfile(kind: string, rc: any, detail: string?): { Step }
	local lvl = Detail.level(detail)
	local out: { Step } = {}
	if kind == "baseboard" then
		local h, d = rc.baseboardHeight, rc.baseboardDepth
		table.insert(out, { y0 = 0, y1 = h, depth = d })
		if lvl >= 2 then -- stepped cap
			table.insert(out, { y0 = h, y1 = h + h * 0.18, depth = d * 0.55 })
		end
		if lvl >= 3 then -- shoe moulding at the floor
			table.insert(out, { y0 = 0, y1 = h * 0.16, depth = d + d * 0.5 })
		end
	else
		local h, d = rc.crownHeight, rc.crownDepth
		if lvl <= 1 then
			table.insert(out, { y0 = 0, y1 = h, depth = d })
		else
			table.insert(out, { y0 = 0, y1 = h * 0.35, depth = d })
			table.insert(out, { y0 = h * 0.35, y1 = h * 0.75, depth = d * 0.68 })
			if lvl >= 3 then
				table.insert(out, { y0 = h * 0.75, y1 = h, depth = d * 0.38 })
			end
		end
	end
	return out
end

local function wainscotParts(W: number, H: number, rc: any, lvl: number, pitch: number): { FacePart }
	local lc = rc.lod
	local wd = rc.wainscotDepth
	local out: { FacePart } = {}
	local capH = math.min(0.12, H * 0.1)
	local function add(
		x0: number,
		x1: number,
		y0: number,
		y1: number,
		depth: number,
		role: string,
		lod: number
	)
		if x1 - x0 > 1e-3 and y1 - y0 > 1e-3 then
			table.insert(out, { x0 = x0, x1 = x1, y0 = y0, y1 = y1, depth = depth, role = role, lod = lod })
		end
	end
	add(0, W, 0, H, wd, "board", 1)
	add(0, W, H - capH, H, wd * 2, "cap", 1)
	if lvl >= 3 then
		add(0, W, H - capH * 0.35, H, wd * 2.6, "cap_lip", 3)
	end
	if lvl < 2 then
		return out
	end
	local rail = math.min(lc.railStuds, H * 0.15)
	local stile = lc.stileStuds
	local bottom = math.min(rc.baseboardHeight, H * 0.3)
	local topRail0 = H - capH - rail
	add(0, W, bottom, bottom + rail, wd * 1.5, "rail", 2)
	add(0, W, topRail0, H - capH, wd * 1.5, "rail", 2)
	local n = math.max(1, math.floor(W / pitch + 0.5))
	local step = W / n
	for k = 0, n do
		local x = math.clamp(k * step - stile / 2, 0, W - stile)
		add(x, x + stile, bottom + rail, topRail0, wd * 1.5, "stile", 2)
	end
	if lvl >= 3 then
		local m = lc.panelMarginStuds
		for k = 0, n - 1 do
			local x0 = math.max(0, k * step + stile / 2) + m
			local x1 = math.min(W, (k + 1) * step - stile / 2) - m
			add(x0, x1, bottom + rail + m, topRail0 - m, wd * 1.8, "raised_panel", 3)
		end
	end
	return out
end

function WallSpec.wainscot(W: number, H: number, rc: any, detail: string?): { FacePart }
	local lvl = Detail.level(detail)
	local budget = Detail.budget(rc.lod.wainscotParts, detail)
	local pitch = rc.lod.wainscotPitch
	local parts = wainscotParts(W, H, rc, lvl, pitch)
	for _ = 1, 30 do
		if #parts <= budget then
			break
		end
		pitch *= 1.25
		parts = wainscotParts(W, H, rc, lvl, pitch)
	end
	return parts
end

local function bboxOf(poly: { { number } }): (number, number, number, number)
	local x0: number, z0: number = math.huge, math.huge
	local x1: number, z1: number = -math.huge, -math.huge
	for _, v in poly do
		local vx: number, vz: number = v[1], v[2]
		x0, x1 = math.min(x0, vx), math.max(x1, vx)
		z0, z1 = math.min(z0, vz), math.max(z1, vz)
	end
	return x0, z0, x1, z1
end

local function rectInside(poly: { { number } }, x0: number, z0: number, x1: number, z1: number): boolean
	local e = 0.01
	return Walls.pointInPolygon(poly, x0 + e, z0 + e)
		and Walls.pointInPolygon(poly, x1 - e, z0 + e)
		and Walls.pointInPolygon(poly, x0 + e, z1 - e)
		and Walls.pointInPolygon(poly, x1 - e, z1 - e)
end

local function tone(base: string, steps: { number }, k: number): string
	local t = steps[(k - 1) % #steps + 1]
	if t < 0 then
		return Color.lerp(base, "#000000", -t)
	elseif t > 0 then
		return Color.lerp(base, "#FFFFFF", t)
	end
	return base
end

local function box(
	out: { FloorPart },
	x0: number,
	z0: number,
	x1: number,
	z1: number,
	color: string,
	material: string,
	role: string
)
	table.insert(out, {
		cx = (x0 + x1) / 2,
		cz = (z0 + z1) / 2,
		sx = x1 - x0,
		sz = z1 - z0,
		color = color,
		material = material,
		role = role,
	})
end

local TILE_MATERIAL: { [string]: string } =
	{ tile = "CeramicTiles", marble = "Marble", stone = "Slate", brick = "Brick" }

local function floorParts(finish: any, poly: { { number } }, rc: any, lc: any, scale: number): { FloorPart }
	local out: { FloorPart } = {}
	local style = finish.style
	local color = finish.color
	local gap = lc.boardGapStuds
	local bx0, bz0, bx1, bz1 = bboxOf(poly)
	local rand = rng(math.floor(bx1 * 13 + bz1 * 7) + #style)
	if style == "planks" then
		local pw = rc.plankWidth * scale
		local pl = rc.plankLength * scale
		local z = bz0
		local row = 0
		while z < bz1 - 1e-6 do
			local z1 = math.min(bz1, z + pw)
			for _, sp in Walls.scanSpans(poly, (z + z1) / 2) do
				local x = sp[1] - rand() * pl -- staggered seams
				while x < sp[2] - 1e-6 do
					local len = pl * (1 + (rand() * 2 - 1) * lc.plankLengthJitter)
					local x0, x1 = math.max(x, sp[1]), math.min(x + len, sp[2])
					if x1 - x0 > 0.1 and rectInside(poly, x0, z, x1, z1) then
						local k = #out + 1
						local c =
							tone(Color.jitter(color, rc.colorJitter, k * 7 + row), lc.toneSteps, k + row)
						box(out, x0 + gap / 2, z + gap / 2, x1 - gap / 2, z1 - gap / 2, c, "Wood", "board")
					end
					x += len
				end
			end
			row += 1
			z = z1
		end
	elseif style == "herringbone" then
		-- 2:1 herringbone: H blocks where (i - j) % 4 == 0, V blocks where == 3
		local cell = rc.herringboneBlock[2] * scale
		local ni = math.ceil((bx1 - bx0) / cell)
		local nj = math.ceil((bz1 - bz0) / cell)
		for j = -1, nj do
			for i = -1, ni do
				local d = (i - j) % 4
				if d == 0 or d == 3 then
					local x0, z0 = bx0 + i * cell, bz0 + j * cell
					local x1 = x0 + (if d == 0 then 2 * cell else cell)
					local z1 = z0 + (if d == 0 then cell else 2 * cell)
					if rectInside(poly, x0, z0, x1, z1) then
						local k = #out + 1
						local c = tone(Color.jitter(color, rc.colorJitter, k * 3), lc.toneSteps, k)
						box(out, x0 + gap / 2, z0 + gap / 2, x1 - gap / 2, z1 - gap / 2, c, "Wood", "block")
					end
				end
			end
		end
	elseif style == "tiles" or style == "stone" then
		local mat = TILE_MATERIAL[finish.material and finish.material.material or ""]
			or (if style == "tiles" then "CeramicTiles" else "Slate")
		local tw = rc.tileSize * scale * (if style == "stone" then 1.5 else 1)
		local td = rc.tileSize * scale
		local g = rc.groutWidth * (if style == "stone" then 1.5 else 1)
		local row = 0
		local z = bz0
		while z < bz1 - 1e-6 do
			local z1 = math.min(bz1, z + td)
			local off = if style == "stone" and row % 2 == 1 then tw / 2 else 0
			for _, sp in Walls.scanSpans(poly, (z + z1) / 2) do
				local x = sp[1] - off
				while x < sp[2] - 1e-6 do
					local x0, x1 = math.max(x, sp[1]), math.min(x + tw, sp[2])
					if x1 - x0 > 0.1 and rectInside(poly, x0, z, x1, z1) then
						local c = Color.jitter(color, rc.colorJitter * 0.6, #out + row * 31)
						box(out, x0 + g / 2, z + g / 2, x1 - g / 2, z1 - g / 2, c, mat, "tile")
					end
					x += tw
				end
			end
			row += 1
			z = z1
		end
	elseif style == "carpet" then
		local cb = lc.carpetBorder
		local c = Color.lerp(color, "#000000", cb.shade)
		for _, st in WallSpec.border(poly, { inset = cb.inset * scale, width = cb.width * scale }) do
			table.insert(out, {
				cx = st.cx,
				cz = st.cz,
				sx = st.length,
				sz = st.width,
				angle = st.angle,
				color = c,
				material = "Carpet",
				role = "border",
			})
		end
	elseif style == "concrete" then
		local P = lc.concretePanelStuds * scale
		local j = lc.jointStuds
		local c = Color.lerp(color, "#000000", 0.18)
		local z = bz0 + P
		while z < bz1 - 1e-6 do
			for _, sp in Walls.scanSpans(poly, z) do
				box(out, sp[1], z - j / 2, sp[2], z + j / 2, c, "Concrete", "joint")
			end
			z += P
		end
		-- joints along z: scan the transposed polygon
		local tp: { { number } } = {}
		for _, v in poly do
			table.insert(tp, { v[2], v[1] })
		end
		local x = bx0 + P
		while x < bx1 - 1e-6 do
			for _, sp in Walls.scanSpans(tp, x) do
				box(out, x - j / 2, sp[1], x + j / 2, sp[2], c, "Concrete", "joint")
			end
			x += P
		end
	end
	return out
end

function WallSpec.floorDetail(finish: any, poly: { { number } }, rc: any, detail: string?): FloorPlan
	local lc = rc.lod
	local style = finish.style
	local color = finish.color
	local plan: FloorPlan = { baseMaterial = "Wood", baseColor = color, parts = {} }
	if style == "planks" or style == "herringbone" then
		plan.baseMaterial = if style == "planks" then "WoodPlanks" else "Wood"
		plan.baseColor = Color.lerp(color, "#000000", 0.3) -- seams read darker
	elseif style == "tiles" or style == "stone" then
		plan.baseMaterial = "Concrete"
		plan.baseColor = Color.lerp(color, "#000000", 0.35) -- grout
	elseif style == "carpet" then
		plan.baseMaterial = "Carpet"
	elseif style == "concrete" then
		plan.baseMaterial = "Concrete"
	end
	local budget = Detail.budget(lc.floorParts, detail)
	if budget <= 0 then
		-- low detail: the textured material alone (planks / tiles keep their look)
		if style == "planks" then
			plan.baseColor = color
		elseif style == "tiles" or style == "stone" then
			plan.baseMaterial = TILE_MATERIAL[finish.material and finish.material.material or ""]
				or (if style == "tiles" then "CeramicTiles" else "Slate")
			plan.baseColor = color
		elseif style == "herringbone" then
			plan.baseColor = color
		end
		return plan
	end
	local scale = 1
	local parts = floorParts(finish, poly, rc, lc, scale)
	for _ = 1, 30 do
		if #parts <= budget then
			break
		end
		scale *= 1.25
		parts = floorParts(finish, poly, rc, lc, scale)
	end
	if #parts > budget then
		parts = {}
	end
	plan.parts = parts
	return plan
end

-- Structural parts one wall would get (panels + trim + wainscoting), for
-- panels = { { w, h, bottom } } in studs. GUI pattern shapes are bounded per
-- panel separately (rc.wallPatternBudget).
function WallSpec.wallPartCount(panels: { { number } }, finish: any, rc: any, detail: string?): number
	local n = 0
	local base = #WallSpec.trimProfile("baseboard", rc, detail)
	local crown = #WallSpec.trimProfile("crown", rc, detail)
	for _, pn in panels do
		local w, h, bottom = pn[1], pn[2], pn[3]
		n += 1
		if finish.baseboard ~= false and bottom < 1e-6 then
			n += base
		end
		if finish.crownMolding then
			n += crown
		end
		if finish.wainscoting and bottom < rc.wainscotHeight then
			n += #WallSpec.wainscot(w, math.min(bottom + h, rc.wainscotHeight), rc, detail)
		end
	end
	return n
end

-- The richest detail <= `detail` whose part count fits rc.lod.wallParts[that detail].
function WallSpec.wallDetail(panels: { { number } }, finish: any, rc: any, detail: string?): string
	for lvl = Detail.level(detail), 1, -1 do
		local d = Detail.NAMES[lvl]
		if
			lvl == 1
			or WallSpec.wallPartCount(panels, finish, rc, d) <= Detail.budget(rc.lod.wallParts, d)
		then
			return d
		end
	end
	return "low"
end

return WallSpec
