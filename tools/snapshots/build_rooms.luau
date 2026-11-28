--!nocheck
--[[
	build_rooms — builds furnished showcase rooms with the game's REAL modules
	and exports everything the Blender renderer needs.

	  ~/.cargo/bin/lune run tools/snapshots/build_rooms.luau [outDir]
	  (default outDir: tools/snapshots/out)

	Every item goes through Room/Commands.place (so Placement/Validate accepts
	each one, exactly like a player's PlaceItem). Finishes, canvases, lights,
	light animation and pipe shelves go through Decor/Ops (the Decor service's
	own pure ops). World transforms follow Room/Renderer.placementLocalCFrame,
	wall textures come from Decor/WallSpec, floor detail from the same maths as
	Decor/Render.floor, camera poses from Input/CameraRig.preset and scores from
	Scoring/ThemeMatch + Scoring/Craft with Decor/Lighting.estimateMood.

	Output: <outDir>/<room>.json (one per room) and <outDir>/index.json.
]]
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")

local SRC = "../../src/shared/"
local Config = require(SRC .. "Config")
local Catalog = require(SRC .. "Catalog")
local Shapes = require(SRC .. "Catalog/Shapes")
local State = require(SRC .. "Room/State")
local Commands = require(SRC .. "Room/Commands")
local Geometry = require(SRC .. "Room/Geometry")
local Validate = require(SRC .. "Placement/Validate")
local Grid = require(SRC .. "Placement/Grid")
local Ops = require(SRC .. "Decor/Ops")
local Walls = require(SRC .. "Decor/Walls")
local WallSpec = require(SRC .. "Decor/WallSpec")
local Canvas = require(SRC .. "Decor/Canvas")
local Color = require(SRC .. "Decor/Color")
local Lighting = require(SRC .. "Decor/Lighting")
local Pipes = require(SRC .. "Decor/Pipes")
local Finishes = require(SRC .. "Decor/Finishes")
local ThemeMatch = require(SRC .. "Scoring/ThemeMatch")
local Craft = require(SRC .. "Scoring/Craft")
local CameraRig = require(SRC .. "Input/CameraRig")
local Presets = require(SRC .. "Visuals/Presets")
local Rng = require(SRC .. "Round/Rng")
local RemixSeed = require(SRC .. "Round/RemixSeed")

local OUT = process.args[1] or "tools/snapshots/out"

local limits = Config.get("limits")
local decor = Config.get("decor")
local scoringCfg = Config.get("scoring")
local visuals = Config.get("visuals")
local inputCfg = Config.get("input")
local catalog = Catalog.new(Config.items())
local themes = Config.themes()
local templates = Config.templates()
local stamps = Canvas.loadStamps(Config.stamps(), decor.canvas.stampMaxSize, limits.canvasPaletteSize)
local U = limits.gridUnitStuds
Lighting.configure(decor, limits)

-- ------------------------------------------------------------ tiny CFrame maths (Roblox axes)
-- M = { r = {{xx,xy,xz},{yx,yy,yz},{zx,zy,zz}} as COLUMNS X,Y,Z, p = {x,y,z} }

local function mat(px, py, pz, X, Y, Z)
	return { X = X, Y = Y, Z = Z, p = { px, py, pz } }
end
local function yawMat(deg)
	local t = math.rad(deg)
	local c, s = math.cos(t), math.sin(t)
	-- CFrame.Angles(0, t, 0): columns X = (c,0,-s), Y = (0,1,0), Z = (s,0,c)
	return mat(0, 0, 0, { c, 0, -s }, { 0, 1, 0 }, { s, 0, c })
end
local function apply(m, v)
	return {
		m.p[1] + m.X[1] * v[1] + m.Y[1] * v[2] + m.Z[1] * v[3],
		m.p[2] + m.X[2] * v[1] + m.Y[2] * v[2] + m.Z[2] * v[3],
		m.p[3] + m.X[3] * v[1] + m.Y[3] * v[2] + m.Z[3] * v[3],
	}
end
local function rotv(m, v)
	return {
		m.X[1] * v[1] + m.Y[1] * v[2] + m.Z[1] * v[3],
		m.X[2] * v[1] + m.Y[2] * v[2] + m.Z[2] * v[3],
		m.X[3] * v[1] + m.Y[3] * v[2] + m.Z[3] * v[3],
	}
end
local function mul(a, b)
	return { X = rotv(a, b.X), Y = rotv(a, b.Y), Z = rotv(a, b.Z), p = apply(a, b.p) }
end
local function translate(x, y, z)
	return mat(x, y, z, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 })
end
local function lookAt(pos, dir)
	-- CFrame.lookAt(pos, pos + dir) with dir horizontal: Right = dir x Y, Z = -dir
	local nx, nz = dir[1], dir[3]
	return mat(pos[1], pos[2], pos[3], { -nz, 0, nx }, { 0, 1, 0 }, { -nx, 0, -nz })
end

-- Room/Renderer.placementLocalCFrame, transcribed (studs, room-local)
local function placementCF(room, p, def, geo)
	local s = if type(p.scale) == "number" then p.scale else 1
	if p.surface == "floor" or p.surface == "ceiling" then
		local sh = Validate.shapeOf(p, def, limits)
		local y = p.cell.y * U
		if p.surface == "ceiling" then
			y = Geometry.ceilingHeightAt(geo, sh.cx, sh.cz) * U - def.height * s
		end
		return mul(translate(sh.cx * U, y, sh.cz * U), yawMat(Grid.yawDegrees(p.rotation, p.angle)))
	elseif p.surface == "wall" then
		local wall = geo.walls[p.wallIndex]
		local span = Validate.wallSpanOf(p, def, limits)
		local pt = Geometry.wallPoint(wall, (span.x0 + span.x1) / 2)
		local d = def.footprint[2] * s / 2
		local pos = { pt.x * U + wall.normal.x * d, span.y0 * U, pt.z * U + wall.normal.z * d }
		return lookAt(pos, { wall.normal.x, 0, wall.normal.z })
	elseif p.surface == "mount" then
		local parent = room.items[p.parentUid]
		local pdef = catalog:get(parent.itemId)
		local parentCF = placementCF(room, parent, pdef, geo)
		local ps = if type(parent.scale) == "number" then parent.scale else 1
		for _, mp in pdef.mountPoints do
			if mp.name == p.mountPoint then
				local o = mp.offset
				return mul(
					mul(parentCF, translate(o[1] * ps, o[2] * ps, o[3] * ps)),
					yawMat(Grid.yawDegrees(p.rotation, p.angle))
				)
			end
		end
		return parentCF
	end
	error("surface " .. tostring(p.surface))
end

-- ------------------------------------------------------------ room specs

