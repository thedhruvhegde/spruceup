--!strict
--[[
	Kit — tiny geometry DSL used by every procedural builder (pure, no Roblox).

	Item-local frame (studs): pivot at bottom centre; x in [-W/2, W/2],
	y in [0, H], z in [-D/2, D/2]. Front faces -Z (rotation 0), so wall and
	headboard sides are +Z. Ceiling items are authored in the same box; their
	attachment point is the top (y = H).

	PartSpec.size is always the WORLD axis-aligned bounding box of the part.
	The Roblox Builder converts it to Part.Size + orientation:
	  * cylinder: `axis` is the cylinder axis; the two other dims must match
	    (the diameter). Roblox cylinders run along local X, the Builder rotates.
	  * ball: uniform size.
	  * wedge: `facing` quarter-turns about +Y. facing 0 = full height at the
	    back (+Z) sloping down to the front (-Z).
]]

export type Shape = "block" | "cylinder" | "ball" | "wedge"
export type Axis = "x" | "y" | "z"

export type PartSpec = {
	slot: string,
	shape: Shape,
	size: { number }, -- {x, y, z} AABB, studs
	pos: { number }, -- {x, y, z} centre relative to the pivot
	axis: Axis?,
	facing: number?,
	emissive: boolean?, -- glows (Neon) while the item's light is on
	fixedColor: string?, -- "#RRGGBB" that slot recolouring never touches
	material: string?, -- MaterialKey override for this part only
	transparency: number?,
}

export type Opts = {
	emissive: boolean?,
	fixed: string?,
	mat: string?,
	alpha: number?,
}

export type Kit = {
	W: number,
	D: number,
	H: number,
	parts: { PartSpec },
	lightAnchor: { number }?,
	box: (
		slot: string,
		x0: number,
		y0: number,
		z0: number,
		x1: number,
		y1: number,
		z1: number,
		o: Opts?
	) -> (),
	cbox: (
		slot: string,
		cx: number,
		cy: number,
		cz: number,
		sx: number,
		sy: number,
		sz: number,
		o: Opts?
	) -> (),
	cyl: (slot: string, cx: number, cz: number, y0: number, y1: number, diam: number, o: Opts?) -> (),
	cylX: (slot: string, x0: number, x1: number, cy: number, cz: number, diam: number, o: Opts?) -> (),
	cylZ: (slot: string, z0: number, z1: number, cx: number, cy: number, diam: number, o: Opts?) -> (),
	ball: (slot: string, cx: number, cy: number, cz: number, diam: number, o: Opts?) -> (),
	wedge: (
		slot: string,
		x0: number,
		y0: number,
		z0: number,
		x1: number,
		y1: number,
		z1: number,
		facing: number,
		o: Opts?
	) -> (),
	legs4: (slot: string, inset: number, thick: number, y1: number, round: boolean?) -> (),
	light: (x: number, y: number, z: number) -> (),
}

export type Builder = (k: Kit) -> ()

local Kit = {}

local MIN = 0.05

local function apply(p: PartSpec, o: Opts?): PartSpec
	if o then
		p.emissive = o.emissive
		p.fixedColor = o.fixed
		p.material = o.mat
		p.transparency = o.alpha
	end
	return p
end

local function r3(v: number): number
	return math.round(v * 1000) / 1000
end

function Kit.new(w: number, d: number, h: number): Kit
	local parts: { PartSpec } = {}
	local k: Kit = nil :: any

	local function push(
		slot: string,
		shape: Shape,
		sx: number,
		sy: number,
		sz: number,
		cx: number,
		cy: number,
		cz: number,
		o: Opts?
	): PartSpec
		local p: PartSpec = {
			slot = slot,
			shape = shape,
			size = { r3(math.max(MIN, sx)), r3(math.max(MIN, sy)), r3(math.max(MIN, sz)) },
			pos = { r3(cx), r3(cy), r3(cz) },
		}
		apply(p, o)
		table.insert(parts, p)
		return p
	end

	local function box(
		slot: string,
		x0: number,
		y0: number,
		z0: number,
		x1: number,
		y1: number,
		z1: number,
		o: Opts?
	)
		local ax, bx = math.min(x0, x1), math.max(x0, x1)
		local ay, by = math.min(y0, y1), math.max(y0, y1)
		local az, bz = math.min(z0, z1), math.max(z0, z1)
		push(slot, "block", bx - ax, by - ay, bz - az, (ax + bx) / 2, (ay + by) / 2, (az + bz) / 2, o)
	end

	local function cbox(
		slot: string,
		cx: number,
		cy: number,
		cz: number,
		sx: number,
		sy: number,
		sz: number,
		o: Opts?
	)
		push(slot, "block", sx, sy, sz, cx, cy, cz, o)
	end

	local function cyl(slot: string, cx: number, cz: number, y0: number, y1: number, diam: number, o: Opts?)
		local ay, by = math.min(y0, y1), math.max(y0, y1)
		local dd = math.max(MIN, diam)
		local p = push(slot, "cylinder", dd, by - ay, dd, cx, (ay + by) / 2, cz, o)
		p.axis = "y"
	end

	local function cylX(slot: string, x0: number, x1: number, cy: number, cz: number, diam: number, o: Opts?)
		local ax, bx = math.min(x0, x1), math.max(x0, x1)
		local dd = math.max(MIN, diam)
		local p = push(slot, "cylinder", bx - ax, dd, dd, (ax + bx) / 2, cy, cz, o)
		p.axis = "x"
	end

	local function cylZ(slot: string, z0: number, z1: number, cx: number, cy: number, diam: number, o: Opts?)
		local az, bz = math.min(z0, z1), math.max(z0, z1)
		local dd = math.max(MIN, diam)
		local p = push(slot, "cylinder", dd, dd, bz - az, cx, cy, (az + bz) / 2, o)
		p.axis = "z"
	end

	local function ball(slot: string, cx: number, cy: number, cz: number, diam: number, o: Opts?)
		push(slot, "ball", diam, diam, diam, cx, cy, cz, o)
	end

	local function wedge(
		slot: string,
		x0: number,
		y0: number,
		z0: number,
		x1: number,
		y1: number,
		z1: number,
		facing: number,
		o: Opts?
	)
		local ax, bx = math.min(x0, x1), math.max(x0, x1)
		local ay, by = math.min(y0, y1), math.max(y0, y1)
		local az, bz = math.min(z0, z1), math.max(z0, z1)
		local p =
			push(slot, "wedge", bx - ax, by - ay, bz - az, (ax + bx) / 2, (ay + by) / 2, (az + bz) / 2, o)
		p.facing = facing % 4
	end

	local function legs4(slot: string, inset: number, thick: number, y1: number, round: boolean?)
		local x = w / 2 - inset - thick / 2
		local z = d / 2 - inset - thick / 2
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				if round then
					cyl(slot, sx * x, sz * z, 0, y1, thick)
				else
					cbox(slot, sx * x, y1 / 2, sz * z, thick, y1, thick)
				end
			end
		end
	end

	k = {
		W = w,
		D = d,
		H = h,
		parts = parts,
		lightAnchor = nil :: { number }?,
		box = box,
		cbox = cbox,
		cyl = cyl,
		cylX = cylX,
		cylZ = cylZ,
		ball = ball,
		wedge = wedge,
		legs4 = legs4,
		light = function(x: number, y: number, z: number)
			k.lightAnchor = { r3(x), r3(y), r3(z) }
		end,
	}
	return k
end

return Kit
