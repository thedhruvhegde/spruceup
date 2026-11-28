--!strict
-- Wave 3: ReplaceItem / CopyStyle commands and skylight (ceiling) window slots.
local F = require("../placement/Fixtures")
local Commands = require("../../../src/shared/Room/Commands")
local History = require("../../../src/shared/Room/History")
local State = require("../../../src/shared/Room/State")
local Geometry = require("../../../src/shared/Room/Geometry")
local Validate = require("../../../src/shared/Placement/Validate")

return function(T)
	local function deps(o: any?): any
		local d: any = { catalog = F.catalog, template = F.templates.square_small, limits = F.limits }
		for k, v in o or {} do
			d[k] = v
		end
		return d
	end
	local function place(room: any, req: any): number
		local ok, why, uid = Commands.place(req, deps()).apply(room)
		assert(ok, why)
		return uid :: number
	end
	local function mount(room: any, itemId: string, parent: number, point: string): number
		return place(room, {
			itemId = itemId,
			surface = "mount",
			cell = { x = 0, y = 0, z = 0 },
			rotation = 0,
			parentUid = parent,
			mountPoint = point,
		})
	end
	local function valid(room: any): boolean
		return (Validate.checkRoom(room, F.catalog, F.templates[room.templateId], F.limits))
	end

	T.describe("Room.Commands replace (ReplaceItem)", function()
		T.it("keeps the spot and transform and carries look where slots match", function()
			local room = F.room()
			local h = History.new(50)
			local c = place(room, F.req("crate", 10, 10, { rotation = 1 }))
			local it = room.items[c]
			it.colors.body = "#123456"
			it.materials.body = { material = "metal" }
			it.patterns = {
				body = { id = "plaid", color = "#FFFFFF", scale = 1 },
				gone = { id = "dots", color = "#000000", scale = 1 },
			}
			Commands.fineTransform({ uid = c, angle = 100, fine = { 1, -1 } }, deps()).apply(room)
			local before = State.clone(room)
			local ok, why = h:execute(room, Commands.replace({ uid = c, itemId = "tall" }, deps()))
			T.expect(ok).toBe(true)
			T.expect(why).toBe(nil)
			it = room.items[c]
			T.expect(it.itemId).toBe("tall")
			T.expect(it.cell.x).toBe(10)
			T.expect(it.rotation).toBe(1)
			T.expect(it.angle).toBe(100)
			T.expect(it.fine[1]).toBe(1)
			T.expect(it.colors.body).toBe("#123456")
			T.expect(it.materials.body.material).toBe("metal")
			T.expect(it.patterns.body.id).toBe("plaid")
			T.expect(it.patterns.gone).toBe(nil)
			T.expect(h:undoCount()).toBe(1)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it(
			"keeps the uid, refuses a free angle the new item cannot hold, and spots it cannot fit",
			function()
				local room = F.room()
				local s = place(room, F.req("crate", 10, 10))
				room.items[s].colors.body = "#ABCDEF"
				Commands.fineTransform({ uid = s, angle = 30 }, deps()).apply(room)
				local before = State.clone(room)
				T.expect(select(2, Commands.replaceItem({ uid = s, itemId = "bench" }, deps()).apply(room)))
					.toBe("bad_rotation") -- bench only turns 0/180
				T.expect(State.equal(room, before)).toBe(true)
				Commands.fineTransform({ uid = s, angle = 0 }, deps()).apply(room)
				local cmd = Commands.replaceItem({ uid = s, itemId = "bench" }, deps())
				T.expect((cmd.apply(room))).toBe(true)
				T.expect((cmd :: any).uids[1]).toBe(s)
				T.expect(room.items[s].colors.body).toBe("#ABCDEF") -- bench also has "body"
				local s2 = place(room, F.req("crate", 34, 34))
				room.items[s2].colors.body = "#ABCDEF"
				T.expect((Commands.replace({ uid = s2, itemId = "sofa" }, deps()).apply(room))).toBe(false) -- no room
				T.expect(room.items[s2].itemId).toBe("crate")
			end
		)
		T.it("keeps mounted children that still fit and removes the rest in the same step", function()
			local room = F.room()
			local h = History.new(50)
			local stand = place(room, F.req("stand", 10, 10))
			local book = mount(room, "book", stand, "top")
			local desk = place(room, F.req("desk", 20, 20))
			local lamp = mount(room, "lamp", desk, "top")
			local tome = mount(room, "book", desk, "top_right")
			local before = State.clone(room)
			-- stand -> desk: the book on "top" still fits (desk top accepts books)
			local cmd = Commands.replace({ uid = stand, itemId = "desk" }, deps())
			T.expect((h:execute(room, cmd))).toBe(true)
			T.expect(#(cmd :: any).removed).toBe(0)
			T.expect(room.items[book].parentUid).toBe(stand)
			-- desk -> stand: the lamp is not a book, top_right does not exist
			local cmd2 = Commands.replace({ uid = desk, itemId = "stand" }, deps())
			T.expect((h:execute(room, cmd2))).toBe(true)
			T.expect(room.items[lamp]).toBe(nil)
			T.expect(room.items[tome]).toBe(nil)
			T.expect(#(cmd2 :: any).removed).toBe(2)
			T.expect(room.itemCount).toBe(3)
			T.expect(room.lightCount).toBe(0)
			T.expect(valid(room)).toBe(true)
			h:undo(room)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("checks ownership, the light cap and the request", function()
			local room = F.room()
			local c = place(room, F.req("crate", 10, 10))
			local owns = function(id: string): boolean
				return id ~= "premium"
			end
			T.expect(
				select(
					2,
					Commands.replace({ uid = c, itemId = "premium" }, deps({ owns = owns })).apply(room)
				)
			)
				.toBe("not_owned")
			T.expect(select(2, Commands.replace({ uid = c, itemId = "nope" }, deps()).apply(room)))
				.toBe("unknown_item")
			T.expect(select(2, Commands.replace({ uid = 99, itemId = "lamp" }, deps()).apply(room)))
				.toBe("unknown_uid")
			T.expect(select(2, Commands.replace({ uid = c, itemId = "crate" }, deps()).apply(room)))
				.toBe("empty_op")
			room.lightCount = F.limits.lightCap
			T.expect(select(2, Commands.replace({ uid = c, itemId = "lamp" }, deps()).apply(room)))
				.toBe("light_cap")
			room.lightCount = 0
			T.expect((Commands.replace({ uid = c, itemId = "lamp" }, deps()).apply(room))).toBe(true)
			T.expect(room.lightCount).toBe(1)
			T.expect(room.items[c].light ~= nil).toBe(true)
			T.expect((Commands.replace({ uid = c, itemId = "crate" }, deps()).apply(room))).toBe(true)
			T.expect(room.lightCount).toBe(0)
			T.expect(room.items[c].light).toBe(nil)
		end)
	end)

	T.describe("Room.Commands copyStyle (CopyStyle)", function()
		T.it("copies explicit colours, allowed materials and patterns by slot name", function()
			local room = F.room()
			local h = History.new(50)
			local a = place(room, F.req("sofa", 4, 20))
			local b = place(room, F.req("sofa", 20, 20))
			local c = place(room, F.req("crate", 30, 4))
			local src = room.items[a]
			src.colors.frame = "#AA0000"
			src.materials.frame = { material = "fabric" }
			src.patterns = { cushion = { id = "floral", color = "#00FF00", scale = 1.5 } }
			room.items[b].patterns = { frame = { id = "stripes", color = "#000000", scale = 1 } }
			local before = State.clone(room)
			local cmd = Commands.copyStyle({ fromUid = a, toUids = { a, b, c } }, deps())
			T.expect((h:execute(room, cmd))).toBe(true)
			T.expect(#(cmd :: any).uids).toBe(1) -- the crate has no slot named like the sofa's
			local tb = room.items[b]
			T.expect(tb.colors.frame).toBe("#AA0000")
			T.expect(tb.colors.cushion).toBe(nil) -- only explicit colours are copied
			T.expect(tb.materials.frame.material).toBe("fabric")
			T.expect(tb.patterns.cushion.id).toBe("floral")
			T.expect(tb.patterns.frame.id).toBe("stripes") -- kept: the source has none there
			local tc = room.items[c]
			T.expect(tc.colors.body).toBe(nil)
			T.expect(h:undoCount()).toBe(1)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("skips materials the player has not unlocked", function()
			local room = F.room()
			local a = place(room, F.req("crate", 4, 4))
			local b = place(room, F.req("crate", 12, 4))
			room.items[a].materials.body = { material = "metal" }
			room.items[a].colors.body = "#010203"
			local d = deps({
				canUseMaterial = function(m: any): boolean
					return m.material ~= "metal"
				end,
			})
			T.expect((Commands.copyStyle({ fromUid = a, toUids = { b } }, d).apply(room))).toBe(true)
			T.expect(room.items[b].materials.body).toBe(nil)
		end)
		T.it("rejects bad requests and leaves the room untouched", function()
			local room = F.room()
			local a = place(room, F.req("crate", 4, 4))
			local before = State.clone(room)
			T.expect(select(2, Commands.copyStyle({ fromUid = 77, toUids = { a } }, deps()).apply(room)))
				.toBe("unknown_uid")
			T.expect(select(2, Commands.copyStyle({ fromUid = a, toUids = { 77 } }, deps()).apply(room)))
				.toBe("unknown_uid")
			T.expect(select(2, Commands.copyStyle({ fromUid = a, toUids = { a } }, deps()).apply(room)))
				.toBe("no_match")
			T.expect(select(2, Commands.copyStyle({ fromUid = a, toUids = {} }, deps()).apply(room)))
				.toBe("unknown_uid")
			T.expect(State.equal(room, before)).toBe(true)
		end)
	end)

	T.describe("Room.Commands vs Input/Restyle (client prediction parity)", function()
		local Restyle = require("../../../src/shared/Input/Restyle")
		T.it("replaceItem and copyStyle agree with the prediction on random rooms and requests", function()
			local seed = 4711
			local function rand(n: number): number
				seed = (seed * 1103515245 + 12345) % 2147483648
				return (seed // 65536) % n
			end
			local ids =
				{ "crate", "tall", "sofa", "lamp", "desk", "stand", "bench", "chandelier", "premium", "nope" }
			local colors = { "#FF0000", "#00FF00", "#0000FF" }
			local owns = function(id: string): boolean
				return id ~= "premium"
			end
			local compared = 0
			for trial = 1, 60 do
				local room = F.room()
				for _ = 1, 6 do
					local x, z = rand(34), rand(34)
					local ok, _, uid =
						Commands.place(F.req(ids[rand(7) + 1], x, z, { rotation = rand(4) }), deps())
							.apply(room)
					if ok and uid then
						local it = room.items[uid]
						local def = F.catalog:get(it.itemId)
						for _, slot in def.colorSlots do
							if rand(2) == 0 then
								it.colors[slot] = colors[rand(3) + 1]
							end
							if rand(3) == 0 then
								it.materials[slot] = { material = def.materialOptions[slot][1] }
							end
							if rand(3) == 0 then
								it.patterns = it.patterns or {}
								(it.patterns :: any)[slot] =
									{ id = "plaid", color = colors[rand(3) + 1], scale = 1 }
							end
						end
						if rand(3) == 0 and #def.mountPoints > 0 then
							local mp = def.mountPoints[rand(#def.mountPoints) + 1]
							Commands.place({
								itemId = ({ "book", "lamp", "pillow" })[rand(3) + 1],
								surface = "mount",
								cell = { x = 0, y = 0, z = 0 },
								rotation = 0,
								parentUid = uid,
								mountPoint = mp.name,
							}, deps()).apply(room)
						end
						if rand(4) == 0 then
							Commands.fineTransform({ uid = uid, angle = rand(360) }, deps()).apply(room)
						end
					end
				end
				local uids = State.sortedUids(room)
				if #uids > 0 then
					local d = deps({ owns = owns })
					local req: any
					local a, b = State.clone(room), State.clone(room)
					local okA, whyA, okB, whyB
					if trial % 2 == 0 then
						req = { uid = uids[rand(#uids) + 1], itemId = ids[rand(#ids) + 1] }
						okA, whyA = Commands.replaceItem(req, d).apply(a)
						okB, whyB = Restyle.replace(req, d).apply(b)
					else
						local to = {}
						for _ = 1, 1 + rand(3) do
							table.insert(to, uids[rand(#uids) + 1])
						end
						req = { fromUid = uids[rand(#uids) + 1], toUids = to }
						okA, whyA = Commands.copyStyle(req, d).apply(a)
						okB, whyB = Restyle.copyStyle(req, d).apply(b)
					end
					assert(okA == okB and whyA == whyB, `trial {trial}: {tostring(whyA)} vs {tostring(whyB)}`)
					assert(State.equal(a, b), `trial {trial}: rooms differ`)
					compared += 1
				end
			end
			T.expect(compared >= 50).toBe(true)
		end)
	end)

	T.describe("Placement doorway keep-clear (snapshot fixes)", function()
		local fs = (require :: any)("@lune/fs")
		local ids: { string } = {}
		for _, f in fs.readDir("data/templates") do
			if string.sub(f, -5) == ".json" then
				table.insert(ids, string.sub(f, 1, -6))
			end
		end
		table.sort(ids)
		local function lampAt(px: number, pz: number): any
			-- lamp: 1x1 stud = 2x2 grid, centred on (px, pz)
			return F.req("lamp", math.floor(px - 1 + 0.5), math.floor(pz - 1 + 0.5))
		end
		T.it("no floor item may stand in front of any door, on every template", function()
			local depth = F.limits.doorClearanceStuds / F.limits.gridUnitStuds
			T.expect(depth).toBe(4)
			for _, id in ids do
				local t = F.templates[id]
				local g = Geometry.build(t, "M", nil, F.limits) :: any
				local room = F.room(id)
				local doors = 0
				for _, w in g.walls do
					for _, o in w.openings do
						if o.kind == "door" then
							doors += 1
							local mid = Geometry.wallPoint(w, o.offset + o.width / 2)
							local near = lampAt(mid.x + w.normal.x * 2.5, mid.z + w.normal.z * 2.5)
							local _, why = Validate.place(room, near, F.catalog, t, F.limits)
							assert(why == "doorway", `{id}: lamp in the doorway gave {tostring(why)}`)
							local far = lampAt(mid.x + w.normal.x * 6, mid.z + w.normal.z * 6)
							local _, why2 = Validate.place(room, far, F.catalog, t, F.limits)
							assert(why2 ~= "doorway", `{id}: lamp beyond the zone gave doorway`)
						end
					end
				end
				T.expect(doors).toBe(1)
			end
		end)
		T.it(
			"rugs, wall items and the mezzanine level are exempt; moving the door is blocked by items",
			function()
				local room = F.room()
				-- square_small door: wall 1, x 16..24
				T.expect(
					(Validate.place(room, F.req("rug", 16, 0), F.catalog, F.templates.square_small, F.limits))
				)
					.toBe(true)
				T.expect(
					select(
						2,
						Validate.place(
							room,
							F.req("crate", 18, 2),
							F.catalog,
							F.templates.square_small,
							F.limits
						)
					)
				).toBe("doorway")
				T.expect(
					(
						Validate.place(
							room,
							F.req("crate", 18, 4),
							F.catalog,
							F.templates.square_small,
							F.limits
						)
					)
				)
					.toBe(true)
				place(room, F.req("crate", 4, 0))
				-- a tweak that moves the door in front of the crate is refused
				local ok, why = Commands.tweak({ doorOffset = 2 }, deps()).apply(room)
				T.expect(ok).toBe(false)
				T.expect(why).toBe("items_blocked")
				T.expect((Commands.tweak({ doorOffset = 28 }, deps()).apply(room))).toBe(true)
			end
		)
	end)

	T.describe("Rooftop back wall (canvas host)", function()
		T.it("rooftop_terrace has one full-height back wall that fits a canvas and a mural", function()
			local g = Geometry.build(F.templates.rooftop_terrace, "M", nil, F.limits) :: any
			T.expect(g.walls[1].height).toBe(6)
			T.expect(g.walls[3].height).toBe(24)
			T.expect(Geometry.wallHeightAt(g, g.walls[3], 10)).toBe(24)
			local Walls = require("../../../src/shared/Decor/Walls")
			local Config = require("../../../src/shared/Config")
			local canvasCfg = Config.get("decor").canvas
			local dgeo = Walls.fromRoomGeometry(g)
			local function fits(wi: number, size: number): boolean
				for _, w in dgeo.walls do
					if w.index == wi then
						return (
							Walls.fitCanvas(w, F.limits.canvasScales, size, F.limits.gridUnitStuds, canvasCfg)
						) ~= nil
					end
				end
				return false
			end
			T.expect(fits(1, 32)).toBe(false) -- half walls are too short for any canvas
			T.expect(fits(3, 32)).toBe(true)
			T.expect(fits(3, 64)).toBe(true)
			-- wall items fit on the back wall above half-wall height, still not on the half walls
			local room = F.room("rooftop_terrace")
			local function wall(wi: number, y: number): (boolean, string?)
				return Validate.place(
					room,
					F.req(
						"frame",
						0,
						0,
						{ surface = "wall", wallIndex = wi, cell = { x = 20, y = y, z = 0 } }
					),
					F.catalog,
					F.templates.rooftop_terrace,
					F.limits
				)
			end
			T.expect((wall(3, 14))).toBe(true)
			T.expect(select(2, wall(1, 14))).toBe("out_of_bounds")
			local bad = table.clone(F.templates.rooftop_terrace) :: any
			bad.tallWalls = { { wall = 9, height = 10 } }
			T.expect(select(2, Geometry.build(bad, "M", nil, F.limits))).toBe("bad_template")
		end)
	end)

	T.describe("Room.Geometry skylight slots", function()
		local function geo(id: string, t: any?): any
			local g, why = Geometry.build(t or F.templates[id], "M", nil, F.limits)
			assert(g, why)
			return g
		end
		T.it("flat, slanted and vaulted ceilings get the skylight slots their template declares", function()
			T.expect(#geo("square_small").ceilingSlots).toBe(0) -- opt-in only
			local studio = geo("studio_apartment")
			T.expect(#studio.ceilingSlots).toBe(1)
			local s = studio.ceilingSlots[1]
			T.expect(s.rect.x).toBe(24)
			T.expect(s.height).toBe(24)
			T.expect(s.normal.y).toBe(-1)
			local attic = geo("attic_slanted")
			local a = attic.ceilingSlots[1]
			T.expect(math.abs(a.height - (12 + 24 * 22 / 36)) < 1e-9).toBe(true) -- slant height at z = 22
			T.expect(a.normal.z > 0).toBe(true) -- tilted along the slant axis
			T.expect(a.normal.y < 0).toBe(true)
			local castle = geo("castle_hall")
			T.expect(#castle.ceilingSlots).toBe(2)
			T.expect(castle.ceilingSlots[1].height > 32).toBe(true)
		end)
		T.it("dome and open-air rooms have no ceiling slots; templates can override", function()
			T.expect(#geo("round_tower").ceilingSlots).toBe(0)
			T.expect(#geo("rooftop_terrace").ceilingSlots).toBe(0)
			local dome = table.clone(F.templates.round_tower) :: any
			dome.skylights = { { 16, 16, 8, 8 } }
			T.expect(#geo("x", dome).ceilingSlots).toBe(0)
			local t = table.clone(F.templates.square_small) :: any
			t.skylights = { { 2, 2, 8, 8 }, { 28, 28, 8, 8 }, { 36, 36, 8, 8 } } -- the last one leaves the room
			T.expect(#geo("x", t).ceilingSlots).toBe(2)
			t.skylights = {}
			T.expect(#geo("x", t).ceilingSlots).toBe(0)
			-- never over a mezzanine
			for _, sl in geo("loft_mezzanine").ceilingSlots do
				T.expect(sl.rect.z + sl.rect.d <= 24).toBe(true)
			end
		end)
		T.it("geo.skylights mirrors the ceiling slots for Decor; template finishes carry through", function()
			local gh = geo("greenhouse")
			T.expect(#gh.skylights).toBe(2)
			local sk = gh.skylights[1]
			T.expect(sk.x).toBe(12)
			T.expect(sk.width).toBe(8)
			T.expect(sk.depth).toBe(8)
			T.expect(sk.height > 20).toBe(true) -- under the gable roof
			T.expect(sk.finish.style).toBe("skylight")
			T.expect(gh.skylights[2].finish).toBe(nil)
			local castle = geo("castle_hall")
			local n = 0
			for _, w in castle.walls do
				for _, o in w.openings do
					if o.kind == "window" then
						n += 1
						T.expect(o.finish.style).toBe("gothic")
						T.expect(o.finish.glass).toBe("stained")
					end
				end
			end
			T.expect(n).toBe(3)
			-- finishes survive size scaling and tweaks that keep the slot
			local s = Geometry.build(F.templates.castle_hall, "S", { ceilingHeight = 34 }, F.limits) :: any
			T.expect(s.walls[3].openings[1].finish.style).toBe("gothic")
		end)
		T.it("windowSlots lists wall windows wall by wall, then skylights", function()
			local lt = table.clone(F.templates.long_rect) :: any
			lt.skylights = { { 28, 10, 8, 8 } }
			local g = geo("x", lt)
			local slots = Geometry.windowSlots(g)
			-- long_rect: two windows on wall 3 plus the declared skylight
			T.expect(#slots).toBe(3)
			T.expect(slots[1].kind).toBe("wall")
			T.expect(slots[1].wallIndex).toBe(3)
			T.expect(slots[1].opening.offset < slots[2].opening.offset).toBe(true)
			T.expect(slots[3].kind).toBe("ceiling")
			T.expect(slots[3].index).toBe(3)
			for id, t in F.templates do
				if t.sizes and t.sizes.M then
					local gg = Geometry.build(t, "M", nil, F.limits)
					if gg then
						for i, sl in Geometry.windowSlots(gg) do
							T.expect(sl.index).toBe(i)
						end
					end
				end
				local _ = id
			end
		end)
	end)
end
