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
local STRUCTURAL =
	{ frame = true, mullion = true, lead = true, glass = true, filler = true, sill = true, bead = true }

local function finish(style: string, glass: string?, treatment: string?): any
	return { style = style, glass = glass or "clear", frameColor = "#FFFFFF", treatment = treatment or "none" }
end

-- Asserts the spec of `f` fits an opening W x H (studs) in a wall of thickness d.
local DETAILS = { "low", "med", "high" }

local function checkFit(f: any, W: number, H: number, d: number, label: string, detail: string?)
	local spec = Windows.spec(f, { width = W, height = H, wallThickness = d }, wcfg, matCfg, detail)
	assert(#spec.parts > 0, label .. ": no parts")
	local cap = wcfg.lod.maxParts[detail or "med"]
	assert(#spec.parts <= cap, `{label} [{detail}]: {#spec.parts} parts > {cap}`)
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
			local zIn = d / 2 + wcfg.frame.sillDepthStuds * wcfg.lod.highSillDepthScale + EPS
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
	if p.shape == "wedge" then
		local u = (x - (p.cx - p.sx / 2)) / p.sx
		local v = (y - (p.cy - p.sy / 2)) / p.sy
		if u < 0 or u > 1 or v < 0 or v > 1 then
			return false
		end
		if p.corner == "tr" then
			return u + v >= 1
		elseif p.corner == "tl" then
			return v >= u
		elseif p.corner == "br" then
			return u >= v
		end
		return u + v <= 1
	end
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

local function gaps(f: any, W: number, H: number, d: number, n: number, detail: string?): { string }
	local spec = Windows.spec(f, { width = W, height = H, wallThickness = d }, wcfg, matCfg, detail)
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
							for _, lod in DETAILS do
								checkFit(
									finish(st),
									o.width * gu,
									o.height * gu,
									d,
									`{entry[1]} {st} d={d}`,
									lod
								)
								n += 1
							end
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
							for _, lod in DETAILS do
								checkFit(
									finish(st, "stained", t),
									wh[1],
									wh[2],
									0.5,
									`{st}/{t} {wh[1]}x{wh[2]}`,
									lod
								)
							end
						end
					end
				end
				for _, lod in DETAILS do
					checkFit(finish("skylight"), wh[1], wh[2], 0.5, `skylight {wh[1]}x{wh[2]}`, lod)
				end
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
					for _, lod in DETAILS do
						local miss = gaps(finish(st), wh[1], wh[2], 0.5, 24, lod)
						assert(#miss == 0, `{st} {label} [{lod}]: {#miss} uncovered points, e.g. {miss[1]}`)
						checked += 1
					end
				end
			end
			print(`    [windows] coverage checked for {checked} style x size cases`)
		end)

		T.it(
			"arched and gothic frames follow the true arc within tolerance; fillers never cover the pane",
			function()
				local sizes: { { number } } =
					{ { 1, 6 }, { 8, 1.5 }, { 12, 10 }, { 0.8, 8 }, { 10, 1 }, { 3, 3 } }
				for _, entry in templateOpenings() do
					local o = entry[2]
					table.insert(sizes, { o.width * gu, o.height * gu })
				end
				local worst = { low = 0, med = 0, high = 0 }
				for _, st in { "arched", "gothic" } do
					for _, wh in sizes do
						local W, H = wh[1], wh[2]
						local segs = {}
						for _, lod in DETAILS do
							local spec = Windows.spec(
								finish(st),
								{ width = W, height = H, wallThickness = 0.5 },
								wcfg,
								matCfg,
								lod
							)
							local a = assert(spec.arch, st .. " has no arch info")
							T.expect(a.pointed).toBe(st == "gothic")
							segs[lod] = a.segments
							local tol = wcfg.lod.arcTolerance[lod]
							-- chord centre lines
							local chords = {}
							for _, p in spec.parts do
								if p.arch then
									local phi = -math.rad(p.rotZ or 0)
									local L = (p.sx - spec.frame * 0.25) / 2
									table.insert(chords, {
										p.cx - L * math.cos(phi),
										p.cy - L * math.sin(phi),
										p.cx + L * math.cos(phi),
										p.cy + L * math.sin(phi),
									})
								end
							end
							T.expect(#chords).toBe(2 * a.segments)
							local function nearest(px: number, py: number): number
								local best = math.huge
								for _, c in chords do
									local dx, dy = c[3] - c[1], c[4] - c[2]
									local L2 = dx * dx + dy * dy
									local u = math.clamp(((px - c[1]) * dx + (py - c[2]) * dy) / L2, 0, 1)
									best = math.min(
										best,
										math.sqrt((px - c[1] - u * dx) ^ 2 + (py - c[2] - u * dy) ^ 2)
									)
								end
								return best
							end
							-- every point of the true arc (both halves) lies on the frame outline
							for i = 0, 80 do
								local x, y = Windows.archPoint(a.pointed, a.halfWidth, a.rise, i / 80)
								for _, sgn in { 1, -1 } do
									local dev = nearest(sgn * x, a.spring + y)
									assert(
										dev <= tol + 1e-6,
										`{st} {W}x{H} [{lod}]: frame {dev} from the arc > {tol}`
									)
									worst[lod] = math.max(worst[lod], dev)
								end
							end
							-- chord ends sit on the arc
							for _, c in chords do
								for _, e in { { c[1], c[2] }, { c[3], c[4] } } do
									local best = math.huge
									for i = 0, 400 do
										local x, y =
											Windows.archPoint(a.pointed, a.halfWidth, a.rise, i / 400)
										best = math.min(
											best,
											math.sqrt((math.abs(e[1]) - x) ^ 2 + (e[2] - a.spring - y) ^ 2)
										)
									end
									assert(
										best <= 0.02 * math.max(1, a.halfWidth),
										`{st} {W}x{H}: chord end off the arc ({best})`
									)
								end
							end
							-- fillers stay out of the pane: points well inside the arc are not wall-coloured
							for i = 1, 9 do
								local x, y = Windows.archPoint(a.pointed, a.halfWidth, a.rise, i / 10)
								local inset = tol + spec.frame
								local px, py = x * 0.5, a.spring + y * 0.5 -- halfway to the centre line
								if x - inset > px then
									for _, p in spec.parts do
										if p.role == "filler" then
											assert(
												not covers(p, px, py),
												`{st} {W}x{H} [{lod}]: filler over the pane`
											)
										end
									end
								end
							end
							if lod == "high" then
								assert(
									tol <= spec.frame / 2 + 1e-9,
									"high tolerance must sit inside the frame band"
								)
							end
						end
						assert(
							segs.low <= segs.med and segs.med <= segs.high,
							`{st}: segments do not grow with detail`
						)
					end
				end
				print(
					`    [windows] worst arc deviation low {worst.low} / med {worst.med} / high {worst.high}`
				)
			end
		)

		T.it("no filler covers any point inside the arch outline (exact wedge triangles)", function()
			local EPS_IN = 1e-3
			local sizes: { { number } } =
				{ { 4.5, 7 }, { 1, 6 }, { 8, 1.5 }, { 12, 10 }, { 0.8, 8 }, { 10, 1 }, { 3, 3 } }
			for _, entry in templateOpenings() do
				local o = entry[2]
				table.insert(sizes, { o.width * gu, o.height * gu })
			end
			local checked = 0
			for _, st in { "arched", "gothic" } do
				for _, wh in sizes do
					for _, lod in DETAILS do
						local spec = Windows.spec(
							finish(st),
							{ width = wh[1], height = wh[2], wallThickness = 0.5 },
							wcfg,
							matCfg,
							lod
						)
						local a = spec.arch
						-- the frame outline: the chord chain through the arc points (right half)
						local chain = {}
						for k = 0, a.segments do
							local x, y = Windows.archPoint(a.pointed, a.halfWidth, a.rise, k / a.segments)
							table.insert(chain, { x, y })
						end
						-- signed depth of (x, y) inside the outline (> 0 inside), from the polyline
						local function depthInside(px: number, py: number): number
							local ax = math.abs(px)
							local yy = py - a.spring
							if yy < 0 or ax > a.halfWidth then
								return -1
							end
							local best = math.huge
							local below = false
							for k = 1, #chain - 1 do
								local p0, p1 = chain[k], chain[k + 1]
								local dx, dy = p1[1] - p0[1], p1[2] - p0[2]
								local L2 = dx * dx + dy * dy
								local u = math.clamp(((ax - p0[1]) * dx + (yy - p0[2]) * dy) / L2, 0, 1)
								best = math.min(
									best,
									math.sqrt((ax - p0[1] - u * dx) ^ 2 + (yy - p0[2] - u * dy) ^ 2)
								)
								-- x decreases along the chain; find the segment spanning ax
								if ax <= p0[1] and ax >= p1[1] then
									local t = if p0[1] - p1[1] > 1e-9
										then (p0[1] - ax) / (p0[1] - p1[1])
										else 0
									below = yy < p0[2] + t * (p1[2] - p0[2])
								end
							end
							return if below then best else -best
						end
						local fillers = {}
						for _, p in spec.parts do
							if p.role == "filler" then
								table.insert(fillers, p)
							end
						end
						local n = 36
						for j = 0, n do
							for i = 0, n do
								local px = -a.halfWidth + 2 * a.halfWidth * i / n
								local py = a.spring + a.rise * j / n
								if depthInside(px, py) > EPS_IN then
									for _, p in fillers do
										assert(
											not covers(p, px, py),
											`{st} {wh[1]}x{wh[2]} [{lod}]: {p.shape} filler covers ({px}, {py}) inside the arch`
										)
									end
									checked += 1
								end
							end
						end
					end
				end
			end
			assert(checked > 1000, "too few interior points sampled")
			print(`    [windows] {checked} interior arch points free of fillers`)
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

		T.it("LOD: high adds beads, profiles, a deeper sill, pleats + tie-backs and every slat", function()
			local o = { width = 4, height = 4, wallThickness = 0.5 }
			local function count(spec: any, pred: (any) -> boolean): number
				local n = 0
				for _, p in spec.parts do
					if pred(p) then
						n += 1
					end
				end
				return n
			end
			local low = Windows.spec(finish("classic", "clear", "curtains"), o, wcfg, matCfg, "low")
			local med = Windows.spec(finish("classic", "clear", "curtains"), o, wcfg, matCfg, "med")
			local high = Windows.spec(finish("classic", "clear", "curtains"), o, wcfg, matCfg, "high")
			assert(#low.parts < #med.parts and #med.parts < #high.parts, "detail does not scale")
			local function role(r: string): (any) -> boolean
				return function(p: any): boolean
					return p.role == r
				end
			end
			T.expect(count(low, role("bead"))).toBe(0)
			T.expect(count(high, role("bead"))).toBe(4)
			-- curtains: 1 panel per side at low, pleats at med/high, tie-backs at high
			local curtain = function(p: any): boolean
				return p.role == "treatment" and p.shape == "block"
			end
			T.expect(count(low, curtain)).toBe(2)
			T.expect(count(med, curtain)).toBe(2 * wcfg.lod.pleats.med)
			T.expect(count(high, curtain)).toBe(2 * wcfg.lod.pleats.high + 2)
			-- deeper sill at high
			local function sillDepth(spec: any): number
				local d = 0
				for _, p in spec.parts do
					if p.role == "sill" then
						d = math.max(d, -Windows.extents(p).z0)
					end
				end
				return d
			end
			assert(sillDepth(high) > sillDepth(med), "sill depth")
			-- mullion profiles at high
			assert(count(high, role("mullion")) > count(med, role("mullion")), "mullion profiles")
			-- blinds: a panel at low, every other slat at med, every slat at high
			local b = function(d: string): number
				return #Windows.spec(finish("classic", "clear", "blinds"), o, wcfg, matCfg, d).parts
			end
			assert(b("low") < b("med") and b("med") < b("high"), "blind slats by LOD")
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
			assert(undo, "Windows:638")(room)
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
			assert(undo, "Windows:680")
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
