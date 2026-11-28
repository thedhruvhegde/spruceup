--!strict
local Windows = require("../../../src/shared/Decor/Windows")
local Walls = require("../../../src/shared/Decor/Walls")
local Ops = require("../../../src/shared/Decor/Ops")
local Guard = require("../../../src/shared/Guard")
local Ext = require("../../../src/shared/Remotes/Ext/Decor")
local Config = require("../../../src/shared/Config")
local F = require("./Wave2Fixtures")

local wcfg = Config.get("windows")
local matCfg = Config.get("materials")
local gu = F.limits.gridUnitStuds
local EPS = 1e-3
local STRUCTURAL = { frame = true, mullion = true, lead = true, glass = true, filler = true, sill = true }

local function finish(style: string, glass: string?, treatment: string?): any
	return { style = style, glass = glass or "clear", frameColor = "#FFFFFF", treatment = treatment or "none" }
end

-- Asserts the spec of `f` fits an opening W x H (studs) in a wall of thickness d.
local function checkFit(f: any, W: number, H: number, d: number, label: string)
	local spec = Windows.spec(f, { width = W, height = H, wallThickness = d }, wcfg, matCfg)
	assert(#spec.parts > 0, label .. ": no parts")
	assert(#spec.parts <= wcfg.maxPartsPerWindow, `{label}: {#spec.parts} parts`)
	local tc = wcfg.treatment
	local styleOf: any = nil
	for _, s in wcfg.styles do
		if s.id == f.style then
			styleOf = s
		end
	end
	local bayDepth = if f.style == "bay" then math.min(styleOf.depthStuds, W * styleOf.depthFraction) else 0
	local hasGlass = false
	for i, p in spec.parts do
		local e = Windows.extents(p)
		local where = `{label} part {i} ({p.role})`
		assert(p.sx > 0 and p.sy > 0 and p.sz > 0, where .. ": empty size")
		if STRUCTURAL[p.role] then
			assert(
				e.x0 >= -W / 2 - EPS and e.x1 <= W / 2 + EPS,
				`{where}: x {e.x0}..{e.x1} outside ±{W / 2}`
			)
			assert(e.y0 >= -EPS and e.y1 <= H + EPS, `{where}: y {e.y0}..{e.y1} outside 0..{H}`)
			local zIn = d / 2 + wcfg.frame.sillDepthStuds + EPS
			assert(e.z0 >= -zIn and e.z1 <= math.max(d / 2, bayDepth + d) + EPS, `{where}: z {e.z0}..{e.z1}`)
		else
			local side = math.max(tc.overhangStuds, W * ((styleOf and styleOf.shutterFraction) or 0))
			assert(e.x0 >= -W / 2 - side - EPS and e.x1 <= W / 2 + side + EPS, `{where}: x`)
			assert(e.y0 >= -EPS and e.y1 <= H + tc.rodRiseStuds + tc.rodDiameterStuds + EPS, `{where}: y`)
			assert(e.z1 <= -d / 2 + EPS, `{where}: treatments hang inside the room`)
		end
		if p.role == "glass" then
			hasGlass = true
			-- panes stay inside the frame
			local inner = spec.inner
			assert(e.y0 >= inner.y0 - EPS and e.y1 <= inner.y1 + EPS, `{where}: pane y outside the frame`)
			assert(e.x0 >= inner.x0 - EPS and e.x1 <= inner.x1 + EPS, `{where}: pane x outside the frame`)
			assert(p.glass and p.transparency ~= nil and p.enum, `{where}: glass look missing`)
		end
	end
	assert(hasGlass, label .. ": no glass")
end

-- Is (x, y) inside the part's footprint on the opening plane? Exact for
-- in-plane rotations and discs; parts turned about the vertical (bay) use
-- their projected extents.
local COVER = { frame = true, glass = true, filler = true, mullion = true, lead = true, sill = true }
local function covers(p: any, x: number, y: number): boolean
	if p.shape == "disc" then
		local rx, ry = p.sx / 2, p.sy / 2
		local dx, dy = (x - p.cx) / rx, (y - p.cy) / ry
		return dx * dx + dy * dy <= 1
	end
	if p.rotZ and p.rotZ % 180 ~= 0 then
		local a = math.rad(p.rotZ)
		local dx, dy = x - p.cx, y - p.cy
		-- undo the clockwise in-plane rotation
		local lx = dx * math.cos(a) - dy * math.sin(a)
		local ly = dx * math.sin(a) + dy * math.cos(a)
		return math.abs(lx) <= p.sx / 2 and math.abs(ly) <= p.sy / 2
	end
	local e = Windows.extents(p)
	return x >= e.x0 and x <= e.x1 and y >= e.y0 and y <= e.y1
end

local function gaps(f: any, W: number, H: number, d: number, n: number): { string }
	local spec = Windows.spec(f, { width = W, height = H, wallThickness = d }, wcfg, matCfg)
	local list = {}
	for _, p in spec.parts do
		if COVER[p.role] then
			table.insert(list, p)
		end
	end
	local out: { string } = {}
	for j = 0, n - 1 do
		for i = 0, n - 1 do
			local x = -W / 2 + W * (i + 0.5) / n
			local y = H * (j + 0.5) / n
			local hit = false
			for _, p in list do
				if covers(p, x, y) then
					hit = true
					break
				end
			end
			if not hit then
				table.insert(out, string.format("(%.2f, %.2f)", x, y))
			end
		end
	end
	return out
end

local function templateOpenings(): { { any } }
	local out = {}
	for id, t in Config.templates() do
		local sizes = {}
		for k in t.sizes do
			table.insert(sizes, k)
		end
		table.sort(sizes, function(a: string, b: string): boolean
			return t.sizes[a] < t.sizes[b]
		end)
		for _, size in { sizes[1], sizes[#sizes] } do -- min and max template sizes
			local room = F.room(id)
			room.size = size
			local geo = Walls.resolve(room, nil, Config.templates(), F.limits)
			for _, info in Windows.slots(geo) do
				if info.kind == "wall" then
					table.insert(out, { `{id}/{size}#{info.slot}`, info.opening })
				end
			end
		end
	end
	return out
end

return function(T)
	T.describe("Decor.Windows (wave 3)", function()
		T.it("data mirrors the type enums: 11 styles, 8 glass types, 5 treatments", function()
			T.expect(#Windows.STYLES).toBe(11)
			T.expect(#Windows.GLASS).toBe(8)
			local ids = {}
			for _, s in wcfg.styles do
				table.insert(ids, s.id)
			end
			T.expect(F.equal(ids, Windows.STYLES)).toBe(true)
			T.expect(F.equal(wcfg.glassTypes, Windows.GLASS)).toBe(true)
			T.expect(F.equal(wcfg.treatments, Windows.TREATMENTS)).toBe(true)
			assert(wcfg.glass == nil, "glass looks belong in data/materials.json")
		end)

		T.it("the glass enum is mapped completely through materials.json", function()
			for _, g in Windows.GLASS do
				local look = matCfg.glass[g]
				assert(look, "materials.json glass has no " .. g)
				local resolved = Windows.glass(matCfg, g, "#336699")
				T.expect(resolved.glass).toBe(g)
				T.expect(resolved.enum).toBe(look.enum)
				T.expect(resolved.transparency).toBe(look.transparency)
				assert(string.match(resolved.color, "^#%x%x%x%x%x%x$"), g .. " colour")
				-- the remote accepts it
				assert(
					Guard.validate(Ext.SetWindowFinish.schema, { slot = 1, finish = finish("classic", g) }),
					g .. " rejected by the schema"
				)
			end
			T.expect(Windows.glass(matCfg, "rainbow").enum).toBe("ForceField")
			T.expect(Windows.glass(matCfg, "tinted", "#336699").color).toBe("#336699")
			for _, st in Windows.STYLES do
				assert(Guard.validate(Ext.SetWindowFinish.schema, { slot = 1, finish = finish(st) }), st)
			end
		end)

		T.it("every wall style fits every template window at the min and max sizes", function()
			local openings = templateOpenings()
			assert(#openings >= 10, "too few template windows: " .. #openings)
			local n = 0
			for _, entry in openings do
				local o = entry[2]
				for _, st in Windows.STYLES do
					if st ~= "skylight" then
						for _, d in { 0.2, 1 } do
							checkFit(finish(st), o.width * gu, o.height * gu, d, `{entry[1]} {st} d={d}`)
							n += 1
						end
					end
				end
			end
			print(`    [windows] {n} style x opening fits checked`)
		end)

		T.it("styles also fit extreme openings, treatments included", function()
			for _, wh in { { 1, 1 }, { 1, 6 }, { 8, 1.5 }, { 12, 10 } } do
				for _, st in Windows.STYLES do
					if st ~= "skylight" then
						for _, t in Windows.TREATMENTS do
							checkFit(finish(st, "stained", t), wh[1], wh[2], 0.5, `{st}/{t} {wh[1]}x{wh[2]}`)
						end
					end
				end
				checkFit(finish("skylight"), wh[1], wh[2], 0.5, `skylight {wh[1]}x{wh[2]}`)
			end
		end)

		T.it("frame, glass and fillers cover the whole opening for every style (no sky gaps)", function()
			local sizes: { [string]: { number } } = {}
			for _, entry in templateOpenings() do
				local o = entry[2]
				sizes[`{o.width}x{o.height}`] = { o.width * gu, o.height * gu }
			end
			for _, wh in { { 1, 1 }, { 1, 6 }, { 8, 1.5 }, { 3, 3 }, { 12, 10 } } do
				sizes[`x{wh[1]}x{wh[2]}`] = wh
			end
			local checked = 0
			for label, wh in sizes do
				for _, st in Windows.STYLES do
					local miss = gaps(finish(st), wh[1], wh[2], 0.5, 28)
					assert(#miss == 0, `{st} {label}: {#miss} uncovered points, e.g. {miss[1]}`)
					checked += 1
				end
			end
			print(`    [windows] coverage checked for {checked} style x size cases`)
		end)

		T.it("round porthole: fillers hug the circle and the glass shows through the middle", function()
			local W, H = 3, 3
			local spec =
				Windows.spec(finish("round"), { width = W, height = H, wallThickness = 0.5 }, wcfg, matCfg)
			local fillers = 0
			for _, p in spec.parts do
				if p.role == "filler" then
					fillers += 1
					assert(p.wallColored, "filler not wall coloured")
					-- no filler covers the middle of the pane
					assert(not covers(p, 0, H / 2), "filler over the pane centre")
					assert(not covers(p, W * 0.3, H / 2), "filler deep inside the circle")
				end
			end
			assert(fillers >= 8, "too few corner fillers: " .. fillers)
			T.expect(#gaps(finish("round"), W, H, 0.5, 60)).toBe(0)
			-- a wide opening keeps the circle and fills both sides
			T.expect(#gaps(finish("round"), 6, 2, 0.5, 40)).toBe(0)
		end)

		T.it("stained glass uses several colours; slim_modern has a thinner frame", function()
			local spec = Windows.spec(
				finish("stained", "stained"),
				{ width = 4, height = 4, wallThickness = 0.5 },
				wcfg,
				matCfg
			)
			local colors: { [string]: boolean } = {}
			local panes = 0
			for _, p in spec.parts do
				if p.role == "glass" then
					panes += 1
					colors[p.color :: string] = true
				end
			end
			T.expect(panes).toBe(9)
			local nc = 0
			for _ in colors do
				nc += 1
			end
			assert(nc >= 3, "stained glass is monochrome")
			local slim = Windows.spec(
				finish("slim_modern"),
				{ width = 4, height = 4, wallThickness = 0.5 },
				wcfg,
				matCfg
			)
			local classic =
				Windows.spec(finish("classic"), { width = 4, height = 4, wallThickness = 0.5 }, wcfg, matCfg)
			assert(slim.frame < classic.frame, "slim frame")
		end)

		T.it("bay projects outward; treatments sit inside the room", function()
			local spec = Windows.spec(
				finish("bay", "clear", "curtains"),
				{ width = 6, height = 4, wallThickness = 0.5 },
				wcfg,
				matCfg
			)
			local maxZ, rotated = -math.huge, false
			for _, p in spec.parts do
				if p.role == "glass" then
					maxZ = math.max(maxZ, p.cz)
					rotated = rotated or p.rotY ~= nil
				end
				if p.role == "treatment" then
					assert(p.cz < 0, "treatment outside")
				end
			end
			assert(maxZ > 0.5 and rotated, "bay does not project")
		end)

		T.it("validate: skylight-only ceiling slots, bad glass/colour/treatment rejected", function()
			assert(Windows.validate(finish("arched"), wcfg, false))
			T.expect((Windows.validate(finish("skylight"), wcfg, false))).toBe(nil)
			T.expect((Windows.validate(finish("arched"), wcfg, true))).toBe(nil)
			assert(Windows.validate(finish("skylight"), wcfg, true))
			T.expect((Windows.validate(finish("skylight", "clear", "curtains"), wcfg, true))).toBe(nil)
			T.expect((Windows.validate(finish("classic", "lava"), wcfg))).toBe(nil)
			T.expect((Windows.validate({ style = "classic", glass = "clear", frameColor = "white" }, wcfg)))
				.toBe(nil)
			T.expect((Windows.validate(finish("classic", "clear", "drapes"), wcfg))).toBe(nil)
			local ok =
				assert(Windows.validate({ style = "classic", glass = "clear", frameColor = "#abcdef" }, wcfg))
			T.expect(ok.frameColor).toBe("#ABCDEF")
			T.expect(ok.treatment).toBe("none")
		end)

		T.it("slot numbering: walls in order, windows by offset, skylights after", function()
			local room = F.room("long_rect")
			local geo = assert(Walls.resolve(room, nil, Config.templates(), F.limits))
			local slots = Windows.slots(geo)
			T.expect(#slots).toBe(2)
			assert((slots[1].opening.offset :: number) < (slots[2].opening.offset :: number), "offset order")
			local withSky = table.clone(geo) :: any
			withSky.skylights = { { x = 10, z = 4, width = 6, depth = 6, height = 24 } }
			local s2 = Windows.slots(withSky)
			T.expect(#s2).toBe(3)
			T.expect(s2[3].kind).toBe("ceiling")
			-- Room/Geometry shape carries skylights through the adapter
			local converted = Walls.fromRoomGeometry({
				polygon = { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } },
				walls = {},
				ceilingHeight = 20,
				skylights = { { x = 2, z = 2, width = 4, depth = 4 } },
			})
			T.expect((converted.skylights :: any)[1].height).toBe(20)
		end)

		T.it("SetWindowFinish writes room.windows[slot], validates the slot, undoes", function()
			local room = F.room("long_rect")
			local ctx = F.ctx(room)
			ctx.windows = wcfg
			local ok, why, undo =
				Ops.setWindowFinish(room, { slot = 2, finish = finish("gothic", "rippled") }, ctx)
			assert(ok, why)
			T.expect(room.windows[2].style).toBe("gothic")
			local info = Windows.slots(ctx.geometry)[2]
			T.expect(Windows.finishFor(room, info, wcfg).glass).toBe("rippled")
			T.expect(Windows.finishFor(room, Windows.slots(ctx.geometry)[1], wcfg).style).toBe("classic")
			assert(undo)(room)
			T.expect(room.windows).toBe(nil)
			T.expect(select(2, Ops.setWindowFinish(room, { slot = 9, finish = finish("classic") }, ctx)))
				.toBe("no_slot")
			T.expect(select(2, Ops.setWindowFinish(room, { slot = 1, finish = finish("skylight") }, ctx)))
				.toBe("bad_style")
		end)
	end)

	T.describe("Decor slot patterns (wave 3)", function()
		local function pctx(room: any, ids: { [string]: boolean }?): any
			local c = F.ctx(room)
			c.catalog = { lamp = F.LAMP, sofa = { id = "sofa", colorSlots = { "frame", "cushion" } } }
			c.patterns = ids or {}
			return c
		end

		T.it("only 'none' until patterns.json exists; ids, slots and colour validated; undo", function()
			local room = F.room()
			local p = { uid = 2, slot = "cushion", pattern = "stripes", color = "#112233", scale = 9 }
			T.expect(select(2, Ops.setSlotPattern(room, p, pctx(room)))).toBe("bad_pattern")
			local ctx = pctx(room, { stripes = true, plaid = true })
			local ok, why, undo = Ops.setSlotPattern(room, p, ctx)
			assert(ok, why)
			T.expect(room.items[2].patterns.cushion.id).toBe("stripes")
			T.expect(room.items[2].patterns.cushion.scale).toBe(2)
			T.expect(
				select(
					2,
					Ops.setSlotPattern(
						room,
						{ uid = 2, slot = "legs", pattern = "plaid", color = "#000000" },
						ctx
					)
				)
			).toBe("bad_slot")
			T.expect(select(2, Ops.setSlotPattern(room, { uid = 2, slot = "frame", pattern = "plaid" }, ctx)))
				.toBe("bad_color")
			T.expect(select(2, Ops.setSlotPattern(room, { uid = 99, slot = "frame", pattern = "none" }, ctx)))
				.toBe("no_item")
			assert(Ops.setSlotPattern(room, { uid = 2, slot = "cushion", pattern = "none" }, pctx(room)))
			T.expect(room.items[2].patterns).toBe(nil)
			assert(undo)
		end)

		T.it("patternIds accepts the likely patterns.json shapes and never lists 'none'", function()
			T.expect(
				F.equal(
					Ops.patternIds({ patterns = { { id = "plaid" }, { id = "none" } } }),
					{ plaid = true }
				)
			)
				.toBe(true)
			T.expect(F.equal(Ops.patternIds({ { id = "star" } }), { star = true })).toBe(true)
			T.expect(F.equal(Ops.patternIds({ version = 1, heart = { texture = {} } }), { heart = true }))
				.toBe(true)
			T.expect(next(Ops.patternIds(nil))).toBe(nil)
			assert(
				Guard.validate(Ext.SetSlotPattern.schema, { uid = 1, slot = "cushion", pattern = "none" }),
				"none ok"
			)
			assert(
				not Guard.validate(
					Ext.SetSlotPattern.schema,
					{ uid = 1, slot = "cushion", pattern = "x", scale = 3 }
				),
				"scale"
			)
		end)
	end)
end
