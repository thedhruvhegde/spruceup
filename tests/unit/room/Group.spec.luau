--!strict
-- Wave 2: SelectionOp / Paste (Room/Group) and duplicate-with-children.
local F = require("../placement/Fixtures")
local Commands = require("../../../src/shared/Room/Commands")
local Group = require("../../../src/shared/Room/Group")
local History = require("../../../src/shared/Room/History")
local State = require("../../../src/shared/Room/State")
local Validate = require("../../../src/shared/Placement/Validate")

return function(T)
	local function deps(templateId: string?): any
		return { catalog = F.catalog, template = F.templates[templateId or "square_small"], limits = F.limits }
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
	local function op(room: any, h: any, req: any): (boolean, string?, { number })
		local cmd, info = Group.selectionOp(req, deps())
		local ok, why = h:execute(room, cmd)
		return ok, why, info.uids
	end
	local function roomValid(room: any): boolean
		return (Validate.checkRoom(room, F.catalog, F.templates[room.templateId], F.limits))
	end

	T.describe("Room.Group SelectionOp", function()
		T.it("move is atomic: one blocked item keeps the whole group in place", function()
			local room = F.room()
			local h = History.new(50)
			local a = place(room, F.req("crate", 4, 4))
			local b = place(room, F.req("crate", 30, 4))
			local before = State.clone(room)
			-- b would leave the room at x = 38
			local ok, why = op(room, h, { op = "move", uids = { a, b }, delta = { x = 8, y = 0, z = 0 } })
			T.expect(ok).toBe(false)
			T.expect(why).toBe("out_of_bounds")
			T.expect(State.equal(room, before)).toBe(true)
			T.expect(h:undoCount()).toBe(0)
			local ok2 = op(room, h, { op = "move", uids = { a, b }, delta = { x = 2, y = 0, z = 6 } })
			T.expect(ok2).toBe(true)
			T.expect(room.items[a].cell.x).toBe(6)
			T.expect(room.items[b].cell.z).toBe(10)
			T.expect(h:undoCount()).toBe(1)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("a group can move into the space its own members leave", function()
			local room = F.room()
			local h = History.new(50)
			local a = place(room, F.req("crate", 4, 4))
			local b = place(room, F.req("crate", 8, 4))
			T.expect((op(room, h, { op = "move", uids = { a, b }, delta = { x = 4, y = 0, z = 0 } })))
				.toBe(true)
			T.expect(room.items[a].cell.x).toBe(8)
			T.expect(room.items[b].cell.x).toBe(12)
		end)
		T.it("mounted children follow their parent and wall items slide along their wall", function()
			local room = F.room()
			local h = History.new(50)
			local desk = place(room, F.req("desk", 4, 10))
			local lamp = mount(room, "lamp", desk, "top")
			local frame = place(
				room,
				F.req("frame", 0, 0, { surface = "wall", wallIndex = 2, cell = { x = 4, y = 6, z = 0 } })
			)
			local ok, _, uids =
				op(room, h, { op = "move", uids = { desk, lamp, frame }, delta = { x = 2, y = 1, z = 2 } })
			T.expect(ok).toBe(false) -- desk would go to level 1
			ok, _, uids =
				op(room, h, { op = "move", uids = { desk, lamp, frame }, delta = { x = 2, y = 0, z = 2 } })
			T.expect(ok).toBe(true)
			T.expect(#uids).toBe(2) -- the lamp follows the desk
			T.expect(room.items[lamp].parentUid).toBe(desk)
			T.expect(room.items[frame].cell.x).toBe(6)
			T.expect(room.items[frame].cell.z).toBe(0)
		end)
		T.it("rotate turns the group about its pivot, quarter rotations and free angles", function()
			local room = F.room()
			local h = History.new(50)
			local a = place(room, F.req("crate", 10, 10)) -- 4x4
			local b = place(room, F.req("bench", 14, 10)) -- 8x2, rotations 0/180
			T.expect(select(2, op(room, h, { op = "rotate", uids = { a, b }, rotation = 1 })))
				.toBe("bad_rotation")
			local ok = op(room, h, { op = "rotate", uids = { a, b }, rotation = 2 })
			T.expect(ok).toBe(true)
			-- bounds x 10..22, z 10..14 -> pivot (16, 12); half turn: crate 10..14 -> 18..22
			T.expect(room.items[a].cell.x).toBe(18)
			T.expect(room.items[a].cell.z).toBe(10)
			T.expect(room.items[b].cell.x).toBe(10)
			T.expect(room.items[b].cell.z).toBe(12)
			T.expect(room.items[b].rotation).toBe(2)
			local c = place(room, F.req("crate", 24, 24))
			Commands.fineTransform({ uid = c, angle = 30, fine = { 2, 1 } }, deps()).apply(room)
			T.expect((op(room, h, { op = "rotate", uids = { c }, rotation = 1 }))).toBe(true)
			T.expect(room.items[c].angle).toBe(120)
			T.expect(room.items[c].fine[1]).toBe(1)
			T.expect(room.items[c].fine[2]).toBe(-2)
			T.expect(roomValid(room)).toBe(true)
		end)
		T.it("duplicate copies roots, look and mounted children with fresh uids (one undo)", function()
			local room = F.room()
			local h = History.new(50)
			local desk = place(room, F.req("desk", 4, 10))
			local lamp = mount(room, "lamp", desk, "top")
			local book = mount(room, "book", desk, "top_right")
			room.items[desk].colors.body = "#112233"
			room.items[lamp].light.brightness = 3
			local before = State.clone(room)
			local ok, why, uids = op(room, h, { op = "duplicate", uids = { desk } })
			T.expect(ok).toBe(true)
			T.expect(why).toBe(nil)
			T.expect(#uids).toBe(3)
			local copy = room.items[uids[1]]
			T.expect(copy.cell.x).toBe(12) -- default delta: one group width (8) along +X
			T.expect(copy.colors.body).toBe("#112233")
			local kids = State.children(room, uids[1])
			T.expect(#kids).toBe(2)
			T.expect(room.lightCount).toBe(2)
			for _, k in kids do
				if k.itemId == "lamp" then
					T.expect(k.light.brightness).toBe(3)
				end
			end
			local _ = book
			T.expect(room.itemCount).toBe(6)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("remove and recolor touch the whole selection in one step", function()
			local room = F.room()
			local h = History.new(50)
			local a = place(room, F.req("crate", 4, 4))
			local s = place(room, F.req("sofa", 10, 20))
			local before = State.clone(room)
			T.expect(
				select(2, op(room, h, { op = "recolor", uids = { a, s }, slot = "nope", color = "#FF0000" }))
			)
				.toBe("bad_slot")
			local ok, _, uids =
				op(room, h, { op = "recolor", uids = { a, s }, slot = "body", color = "#ff0000" })
			T.expect(ok).toBe(true)
			T.expect(#uids).toBe(1) -- only the crate has a "body" slot
			T.expect(room.items[a].colors.body).toBe("#FF0000")
			T.expect((op(room, h, { op = "remove", uids = { a, s } }))).toBe(true)
			T.expect(room.itemCount).toBe(0)
			h:undo(room)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("rejects bad selections", function()
			local room = F.room()
			local h = History.new(50)
			local a = place(room, F.req("crate", 4, 4))
			T.expect(
				select(2, op(room, h, { op = "move", uids = { a, 77 }, delta = { x = 1, y = 0, z = 0 } }))
			)
				.toBe("unknown_uid")
			T.expect(
				select(2, op(room, h, { op = "move", uids = { a, a }, delta = { x = 1, y = 0, z = 0 } }))
			)
				.toBe("unknown_uid")
			T.expect(select(2, op(room, h, { op = "move", uids = { a } }))).toBe("empty_op")
			T.expect(select(2, op(room, h, { op = "fly", uids = { a } }))).toBe("bad_op")
			local many = {}
			for i = 1, 51 do
				many[i] = i
			end
			T.expect(select(2, op(room, h, { op = "remove", uids = many }))).toBe("too_many")
		end)
	end)

	T.describe("Room.Group clipboard", function()
		T.it("copy + paste keeps relative layout, levels, look and mounted children", function()
			local room = F.room()
			local h = History.new(50)
			local desk = place(room, F.req("desk", 4, 4))
			mount(room, "lamp", desk, "top")
			local crate = place(room, F.req("crate", 4, 8))
			room.items[crate].colors.body = "#ABCDEF"
			local clip = Group.capture(room, { desk, crate }, F.catalog, 0.5) :: any
			T.expect(#clip.entries).toBe(2)
			T.expect(clip.count).toBe(3)
			T.expect(clip.w).toBe(8)
			T.expect(clip.d).toBe(8)
			local cmd, info = Group.paste(clip, { cell = { x = 20, y = 0, z = 20 }, rotation = 0 }, deps())
			T.expect((h:execute(room, cmd))).toBe(true)
			T.expect(#info.uids).toBe(3)
			local d2, c2 = room.items[info.uids[1]], room.items[info.uids[2]]
			T.expect(d2.cell.x).toBe(20)
			T.expect(d2.cell.z).toBe(20)
			T.expect(c2.cell.z).toBe(24)
			T.expect(c2.colors.body).toBe("#ABCDEF")
			T.expect(#State.children(room, d2.uid)).toBe(1)
			T.expect(roomValid(room)).toBe(true)
		end)
		T.it("paste rotates the layout about the clip and anchors its min corner", function()
			local room = F.room()
			local desk = place(room, F.req("desk", 4, 4)) -- 8x4
			local crate = place(room, F.req("crate", 4, 8)) -- 4x4 below it
			local clip = Group.capture(room, { desk, crate }, F.catalog, 0.5) :: any
			local layout = Group.layout(clip, { x = 20, y = 0, z = 20 }, 1)
			local w, d = Group.size(clip, 1)
			T.expect(w).toBe(8)
			T.expect(d).toBe(8)
			-- quarter turn: (x, z) -> (z, -x); the desk turns to 4x8
			T.expect(layout[1].rotation).toBe(1)
			local minX, minZ = math.huge, math.huge
			for _, t in layout do
				minX = math.min(minX, t.cell.x)
				minZ = math.min(minZ, t.cell.z)
			end
			T.expect(minX).toBe(20)
			T.expect(minZ).toBe(20)
			local cmd = Group.paste(clip, { cell = { x = 20, y = 0, z = 20 }, rotation = 1 }, deps())
			T.expect((cmd.apply(room))).toBe(true)
			T.expect(roomValid(room)).toBe(true)
		end)
		T.it("paste is atomic: one blocked or capped item leaves the room untouched", function()
			local room = F.room()
			local a = place(room, F.req("crate", 4, 4))
			local b = place(room, F.req("crate", 12, 4))
			local clip = Group.capture(room, { a, b }, F.catalog, 0.5) :: any
			local before = State.clone(room)
			-- the second crate would land outside (x = 30 + 8 .. 42 > 40)
			local cmd = Group.paste(clip, { cell = { x = 30, y = 0, z = 20 }, rotation = 0 }, deps())
			T.expect(select(2, cmd.apply(room))).toBe("out_of_bounds")
			T.expect(State.equal(room, before)).toBe(true)
			room.itemCount = F.limits.itemCap - 1 -- pretend the room is nearly full
			local cmd2 = Group.paste(clip, { cell = { x = 4, y = 0, z = 20 }, rotation = 0 }, deps())
			T.expect(select(2, cmd2.apply(room))).toBe("item_cap")
			T.expect(room.itemCount).toBe(F.limits.itemCap - 1)
			T.expect(
				select(
					2,
					Group.paste(nil, { cell = { x = 0, y = 0, z = 0 }, rotation = 0 }, deps()).apply(room)
				)
			).toBe("empty_clipboard")
		end)
		T.it("capture skips wall items and refuses a wall-only selection", function()
			local room = F.room()
			local f = place(
				room,
				F.req("frame", 0, 0, { surface = "wall", wallIndex = 2, cell = { x = 4, y = 6, z = 0 } })
			)
			T.expect(select(2, Group.capture(room, { f }, F.catalog, 0.5))).toBe("bad_surface")
		end)
	end)

	T.describe("Room.Commands duplicate (wave 2)", function()
		T.it("DuplicateItem copies mounted children recursively and undoes in one step", function()
			local room = F.room()
			local h = History.new(50)
			local stand = place(room, F.req("stand", 4, 4))
			local book = mount(room, "stand", stand, "top") -- a stand on a stand (book-tagged)
			local _ = mount(room, "book", book, "top")
			local before = State.clone(room)
			local cmd =
				Commands.duplicate({ uid = stand, cell = { x = 10, y = 0, z = 10 }, rotation = 0 }, deps())
			local ok, why, uid = h:execute(room, cmd)
			T.expect(ok).toBe(true)
			T.expect(why).toBe(nil)
			T.expect(#(cmd :: any).uids).toBe(3)
			T.expect(#State.descendants(room, uid :: number)).toBe(2)
			T.expect(room.itemCount).toBe(6)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("duplicate fails atomically when a child would exceed the light cap", function()
			local room = F.room()
			local desk = place(room, F.req("desk", 4, 4))
			mount(room, "lamp", desk, "top")
			room.lightCount = F.limits.lightCap -- the lamp copy cannot fit
			local before = State.clone(room)
			local ok, why =
				Commands.duplicate({ uid = desk, cell = { x = 20, y = 0, z = 20 }, rotation = 0 }, deps())
					.apply(room)
			T.expect(ok).toBe(false)
			T.expect(why).toBe("light_cap")
			T.expect(State.equal(room, before)).toBe(true)
		end)
		T.it("place / undo restores nextUid so a full undo is exact", function()
			local room = F.room()
			local before = State.clone(room)
			local h = History.new(50)
			h:execute(room, Commands.place(F.req("crate", 4, 4), deps()))
			h:execute(room, Commands.place(F.req("crate", 10, 4), deps()))
			T.expect(room.nextUid).toBe(3)
			h:undo(room)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
			h:redo(room)
			T.expect(room.items[1] ~= nil).toBe(true)
			T.expect(room.nextUid).toBe(2)
		end)
	end)
end