-- light colours per room (applied with Decor Ops.setLight, cycling)
-- walls: list per wall index (missing = `wall`), accent = wall index with its own finish
local ROOMS = {
	{
		id = "cozy_cabin",
		theme = "cozy_cabin",
		template = "square_small",
		size = "L",
		seed = 11,
		heroCorner = 1,
		ambient = { timeOfDay = 19, preset = "cozy" },
		wall = {
			paint = "#C99A6B",
			pattern = "wood_panel",
			patternColor = "#A87A4E",
			patternScale = 1.2,
			wainscoting = true,
			wainscotColor = "#6B4A33",
			baseboard = true,
			crownMolding = true,
		},
		accent = {
			wall = 2,
			finish = {
				paint = "#8E3B2E",
				pattern = "plaid",
				patternColor = "#5E2A22",
				secondColor = "#D9A441",
				patternScale = 1.2,
				wainscoting = true,
				wainscotColor = "#5A3A28",
				baseboard = true,
				crownMolding = true,
				accent = true,
			},
		},
		floor = {
			style = "planks",
			color = "#7A5233",
			material = { material = "wood", wood = "walnut" },
			border = { color = "#4A3222", width = 0.6, inset = 0.5 },
		},
		lights = { "#FFB45A", "#FF9A40", "#FFC77A" },
		anim = { "flicker" },
		canvas = {
			wall = 3,
			palette = "forest_walk",
			bg = 14,
			stamps = {
				{ "cozy_house", 16, 13 },
				{ "nature_tree", 6, 14 },
				{ "nature_tree", 26, 15 },
				{ "moon", 25, 5 },
				{ "sparkle", 8, 5 },
			},
		},
		pipeShelf = { wall = 4 },
		plan = {
			{ "auto", "rugs", 1 },
			{ "auto", "beds", 1 },
			{ "auto", "storage", 3 },
			{ "auto", "tables", 2 },
			{ "auto", "seating", 3 },
			{ "auto", "lighting", 5 },
			{ "auto", "plants", 3 },
			{ "auto", "textiles", 2 },
			{ "auto", "kitchen_bath", 1 },
			{ "auto", "props", 7 },
			{ "auto", "wall_decor", 5 },
			{ "mounts", 10 },
		},
	},
	{
		id = "wizard_study",
		theme = "wizard_study",
		template = "castle_hall",
		size = "M",
		seed = 23,
		ambient = { timeOfDay = 21, preset = "candlelit" },
		wall = {
			paint = "#3B3260",
			pattern = "damask",
			patternColor = "#544684",
			patternScale = 1,
			wainscoting = true,
			wainscotColor = "#3A2A22",
			baseboard = true,
			crownMolding = true,
		},
		accent = {
			wall = 3,
			finish = {
				paint = "#2E2850",
				pattern = "plain",
				patternColor = "#B89A4A",
				stencil = "star",
				stencilSpacing = 8,
				stencilScale = 1.4,
				patternScale = 1,
				wainscoting = true,
				wainscotColor = "#3A2A22",
				baseboard = true,
				crownMolding = true,
				accent = true,
			},
		},
		floor = {
			style = "stone",
			color = "#6E6478",
			material = { material = "stone" },
			pattern = "checker",
			patternColor = "#4A4258",
			patternScale = 1.5,
			border = { color = "#B89A4A", width = 0.5, inset = 1.5 },
		},
		lights = { "#FFB45A", "#B48CFF", "#FFCF7A", "#9C7BFF" },
		anim = { "flicker", "pulse" },
		canvas = {
			wall = 1,
			palette = "cosmic_night",
			bg = 1,
			stamps = {
				{ "fantasy_castle", 16, 17 },
				{ "space_moon_face", 25, 6 },
				{ "star", 6, 5 },
				{ "fantasy_wand", 6, 20 },
				{ "sparkle", 13, 4 },
			},
		},
		plan = {
			{ "auto", "rugs", 2 },
			{ "auto", "storage", 4 },
			{ "auto", "tables", 2 },
			{ "auto", "seating", 3 },
			{ "auto", "lighting", 6 },
			{ "auto", "plants", 2 },
			{ "auto", "textiles", 2 },
			{ "auto", "props", 9 },
			{ "auto", "wall_decor", 6 },
			{ "auto", "structure", 2 },
			{ "mounts", 14 },
		},
	},
	{
		id = "starship_cabin",
		theme = "starship_cabin",
		template = "spaceship_cabin",
		size = "L",
		seed = 5,
		ambient = { timeOfDay = 13, preset = "bright" },
		wall = {
			paint = "#D6DEE8",
			pattern = "geometric",
			patternColor = "#B4C2D4",
			patternScale = 1.4,
			wainscoting = false,
			baseboard = true,
			crownMolding = false,
		},
		accent = {
			wall = 1,
			finish = {
				paint = "#1E2A4A",
				pattern = "plain",
				patternColor = "#3FD4E0",
				treatment = "ombre",
				secondColor = "#3D63DD",
				patternScale = 1,
				wainscoting = false,
				baseboard = true,
				crownMolding = false,
				accent = true,
			},
		},
		floor = {
			style = "tiles",
			color = "#8E9AAD",
			material = { material = "tile" },
			pattern = "brick_print",
			patternColor = "#6F7B90",
			patternScale = 1,
		},
		lights = { "#7FD8FF", "#BFD8FF", "#9B6BFF", "#7FD8FF" },
		anim = { "pulse", "chase" },
		canvas = {
			wall = 7,
			palette = "cosmic_night",
			bg = 1,
			stamps = {
				{ "space_rocket", 10, 16 },
				{ "space_planet", 23, 10 },
				{ "space_ufo", 23, 24 },
				{ "star", 4, 4 },
				{ "space_comet", 15, 5 },
			},
		},
		plan = {
			{ "auto", "rugs", 1 },
			{ "auto", "beds", 1 },
			{ "auto", "storage", 3 },
			{ "auto", "tables", 2 },
			{ "auto", "seating", 3 },
			{ "auto", "lighting", 6 },
			{ "auto", "plants", 2 },
			{ "auto", "textiles", 1 },
			{ "auto", "kitchen_bath", 1 },
			{ "auto", "props", 9 },
			{ "auto", "wall_decor", 5 },
			{ "mounts", 8 },
		},
	},
	{
		id = "sweetheart_bakery",
		theme = "sweetheart_bakery",
		template = "long_rect",
		size = "M",
		seed = 7,
		ambient = { timeOfDay = 12, preset = "bright" },
		wall = {
			paint = "#FBE3E8",
			pattern = "stripes",
			patternColor = "#F6C1D0",
			patternScale = 1.2,
			wainscoting = true,
			wainscotColor = "#FFFFFF",
			baseboard = true,
			crownMolding = true,
		},
		accent = {
			wall = 3,
			finish = {
				paint = "#FBE3E8",
				pattern = "scallop",
				patternColor = "#F4A6B8",
				treatment = "split",
				secondColor = "#FFF3E6",
				splitHeight = 0.42,
				patternScale = 1,
				wainscoting = false,
				baseboard = true,
				crownMolding = true,
				accent = true,
			},
		},
		floor = {
			style = "tiles",
			color = "#FFF6EE",
			material = { material = "tile" },
			pattern = "checker",
			patternColor = "#F4A6B8",
			patternScale = 1,
		},
		lights = { "#FFD9E6", "#FFE4C4", "#FFC2D6" },
		anim = { "twinkle" },
		canvas = {
			wall = 1,
			palette = "candy_pop",
			bg = 2,
			stamps = {
				{ "food_cupcake", 9, 16 },
				{ "heart", 22, 9 },
				{ "food_donut", 23, 22 },
				{ "food_strawberry", 5, 5 },
				{ "sparkle", 15, 4 },
			},
		},
		pipeShelf = { wall = 2 },
		plan = {
			{ "auto", "rugs", 1 },
			{ "auto", "kitchen_bath", 4 },
			{ "auto", "tables", 3 },
			{ "auto", "seating", 4 },
			{ "auto", "storage", 2 },
			{ "auto", "lighting", 5 },
			{ "auto", "plants", 3 },
			{ "auto", "textiles", 2 },
			{ "auto", "props", 9 },
			{ "auto", "wall_decor", 5 },
			{ "mounts", 14 },
		},
	},
	{
		id = "greenhouse_conservatory",
		theme = "greenhouse_conservatory",
		template = "greenhouse",
		size = "M",
		seed = 3,
		ambient = { timeOfDay = 14, preset = "bright" },
		wall = {
			paint = "#E4EEDC",
			pattern = "herringbone",
			patternColor = "#C8D9BC",
			patternScale = 1,
			wainscoting = true,
			wainscotColor = "#5C7A4E",
			baseboard = true,
			crownMolding = false,
		},
		accent = {
			wall = 1,
			finish = {
				paint = "#5C7A4E",
				pattern = "floral",
				patternColor = "#F4C2D6",
				secondColor = "#FFF1B8",
				patternScale = 1,
				wainscoting = true,
				wainscotColor = "#3E5636",
				baseboard = true,
				crownMolding = false,
				accent = true,
			},
		},
		floor = {
			style = "stone",
			color = "#B8AE9C",
			material = { material = "stone" },
			pattern = "terrazzo",
			patternColor = "#8C9C7A",
			patternScale = 1,
			border = { color = "#5C7A4E", width = 0.75, inset = 1 },
		},
		lights = { "#FFF1D0", "#FFE4A8", "#FFF6E0" },
		anim = { "twinkle" },
		canvas = {
			wall = 1,
			palette = "forest_walk",
			bg = 2,
			stamps = {
				{ "nature_butterfly", 9, 9 },
				{ "flower", 22, 18 },
				{ "nature_bee", 23, 6 },
				{ "nature_sprout", 8, 23 },
				{ "leaf", 15, 15 },
			},
		},
		plan = {
			{ "auto", "rugs", 1 },
			{ "auto", "plants", 14 },
			{ "ids", { "counter_grandma", "table_round_tablecloth", "bench_spring" } },
			{ "extra", "plants", 10 },
			{ "auto", "tables", 3 },
			{ "auto", "seating", 3 },
			{ "auto", "storage", 3 },
			{ "auto", "lighting", 5 },
			{ "auto", "textiles", 2 },
			{ "auto", "props", 10 },
			{ "auto", "wall_decor", 3 },
			{ "mounts", 14 },
		},
	},
	{
		id = "rooftop_terrace",
		theme = "rooftop_cocktail_terrace",
		template = "rooftop_terrace",
		size = "M",
		seed = 9,
		ambient = { timeOfDay = 20.5, preset = "moody" },
		wall = {
			paint = "#EADCC8",
			pattern = "brick_print",
			patternColor = "#C99C7E",
			patternScale = 1,
			wainscoting = false,
			baseboard = true,
			crownMolding = false,
		},
		floor = {
			style = "planks",
			color = "#9C7452",
			material = { material = "wood", wood = "pine" },
			pattern = "wood_panel",
			patternColor = "#7E5A3E",
			patternScale = 1.4,
		},
		lights = { "#FFC46B", "#FFB45A", "#FFE08A", "#FF9F6B" },
		anim = { "chase", "twinkle" },
		plan = {
			{ "auto", "rugs", 2 },
			{ "auto", "seating", 5 },
			{ "auto", "tables", 3 },
			{ "auto", "plants", 7 },
			{ "auto", "lighting", 6 },
			{ "auto", "storage", 1 },
			{ "auto", "textiles", 2 },
			{ "auto", "kitchen_bath", 1 },
			{ "auto", "props", 8 },
			{ "mounts", 10 },
		},
	},
	{
		id = "halloween_attic",
		theme = "halloween_party",
		template = "attic_slanted",
		size = "M",
		seed = 13,
		heroCorner = 1,
		ambient = { timeOfDay = 21, preset = "candlelit" },
		wall = {
			paint = "#3A3348",
			pattern = "polka",
			patternColor = "#4F4566",
			patternScale = 1.2,
			wainscoting = true,
			wainscotColor = "#2A2236",
			baseboard = true,
			crownMolding = false,
		},
		accent = {
			wall = 1,
			finish = {
				paint = "#F27B2A",
				pattern = "chevron",
				patternColor = "#7E3FBF",
				patternScale = 1.2,
				wainscoting = true,
				wainscotColor = "#2A2236",
				baseboard = true,
				crownMolding = false,
				accent = true,
			},
		},
		floor = {
			style = "herringbone",
			color = "#5A4236",
			material = { material = "wood", wood = "ebony" },
		},
		lights = { "#FF8A2B", "#9B6BFF", "#FFB45A", "#7FE05D" },
		anim = { "flicker", "twinkle" },
		canvas = {
			wall = 3,
			palette = "spooky_cute",
			bg = 1,
			stamps = {
				{ "spooky_cute_ghost", 9, 12 },
				{ "spooky_cute_pumpkin", 22, 21 },
				{ "spooky_cute_bat", 23, 7 },
				{ "moon", 6, 24 },
				{ "spooky_cute_spider", 16, 4 },
			},
		},
		plan = {
			{ "auto", "rugs", 1 },
			{ "auto", "beds", 1 },
			{ "auto", "storage", 2 },
			{ "auto", "tables", 2 },
			{ "auto", "seating", 3 },
			{ "auto", "lighting", 6 },
			{ "auto", "plants", 2 },
			{ "auto", "textiles", 2 },
			{ "auto", "props", 10 },
			{ "auto", "wall_decor", 5 },
			{ "mounts", 12 },
		},
	},
	{
		id = "beach_hut",
		theme = "tropical_beach_hut",
		template = "beach_hut",
		size = "L",
		seed = 17,
		ambient = { timeOfDay = 16, preset = "bright" },
		wall = {
			paint = "#F4EBD9",
			pattern = "stripes",
			patternColor = "#9FD3E6",
			patternScale = 1.6,
			wainscoting = true,
			wainscotColor = "#3A8DC1",
			baseboard = true,
			crownMolding = false,
		},
		accent = {
			wall = 3,
			finish = {
				paint = "#3A8DC1",
				pattern = "scallop",
				patternColor = "#9FD3E6",
				treatment = "ombre",
				secondColor = "#F4EBD9",
				patternScale = 1.2,
				wainscoting = false,
				baseboard = true,
				crownMolding = false,
				accent = true,
			},
		},
		floor = {
			style = "planks",
			color = "#D9BF94",
			material = { material = "wood", wood = "birch" },
			border = { color = "#3A8DC1", width = 0.5, inset = 0.75 },
		},
		lights = { "#FFE4B0", "#FFD08A", "#9FE6FF" },
		anim = { "twinkle" },
		canvas = {
			wall = 1,
			palette = "ocean_deep",
			bg = 9,
			stamps = {
				{ "ocean_whale", 16, 20 },
				{ "sun", 25, 7 },
				{ "ocean_fish", 7, 9 },
				{ "ocean_shell", 6, 26 },
				{ "ocean_wave", 26, 26 },
			},
		},
		pipeShelf = { wall = 3 },
		plan = {
			{ "auto", "rugs", 1 },
			{ "auto", "beds", 1 },
			{ "auto", "seating", 3 },
			{ "auto", "tables", 2 },
			{ "auto", "storage", 2 },
			{ "auto", "lighting", 5 },
			{ "auto", "plants", 4 },
			{ "auto", "textiles", 2 },
			{ "auto", "props", 9 },
			{ "auto", "wall_decor", 4 },
			{ "mounts", 10 },
		},
	},
}

