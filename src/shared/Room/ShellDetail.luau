--!strict
--[[
	Room/ShellDetail — pure part specs that dress the room shell (wave 4):
	doors, window surrounds, wall caps, exterior finishes, ceiling beams /
	ribs / coffers / rafters, stair nosing, platform and mezzanine edging, and
	small believable details (light switch, outlets, radiator or vent).
	Room/Renderer turns every spec into one Part; nothing here touches Roblox.

	ShellDetail.style(template) -> Style            template.shell over the defaults
	ShellDetail.shell(geo, style, limits, detail, opts?) -> { Spec }   independent of items
	ShellDetail.small(geo, style, room, catalog, limits, detail) -> { Spec }
	    small details; they yield to the room: never in front of a door (the door
	    keep-clear zone), never on an opening, never overlapping a wall item, and
	    a radiator never overlaps a floor item, stairs or a raised level.
	ShellDetail.ceilingRose(heightStuds, detail) -> { Spec }   for ceiling lights (item-local)
	ShellDetail.levelOf(detail) -> 1 | 2 | 3       "low" | "med"/"medium" | "high"
	ShellDetail.MATERIALS                          every Enum.Material name used
	ShellDetail.count(specs) -> number

	Spec = {
	  name: string,        "Wall*" names fade with the wall in the camera cutaway,
	                       "Ceiling" names fade with the ceiling
	  shape: "block" | "cylinder",
	  size: {x, y, z},     studs, in the spec's own frame
	  pos: {x, y, z},      room-local studs (floor top y = 0)
	  xAxis: {x, y, z},    unit; CFrame.fromMatrix(pos, xAxis, yAxis)
	  yAxis: {x, y, z},
	  color: "#RRGGBB",
	  material: string,    an Enum.Material name
	  transparency: number?,
	  wallIndex: number?,  the wall the part belongs to (cutaway)
	  lod: 1 | 2 | 3,      kept when lod <= level
	}
	Wall frame: x along the wall (a -> b), y up, z = the inward normal. The
	wall occupies z in [-t, 0] (t = limits.wallThicknessStuds), the inner face
	is z = 0 and the room is z > 0.

	limits.shellDetail (data/limits.json):
	  { density = 0..1 (0 = no small details), outletSpacingStuds,
	    switchHeightStuds, outletHeightStuds }

	Styles (template "shell" block, all optional):
	  door      "panel" | "plank" | "arched_oak" | "hatch" | "glazed" | "slatted" | "none"
	  exterior  "siding" | "stone" | "hull" | "glass" | "brick" | "stucco" | "shingle" | "concrete"
	  ceiling   "beams" | "ribs" | "coffers" | "rafters" | "dome_ribs" | "none"
	  heater    "radiator" | "vent" | "none"
	  trim      "#RRGGBB" cap / casing colour
]]

local Types = require("../Types")
local Grid = require("../Placement/Grid")
local Geometry = require("./Geometry")
local Validate = require("../Placement/Validate")

type Geo = Geometry.Geometry
type Wall = Geometry.Wall

export type V3 = { x: number, y: number, z: number }
export type Spec = {
	name: string,
	shape: string,
	size: V3,
	pos: V3,
	xAxis: V3,
	yAxis: V3,
	color: string,
	material: string,
	transparency: number?,
	wallIndex: number?,
	lod: number,
}
export type Style = { door: string, exterior: string, ceiling: string, heater: string, trim: string }

local ShellDetail = {}

ShellDetail.MATERIALS = {
	"Wood",
	"WoodPlanks",
	"Metal",
	"DiamondPlate",
	"Glass",
	"Brick",
	"Cobblestone",
	"Slate",
	"Plaster",
	"Concrete",
	"RoofShingles",
	"SmoothPlastic",
	"Neon",
	"Marble",
	"Fabric",
}

local DEFAULT_STYLE: Style =
	{ door = "panel", exterior = "stucco", ceiling = "none", heater = "none", trim = "#E8E1D4" }

local EXTERIOR: { [string]: { material: string, color: string, accent: string } } = {
	siding = { material = "WoodPlanks", color = "#B7A07E", accent = "#8E7656" },
	stone = { material = "Cobblestone", color = "#8C877E", accent = "#6E6A62" },
	hull = { material = "Metal", color = "#9AA3AD", accent = "#5C6670" },
	glass = { material = "Brick", color = "#A0553F", accent = "#2F4F3F" },
	brick = { material = "Brick", color = "#9C4F3A", accent = "#7A3B2B" },
	stucco = { material = "Plaster", color = "#E4DCCD", accent = "#B8AE9C" },
	shingle = { material = "RoofShingles", color = "#8A9AA4", accent = "#EDE8DF" },
	concrete = { material = "Concrete", color = "#9E9E98", accent = "#7C7C77" },
}

function ShellDetail.levelOf(detail: string?): number
	if detail == "low" then
		return 1
	elseif detail == "high" then
		return 3
	end
	return 2 -- "med" / "medium" / nil
end

function ShellDetail.style(template: any): Style
	local s = table.clone(DEFAULT_STYLE)
	local raw = type(template) == "table" and template.shell or nil
	if type(raw) == "table" then
		for k, v in raw do
			if type(v) == "string" and (s :: any)[k] ~= nil then
				(s :: any)[k] = v
			end
		end
	end
	return s
end

function ShellDetail.count(specs: { Spec }): number
	return #specs
end

-- ------------------------------------------------------------ vector helpers

local function v(x: number, y: number, z: number): V3
	return { x = x, y = y, z = z }
end
local UP = v(0, 1, 0)

local function add(a: V3, b: V3): V3
	return v(a.x + b.x, a.y + b.y, a.z + b.z)
end
local function mul(a: V3, k: number): V3
	return v(a.x * k, a.y * k, a.z * k)
end
local function len(a: V3): number
	return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
end
local function unit(a: V3): V3
	local l = len(a)
	return if l > 1e-9 then mul(a, 1 / l) else v(1, 0, 0)
