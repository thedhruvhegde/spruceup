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
	softGlow: boolean?, -- set by Shapes on big emissive faces: lit as a soft bright surface, not Neon
	lod: number?, -- wave 4: lowest detail level that emits this part (1 low, 2 med, 3 high)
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

export type Detail = "low" | "med" | "high"

export type Kit = {
	W: number,
	D: number,
	H: number,
	detail: Detail,
	level: number, -- 1 low, 2 med, 3 high
	roles: { [string]: string }, -- slot -> material role (Families.materialRole)
	at: (level: number, fn: () -> ()) -> (), -- runs fn (tagging its parts lod=level) when detail >= level
	hi: boolean, -- level >= 3
	med: boolean, -- level >= 2
	role: (slot: string) -> string,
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
	rbox: (
		slot: string,
		x0: number,
		y0: number,
		z0: number,
		x1: number,
		y1: number,
		z1: number,
		r: number,
		axis: Axis?,
		o: Opts?,
		topOnly: boolean?
	) -> (),
	bun: (slot: string, cx: number, cz: number, y0: number, y1: number, diam: number, o: Opts?) -> (),
	arcZ: (
		slot: string,
		cx: number,
		cy: number,
		r: number,
		a0: number,
		a1: number,
		n: number,
		diam: number,
		z0: number,
		z1: number,
		o: Opts?
	) -> (),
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

local LEVEL = { low = 1, med = 2, high = 3 }

function Kit.new(w: number, d: number, h: number, detail: Detail?, roles: { [string]: string }?): Kit
	local parts: { PartSpec } = {}
	local k: Kit = nil :: any
	local level = LEVEL[detail or "high"] or 3
	local curLod = 1
	local roleMap = roles or {}
	local SOFT = { fabric = true, velvet = true, knit = true, leather = true }
	local TUFT = { fabric = true, velvet = true, leather = true }

	-- true when the AABB lies inside the item box (flourishes never leave it)
	local function inside(x0: number, y0: number, z0: number, x1: number, y1: number, z1: number): boolean
		return x0 >= -w / 2 - 1e-6
			and x1 <= w / 2 + 1e-6
			and z0 >= -d / 2 - 1e-6
			and z1 <= d / 2 + 1e-6
			and y0 >= -1e-6
			and y1 <= h + 1e-6
	end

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
		p.lod = curLod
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
		-- high detail: turned legs (two bead collars) on slim upright wooden posts
		if
			level >= 3
			and roleMap[slot] == "wood"
			and dd >= 0.14
			and dd <= 0.5
			and by - ay >= 1.0
			and not (o and o.emissive)
		then
			local rd = dd * 1.4
			if inside(cx - rd / 2, ay, cz - rd / 2, cx + rd / 2, by, cz + rd / 2) then
				local old = curLod
				curLod = 3
				for _, t in { 0.22, 0.78 } do
					local y = ay + (by - ay) * t
					local q = push(slot, "cylinder", rd, 0.1, rd, cx, y, cz, o)
					q.axis = "y"
				end
				curLod = old
			end
		end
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
		-- high detail: a leafy ball becomes a cluster (satellite leaf balls on its skin)
		if level >= 3 and roleMap[slot] == "grass" and diam >= 0.45 and not (o and o.emissive) then
			local old = curLod
			curLod = 3
			local sd = diam * 0.42
			local r = diam * 0.4
			for i = 0, 4 do
				local a = i * 2 * math.pi / 5 + 0.3
				local sx, sy, sz =
					cx + math.cos(a) * r,
					cy + (if i % 2 == 0 then 0.18 else -0.05) * diam,
					cz + math.sin(a) * r
				if inside(sx - sd / 2, sy - sd / 2, sz - sd / 2, sx + sd / 2, sy + sd / 2, sz + sd / 2) then
					push(slot, "ball", sd, sd, sd, sx, sy, sz, o)
				end
			end
			local td = diam * 0.5
			if
				inside(
					cx - td / 2,
					cy + diam * 0.32 - td / 2,
					cz - td / 2,
					cx + td / 2,
					cy + diam * 0.32 + td / 2,
					cz + td / 2
				)
			then
				push(slot, "ball", td, td, td, cx, cy + diam * 0.32, cz, o)
			end
			curLod = old
		end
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

	-- Rounded box: the 4 edges parallel to `axis` (default "x") are rounded with
	-- radius r, built from two crossing blocks plus 4 edge cylinders (Roblox has
	-- no bevel, so this is how parts read soft). topOnly rounds just the 2 upper
	-- edges (axis "x" or "z"), which is cheaper and reads the same from above.
	local function rbox(
		slot: string,
		x0: number,
		y0: number,
		z0: number,
		x1: number,
		y1: number,
		z1: number,
		r: number,
		axis: Axis?,
		o: Opts?,
		topOnly: boolean?
	)
		local ax, bx = math.min(x0, x1), math.max(x0, x1)
		local ay, by = math.min(y0, y1), math.max(y0, y1)
		local az, bz = math.min(z0, z1), math.max(z0, z1)
		local a = axis or "x"
		local function edgeAt(cu: number, cv: number, rad: number)
			if a == "x" then
				cylX(slot, ax, bx, cu, cv, 2 * rad, o)
			elseif a == "y" then
				cyl(slot, cu, cv, ay, by, 2 * rad, o)
			else
				cylZ(slot, az, bz, cv, cu, 2 * rad, o)
			end
		end
		-- u, v are the two rounded dimensions
		local u0, u1, v0, v1
		if a == "x" then
			u0, u1, v0, v1 = ay, by, az, bz
		elseif a == "y" then
			u0, u1, v0, v1 = ax, bx, az, bz
		else
			u0, u1, v0, v1 = ay, by, ax, bx
		end
		local rr = math.min(r, (u1 - u0) / 2, (v1 - v0) / 2)
		if rr < 0.04 or level < 2 then
			-- low detail: one block (a fully round section becomes its core cylinder)
			if rr >= 0.04 and math.abs((u1 - u0) - 2 * rr) < 0.02 and math.abs((v1 - v0) - 2 * rr) < 0.02 then
				edgeAt((u0 + u1) / 2, (v0 + v1) / 2, rr)
				return
			end
			box(slot, ax, ay, az, bx, by, bz, o)
			return
		end
		local function emit(pu0: number, pu1: number, pv0: number, pv1: number)
			if pu1 - pu0 < 0.01 or pv1 - pv0 < 0.01 then
				return
			end
			if a == "x" then
				box(slot, ax, pu0, pv0, bx, pu1, pv1, o)
			elseif a == "y" then
				box(slot, pu0, ay, pv0, pu1, by, pv1, o)
			else
				box(slot, pv0, pu0, az, pv1, pu1, bz, o)
			end
		end
		local function edge(cu: number, cv: number)
			local old = curLod
			curLod = math.max(old, 2) -- rounding exists from medium detail up
			edgeAt(cu, cv, rr)
			curLod = old
		end
		-- high detail: upholstery. Piping along the rounded long edges of soft
		-- pieces, and tufting buttons on the main face of big fabric/leather ones.
		local role = roleMap[slot]
		if level >= 3 and role and SOFT[role] and a ~= "y" and not (o and o.emissive) then
			local old = curLod
			curLod = 3
			if rr >= 0.12 then
				local off = rr * 0.7071
				local corners = if topOnly
					then { { u1 - rr + off, v0 + rr - off }, { u1 - rr + off, v1 - rr + off } }
					else {
						{ u1 - rr + off, v0 + rr - off },
						{ u1 - rr + off, v1 - rr + off },
						{ u0 + rr - off, v0 + rr - off },
						{ u0 + rr - off, v1 - rr + off },
					}
				for _, c in corners do
					if a == "x" then
						local q =
							push(slot, "cylinder", bx - ax - 0.04, 0.07, 0.07, (ax + bx) / 2, c[1], c[2], o)
						q.axis = "x"
					else
						local q =
							push(slot, "cylinder", 0.07, 0.07, bz - az - 0.04, c[2], c[1], (az + bz) / 2, o)
						q.axis = "z"
					end
				end
			end
			if TUFT[role] then
				local dx, dy, dz = bx - ax, by - ay, bz - az
				local bd = 0.13
				if dy <= dz and dx >= 1.0 and dz >= 0.7 then
					-- buttons on the top face
					local n = math.clamp(math.floor(dx / 0.75), 1, 4)
					for i = 1, n do
						push(slot, "ball", bd, bd, bd, ax + i * dx / (n + 1), by - 0.035, (az + bz) / 2, o)
					end
				elseif dz < dy and dx >= 1.0 and dy >= 0.9 then
					-- buttons on the front (-Z) face
					local n = math.clamp(math.floor(dx / 0.75), 1, 4)
					for i = 1, n do
						push(
							slot,
							"ball",
							bd,
							bd,
							bd,
							ax + i * dx / (n + 1),
							(ay + by) / 2 + 0.1,
							az + 0.035,
							o
						)
					end
				end
			end
			curLod = old
		end
		if topOnly and a ~= "y" then
			emit(u0, u1 - rr, v0, v1)
			emit(u1 - rr, u1, v0 + rr, v1 - rr)
			edge(u1 - rr, v0 + rr)
			edge(u1 - rr, v1 - rr)
			return
		end
		emit(u0 + rr, u1 - rr, v0, v1)
		emit(u0, u0 + rr, v0 + rr, v1 - rr)
		emit(u1 - rr, u1, v0 + rr, v1 - rr)
		for _, cu in { u0 + rr, u1 - rr } do
			for _, cv in { v0 + rr, v1 - rr } do
				edge(cu, cv)
			end
		end
	end

	-- A round "bun" foot or knob: a short cylinder with a ball-rounded bottom.
	local function bun(slot: string, cx: number, cz: number, y0: number, y1: number, diam: number, o: Opts?)
		local hgt = y1 - y0
		local dd = math.min(diam, 2 * hgt)
		if level < 2 then
			cyl(slot, cx, cz, y0, y1, diam, o)
			return
		end
		cyl(slot, cx, cz, y0 + dd / 2, y1, diam, o)
		ball(slot, cx, y0 + dd / 2, cz, dd, o)
	end

	-- A tube bent along an arc in the front (XY) plane: n overlapping z-axis discs
	-- of diameter `diam` whose centres lie on the circle (cx, cy, r) from angle a0
	-- to a1 (radians, 0 = +x, pi/2 = up). Reads as a smooth rounded hoop.
	local function arcZ(
		slot: string,
		cx: number,
		cy: number,
		r: number,
		a0: number,
		a1: number,
		n: number,
		diam: number,
		z0: number,
		z1: number,
		o: Opts?
	)
		local count = if level < 2
			then math.max(3, math.ceil(n / 3))
			elseif level < 3 then math.max(3, math.ceil(n * 0.6))
			else math.max(2, n)
		for i = 0, count - 1 do
			local a = a0 + (a1 - a0) * i / (count - 1)
			cylZ(slot, z0, z1, cx + math.cos(a) * r, cy + math.sin(a) * r, diam, o)
		end
	end

	local function at(lv: number, fn: () -> ())
		if level >= lv then
			local old = curLod
			curLod = math.max(old, lv)
			fn()
			curLod = old
		end
	end

	k = {
		W = w,
		D = d,
		H = h,
		detail = (detail or "high") :: Detail,
		level = level,
		roles = roleMap,
		at = at,
		hi = level >= 3,
		med = level >= 2,
		role = function(slot: string): string
			return roleMap[slot] or "plastic"
		end,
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
		rbox = rbox,
		bun = bun,
		arcZ = arcZ,
		light = function(x: number, y: number, z: number)
			k.lightAnchor = { r3(x), r3(y), r3(z) }
		end,
	}
	return k
end

return Kit