-- ------------------------------------------------------------ selection

local EARN = { free = true, coins = true, level = true }

local function hasTag(def, t)
	return def.tags and table.find(def.tags, t) ~= nil
end
local function hasSurface(def, s)
	return table.find(def.surfaces, s) ~= nil
end
local function isRug(def)
	return def.category == "rugs" or hasTag(def, "rug")
end

local function pickAuto(theme, cat, n, used)
	local scored = {}
	for _, def in catalog:all() do
		if def.category == cat and EARN[def.unlock.type] and not used.families[def.family] then
			local s = RemixSeed.relevance(def, theme)
			if s > 0 then
				table.insert(scored, { def = def, s = s })
			end
		end
	end
	table.sort(scored, function(a, b)
		if a.s ~= b.s then
			return a.s > b.s
		end
		return a.def.id < b.def.id
	end)
	local out = {}
	for _, e in scored do
		if #out >= n then
			break
		end
		if not used.families[e.def.family] then
			used.families[e.def.family] = true
			table.insert(out, e.def)
		end
	end
	return out
end

-- ------------------------------------------------------------ placement

local function centreOfItem(room, it, geo)
	local def = catalog:get(it.itemId)
	local m = placementCF(room, it, def, geo)
	return m.p[1] / U, m.p[3] / U, m.p[2] / U
end

local function rotForNormal(nx, nz)
	if nz < -0.5 then
		return 0
	elseif nz > 0.5 then
		return 2
	elseif nx < -0.5 then
		return 1
	else
		return 3
	end
end

local function frontOf(rot)
	if rot == 0 then
		return 0, -1
	elseif rot == 1 then
		return -1, 0
	elseif rot == 2 then
		return 0, 1
	end
	return 1, 0
end

local function allowedRot(def, r)
	for _, deg in def.rotations or { 0 } do
		if math.floor(deg / 90 + 0.5) % 4 == r then
			return true
		end
	end
	return false
end

local Placer = {}
Placer.__index = Placer

function Placer.new(room, template, geo)
	return setmetatable({
		room = room,
		template = template,
		geo = geo,
		deps = { catalog = catalog, template = template, limits = limits },
		avoidWall = {}, -- [wallIndex] = { {x0,x1,y0,y1} } grid, canvases
		doorZones = Placer.doorZones(geo),
		log = {},
	}, Placer)
end

-- A good builder keeps the doorway clear: a zone the door's width (+1 each side)
-- and 10 grid (5 studs) deep in front of every door. (Placement/Validate itself has
-- no doorway rule, so the game would accept items here.)
function Placer.doorZones(geo)
	local out = {}
	for _, w in geo.walls do
		for _, o in w.openings do
			if o.kind == "door" then
				local mid = Geometry.wallPoint(w, o.offset + o.width / 2)
				local depth = 10
				table.insert(out, {
					cx = mid.x + w.normal.x * depth / 2,
					cz = mid.z + w.normal.z * depth / 2,
					ax = w.dir.x,
					az = w.dir.z,
					hw = o.width / 2 + 1,
					hd = depth / 2,
				})
			end
		end
	end
	return out
end

function Placer:blocksDoor(req)
	if req.surface ~= "floor" then
		return false
	end
	local def = catalog:get(req.itemId)
	if isRug(def) then
		return false
	end
	local sh = Validate.shapeOf(req, def, limits)
	for _, z in self.doorZones do
		if Grid.shapesOverlap(sh, z) then
			return true
		end
	end
	return false
end

function Placer:try(req)
	local ok, why, uid = Commands.place(req, self.deps).apply(self.room)
	return ok, uid, why
end

function Placer:floorCentres(excludeRugs)
	local out = {}
	for _, it in self.room.items do
		local def = catalog:get(it.itemId)
		if it.surface == "floor" and not (excludeRugs and isRug(def)) then
			local x, z = centreOfItem(self.room, it, self.geo)
			table.insert(out, { x, z, it.itemId })
		end
	end
	return out
end

local function minDist(list, x, z)
	local m = 1e9
	for _, c in list do
		m = math.min(m, math.sqrt((c[1] - x) ^ 2 + (c[2] - z) ^ 2))
	end
	return m
end

-- candidates: { req, score } ; validates in score order, returns uid
function Placer:best(cands)
	table.sort(cands, function(a, b)
		return a.score > b.score
	end)
	local tried = 0
	for _, c in cands do
		if not self:blocksDoor(c.req) then
			tried += 1
			if tried > 600 then
				break
			end
			local ok, uid = self:try(c.req)
			if ok then
				return uid
			end
		end
	end
	return nil
end

