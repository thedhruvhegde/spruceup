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
export type Spec = { shapes: { FracShape }, gradient: { top: string, bottom: string }? }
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

local function generate(kind: string, W: number, H: number, t: number, c: Colors, seed: number): { Shape }
	local out: { Shape } = {}
	local pc = c.pattern
	if kind == "stripes" then
		local nx = cells(W, H, t, t)
		local cw = W / nx
		for i = 0, nx - 1 do
			rect(out, "rect", (i + 0.5) * cw, H / 2, cw * 0.4, H, pc)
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
						local sx = cw * (if kind == "damask" then 0.35 else 0.28)
						local sy = sx * (if kind == "damask" then 1.6 else 1)
						rect(out, "circle", cx + ox, cy, sx, sy, pc)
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
	seed: number
): ({ Shape }, number)
	if W <= 0 or H <= 0 or not table.find(WallSpec.PATTERNS, kind) then
		return {}, tile
	end
	local t = math.max(0.05, tile)
	local shapes = generate(kind, W, H, t, colors, seed)
	for _ = 1, 40 do
		if #shapes <= budget then
			break
		end
		t *= 1.25
		shapes = generate(kind, W, H, t, colors, seed)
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
	stamps: { [string]: any }?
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
	if pattern ~= nil and pattern ~= "plain" then
		local tile = rc.patternBaseStuds * (finish.patternScale or 1)
		local shapes = WallSpec.pattern(
			pattern,
			W,
			H,
			tile,
			c,
			rc.wallPatternBudget or rc.maxPatternFrames or 120,
			seedOf(pattern) + math.floor(W * 10 + H)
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

return WallSpec