end
local function cross(a: V3, b: V3): V3
	return v(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
end

type Ctx = { out: { Spec }, level: number }

local function emit(ctx: Ctx, s: Spec)
	if s.lod <= ctx.level and s.size.x > 1e-3 and s.size.y > 1e-3 and s.size.z > 1e-3 then
		table.insert(ctx.out, s)
	end
end

-- A wall's frame in studs.
type WF = { o: V3, dir: V3, n: V3, wall: Wall }

local function frameOf(wall: Wall, u: number): WF
	return {
		o = v(wall.a.x * u, 0, wall.a.z * u),
		dir = v(wall.dir.x, 0, wall.dir.z),
		n = v(wall.normal.x, 0, wall.normal.z),
		wall = wall,
	}
end

-- Block in a wall frame: centre at (along, up, inward) studs, size {along, up, depth}.
local function onWall(
	ctx: Ctx,
	f: WF,
	name: string,
	along: number,
	up: number,
	inward: number,
	size: V3,
	color: string,
	material: string,
	lod: number,
	transparency: number?
)
	emit(ctx, {
		name = name,
		shape = "block",
		size = size,
		pos = add(add(add(f.o, mul(f.dir, along)), mul(UP, up)), mul(f.n, inward)),
		xAxis = f.dir,
		yAxis = UP,
		color = color,
		material = material,
		transparency = transparency,
		wallIndex = f.wall.index,
		lod = lod,
	})
end

-- Beam between two points p0 -> p1 (studs), `width` across (horizontal, perpendicular), `th` thick.
local function beam(
	ctx: Ctx,
	name: string,
	p0: V3,
	p1: V3,
	width: number,
	th: number,
	color: string,
	material: string,
	lod: number
)
	local d = v(p1.x - p0.x, p1.y - p0.y, p1.z - p0.z)
	local l = len(d)
	if l < 1e-3 then
		return
	end
	local x = unit(d)
	local side = cross(UP, x)
	if len(side) < 1e-6 then
		side = v(1, 0, 0)
	end
	side = unit(side)
	local y = unit(cross(x, side)) -- up-ish, perpendicular to the beam
	if y.y < 0 then
		y = mul(y, -1)
	end
	emit(ctx, {
		name = name,
		shape = "block",
		size = v(l, th, width),
		pos = mul(add(p0, p1), 0.5),
		xAxis = x,
		yAxis = y,
		color = color,
		material = material,
		lod = lod,
	})
end

-- Solid strips of a wall (grid along, grid heights) between openings, with
-- extra cuts every `step` grid where the top is not flat.
local function strips(
	geo: Geo,
	wall: Wall,
	step: number
): { { x0: number, x1: number, h0: number, h1: number, opening: any } }
	local cuts: { number } = { 0, wall.length }
	for _, o in wall.openings do
		table.insert(cuts, o.offset)
		table.insert(cuts, o.offset + o.width)
	end
	local flat = math.abs(wall.height - wall.heightEnd) < 1e-6 and not Geometry.wallCurved(geo, wall)
	if not flat and step > 0 then
		local x = step
		while x < wall.length - 1e-3 do
			table.insert(cuts, x)
			x += step
		end
	end
	table.sort(cuts)
	local out = {}
	for i = 1, #cuts - 1 do
		local x0, x1 = cuts[i], cuts[i + 1]
		if x1 - x0 > 1e-3 then
			local mid = (x0 + x1) / 2
			local opening = nil
			for _, o in wall.openings do
				if mid > o.offset and mid < o.offset + o.width then
					opening = o
				end
			end
			table.insert(out, {
				x0 = x0,
				x1 = x1,
				h0 = Geometry.wallHeightAt(geo, wall, x0),
				h1 = Geometry.wallHeightAt(geo, wall, x1),
				opening = opening,
			})
		end
	end
	return out
end

-- ------------------------------------------------------------ doors

local function door(
	ctx: Ctx,
	f: WF,
	o: Geometry.Opening,
	style: Style,
	t: number,
	u: number,
	halfWall: boolean
)
	local x0, x1 = o.offset * u, (o.offset + o.width) * u
	local w, h = x1 - x0, o.height * u
	local cx = (x0 + x1) / 2
	local trim = style.trim
	local cas = 0.3
	-- casing (interior), threshold
	onWall(ctx, f, "WallCasing", x0 - cas / 2, (h + cas) / 2, 0.04, v(cas, h + cas, 0.08), trim, "Wood", 1)
	onWall(ctx, f, "WallCasing", x1 + cas / 2, (h + cas) / 2, 0.04, v(cas, h + cas, 0.08), trim, "Wood", 1)
	if not halfWall then
		onWall(ctx, f, "WallCasing", cx, h + cas / 2, 0.04, v(w + 2 * cas, cas, 0.08), trim, "Wood", 1)
		-- exterior casing
		onWall(
			ctx,
			f,
			"WallCasing",
			x0 - cas / 2,
			(h + cas) / 2,
			-t - 0.04,
			v(cas, h + cas, 0.08),
			trim,
			"Wood",
			3
		)
		onWall(
			ctx,
			f,
			"WallCasing",
			x1 + cas / 2,
			(h + cas) / 2,
			-t - 0.04,
			v(cas, h + cas, 0.08),
			trim,
			"Wood",
			3
		)
		onWall(ctx, f, "WallCasing", cx, h + cas / 2, -t - 0.04, v(w + 2 * cas, cas, 0.08), trim, "Wood", 3)
	end
	onWall(ctx, f, "Threshold", cx, 0.03, -t / 2, v(w, 0.06, t + 0.1), "#8A6A4A", "Wood", 2)
	if style.door == "none" or halfWall then
		return
	end
	local leafT = 0.15
	local z = -t / 2
	local face = z + leafT / 2 + 0.02 -- interior face of the leaf
	local lw, lh = w - 0.04, h - 0.04
	local metal = "#3A3A3A"
	local function leaf(color: string, material: string, transparency: number?)
		onWall(ctx, f, "WallDoor", cx, lh / 2, z, v(lw, lh, leafT), color, material, 1, transparency)
	end
	local function handle(atAlong: number, hy: number, color: string)
		onWall(ctx, f, "WallDoorHandle", atAlong, hy, face + 0.02, v(0.14, 0.45, 0.04), color, "Metal", 2) -- escutcheon
		onWall(
			ctx,
			f,
			"WallDoorHandle",
			atAlong - 0.12,
			hy + 0.08,
			face + 0.1,
			v(0.32, 0.06, 0.06),
			color,
			"Metal",
			2
		) -- lever
		onWall(
			ctx,
			f,
			"WallDoorHandle",
			atAlong,
			hy,
			z - leafT / 2 - 0.04,
			v(0.14, 0.45, 0.04),
			color,
			"Metal",
			3
		)
	end
	local function hinges(color: string)
		for _, fr in { 0.12, 0.5, 0.88 } do
			onWall(ctx, f, "WallDoorHinge", x0 + 0.05, lh * fr, face, v(0.08, 0.35, 0.06), color, "Metal", 3)
		end
	end
	local latch = x1 - 0.35
	local hy = math.min(3, lh * 0.45)
	if style.door == "plank" then
		leaf("#8A5A36", "WoodPlanks")
		for i = 1, 3 do
			onWall(
				ctx,
				f,
				"WallDoor",
				x0 + lw * i / 4,
				lh / 2,
				face + 0.01,
				v(0.05, lh - 0.2, 0.02),
				"#5E3B22",
				"Wood",
				2
			)
		end
		for _, fr in { 0.15, 0.85 } do
			onWall(
				ctx,
				f,
				"WallDoor",
				cx,
				lh * fr,
				face + 0.03,
				v(lw - 0.2, 0.25, 0.05),
				"#6E4628",
				"Wood",
				2
			) -- ledges
		end
		beam(
			ctx,
			"WallDoor",
			add(f.o, add(mul(f.dir, x0 + 0.3), add(mul(UP, lh * 0.15), mul(f.n, face + 0.05)))),
			add(f.o, add(mul(f.dir, x1 - 0.3), add(mul(UP, lh * 0.85), mul(f.n, face + 0.05)))),
			0.04,
			0.22,
			"#6E4628",
			"Wood",
			3
		) -- Z brace
		handle(latch, hy, metal)
		hinges(metal)
	elseif style.door == "arched_oak" then
		leaf("#5C3A21", "Wood")
		-- stepped arch infill in the top corners (stone)
		for i = 1, 3 do
			local s = lw * (0.18 - 0.05 * (i - 1))
			local y = lh - 0.25 * i + 0.125
			onWall(
				ctx,
				f,
				"WallArch",
				x0 + s / 2,
				y,
				z + leafT / 2 + 0.03,
				v(s, 0.25, 0.06),
				"#8C877E",
				"Slate",
				2
			)
			onWall(
				ctx,
				f,
				"WallArch",
				x1 - s / 2,
				y,
				z + leafT / 2 + 0.03,
				v(s, 0.25, 0.06),
				"#8C877E",
				"Slate",
				2
			)
		end
		for _, fr in { 0.25, 0.7 } do
			onWall(
				ctx,
				f,
				"WallDoorStrap",
				cx,
				lh * fr,
				face + 0.02,
				v(lw - 0.1, 0.18, 0.04),
				"#2B2B2B",
				"Metal",
				2
			)
		end
		for i = 1, 6 do
			onWall(
				ctx,
				f,
				"WallDoorStud",
				x0 + lw * i / 7,
				lh * 0.25,
				face + 0.05,
				v(0.08, 0.08, 0.04),
				"#1E1E1E",
				"Metal",
				3
			)
		end
		onWall(ctx, f, "WallDoorHandle", latch, hy, face + 0.05, v(0.4, 0.4, 0.05), "#2B2B2B", "Metal", 2) -- ring
		hinges("#2B2B2B")
	elseif style.door == "hatch" then
		local half = lw / 2
		onWall(
			ctx,
			f,
			"WallDoor",
			x0 + 0.02 + half / 2,
			lh / 2,
			z,
			v(half - 0.02, lh, leafT),
			"#8E98A3",
			"DiamondPlate",
			1
		)
		onWall(
			ctx,
			f,
			"WallDoor",
			x1 - 0.02 - half / 2,
			lh / 2,
			z,
			v(half - 0.02, lh, leafT),
			"#8E98A3",
			"DiamondPlate",
			1
		)
		onWall(ctx, f, "WallDoorSeam", cx, lh / 2, face, v(0.06, lh, 0.03), "#3C444C", "Metal", 2)
		onWall(ctx, f, "WallDoorLight", cx, h + 0.45, 0.06, v(w * 0.6, 0.12, 0.05), "#5FD3FF", "Neon", 2)
		for i = 0, 3 do
			onWall(
				ctx,
				f,
				"WallDoorStripe",
				x0 - 0.15,
				0.4 + i * 0.9,
				0.09,
				v(0.3, 0.35, 0.03),
				"#F2C230",
				"SmoothPlastic",
				3
			)
			onWall(
				ctx,
				f,
				"WallDoorStripe",
				x1 + 0.15,
				0.4 + i * 0.9,
				0.09,
				v(0.3, 0.35, 0.03),
				"#F2C230",
				"SmoothPlastic",
				3
			)
		end
		onWall(
			ctx,
			f,
			"WallDoorHandle",
			cx + 0.25,
			hy,
			face + 0.03,
			v(0.08, 0.7, 0.06),
			"#2A3036",
			"Metal",
			2
		)
	elseif style.door == "glazed" then
		local fr = 0.25
		local green = "#2F4F3F"
		onWall(ctx, f, "WallDoor", x0 + fr / 2, lh / 2, z, v(fr, lh, leafT), green, "Metal", 1)
		onWall(ctx, f, "WallDoor", x1 - fr / 2, lh / 2, z, v(fr, lh, leafT), green, "Metal", 1)
		onWall(ctx, f, "WallDoor", cx, lh - fr / 2, z, v(lw, fr, leafT), green, "Metal", 1)
		onWall(ctx, f, "WallDoor", cx, fr * 2, z, v(lw, fr * 4, leafT), green, "Metal", 1) -- kick panel
		onWall(
			ctx,
			f,
			"WallDoorGlass",
			cx,
			(lh + fr * 3) / 2,
			z,
			v(lw - 2 * fr, lh - fr * 5, 0.05),
			"#CFE7EE",
			"Glass",
			1,
			0.55
		)
		onWall(ctx, f, "WallDoor", cx, (lh + fr * 3) / 2, z, v(0.08, lh - fr * 5, leafT), green, "Metal", 2)
		onWall(ctx, f, "WallDoor", cx, lh * 0.55, z, v(lw - 2 * fr, 0.08, leafT), green, "Metal", 2)
		handle(latch, hy, "#C9C9C9")
		hinges(green)
	elseif style.door == "slatted" then
		local fr = 0.25
		local c = "#E9E1D0"
		onWall(ctx, f, "WallDoor", x0 + fr / 2, lh / 2, z, v(fr, lh, leafT), c, "Wood", 1)
		onWall(ctx, f, "WallDoor", x1 - fr / 2, lh / 2, z, v(fr, lh, leafT), c, "Wood", 1)
		onWall(ctx, f, "WallDoor", cx, lh - fr / 2, z, v(lw, fr, leafT), c, "Wood", 1)
		onWall(ctx, f, "WallDoor", cx, fr / 2, z, v(lw, fr, leafT), c, "Wood", 1)
		-- low: a solid infill; med+: slats with gaps
		onWall(
			ctx,
			f,
			"WallDoor",
			cx,
			lh / 2,
			z,
			v(lw - 2 * fr, lh - 2 * fr, 0.05),
			"#D8CDB6",
			"WoodPlanks",
			1
		)
		local n = 9
		for i = 1, n do
			local y = fr + (lh - 2 * fr) * (i - 0.5) / n
			onWall(
				ctx,
				f,
				"WallDoorSlat",
				cx,
				y,
				z + 0.06,
				v(lw - 2 * fr, (lh - 2 * fr) / n * 0.6, 0.04),
				c,
				"Wood",
				2
			)
		end
		handle(latch, hy, "#B08D57")
		hinges("#B08D57")
	else -- "panel"
		leaf("#F1ECE2", "Wood")
		local pw, ph = (lw - 0.6) / 2, (lh - 0.9) / 2
		for col = 0, 1 do
			for row = 0, 1 do
				local px = x0 + 0.22 + pw / 2 + col * (pw + 0.16)
				local py = 0.3 + ph / 2 + row * (ph + 0.3)
				onWall(ctx, f, "WallDoorPanel", px, py, face + 0.015, v(pw, ph, 0.03), "#E6DFD2", "Wood", 2)
				onWall(
					ctx,
					f,
					"WallDoorPanel",
					px,
					py,
					face + 0.035,
					v(pw - 0.25, ph - 0.25, 0.03),
					"#F1ECE2",
					"Wood",
					3
				)
			end
		end
		handle(latch, hy, "#B8A06A")
		hinges("#B8A06A")
	end
end

-- ------------------------------------------------------------ windows

-- Apron and casing around windows (Decor's window spec draws frame, mullions,
-- glass, treatments and an interior sill; we add the sill only without Decor).
local function windowTrim(ctx: Ctx, f: WF, o: Geometry.Opening, style: Style, u: number, withSill: boolean)
	local x0, x1 = o.offset * u, (o.offset + o.width) * u
	local y0, y1 = o.sill * u, (o.sill + o.height) * u
	local cx, w = (x0 + x1) / 2, x1 - x0
	local trim = style.trim
	if withSill then
		onWall(ctx, f, "WallSill", cx, y0 - 0.06, 0.12, v(w + 0.5, 0.12, 0.3), trim, "Wood", 1)
	end
	onWall(ctx, f, "WallApron", cx, y0 - 0.3, 0.03, v(w + 0.2, 0.36, 0.06), trim, "Wood", 2)
	onWall(ctx, f, "WallCasing", x0 - 0.12, (y0 + y1) / 2, 0.03, v(0.24, y1 - y0, 0.06), trim, "Wood", 2)
	onWall(ctx, f, "WallCasing", x1 + 0.12, (y0 + y1) / 2, 0.03, v(0.24, y1 - y0, 0.06), trim, "Wood", 2)
	onWall(ctx, f, "WallCasing", cx, y1 + 0.12, 0.03, v(w + 0.48, 0.24, 0.06), trim, "Wood", 2)
end

-- ------------------------------------------------------------ walls: caps and exterior

local function wallCapsAndExterior(ctx: Ctx, geo: Geo, f: WF, style: Style, t: number, u: number)
	local wall = f.wall
	local ext = EXTERIOR[style.exterior] or EXTERIOR.stucco
	local material = ext.material
	if style.exterior == "glass" and not wall.glass then
		material = "Brick"
	end
	local capStep = if ctx.level >= 2 then 2 else 8
	for _, s in strips(geo, wall, capStep) do
		local a0, a1 = s.x0 * u, s.x1 * u
		local h0, h1 = s.h0 * u, s.h1 * u
		-- cap trim over the cut top of the wall (follows slopes)
		local p0 = add(add(f.o, mul(f.dir, a0)), add(mul(UP, h0), mul(f.n, -t / 2)))
		local p1 = add(add(f.o, mul(f.dir, a1)), add(mul(UP, h1), mul(f.n, -t / 2)))
		local d = v(p1.x - p0.x, p1.y - p0.y, p1.z - p0.z)
		local l = len(d)
		if l > 1e-3 then
			local x = unit(d)
			local y = unit(cross(f.n, x))
			if y.y < 0 then
				y = mul(y, -1)
			end
			emit(ctx, {
				name = "WallCap",
				shape = "block",
				size = v(l + 0.02, 0.12, t + 0.14),
				pos = add(mul(add(p0, p1), 0.5), mul(y, 0.06)),
				xAxis = x,
				yAxis = y,
				color = style.trim,
				material = "Wood",
				wallIndex = wall.index,
				lod = 1,
			})
		end
		-- exterior finish on the outside face, up to the strip's lower top
		local top = math.min(h0, h1)
		local opening = s.opening
		local function extRect(y0: number, y1: number)
			if y1 - y0 > 1e-3 then
				onWall(
					ctx,
					f,
					"WallExterior",
					(a0 + a1) / 2,
					(y0 + y1) / 2,
					-t - 0.05,
					v(a1 - a0, y1 - y0, 0.1),
					ext.color,
					material,
					1
				)
			end
		end
		if wall.glass then
			-- glass walls: framing instead of cladding
			if opening == nil then
				onWall(
					ctx,
					f,
					"WallMullion",
					a0 + 0.06,
					top / 2,
					-t / 2,
					v(0.12, top, t + 0.12),
					ext.accent,
					"Metal",
					1
				)
				onWall(
					ctx,
					f,
					"WallMullion",
					(a0 + a1) / 2,
					top * 0.45,
					-t / 2,
					v(a1 - a0, 0.1, t + 0.1),
					ext.accent,
					"Metal",
					2
				)
			end
		elseif opening then
			extRect(0, math.min(opening.sill * u, top))
			extRect(math.max((opening.sill + opening.height) * u, 0), top)
		else
			extRect(0, top)
		end
	end
	if wall.glass then
		-- vertical mullions every ~3 studs
		local n = math.floor(wall.length * u / 3)
		for i = 1, n - 1 do
			local a = wall.length * u * i / n
			local h = Geometry.wallHeightAt(geo, wall, a / u) * u
			onWall(ctx, f, "WallMullion", a, h / 2, -t / 2, v(0.1, h, t + 0.1), ext.accent, "Metal", 2)
		end
		return
	end
	-- accents: corner boards / quoins / seams / soldier course / plinth
	local hA = wall.height * u
	if style.exterior == "stone" then
		-- quoins only on real corners (the wall turns more than 45 degrees at its start)
		local prev: Wall? = nil
		for _, w in geo.walls do
			if w.index == (if wall.index == 1 then #geo.walls else wall.index - 1) then
				prev = w
			end
		end
		local turn = if prev then (prev :: Wall).dir.x * wall.dir.x + (prev :: Wall).dir.z * wall.dir.z else 1
		if turn < 0.7 then
			local i, y = 0, 0
			while y < hA - 1.2 do
				local wq = if i % 2 == 0 then 1.0 else 0.6
				onWall(
					ctx,
					f,
					"WallQuoin",
					wq / 2 - t,
					y + 0.6,
					-t - 0.12,
					v(wq, 1.1, 0.14),
					ext.accent,
					"Slate",
					2
				)
				y += 1.2
				i += 1
			end
		end
	elseif style.exterior == "hull" then
		local n = math.floor(wall.length * u / 4)
		for i = 1, n do
			local a = wall.length * u * i / (n + 1)
			local h = Geometry.wallHeightAt(geo, wall, a / u) * u
			onWall(ctx, f, "WallSeam", a, h / 2, -t - 0.11, v(0.12, h, 0.04), ext.accent, "Metal", 2)
		end
	elseif style.exterior == "siding" or style.exterior == "shingle" then
		onWall(
			ctx,
			f,
			"WallCornerBoard",
			0.15 - t,
			hA / 2,
			-t - 0.12,
			v(0.3 + t, hA, 0.08),
			ext.accent,
			"Wood",
			2
		)
		if style.exterior == "siding" and ctx.level >= 3 then
			local y = 0.5
			while y < math.min(wall.height, wall.heightEnd) * u - 0.2 do
				for _, s in strips(geo, wall, 0) do
					local inOpening = s.opening ~= nil
						and y > s.opening.sill * u - 0.05
						and y < (s.opening.sill + s.opening.height) * u + 0.05
					if not inOpening then
						onWall(
							ctx,
							f,
							"WallSidingLap",
							(s.x0 + s.x1) / 2 * u,
							y,
							-t - 0.11,
							v((s.x1 - s.x0) * u, 0.05, 0.03),
							ext.accent,
							"Wood",
							3
						)
					end
				end
				y += 1
			end
		end
	elseif style.exterior == "brick" then
		local topY = math.min(wall.height, wall.heightEnd) * u
		onWall(
			ctx,
			f,
			"WallCourse",
			wall.length * u / 2,
			topY - 0.25,
			-t - 0.12,
			v(wall.length * u, 0.5, 0.06),
			ext.accent,
			"Brick",
			2
		)
	end
	if style.exterior == "stucco" or style.exterior == "brick" or style.exterior == "concrete" then
		onWall(
			ctx,
			f,
			"WallPlinth",
			wall.length * u / 2,
			0.3,
			-t - 0.13,
			v(wall.length * u, 0.6, 0.06),
			"#8F8A82",
			"Concrete",
			2
		)
	end
end

-- ------------------------------------------------------------ ceilings

local BEAM_WOOD = "#6E4A2E"

local function ceilingDetail(ctx: Ctx, geo: Geo, style: Style, u: number)
	if geo.openAir or style.ceiling == "none" then
		return
	end
	local rects = Geometry.floorRects(geo)
	local level = ctx.level
	local function h(x: number, z: number): number
		return Geometry.ceilingHeightAt(geo, x / u, z / u) * u
	end
	local drop = 0.3
	if geo.vault and (style.ceiling == "ribs" or style.ceiling == "coffers" or style.ceiling == "beams") then
		local vt = geo.vault :: any
		local along = vt.axis -- the vault runs along this axis; ribs go across it
		local spacing = if level >= 2 then 4 else 8
		local segs = if level >= 2 then 8 else 4
		local isMetal = style.ceiling == "ribs"
		local color = if isMetal then "#6C757E" else BEAM_WOOD
		local mat = if isMetal then "Metal" else "Wood"
		for _, r in rects do
			local a0, a1 =
				(if along == "x" then r.x else r.z) * u, (if along == "x" then r.x + r.w else r.z + r.d) * u
			local c0, c1 =
				(if along == "x" then r.z else r.x) * u, (if along == "x" then r.z + r.d else r.x + r.w) * u
			local first = math.ceil(a0 / spacing) * spacing
			local a = first
			while a <= a1 - 0.5 do
				if a >= a0 + 0.5 then
					for sIdx = 0, segs - 1 do
						local q0 = vt.min * u + (vt.max - vt.min) * u * sIdx / segs
						local q1 = vt.min * u + (vt.max - vt.min) * u * (sIdx + 1) / segs
						local lo, hi = math.max(q0, c0), math.min(q1, c1)
						if hi - lo > 1e-3 then
							local p0 = if along == "x"
								then v(a, h(a, lo) - drop, lo)
								else v(lo, h(lo, a) - drop, a)
							local p1 = if along == "x"
								then v(a, h(a, hi) - drop, hi)
								else v(hi, h(hi, a) - drop, a)
							beam(ctx, "Ceiling", p0, p1, 0.45, 0.5, color, mat, 1)
						end
					end
				end
				a += spacing
			end
			if style.ceiling == "coffers" then
				-- longitudinal ribs make the coffer grid
				for _, frac in { 0.2, 0.35, 0.5, 0.65, 0.8 } do
					local q = vt.min * u + (vt.max - vt.min) * u * frac
					if q > c0 and q < c1 then
						local p0 = if along == "x"
							then v(a0, h(a0, q) - drop, q)
							else v(q, h(q, a0) - drop, a0)
						local p1 = if along == "x"
							then v(a1, h(a1, q) - drop, q)
							else v(q, h(q, a1) - drop, a1)
						beam(ctx, "Ceiling", p0, p1, 0.35, 0.4, color, mat, if frac == 0.5 then 1 else 2)
					end
				end
			end
		end
	elseif geo.slant and (style.ceiling == "rafters" or style.ceiling == "beams") then
		local sl = geo.slant :: any
		local spacing = if level >= 2 then 3 else 6
		for _, r in rects do
			local across0 = (if sl.axis == "z" then r.x else r.z) * u
			local across1 = (if sl.axis == "z" then r.x + r.w else r.z + r.d) * u
			local s0 = (if sl.axis == "z" then r.z else r.x) * u
			local s1 = (if sl.axis == "z" then r.z + r.d else r.x + r.w) * u
			local c = math.ceil(across0 / spacing) * spacing
			while c <= across1 - 0.3 do
				if c >= across0 + 0.3 then
					local p0 = if sl.axis == "z" then v(c, h(c, s0) - drop, s0) else v(s0, h(s0, c) - drop, c)
					local p1 = if sl.axis == "z" then v(c, h(c, s1) - drop, s1) else v(s1, h(s1, c) - drop, c)
					beam(ctx, "Ceiling", p0, p1, 0.35, 0.55, BEAM_WOOD, "Wood", 1)
				end
				c += spacing
			end
			-- purlins
			for _, frac in { 0.33, 0.66 } do
				local s = s0 + (s1 - s0) * frac
				local p0 = if sl.axis == "z"
					then v(across0, h(across0, s) - drop - 0.3, s)
					else v(s, h(s, across0) - drop - 0.3, across0)
				local p1 = if sl.axis == "z"
					then v(across1, h(across1, s) - drop - 0.3, s)
					else v(s, h(s, across1) - drop - 0.3, across1)
				beam(ctx, "Ceiling", p0, p1, 0.3, 0.4, "#5E3E26", "Wood", 3)
			end
		end
	elseif style.ceiling == "beams" and geo.dome == nil then
		-- flat ceiling: joists across the shorter room dimension
		local b = geo.bounds
		local alongX = (b.maxX - b.minX) <= (b.maxZ - b.minZ) -- beams run along x (across the short side)
		local spacing = if level >= 2 then 4 else 8
		for _, r in rects do
			local q0 = (if alongX then r.z else r.x) * u
			local q1 = (if alongX then r.z + r.d else r.x + r.w) * u
			local s0 = (if alongX then r.x else r.z) * u
			local s1 = (if alongX then r.x + r.w else r.z + r.d) * u
			local q = math.ceil(q0 / spacing) * spacing
			while q <= q1 - 0.3 do
				if q >= q0 + 0.3 then
					local y = geo.ceilingHeight * u - drop
					local p0 = if alongX then v(s0, y, q) else v(q, y, s0)
					local p1 = if alongX then v(s1, y, q) else v(q, y, s1)
					beam(ctx, "Ceiling", p0, p1, 0.4, 0.6, BEAM_WOOD, "Wood", 1)
				end
				q += spacing
			end
		end
	elseif geo.dome and (style.ceiling == "dome_ribs" or style.ceiling == "ribs") then
		local d = geo.dome :: any
		local rings = if level >= 3 then 6 else 3
		local step = if level >= 2 then 1 else 2
		local n = #geo.polygon
		for i = 1, n, step do
			local pv = geo.polygon[i]
			for k = 0, rings - 1 do
				local function pt(kk: number): V3
					local phi = (kk / rings) * math.pi / 2
					local s = math.cos(phi)
					local x = d.cx + (pv.x - d.cx) * s
					local z = d.cz + (pv.z - d.cz) * s
					return v(x * u, (geo.ceilingHeight + d.rise * math.sin(phi)) * u - drop, z * u)
				end
				beam(ctx, "Ceiling", pt(k), pt(k + 1), 0.3, 0.35, BEAM_WOOD, "Wood", 2)
			end
		end
	end
end

-- ------------------------------------------------------------ floors: stairs and edges

local function stairNosing(ctx: Ctx, st: Geometry.Stairs, u: number)
	local r = st.rect
	local bottom, top = st.from * u, st.to * u
	local steps = math.max(1, math.ceil(top - bottom))
	local rise = (top - bottom) / steps
	local axis = string.sub(st.ascend, 2, 2)
	local sign = if string.sub(st.ascend, 1, 1) == "-" then -1 else 1
	local runLen = (if axis == "x" then r.w else r.d) * u
	local across = (if axis == "x" then r.d else r.w) * u
	local run = runLen / steps
	for i = 1, steps do
		local frontAlong = (i - 1) * run
		local alongPos = if sign == 1 then frontAlong else runLen - frontAlong
		local y = bottom + rise * i
		local cx, cz
		if axis == "x" then
			cx, cz = r.x * u + alongPos - sign * 0.05, (r.z + r.d / 2) * u
		else
			cx, cz = (r.x + r.w / 2) * u, r.z * u + alongPos - sign * 0.05
		end
		local size = if axis == "x" then v(0.18, 0.1, across + 0.02) else v(across + 0.02, 0.1, 0.18)
		emit(ctx, {
			name = "StairNosing",
			shape = "block",
			size = size,
			pos = v(cx, y - 0.05, cz),
			xAxis = v(1, 0, 0),
			yAxis = UP,
			color = "#5A3C26",
			material = "Wood",
			lod = 2,
		})
		-- tread runner (high)
		local tread = if axis == "x"
			then v(run - 0.1, 0.02, across * 0.7)
			else v(across * 0.7, 0.02, run - 0.1)
		local tx = if axis == "x" then cx + sign * run / 2 else cx
		local tz = if axis == "x" then cz else cz + sign * run / 2
		emit(ctx, {
			name = "StairRunner",
			shape = "block",
			size = tread,
			pos = v(tx, y + 0.01, tz),
			xAxis = v(1, 0, 0),
			yAxis = UP,
			color = "#7A2E2E",
			material = "Fabric",
			lod = 3,
		})
	end
	-- transition strip at the foot
	local footAlong = if sign == 1 then 0 else runLen
	local fx = if axis == "x" then r.x * u + footAlong else (r.x + r.w / 2) * u
	local fz = if axis == "x" then (r.z + r.d / 2) * u else r.z * u + footAlong
	emit(ctx, {
		name = "FloorTransition",
		shape = "block",
		size = if axis == "x" then v(0.25, 0.04, across) else v(across, 0.04, 0.25),
		pos = v(fx, bottom + 0.02, fz),
		xAxis = v(1, 0, 0),
		yAxis = UP,
		color = "#B0A28A",
		material = "Metal",
		lod = 2,
	})
end

local function levelEdges(
	ctx: Ctx,
	geo: Geo,
	poly: { Grid.Point },
	topGrid: number,
	thickGrid: number?,
	u: number
)
	local top = topGrid * u
	for i = 1, #poly do
		local a, b = poly[i], poly[(i % #poly) + 1]
		local mx, mz = (a.x + b.x) / 2, (a.z + b.z) / 2
		local edgeOnWall = false
		for _, w in geo.walls do
			if Grid.onSegment(mx, mz, w.a, w.b) then
				edgeOnWall = true
			end
		end
		if not edgeOnWall then
			local p0, p1 = v(a.x * u, top, a.z * u), v(b.x * u, top, b.z * u)
			beam(
				ctx,
				"LevelEdge",
				v(p0.x, top + 0.04, p0.z),
				v(p1.x, top + 0.04, p1.z),
				0.3,
				0.08,
				"#5A3C26",
				"Wood",
				1
			)
			local depth = if thickGrid then thickGrid * u + 0.3 else top
			beam(
				ctx,
				"LevelFascia",
				v(p0.x, top - depth / 2, p0.z),
				v(p1.x, top - depth / 2, p1.z),
				0.06,
				depth,
				"#6E4A2E",
				"Wood",
				2
			)
		end
	end
end

-- ------------------------------------------------------------ public: shell

--- opts.windowSills (default true): draw interior window sills. Pass false when
--- Decor.Render.windows draws the windows (its spec has its own sill).
function ShellDetail.shell(
	geo: Geo,
	style: Style,
	limits: any,
	detail: string?,
	opts: { windowSills: boolean? }?
): { Spec }
	local withSill = not (opts and opts.windowSills == false)
	local ctx: Ctx = { out = {}, level = ShellDetail.levelOf(detail) }
	local u = limits.gridUnitStuds or 0.5
	local t = limits.wallThicknessStuds or 1
	for _, wall in geo.walls do
		local f = frameOf(wall, u)
		wallCapsAndExterior(ctx, geo, f, style, t, u)
		for _, o in wall.openings do
			if o.kind == "door" then
				door(ctx, f, o, style, t, u, geo.halfWall ~= nil and geo.tallWalls[wall.index] == nil)
			elseif not wall.glass then
				windowTrim(ctx, f, o, style, u, withSill)
			end
		end
	end
	ceilingDetail(ctx, geo, style, u)
	for _, st in geo.stairs do
		stairNosing(ctx, st, u)
	end
	for _, p in geo.platforms do
		levelEdges(ctx, geo, p.polygon, p.height, nil, u)
	end
	if geo.mezzanine then
		local m = geo.mezzanine :: Geometry.Mezzanine
		levelEdges(ctx, geo, m.polygon, m.height, m.thickness, u)
	end
	return ctx.out
end

-- ------------------------------------------------------------ public: small details

export type CatalogLike = { get: (self: any, id: string) -> Types.ItemDef? }

function ShellDetail.small(
	geo: Geo,
	style: Style,
	room: Types.RoomState,
	catalog: CatalogLike,
	limits: any,
	detail: string?
): { Spec }
	local ctx: Ctx = { out = {}, level = ShellDetail.levelOf(detail) }
	local cfg = limits.shellDetail or {}
	local density = if type(cfg.density) == "number" then math.clamp(cfg.density, 0, 1) else 1
	if density <= 0 then
		return ctx.out
	end
	local u = limits.gridUnitStuds or 0.5
	local spacing = cfg.outletSpacingStuds or 10
	local switchY = cfg.switchHeightStuds or 2.4
	local outletY = cfg.outletHeightStuds or 0.6
	-- wall item spans (grid, along / up), with the Validate maths
	local spans: { [number]: { { number } } } = {}
	local floorShapes: { Grid.Shape } = {}
	for _, it in room.items do
		local def = catalog:get(it.itemId)
		if def then
			if it.surface == "wall" and it.wallIndex then
				local sp = Validate.wallSpanOf(it :: any, def, limits)
				local list = spans[it.wallIndex :: number] or {}
				spans[it.wallIndex :: number] = list
				table.insert(list, { sp.x0, sp.x1, sp.y0, sp.y1 })
			elseif it.surface == "floor" and it.cell.y == 0 then
				table.insert(floorShapes, Validate.shapeOf(it :: any, def, limits))
			end
		end
	end
	local function freeOnWall(wall: Wall, a0: number, a1: number, y0: number, y1: number): boolean
		-- studs in, grid compare
		local g0, g1, gy0, gy1 = a0 / u, a1 / u, y0 / u, y1 / u
		if g0 < 0.5 or g1 > wall.length - 0.5 then
			return false
		end
		for _, o in wall.openings do
			if g0 < o.offset + o.width + 0.6 and o.offset - 0.6 < g1 then
				if o.kind == "door" or (gy0 < o.sill + o.height + 0.4 and o.sill - 0.4 < gy1) then
					return false
				end
			end
		end
		for _, s in spans[wall.index] or {} do
			if g0 < s[2] + 0.3 and s[1] - 0.3 < g1 and gy0 < s[4] + 0.3 and s[3] - 0.3 < gy1 then
				return false
			end
		end
		return gy1 <= Geometry.wallHeightAt(geo, wall, g0) and gy1 <= Geometry.wallHeightAt(geo, wall, g1)
	end
	local plate = "#F3F1EC"
	local switched = false
	for _, wall in geo.walls do
		local f = frameOf(wall, u)
		if not wall.glass then
			-- light switch beside the (first) door, latch side first
			for _, o in wall.openings do
				if o.kind == "door" and not switched then
					for _, a in { (o.offset + o.width) * u + 0.75, o.offset * u - 0.75 } do
						if
							not switched and freeOnWall(wall, a - 0.2, a + 0.2, switchY - 0.3, switchY + 0.3)
						then
							onWall(
								ctx,
								f,
								"WallSwitch",
								a,
								switchY,
								0.025,
								v(0.35, 0.55, 0.05),
								plate,
								"SmoothPlastic",
								1
							)
							onWall(
								ctx,
								f,
								"WallSwitch",
								a,
								switchY + 0.05,
								0.06,
								v(0.08, 0.16, 0.04),
								"#DAD6CE",
								"SmoothPlastic",
								3
							)
							switched = true
						end
					end
				end
			end
			-- outlets along the wall
			local L = wall.length * u
			local n = math.floor(L / spacing * density)
			for i = 1, n do
				local a = L * i / (n + 1)
				if freeOnWall(wall, a - 0.25, a + 0.25, outletY - 0.3, outletY + 0.3) then
					onWall(
						ctx,
						f,
						"WallOutlet",
						a,
						outletY,
						0.025,
						v(0.3, 0.45, 0.05),
						plate,
						"SmoothPlastic",
						1
					)
					onWall(
						ctx,
						f,
						"WallOutlet",
						a,
						outletY + 0.08,
						0.055,
						v(0.12, 0.08, 0.02),
						"#2A2A2A",
						"SmoothPlastic",
						3
					)
					onWall(
						ctx,
						f,
						"WallOutlet",
						a,
						outletY - 0.08,
						0.055,
						v(0.12, 0.08, 0.02),
						"#2A2A2A",
						"SmoothPlastic",
						3
					)
				end
			end
		end
	end
	-- heater
	local doorZones = Validate.doorZones(geo, limits)
	local function floorFree(sh: Grid.Shape): boolean
		for _, z in doorZones do
			if Grid.shapesOverlap(sh, z) then
				return false
			end
		end
		for _, o in floorShapes do
			if Grid.shapesOverlap(sh, o) then
				return false
			end
		end
		for _, k in (Grid.shapeCells(sh)) do
			local x, z = Grid.unkey(k)
			if not Geometry.cellOnLevel(geo, 0, x, z) then
				return false
			end
		end
		return true
	end
	if style.heater == "radiator" then
		local placed = false
		for _, wall in geo.walls do
			for _, o in wall.openings do
				if not placed and o.kind == "window" and not wall.glass then
					local w = math.min(o.width * u, 3)
					local hgt = math.min(1.6, o.sill * u - 0.35)
					local a = (o.offset + o.width / 2) * u
					local depth = 0.35
					if hgt >= 0.8 then
						local f = frameOf(wall, u)
						local pt = Geometry.wallPoint(wall, a / u)
						local sh: Grid.Shape = {
							cx = pt.x + wall.normal.x * (0.15 + depth / 2) / u,
							cz = pt.z + wall.normal.z * (0.15 + depth / 2) / u,
							ax = wall.dir.x,
							az = wall.dir.z,
							hw = w / 2 / u,
							hd = depth / 2 / u,
						}
						local spanFree = true
						for _, s in spans[wall.index] or {} do
							if
								(a - w / 2) / u < s[2]
								and s[1] < (a + w / 2) / u
								and s[3] < (hgt + 0.15) / u
							then
								spanFree = false
							end
						end
						if spanFree and floorFree(sh) then
							local zc = 0.15 + depth / 2
							onWall(
								ctx,
								f,
								"WallRadiator",
								a,
								0.15 + hgt / 2,
								zc,
								v(w, hgt, depth * 0.6),
								"#EDEBE6",
								"Metal",
								1
							)
							local fins = math.clamp(math.floor(w / 0.25), 2, 12)
							for i = 1, fins do
								local fa = a - w / 2 + w * (i - 0.5) / fins
								onWall(
									ctx,
									f,
									"WallRadiatorFin",
									fa,
									0.15 + hgt / 2,
									zc,
									v(0.1, hgt + 0.04, depth),
									"#F4F2EE",
									"Metal",
									2
								)
							end
							onWall(
								ctx,
								f,
								"WallRadiatorFoot",
								a - w / 2 + 0.2,
								0.075,
								zc,
								v(0.12, 0.15, 0.12),
								"#BDBAB3",
								"Metal",
								2
							)
							onWall(
								ctx,
								f,
								"WallRadiatorFoot",
								a + w / 2 - 0.2,
								0.075,
								zc,
								v(0.12, 0.15, 0.12),
								"#BDBAB3",
								"Metal",
								2
							)
							onWall(
								ctx,
								f,
								"WallRadiatorValve",
								a + w / 2 + 0.12,
								0.35,
								zc,
								v(0.12, 0.25, 0.12),
								"#B08D57",
								"Metal",
								3
							)
							placed = true
						end
					end
				end
			end
		end
	elseif style.heater == "vent" then
		for _, wall in geo.walls do
			if not wall.glass then
				local f = frameOf(wall, u)
				local hTop = math.min(wall.height, wall.heightEnd) * u
				local a = wall.length * u / 2
				local y = hTop - 1.0
				if y > 2 and freeOnWall(wall, a - 0.9, a + 0.9, y - 0.4, y + 0.4) then
					onWall(ctx, f, "WallVent", a, y, 0.03, v(1.6, 0.7, 0.06), "#C9CDD1", "Metal", 1)
					for i = 1, 4 do
						onWall(
							ctx,
							f,
							"WallVentSlat",
							a,
							y - 0.35 + 0.7 * i / 5,
							0.07,
							v(1.4, 0.05, 0.04),
							"#7E858C",
							"Metal",
							2
						)
					end
					break
				end
			end
		end
	end
	return ctx.out
end

-- Item-local rose above a ceiling light: the item pivot is its bottom centre
-- and it hangs `heightStuds` below the ceiling.
function ShellDetail.ceilingRose(heightStuds: number, detail: string?): { Spec }
	local ctx: Ctx = { out = {}, level = ShellDetail.levelOf(detail) }
	local y = heightStuds - 0.05
	emit(ctx, {
		name = "CeilingRose",
		shape = "cylinder",
		size = v(0.1, 1.2, 1.2), -- cylinder axis = spec x = up
		pos = v(0, y, 0),
		xAxis = UP,
		yAxis = v(1, 0, 0),
		color = "#F4F0E8",
		material = "Plaster",
		lod = 2,
	})
	emit(ctx, {
		name = "CeilingRose",
		shape = "cylinder",
		size = v(0.12, 0.7, 0.7),
		pos = v(0, y - 0.1, 0),
		xAxis = UP,
		yAxis = v(1, 0, 0),
		color = "#ECE6DA",
		material = "Plaster",
		lod = 3,
	})
	return ctx.out
end

return ShellDetail