function Placer:floorAgainstWall(def, prefWall)
	local geo, cands = self.geo, {}
	local others = self:floorCentres(true)
	local b = geo.bounds
	local cx, cz = (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2
	for _, w in geo.walls do
		if w.axisAligned and allowedRot(def, rotForNormal(w.normal.x, w.normal.z)) then
			local r = rotForNormal(w.normal.x, w.normal.z)
			local wq, dq = Grid.footprint(def.footprint, r, U)
			for off = 0, 2 do
				local lo = if w.dir.x ~= 0 then math.min(w.a.x, w.b.x) else math.min(w.a.z, w.b.z)
				local hi = if w.dir.x ~= 0 then math.max(w.a.x, w.b.x) else math.max(w.a.z, w.b.z)
				local span = if w.dir.x ~= 0 then wq else dq
				for t = lo, hi - span, 1 do
					local x, z
					if w.normal.z > 0.5 then
						x, z = t, w.a.z + off
					elseif w.normal.z < -0.5 then
						x, z = t, w.a.z - dq - off
					elseif w.normal.x > 0.5 then
						x, z = w.a.x + off, t
					else
						x, z = w.a.x - wq - off, t
					end
					local mx, mz = x + wq / 2, z + dq / 2
					local sp = math.min(minDist(others, mx, mz), 30)
					local score = sp - off * 3
					if prefWall and w.index == prefWall then
						score += 25 - math.abs((mx - cx)) * 0.2 - math.abs(mz - cz) * 0.2
					end
					table.insert(cands, {
						req = {
							itemId = def.id,
							surface = "floor",
							cell = { x = x, y = 0, z = z },
							rotation = r,
						},
						score = score,
					})
				end
			end
		end
	end
	return self:best(cands)
end

function Placer:floorInterior(def, target, near)
	local geo, cands = self.geo, {}
	local others = self:floorCentres(true)
	local b = geo.bounds
	local tx, tz = target[1], target[2]
	for x = math.floor(b.minX), math.ceil(b.maxX), 1 do
		for z = math.floor(b.minZ), math.ceil(b.maxZ), 1 do
			for r = 0, 3 do
				if allowedRot(def, r) then
					local wq, dq = Grid.footprint(def.footprint, r, U)
					local mx, mz = x + wq / 2, z + dq / 2
					local d = math.sqrt((mx - tx) ^ 2 + (mz - tz) ^ 2)
					local score
					if near then
						-- face the target, sit ~near grid units away
						local fx, fz = frontOf(r)
						local dx, dz = (tx - mx) / math.max(d, 1e-3), (tz - mz) / math.max(d, 1e-3)
						score = -math.abs(d - near) * 2
							+ (fx * dx + fz * dz) * 6
							+ math.min(minDist(others, mx, mz), 8) * 0.3
					else
						score = -d + math.min(minDist(others, mx, mz), 12) * 0.5 + (if r == 0 then 0.3 else 0)
					end
					table.insert(cands, {
						req = {
							itemId = def.id,
							surface = "floor",
							cell = { x = x, y = 0, z = z },
							rotation = r,
						},
						score = score,
					})
				end
			end
		end
	end
	return self:best(cands)
end

function Placer:wallItem(def, prefWall)
	local geo, cands = self.geo, {}
	local hg = Validate.heightGrid(def, limits)
	local w0 = Grid.toGridCeil(def.footprint[1], U)
	local existing = {}
	for _, it in self.room.items do
		if it.surface == "wall" then
			local d = catalog:get(it.itemId)
			table.insert(
				existing,
				{ it.wallIndex, it.cell.x + Grid.toGridCeil(d.footprint[1], U) / 2, it.cell.y }
			)
		end
	end
	local wantY = if def.light then 13 else 10 -- grid; ~5-6.5 studs eye height
	for _, w in geo.walls do
		if not w.glass then
			local minH = math.min(w.height, w.heightEnd)
			for along = 1, math.floor(w.length - w0 - 1), 1 do
				for _, y in { wantY - hg / 2, wantY, wantY - hg / 2 + 4, 6 } do
					y = math.floor(y)
					if y >= 2 and y + hg <= minH - 1 then
						local mid = along + w0 / 2
						local blocked = false
						for _, r in self.avoidWall[w.index] or {} do
							if along + w0 > r[1] and along < r[2] and y + hg > r[3] and y < r[4] then
								blocked = true
							end
						end
						if not blocked then
							local sp = 30
							for _, e in existing do
								if e[1] == w.index then
									sp = math.min(sp, math.abs(e[2] - mid))
								end
							end
							local score = sp
								- math.abs(mid - w.length / 2) * 0.05
								- math.abs(y + hg / 2 - wantY) * 0.3
							if prefWall and w.index == prefWall then
								score += 10
							end
							table.insert(cands, {
								req = {
									itemId = def.id,
									surface = "wall",
									wallIndex = w.index,
									cell = { x = along, y = y, z = 0 },
									rotation = 0,
								},
								score = score,
							})
						end
					end
				end
			end
		end
	end
	return self:best(cands)
end

function Placer:ceilingItem(def)
	local geo, cands = self.geo, {}
	local b = geo.bounds
	local cx, cz = (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2
	local others = {}
	for _, it in self.room.items do
		if it.surface == "ceiling" then
			local x, z = centreOfItem(self.room, it, geo)
			table.insert(others, { x, z })
		end
	end
	local wq, dq = Grid.footprint(def.footprint, 0, U)
	for x = math.floor(b.minX) + 2, math.ceil(b.maxX) - 2, 2 do
		for z = math.floor(b.minZ) + 2, math.ceil(b.maxZ) - 2, 2 do
			local mx, mz = x + wq / 2, z + dq / 2
			local d = math.sqrt((mx - cx) ^ 2 + (mz - cz) ^ 2)
			local score = if #others == 0 then -d else math.min(minDist(others, mx, mz), 20) - d * 0.3
			table.insert(cands, {
				req = { itemId = def.id, surface = "ceiling", cell = { x = x, y = 0, z = z }, rotation = 0 },
				score = score,
			})
		end
	end
	return self:best(cands)
end

function Placer:mount(def)
	local hosts = {}
	for _, uid in State.sortedUids(self.room) do
		local it = self.room.items[uid]
		local pdef = catalog:get(it.itemId)
		if pdef.mountPoints and #pdef.mountPoints > 0 and State.mountDepth(self.room, uid) < 2 then
			for _, mp in pdef.mountPoints do
				local occupied = false
				for _, c in State.children(self.room, uid) do
					if c.mountPoint == mp.name then
						occupied = true
					end
				end
				if not occupied then
					table.insert(hosts, { uid = uid, mp = mp.name, n = #State.children(self.room, uid) })
				end
			end
		end
	end
	table.sort(hosts, function(a, b)
		if a.n ~= b.n then
			return a.n < b.n
		end
		return a.uid < b.uid
	end)
	for _, h in hosts do
		local ok, uid = self:try({
			itemId = def.id,
			surface = "mount",
			cell = { x = 0, y = 0, z = 0 },
			rotation = 0,
			parentUid = h.uid,
			mountPoint = h.mp,
		})
		if ok then
			return uid
		end
	end
	return nil
end

-- choose a strategy from category + surfaces
function Placer:place(def, ctx)
	local b = self.geo.bounds
	local centre = { (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2 }
	local floor = hasSurface(def, "floor")
	if not floor then
		if hasSurface(def, "wall") then
			return self:wallItem(def, ctx.prefWall), "wall"
		elseif hasSurface(def, "ceiling") then
			return self:ceilingItem(def), "ceiling"
		end
		return nil, "?"
	end
	local cat = def.category
	if isRug(def) then
		local t = if ctx.rugs == 0 then centre else ctx.secondRug or centre
		return self:floorInterior(def, t), "rug"
	end
	if cat == "tables" and not ctx.tableDone then
		ctx.tableDone = true
		return self:floorInterior(def, ctx.rugCentre or centre), "centre"
	end
	if cat == "seating" and ctx.table then
		local uid = self:floorInterior(def, ctx.table, 6)
		if uid then
			return uid, "near"
		end
	end
	if hasSurface(def, "mount") and def.footprint[1] <= 1.5 and def.footprint[2] <= 1.5 then
		local uid = self:mount(def)
		if uid then
			return uid, "mount"
		end
	end
	if hasSurface(def, "wall") and cat == "wall_decor" then
		local uid = self:wallItem(def, ctx.prefWall)
		if uid then
			return uid, "wall"
		end
	end
	local uid = self:floorAgainstWall(def, ctx.prefWall)
	if uid then
		return uid, "against"
	end
	return self:floorInterior(def, centre), "interior"
end

-- ------------------------------------------------------------ decor

local function decorCtx(room, geo)
	return {
		decor = decor,
		limits = limits,
		stamps = stamps,
		catalog = catalog,
		geometry = Walls.fromRoomGeometry(geo),
		perks = { light_anim = true, mural_canvas = true },
	}
end

local function applyDecor(spec, room, geo, report)
	local ctx = decorCtx(room, geo)
	-- walls: base finish on every wall, then the accent
	local base = table.clone(spec.wall)
	local ok, why = Ops.setWallFinish2(room, { wallIndex = 1, finish = base, scope = "all" }, ctx)
	assert(ok, "wall finish: " .. tostring(why))
	if spec.accent then
		ok, why = Ops.setWallFinish2(room, { wallIndex = spec.accent.wall, finish = spec.accent.finish }, ctx)
		assert(ok, "accent finish: " .. tostring(why))
	end
	ok, why = Ops.setFloorFinish2(room, { finish = spec.floor }, ctx)
	assert(ok, "floor finish: " .. tostring(why))
	ok, why = Ops.setAmbient(room, spec.ambient, ctx)
	assert(ok, "ambient: " .. tostring(why))
	-- canvas: background fill + stamps in ONE CanvasBatch (one undo step)
	if spec.canvas then
		local c = spec.canvas
		local ops = { { op = "fill", at = { 0, 0 }, paletteIndex = c.bg } }
		for _, s in c.stamps do
			table.insert(ops, { op = "stamp", stampId = s[1], at = { s[2], s[3] } })
		end
		ok, why = Ops.canvasBatch(room, { wallIndex = c.wall, ops = ops, palette = c.palette }, ctx)
		table.insert(report, "canvas wall " .. c.wall .. ": " .. tostring(ok) .. " " .. tostring(why))
	end
	return ctx
end

-- light colours + animation through the Decor ops (after the items exist)
local function applyLights(spec, room, ctx)
	local i = 0
	for _, uid in State.sortedUids(room) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		if def.light then
			i += 1
			local col = spec.lights[(i - 1) % #spec.lights + 1]
			local s = Lighting.settingsFor(it, def)
			Ops.setLight(room, { uid = uid, color = col, brightness = s.brightness, range = s.range }, ctx)
			local anims = spec.anim or {}
			if #anims > 0 and i % 2 == 1 then
				Ops.setLightFx(
					room,
					{ uid = uid, anim = anims[((i - 1) // 2) % #anims + 1], animSpeed = 1 },
					ctx
				)
			end
		end
	end
end

-- pipe-kit shelf: two upright pipes on the floor against a wall + a board on top
local function buildPipeShelf(spec, room, geo, ctx, report)
	if not spec.pipeShelf then
		return
	end
	local k = U / limits.pipeGridUnitStuds -- grid -> pipe cells
	local w = geo.walls[spec.pipeShelf.wall]
	if not (w and w.axisAligned) then
		return
	end
	-- try along positions until the whole structure is accepted
	for frac = 0.18, 0.82, 0.04 do
		local snapshot = room.pipes
		local along = w.length * frac
		local p = Geometry.wallPoint(w, along)
		local n = w.normal
		-- cell just inside the wall
		local function cell(t, y)
			local q = Geometry.wallPoint(w, along + t)
			return {
				x = math.floor(q.x * k + n.x * 0.5 + (if n.x < 0 then -1 else 0)),
				y = y,
				z = math.floor(q.z * k + n.z * 0.5 + (if n.z < 0 then -1 else 0)),
			}
		end
		local L = 8 -- board length (pipe cells)
		local c0, c1 = cell(0, 0), cell(L - 1, 0)
		local dir = { x = c1.x - c0.x, z = c1.z - c0.z }
		if math.abs(dir.x) + math.abs(dir.z) ~= L - 1 then
			c1 = { x = c0.x + w.dir.x * (L - 1), y = 0, z = c0.z + w.dir.z * (L - 1) }
		end
		local H = 6 -- upright height (cells)
		-- straight along +X rotated by rz=1 runs along +Y
		local segs = {
			{ kind = "straight", length = H, cell = { x = c0.x, y = 0, z = c0.z }, rotation = { 0, 0, 1 } },
		}
		-- board: along +X by default; rotate about Y when the wall runs along Z
		local rot = { 0, 0, 0 }
		local startCell = if c1.x < c0.x or c1.z < c0.z then c1 else c0
		if math.abs(w.dir.z) > 0.5 then
			rot = { 0, 3, 0 } -- +X -> +Z
		end
		table.insert(
			segs,
			{ kind = "board", length = L, cell = { x = startCell.x, y = H, z = startCell.z }, rotation = rot }
		)
		table.insert(
			segs,
			{ kind = "straight", length = H, cell = { x = c1.x, y = 0, z = c1.z }, rotation = { 0, 0, 1 } }
		)
		local okAll, sid = true, nil
		for i, sg in segs do
			local ok, why, _, uid = Ops.pipe(room, { op = "add", structureId = sid, segment = sg }, ctx)
			if not ok then
				okAll = false
				table.insert(report, "pipe seg " .. i .. " rejected: " .. tostring(why))
				break
			end
			if sid == nil then
				sid = room.pipes[#room.pipes].id
			end
		end
		if okAll then
			Ops.pipe(
				room,
				{ op = "set_finish", structureId = sid, finish = { material = "metal" }, color = "#3E3A46" },
				ctx
			)
			table.insert(
				report,
				"pipe shelf on wall " .. spec.pipeShelf.wall .. " at " .. string.format("%.2f", frac)
			)
			return
		end
		room.pipes = snapshot
	end
end

-- ------------------------------------------------------------ export helpers

local function r3(v)
	return math.floor(v * 1000 + 0.5) / 1000
end

local function matOut(m)
	return { X = m.X, Y = m.Y, Z = m.Z, p = m.p }
end

local function firstMats(def, placed)
	local m = {}
	for slot, opts in def.materialOptions or {} do
		local choice = placed.materials and placed.materials[slot]
		m[slot] = if choice then choice.material else opts[1]
	end
	return m
end

-- Decor/Render.floor detail cells (transcribed)
local function detailCells(polyStuds, cw, cd, stagger)
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, v in polyStuds do
		minX, maxX = math.min(minX, v[1]), math.max(maxX, v[1])
		minZ, maxZ = math.min(minZ, v[2]), math.max(maxZ, v[2])
	end
	local cells = {}
	local row = 0
	local z = minZ
	while z < maxZ - 1e-6 do
		local z1 = math.min(maxZ, z + cd)
		for _, s in Walls.scanSpans(polyStuds, (z + z1) / 2) do
			local x = s[1] - ((row * stagger) % cw)
			while x < s[2] - 1e-6 do
				local x0, x1 = math.max(x, s[1]), math.min(x + cw, s[2])
				if
					x1 - x0 > 0.05
					and Walls.pointInPolygon(polyStuds, x0 + 0.01, z + 0.01)
					and Walls.pointInPolygon(polyStuds, x1 - 0.01, z1 - 0.01)
				then
					table.insert(cells, { x0, z, x1, z1, row })
				end
				x += cw
			end
		end
		row += 1
		z = z1
	end
	return cells
end

local function floorExport(room, geo)
	local rc = decor.render
	local finish = room.floor
	local style = finish.style
	local poly = {}
	for _, v in geo.polygon do
		table.insert(poly, { v.x * U, v.z * U })
	end
	local baseColor = finish.color
	if style == "tiles" or style == "stone" then
		baseColor = Color.lerp(finish.color, "#000000", 0.35)
	end
	local hasPattern = finish.pattern ~= nil and finish.pattern ~= "none"
	if hasPattern then
		baseColor = finish.color
	end
	local bbox = { x0 = math.huge, z0 = math.huge, x1 = -math.huge, z1 = -math.huge }
	for _, v in poly do
		bbox.x0, bbox.x1 = math.min(bbox.x0, v[1]), math.max(bbox.x1, v[1])
		bbox.z0, bbox.z1 = math.min(bbox.z0, v[2]), math.max(bbox.z1, v[2])
	end
	local out = {
		style = style,
		color = finish.color,
		baseColor = baseColor,
		material = finish.material and finish.material.material,
		polygon = poly,
		bbox = bbox,
		details = {},
		borders = {},
	}
	if hasPattern then
		out.pattern = WallSpec.floor(finish, bbox, bbox, rc)
		out.patternName = finish.pattern
	end
	if finish.border then
		for _, s in WallSpec.border(poly, finish.border) do
			s.color = finish.border.color
			table.insert(out.borders, s)
		end
	end
	if hasPattern then
		return out
	end
	local cw, cd, stagger, gap = 0, 0, 0, 0
	if style == "planks" then
		cw, cd, stagger = rc.plankLength, rc.plankWidth, rc.plankLength * 0.4
	elseif style == "herringbone" then
		cw, cd = rc.herringboneBlock[1] * 2, rc.herringboneBlock[1] * 2
	elseif style == "tiles" then
		cw, cd, gap = rc.tileSize, rc.tileSize, rc.groutWidth
	elseif style == "stone" then
		cw, cd, stagger, gap = rc.tileSize * 1.5, rc.tileSize, rc.tileSize * 0.75, rc.groutWidth * 1.5
	end
	if cw <= 0 then
		return out
	end
	local perCell = if style == "herringbone" then 2 else 1
	local cells = detailCells(poly, cw, cd, stagger)
	while #cells * perCell > rc.maxFloorParts do
		cw *= 1.25
		cd *= 1.25
		stagger *= 1.25
		cells = detailCells(poly, cw, cd, stagger)
	end
	for i, c in cells do
		local x0, z0, x1, z1 = c[1] + gap / 2, c[2] + gap / 2, c[3] - gap / 2, c[4] - gap / 2
		if style == "herringbone" then
			local col = math.floor((c[1] - poly[1][1]) / cw + 0.5)
			local horizontal = (col + c[5]) % 2 == 0
			for k2 = 0, 1 do
				local bx0, bz0, bx1, bz1
				if horizontal then
					local mid = (z0 + z1) / 2
					bx0, bx1 = x0, x1
					bz0, bz1 = if k2 == 0 then z0 else mid, if k2 == 0 then mid else z1
				else
					local mid = (x0 + x1) / 2
					bz0, bz1 = z0, z1
					bx0, bx1 = if k2 == 0 then x0 else mid, if k2 == 0 then mid else x1
				end
				local color = Color.jitter(finish.color, rc.colorJitter, i * 2 + k2)
				table.insert(out.details, { bx0 + 0.015, bz0 + 0.015, bx1 - 0.015, bz1 - 0.015, color })
			end
		else
			local color = Color.jitter(finish.color, rc.colorJitter, i)
			local trimW = if style == "planks" then 0.02 else 0
			table.insert(
				out.details,
				{ x0 + trimW / 2, z0 + trimW / 2, x1 - trimW / 2, z1 - trimW / 2, color }
			)
		end
	end
	return out
end

local function wallsExport(room, geo, dgeo)
	local rc = decor.render
	local out = {}
	local trims = {}
	for _, w in geo.walls do
		local dw
		for _, x in dgeo.walls do
			if x.index == w.index then
				dw = x
			end
		end
		local finish = room.walls[w.index]
		-- height profile along the template direction a -> b (grid), sampled
		local prof = {}
		local n = math.max(2, math.ceil(w.length / 2))
		for i = 0, n do
			local s = w.length * i / n
			table.insert(prof, { r3(s * U), r3(Geometry.wallHeightAt(geo, w, s) * U) })
		end
		local openings = {}
		for _, o in w.openings do
			table.insert(openings, {
				kind = o.kind,
				offset = o.offset * U,
				width = o.width * U,
				sill = o.sill * U,
				height = o.height * U,
			})
		end
		local W, H = w.length * U, dw.height * U
		local spec = WallSpec.wall(finish, W, H, { along = 0, bottom = 0, w = W, h = H }, rc, stamps)
		local wainColor = finish.wainscotColor or Color.lerp(finish.paint, "#000000", rc.wainscotShade)
		table.insert(out, {
			index = w.index,
			a = { w.a.x * U, w.a.z * U },
			b = { w.b.x * U, w.b.z * U },
			normal = { w.normal.x, w.normal.z },
			length = W,
			decorHeight = H,
			glass = w.glass,
			flipped = dw.flipped,
			openings = openings,
			profile = prof,
			paint = finish.paint,
			finish = finish,
			spec = spec,
			accent = finish.accent == true,
		})
		-- trims (Decor/Render.walls trimPart), world boxes: centre, size along/up/out, axes
		if not w.glass then
			for _, r in Walls.panelRects(dw.length, dw.height, dw.openings) do
				local pw, ph = (r.x1 - r.x0) * U, (r.y1 - r.y0) * U
				local along, bottom = r.x0 * U, r.y0 * U
				local depth = rc.wallThickness
				local function trim(name, y0, y1, d, color)
					local th = y1 - y0
					if th > 0.01 then
						local mid = along + pw / 2
						local out2 = rc.wallInset + depth + d / 2
						local cx = dw.a[1] * U + (dw.b[1] - dw.a[1]) / dw.length * mid + dw.normal[1] * out2
						local cz = dw.a[2] * U + (dw.b[2] - dw.a[2]) / dw.length * mid + dw.normal[2] * out2
						table.insert(trims, {
							name = name,
							c = { cx, y0 + th / 2, cz },
							size = { pw, th, d },
							along = { (dw.b[1] - dw.a[1]) / dw.length, 0, (dw.b[2] - dw.a[2]) / dw.length },
							color = color,
						})
					end
				end
				if finish.wainscoting and bottom < rc.wainscotHeight then
					trim(
						"Wainscot",
						bottom,
						math.min(bottom + ph, rc.wainscotHeight),
						rc.wainscotDepth,
						wainColor
					)
				end
				if finish.baseboard and bottom < 1e-6 then
					trim(
						"Baseboard",
						0,
						math.min(ph, rc.baseboardHeight),
						rc.baseboardDepth + rc.wainscotDepth,
						rc.trimColor
					)
				end
				if finish.crownMolding and math.abs((bottom + ph) - dw.height * U) < 1e-6 then
					local top = bottom + ph
					trim("Crown", top - math.min(ph, rc.crownHeight), top, rc.crownDepth, rc.trimColor)
				end
			end
		end
	end
	return out, trims
end

local function canvasesExport(room, dgeo)
	local rc = decor.render
	local out = {}
	for _, c in room.canvases or {} do
		local size = Canvas.sizeOf(c, decor.canvas.sizes, limits.canvasSize)
		local grid = Canvas.decode(c.pixels, size, limits.canvasPaletteSize)
		local palette = Canvas.paletteFor(c, decor.canvas)
		local dw
		for _, x in dgeo.walls do
			if x.index == c.wallIndex then
				dw = x
			end
		end
		local side = size * c.scale
		local A = c.origin[1] * U + side / 2
		local Up = c.origin[2] * U + side / 2
		local ux, uz = (dw.b[1] - dw.a[1]) / dw.length, (dw.b[2] - dw.a[2]) / dw.length
		local outD = rc.wallInset + rc.wallThickness + rc.canvasDepth / 2 + 0.01
		local rows = {}
		for y = 0, size - 1 do
			local row = {}
			for x = 0, size - 1 do
				local idx = Canvas.get(grid, x, y)
				row[x + 1] = if idx == 0 then "" else palette[idx]
			end
			rows[y + 1] = row
		end
		table.insert(out, {
			wallIndex = c.wallIndex,
			c = { dw.a[1] * U + ux * A + dw.normal[1] * outD, Up, dw.a[2] * U + uz * A + dw.normal[2] * outD },
			along = { ux, 0, uz },
			normal = { dw.normal[1], 0, dw.normal[2] },
			side = side,
			size = size,
			palette = c.palette or decor.canvas.defaultPalette,
			rows = rows,
		})
	end
	return out
end

-- Decor/Render.pipes, transcribed to primitives (studs)
local function pipesExport(room)
	local rc = decor.render
	local u = limits.pipeGridUnitStuds
	local out = {}
	for _, st in room.pipes or {} do
		local color = st.color or decor.pipes.defaultColor
		local d = rc.pipeDiameter
		local function centre(c)
			return { (c.x + 0.5) * u, (c.y + 0.5) * u, (c.z + 0.5) * u }
		end
		local function add(a, b2, k)
			return { a[1] + b2[1] * k, a[2] + b2[2] * k, a[3] + b2[3] * k }
		end
		local function dv(t)
			return { t.x, t.y, t.z }
		end
		for _, seg in st.segments do
			local shape = Pipes.shape(seg)
			local first, last = shape.cells[1], shape.cells[#shape.cells]
			if seg.kind == "straight" then
				table.insert(out, {
					kind = "cyl",
					a = add(centre(first), dv(shape.ports[1].dir), u / 2),
					b = add(centre(last), dv(shape.ports[2].dir), u / 2),
					d = d,
					color = color,
				})
			elseif seg.kind == "board" then
				local long = dv(Pipes.rotate({ x = 1, y = 0, z = 0 }, seg.rotation))
				local pd = dv(shape.ports[1].dir)
				local normal = { -pd[1], -pd[2], -pd[3] }
				local c0, c1 = centre(first), centre(last)
				local mid = { (c0[1] + c1[1]) / 2, (c0[2] + c1[2]) / 2, (c0[3] + c1[3]) / 2 }
				mid = add(mid, normal, -(u / 2 - rc.boardThickness / 2))
				table.insert(out, {
					kind = "board",
					c = mid,
					long = long,
					up = normal,
					size = { #shape.cells * u, rc.boardThickness, rc.boardDepth },
					color = color,
				})
			else
				local c = centre(first)
				local ports = shape.ports
				local function cyl(a, b2, dd, col)
					table.insert(out, { kind = "cyl", a = a, b = b2, d = dd, color = col or color })
				end
				local straightThrough = #ports == 2
					and ports[1].dir.x == -ports[2].dir.x
					and ports[1].dir.y == -ports[2].dir.y
					and ports[1].dir.z == -ports[2].dir.z
				if straightThrough then
					cyl(add(c, dv(ports[1].dir), u / 2), add(c, dv(ports[2].dir), u / 2), d)
				else
					for _, port in ports do
						cyl(c, add(c, dv(port.dir), u / 2), d)
					end
				end
				if seg.kind == "elbow" or seg.kind == "tee" or seg.kind == "cross" then
					table.insert(out, { kind = "ball", c = c, d = d * 1.25, color = color })
				elseif seg.kind == "valve" then
					local dir = dv(ports[1].dir)
					local up = if math.abs(dir[2]) < 0.9 then { 0, 1, 0 } else { 1, 0, 0 }
					cyl(c, add(c, up, u * 0.45), d * 0.4)
					cyl(add(c, up, u * 0.4), add(c, up, u * 0.5), d * 2, "#B23A2E")
				elseif seg.kind == "end_cap" then
					local dir = dv(ports[1].dir)
					cyl(add(c, dir, -u * 0.15), add(c, dir, u * 0.1), d * 1.3)
				elseif seg.kind == "bracket" then
					local dir = dv(ports[1].dir)
					cyl(add(c, dir, -u / 2), add(c, dir, -(u / 2 - 0.08)), u * 0.7)
				end
			end
		end
	end
	return out
end

local function cameraPoses(geo, room)
	local b = geo.bounds
	local bounds = {
		minX = b.minX * U,
		minZ = b.minZ * U,
		maxX = b.maxX * U,
		maxZ = b.maxZ * U,
		floorY = 0,
		ceilingY = (geo.ceilingHeight or 24) * U,
	}
	local cfg = inputCfg.camera or inputCfg.viewCamera or inputCfg
	local poses = {}
	for k = 0, 3 do
		poses["corner" .. k] = CameraRig.preset("corner", bounds, cfg, { corner = k })
	end
	-- the corner preset after a few pinch-zooms in (still clamped by CameraRig.clamp)
	for k = 0, 3 do
		local z = CameraRig.copy(poses["corner" .. k])
		z.distance *= 0.8
		poses["cornerzoom" .. k] = CameraRig.clamp("corner", z, bounds, cfg)
	end
	poses.top = CameraRig.preset("top", bounds, cfg, { aspect = 16 / 9 })
	local hero = (room.__hero or 0) % 4
	poses.hero = CameraRig.copy(poses["cornerzoom" .. hero])
	poses.heroCorner = hero
	poses.showcase = CameraRig.preset("showcase", bounds, cfg, { from = poses["corner" .. hero] })
	-- walk: stand near the door wall looking across the room toward the far corner
	local cx, cz = (bounds.minX + bounds.maxX) / 2, (bounds.minZ + bounds.maxZ) / 2
	local fx, fz =
		bounds.minX + (bounds.maxX - bounds.minX) * 0.2, bounds.minZ + (bounds.maxZ - bounds.minZ) * 0.18
	local dx, dz = cx - fx + (bounds.maxX - cx) * 0.4, cz - fz + (bounds.maxZ - cz) * 0.4
	local from =
		{ focus = { x = fx, y = 0, z = fz }, yaw = math.atan2(-dx, -dz), pitch = 0, distance = 0, fov = 70 }
	local walk = CameraRig.preset("walk", bounds, cfg, { from = from })
	walk.pitch = math.rad(-8) -- looking slightly down, within walkMin/MaxPitch
	poses.walk = CameraRig.clamp("walk", walk, bounds, cfg)
	-- "wall" mode facing the painted canvas (ViewCamera.wallFor + CameraRig.wallPose), phone landscape
	local cw = room.canvases and room.canvases[1]
	if cw then
		local w = geo.walls[cw.wallIndex]
		poses.wall = CameraRig.wallPose({
			a = { x = w.a.x * U, z = w.a.z * U },
			b = { x = w.b.x * U, z = w.b.z * U },
			normal = { x = w.normal.x, z = w.normal.z },
			height = math.min(w.height, w.heightEnd) * U,
		}, bounds, cfg, 844 / 390)
	end
	for name, p in poses do
		if type(p) ~= "table" then
			continue
		end
		p.position = CameraRig.position(p)
		p.look = CameraRig.look(p.yaw, p.pitch)
	end
	return poses, bounds, cfg
end

-- ------------------------------------------------------------ main

fs.writeDir(OUT)
local index = {}
for _, spec in ROOMS do
	local theme = themes[spec.theme]
	local template = templates[spec.template]
	assert(theme and template, spec.id)
	local room = State.new(1, spec.template, spec.size, template)
	room.name = theme.title
	local geo = Geometry.cached(template, spec.size, room.tweaks, limits)
	assert(geo, "geometry " .. spec.template)
	local report = {}
	local ctx = applyDecor(spec, room, geo, report)
	local placer = Placer.new(room, template, geo)
	-- keep wall items clear of the painted canvas
	for _, c in room.canvases do
		local dw
		for _, x in ctx.geometry.walls do
			if x.index == c.wallIndex then
				dw = x
			end
		end
		local side = Canvas.sizeOf(c, decor.canvas.sizes, limits.canvasSize) * c.scale / U
		local a0 = c.origin[1]
		-- decor "along" (viewer-left) -> Geometry along (template a -> b)
		if dw.flipped then
			a0 = dw.length - c.origin[1] - side
		end
		placer.avoidWall[c.wallIndex] = { { a0 - 1, a0 + side + 1, c.origin[2] - 1, c.origin[2] + side + 1 } }
	end
	local used = { families = {} }
	local pctx = { rugs = 0, prefWall = nil }
	local placedCount = {}
	local _rng = Rng.seeded(spec.seed)
	local function placeDef(def, kindTag)
		local uid, how = placer:place(def, pctx)
		if uid then
			placedCount[def.category] = (placedCount[def.category] or 0) + 1
			if isRug(def) then
				pctx.rugs += 1
				if pctx.rugs == 1 then
					local x, z = centreOfItem(room, room.items[uid], geo)
					pctx.rugCentre = { x, z }
					local b = geo.bounds
					pctx.secondRug = { b.minX + (b.maxX - b.minX) * 0.25, b.minZ + (b.maxZ - b.minZ) * 0.72 }
				end
			end
			if def.category == "tables" and pctx.table == nil then
				local x, z = centreOfItem(room, room.items[uid], geo)
				pctx.table = { x, z }
			end
			table.insert(report, string.format("+ %-28s %-10s %s", def.id, how, kindTag or ""))
		else
			table.insert(report, string.format("- %-28s no valid spot (%s)", def.id, how or "?"))
		end
		return uid
	end
	for _, step in spec.plan do
		if step[1] == "auto" then
			for _, def in pickAuto(theme, step[2], step[3], used) do
				placeDef(def, step[2])
			end
		elseif step[1] == "ids" then
			for _, id in step[2] do
				placeDef(assert(catalog:get(id), id), "pick")
			end
		elseif step[1] == "extra" then
			-- more of the best on-theme items of a category (a second copy at most)
			local pool = {}
			for _, def in catalog:all() do
				if
					def.category == step[2]
					and EARN[def.unlock.type]
					and RemixSeed.relevance(def, theme) > 0
				then
					table.insert(pool, { def = def, s = RemixSeed.relevance(def, theme) })
				end
			end
			table.sort(pool, function(a, b)
				if a.s ~= b.s then
					return a.s > b.s
				end
				return a.def.id < b.def.id
			end)
			local n = 0
			for _, e in pool do
				if n >= step[3] then
					break
				end
				local have = 0
				for _, it in room.items do
					if it.itemId == e.def.id then
						have += 1
					end
				end
				if have < 2 and placeDef(e.def, "extra") then
					n += 1
				end
			end
		elseif step[1] == "mounts" then
			-- small mountable items (books, candles, potted plants...) on shelves and tables
			local pool = {}
			for _, def in catalog:all() do
				if
					EARN[def.unlock.type]
					and hasSurface(def, "mount")
					and def.footprint[1] <= 1.5
					and def.footprint[2] <= 1.5
					and RemixSeed.relevance(def, theme) > 0
				then
					table.insert(pool, { def = def, s = RemixSeed.relevance(def, theme) })
				end
			end
			table.sort(pool, function(a, b)
				if a.s ~= b.s then
					return a.s > b.s
				end
				return a.def.id < b.def.id
			end)
			local n, i, copies = 0, 1, {}
			local guard = 0
			while n < step[2] and #pool > 0 and guard < 200 do
				guard += 1
				local def = pool[(i - 1) % math.min(#pool, 6) + 1].def
				i += 1
				if (copies[def.id] or 0) < 2 then
					local uid = placer:mount(def)
					if uid then
						copies[def.id] = (copies[def.id] or 0) + 1
						n += 1
						table.insert(report, string.format("+ %-28s mount", def.id))
					end
				end
			end
		end
	end
	applyLights(spec, room, ctx)
	buildPipeShelf(spec, room, geo, ctx, report)
	State.recount(room, catalog)

	-- re-validate the finished room exactly like a layout tweak would
	local okRoom, whyRoom, badUid = Validate.checkRoom(room, catalog, template, limits)
	table.insert(
		report,
		"checkRoom: " .. tostring(okRoom) .. " " .. tostring(whyRoom) .. " " .. tostring(badUid)
	)

	-- scores
	local mood = Lighting.estimateMood(room, catalog)
	local tm = ThemeMatch.compute(room, theme, catalog, scoringCfg, mood)
	local craft = Craft.compute(room, catalog, template, scoringCfg)

	-- export
	local items = {}
	for _, uid in State.sortedUids(room) do
		local it = room.items[uid]
		local def = catalog:get(it.itemId)
		local specShape = Shapes.build(def)
		local colors = table.clone(def.defaultColors or {})
		for k, v in it.colors or {} do
			colors[k] = v
		end
		local m = placementCF(room, it, def, geo)
		table.insert(items, {
			uid = uid,
			id = def.id,
			name = def.name,
			category = def.category,
			surface = it.surface,
			parentUid = it.parentUid,
			footprint = def.footprint,
			height = def.height,
			colors = colors,
			mats = firstMats(def, it),
			light = def.light ~= nil,
			lightKind = def.light and def.light.kind or nil,
			lightColor = it.light and it.light.color or (def.light and def.light.defaultColor) or nil,
			lightSettings = it.light,
			castsShadows = def.light and def.light.castsShadows or nil,
			parts = specShape.parts,
			lightAnchor = specShape.lightAnchor,
			m = matOut(m),
		})
	end
	local dgeo = ctx.geometry
	local wallsOut, trims = wallsExport(room, geo, dgeo)
	-- ceiling heightfield (studs) on a 1-stud lattice over the bounds
	local b = geo.bounds
	local hf = { x0 = b.minX * U, z0 = b.minZ * U, step = 1, rows = {} }
	local nx = math.ceil((b.maxX - b.minX) * U)
	local nz = math.ceil((b.maxZ - b.minZ) * U)
	for j = 0, nz do
		local row = {}
		for i = 0, nx do
			local x = math.min(b.maxX, b.minX + i / U)
			local z = math.min(b.maxZ, b.minZ + j / U)
			row[i + 1] = r3(Geometry.ceilingHeightAt(geo, x, z) * U)
		end
		hf.rows[j + 1] = row
	end
	room.__hero = spec.heroCorner
	local poses, camBounds, camCfg = cameraPoses(geo, room)
	room.__hero = nil
	local look = Presets.resolve(visuals, theme, "build", { themes = themes })
	local amb = decor.lighting.presets[room.ambient.preset] or decor.lighting.presets.custom
	local data = {
		id = spec.id,
		themeId = spec.theme,
		themeTitle = theme.title,
		themeFamily = theme.family,
		templateId = spec.template,
		templateName = template.name,
		size = spec.size,
		gridUnit = U,
		itemCount = room.itemCount,
		lightCount = room.lightCount,
		geometry = {
			ceiling = geo.ceiling,
			ceilingHeight = geo.ceilingHeight * U,
			openAir = geo.openAir,
			halfWall = geo.halfWall and geo.halfWall * U or nil,
			glassCeiling = geo.glassCeiling,
			polygon = (function()
				local p = {}
				for _, v in geo.polygon do
					table.insert(p, { v.x * U, v.z * U })
				end
				return p
			end)(),
			bounds = camBounds,
			heightfield = hf,
		},
		walls = wallsOut,
		trims = trims,
		floor = floorExport(room, geo),
		canvases = canvasesExport(room, dgeo),
		pipes = pipesExport(room),
		items = items,
		ambient = room.ambient,
		ambientPreset = amb,
		look = { presetId = look.presetId, preset = look.preset },
		camera = { poses = poses, cfg = camCfg },
		scores = {
			mood = mood,
			themeMatch = tm,
			craft = craft,
		},
		room = room, -- the raw RoomState (what Room/Codec would serialise)
		report = report,
	}
	fs.writeFile(OUT .. "/" .. spec.id .. ".json", serde.encode("json", data, false))
	print(
		string.format(
			"%-24s %-18s %-16s items=%d lights=%d TM=%.1f craft=%s",
			spec.id,
			spec.theme,
			spec.template,
			room.itemCount,
			room.lightCount,
			tm.total,
			tostring(craft.total or craft.points or craft.completeness)
		)
	)
	for _, line in report do
		if string.sub(line, 1, 1) ~= "+" then
			print("    " .. line)
		end
	end
	table.insert(index, {
		id = spec.id,
		theme = spec.theme,
		template = spec.template,
		items = room.itemCount,
		lights = room.lightCount,
		themeMatch = tm.total,
		craft = craft,
	})
end
fs.writeFile(OUT .. "/index.json", serde.encode("json", index, true))

-- ------------------------------------------------------------ element sheet data
-- Every swatch below goes through the same Decor ops / pure modules as the rooms.
do
	local LightFx = require(SRC .. "Decor/LightFx")
	local els = { walls = {}, floors = {}, canvases = {}, lights = {}, pipes = {}, temperature = {} }
	local rc = decor.render
	local W, H = 6, 4.5 -- studs, one wall swatch
	local base = {
		paint = "#F3E3CF",
		patternColor = "#C9785B",
		secondColor = "#7FA38A",
		patternScale = 1,
		wainscoting = false,
		baseboard = false,
		crownMolding = false,
	}
	local function wallSwatch(name, patch)
		local f = table.clone(base)
		for k, v in patch do
			f[k] = v
		end
		local ok, why = Finishes.validateWall2(f, decor.finishes, stamps)
		assert(ok, name .. ": " .. tostring(why))
		table.insert(
			els.walls,
			{
				name = name,
				paint = ok.paint,
				spec = WallSpec.wall(ok, W, H, { along = 0, bottom = 0, w = W, h = H }, rc, stamps),
			}
		)
	end
	for _, p in decor.finishes.wall2.patterns do
		wallSwatch(p, { pattern = p })
	end
	wallSwatch(
		"two-tone (split)",
		{ pattern = "plain", treatment = "split", secondColor = "#7FA38A", splitHeight = 0.4 }
	)
	wallSwatch(
		"ombre",
		{ pattern = "plain", treatment = "ombre", paint = "#F6D186", secondColor = "#D9825B" }
	)
	wallSwatch(
		"stencil (heart)",
		{ pattern = "plain", stencil = "heart", stencilSpacing = 6, patternColor = "#E07A5F" }
	)
	wallSwatch(
		"split + stripes",
		{
			pattern = "stripes",
			treatment = "split",
			secondColor = "#F6EFE6",
			splitHeight = 0.45,
			patternColor = "#7FA38A",
		}
	)
	wallSwatch(
		"ombre + polka",
		{
			pattern = "polka",
			treatment = "ombre",
			paint = "#A3C4DC",
			secondColor = "#2E3F6E",
			patternColor = "#FFFFFF",
		}
	)

	-- floors: a 10 x 7 stud room (square_small S polygon clipped by the real Decor floor maths)
	local fTemplate = templates.square_small
	local fRoom = State.new(1, "square_small", "S", fTemplate)
	local fGeo = Geometry.cached(fTemplate, "S", nil, limits)
	local fctx = decorCtx(fRoom, fGeo)
	local function floorSwatch(name, finish)
		fRoom.floor = Finishes.defaultFloor(decor.finishes)
		local ok, why = Ops.setFloorFinish2(fRoom, { finish = finish }, fctx)
		assert(ok, name .. ": " .. tostring(why))
		local fe = floorExport(fRoom, fGeo)
		fe.name = name
		table.insert(els.floors, fe)
	end
	floorSwatch(
		"planks",
		{ style = "planks", color = "#B98A5E", material = { material = "wood", wood = "oak" } }
	)
	floorSwatch(
		"herringbone",
		{ style = "herringbone", color = "#9C6B45", material = { material = "wood", wood = "walnut" } }
	)
	floorSwatch("tiles", { style = "tiles", color = "#E9E4DA", material = { material = "tile" } })
	floorSwatch("stone", { style = "stone", color = "#A89C8C", material = { material = "stone" } })
	floorSwatch("carpet", { style = "carpet", color = "#7FA38A", material = { material = "fabric" } })
	floorSwatch("concrete", { style = "concrete", color = "#B8B4AC", material = { material = "stone" } })
	floorSwatch(
		"checker + border",
		{
			style = "tiles",
			color = "#F5EFE6",
			material = { material = "tile" },
			pattern = "checker",
			patternColor = "#2E3F6E",
			border = { color = "#C9A227", width = 0.5, inset = 0.5 },
		}
	)
	floorSwatch(
		"terrazzo",
		{
			style = "stone",
			color = "#EDE3D6",
			material = { material = "stone" },
			pattern = "terrazzo",
			patternColor = "#D9825B",
		}
	)
	floorSwatch(
		"chevron",
		{
			style = "planks",
			color = "#C49A6C",
			material = { material = "wood", wood = "oak" },
			pattern = "chevron",
			patternColor = "#8B5E3C",
		}
	)

	-- canvases: one 32 x 32 canvas per palette set, painted with stamps in ONE CanvasBatch
	local cRoom = State.new(1, "square_small", "M", fTemplate)
	local cGeo = Geometry.cached(fTemplate, "M", nil, limits)
	local cctx = decorCtx(cRoom, cGeo)
	local sets = {
		{
			"classic",
			9,
			{ { "rainbow", 16, 9 }, { "cloud", 8, 22 }, { "cat_face", 22, 22 }, { "sparkle", 5, 4 } },
		},
		{
			"pastel_dream",
			10,
			{ { "fantasy_unicorn", 16, 15 }, { "heart", 5, 5 }, { "star", 27, 5 }, { "flower", 26, 26 } },
		},
		{
			"ocean_deep",
			9,
			{
				{ "ocean_octopus", 16, 17 },
				{ "ocean_fish", 6, 6 },
				{ "ocean_shell", 27, 27 },
				{ "ocean_wave", 5, 27 },
			},
		},
		{
			"cosmic_night",
			1,
			{
				{ "space_astronaut", 16, 16 },
				{ "space_planet", 26, 6 },
				{ "star", 5, 26 },
				{ "space_comet", 7, 6 },
			},
		},
	}
	for i, s in sets do
		local ops = { { op = "fill", at = { 0, 0 }, paletteIndex = s[2] } }
		for _, st in s[3] do
			table.insert(ops, { op = "stamp", stampId = st[1], at = { st[2], st[3] } })
		end
		local ok, why = Ops.canvasBatch(cRoom, { wallIndex = i, ops = ops, palette = s[1] }, cctx)
		assert(ok, "canvas " .. s[1] .. ": " .. tostring(why))
	end
	for i, cv in canvasesExport(cRoom, cctx.geometry) do
		cv.name = sets[i][1]
		table.insert(els.canvases, cv)
	end

	-- light animations: LightFx.factor sampled over 4 s for 5 lights in a row (index drives chase)
	local fx = decor.lighting.fx
	for _, anim in fx.anims do
		local rows = {}
		for idx = 1, 5 do
			local samples = {}
			for k = 0, 79 do
				table.insert(samples, LightFx.factor(anim, 1, k * 0.05, idx * 11, idx, fx.minFactor))
			end
			rows[idx] = samples
		end
		table.insert(els.lights, { anim = anim, rows = rows })
	end
	for k = 0, 20 do
		table.insert(els.temperature, Lighting.temperatureToHex(k / 20, decor.lighting.temperatureStops))
	end
	els.presets = {}
	for _, name in { "cozy", "bright", "moody", "neon", "candlelit" } do
		local p = decor.lighting.presets[name]
		table.insert(els.presets, {
			name = name,
			color = if p.colors
				then p.colors[1]
				elseif p.temperature then Lighting.temperatureToHex(
					p.temperature,
					decor.lighting.temperatureStops
				)
				else "#FFFFFF",
			colors = p.colors,
			ambient = p.ambient,
		})
	end

	-- pipe kit: a wall-mounted two-shelf unit made of every segment kind, through Ops.pipe
	local pRoom = State.new(1, "square_small", "S", fTemplate)
	local pctx = decorCtx(pRoom, fGeo)
	local segs = {
		{ kind = "end_cap", cell = { x = 4, y = 0, z = 1 }, rotation = { 0, 0, 3 } }, -- port -X rotated to point up
		{ kind = "straight", length = 3, cell = { x = 4, y = 1, z = 1 }, rotation = { 0, 0, 1 } },
		{ kind = "valve", cell = { x = 4, y = 4, z = 1 }, rotation = { 0, 0, 1 } },
		{ kind = "tee", cell = { x = 4, y = 5, z = 1 }, rotation = { 1, 0, 1 } }, -- ports down, up, +X
		{ kind = "straight", length = 4, cell = { x = 5, y = 5, z = 1 }, rotation = { 0, 0, 0 } },
		{ kind = "elbow", cell = { x = 9, y = 5, z = 1 }, rotation = { 3, 0, 0 } }, -- ports -X, up
		{ kind = "board", length = 6, cell = { x = 4, y = 6, z = 1 }, rotation = { 0, 0, 0 } },
	}
	local sid
	for i, sg in segs do
		local ok, why = Ops.pipe(pRoom, { op = "add", structureId = sid, segment = sg }, pctx)
		if not ok then
			print("  element pipe seg " .. i .. " (" .. sg.kind .. ") rejected: " .. tostring(why))
		elseif sid == nil then
			sid = pRoom.pipes[#pRoom.pipes].id
		end
	end
	if sid then
		Ops.pipe(
			pRoom,
			{ op = "set_finish", structureId = sid, finish = { material = "metal" }, color = "#B87333" },
			pctx
		)
	end
	els.pipes = pipesExport(pRoom)
	els.pipeStructures = pRoom.pipes
	-- the shelf from the cozy cabin as well
	fs.writeFile(OUT .. "/elements.json", serde.encode("json", els, false))
	print(
		string.format(
			"elements: %d wall swatches, %d floors, %d canvases, %d pipe primitives",
			#els.walls,
			#els.floors,
			#els.canvases,
			#els.pipes
		)
	)
end
