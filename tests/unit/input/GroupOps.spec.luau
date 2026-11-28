--!strict
local F = require("../placement/Fixtures")
local Commands = require("../../../src/shared/Room/Commands")
local History = require("../../../src/shared/Room/History")
local State = require("../../../src/shared/Room/State")
local GroupOps = require("../../../src/shared/Input/GroupOps")
local Selection = require("../../../src/shared/Input/Selection")

return function(T)
	local function deps(): any
		return { catalog = F.catalog, template = F.templates.square_small, limits = F.limits }
	end
	local function place(room: any, id: string, x: number, z: number, o: any?): number
		local ok, reason, uid = Commands.place(F.req(id, x, z, o), deps()).apply(room)
		assert(ok, reason)
		return uid :: number
	end
	local function u(): number
		return F.limits.gridUnitStuds
	end

	T.describe("Input.Selection", function()
		T.it("is an ordered, capped set", function()
			local s = Selection.new(3)
			T.expect(s:add(5)).toBe(true)
			s:add(2)
			s:add(5)
			T.expect(s:count()).toBe(2)
			T.expect(s:toggle(2)).toBe(false)
			s:add(7)
			s:add(8)
			T.expect(s:add(9)).toBe(false)
			T.expect(table.concat(s:list(), ",")).toBe("5,7,8")
			T.expect(s:first()).toBe(5)
		end)
		T.it("prune drops removed uids", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local s = Selection.new()
			s:set({ a, 999 })
			T.expect(s:prune(room)).toBe(true)
			T.expect(s:count()).toBe(1)
		end)
		T.it("roots drop items mounted on a selected parent", function()
			local room = F.room()
			local sofa = place(room, "sofa", 4, 4)
			local pillow =
				place(room, "pillow", 0, 0, { surface = "mount", parentUid = sofa, mountPoint = "seat_left" })
			T.expect(table.concat(Selection.roots(room, { pillow, sofa }), ",")).toBe(tostring(sofa))
			T.expect(table.concat(Selection.roots(room, { pillow }), ",")).toBe(tostring(pillow))
		end)
		T.it("rotateSpot keeps integer cells and returns to the start after 4 turns", function()
			local c = { x = 3, y = 0, z = 5 }
			local cell, rot = c, 1
			for _ = 1, 4 do
				local w, d = if rot % 2 == 1 then 2 else 6, if rot % 2 == 1 then 6 else 2
				cell, rot = Selection.rotateSpot(cell, w, d, rot, 1, 4, 4)
				T.expect(cell.x % 1).toBe(0)
				T.expect(cell.z % 1).toBe(0)
			end
			T.expect(cell.x).toBe(3)
			T.expect(cell.z).toBe(5)
			T.expect(rot).toBe(1)
		end)
	end)

	T.describe("Input.GroupOps", function()
		T.it("group move shifts every root atomically and is one undo step", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local b = place(room, "crate", 8, 2)
			local h = History.new(30)
			local cmd = GroupOps.selectionOp(
				{ op = "move", uids = { a, b }, delta = { x = 4, y = 0, z = 6 } },
				deps()
			)
			T.expect((h:execute(room, cmd))).toBe(true)
			T.expect(room.items[a].cell.x).toBe(6)
			T.expect(room.items[b].cell.z).toBe(8)
			h:undo(room)
			T.expect(room.items[a].cell.x).toBe(2)
			T.expect(room.items[b].cell.x).toBe(8)
		end)
		T.it("group move into a wall moves nothing", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local b = place(room, "crate", 30, 2)
			local before = State.clone(room)
			local cmd = GroupOps.selectionOp(
				{ op = "move", uids = { a, b }, delta = { x = 8, y = 0, z = 0 } },
				deps()
			)
			local ok, reason = cmd.apply(room)
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("out_of_bounds")
			T.expect(State.equal(before, room)).toBe(true)
		end)
		T.it("group members may move into each other's old cells", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local b = place(room, "crate", 6, 2) -- touching a
			local cmd = GroupOps.selectionOp(
				{ op = "move", uids = { a, b }, delta = { x = 4, y = 0, z = 0 } },
				deps()
			)
			T.expect((cmd.apply(room))).toBe(true)
			T.expect(room.items[a].cell.x).toBe(6)
		end)
		T.it("moving a group carries mounted children", function()
			local room = F.room()
			local sofa = place(room, "sofa", 4, 4)
			local pillow =
				place(room, "pillow", 0, 0, { surface = "mount", parentUid = sofa, mountPoint = "seat_left" })
			local cmd = GroupOps.selectionOp(
				{ op = "move", uids = { sofa, pillow }, delta = { x = 2, y = 0, z = 2 } },
				deps()
			)
			T.expect((cmd.apply(room))).toBe(true)
			T.expect(room.items[pillow].parentUid).toBe(sofa)
			T.expect(room.items[sofa].cell.x).toBe(6)
		end)
		T.it("group rotate turns positions and rotations about the group centre", function()
			local room = F.room()
			local a = place(room, "crate", 10, 10)
			local b = place(room, "crate", 18, 10)
			local cmd = GroupOps.selectionOp({ op = "rotate", uids = { a, b }, rotation = 1 }, deps())
			T.expect((cmd.apply(room))).toBe(true)
			-- side by side along X becomes stacked along Z
			T.expect(room.items[a].cell.x).toBe(room.items[b].cell.x)
			T.expect(room.items[a].cell.z ~= room.items[b].cell.z).toBe(true)
			T.expect(room.items[a].rotation).toBe(1)
			-- four turns restore the layout
			for _ = 1, 3 do
				GroupOps.selectionOp({ op = "rotate", uids = { a, b }, rotation = 1 }, deps()).apply(room)
			end
			T.expect(room.items[a].cell.x).toBe(10)
			T.expect(room.items[b].cell.x).toBe(18)
		end)
		T.it("group rotate fails atomically when one item cannot turn", function()
			local room = F.room()
			local a = place(room, "crate", 10, 10)
			local b = place(room, "bench", 18, 10) -- bench only allows 0/180
			local before = State.clone(room)
			local ok, reason = GroupOps.selectionOp({ op = "rotate", uids = { a, b }, rotation = 1 }, deps())
				.apply(room)
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("bad_rotation")
			T.expect(State.equal(before, room)).toBe(true)
		end)
		T.it("group duplicate copies roots, colours and mounted children with fresh uids", function()
			local room = F.room()
			local sofa = place(room, "sofa", 4, 6)
			local pillow =
				place(room, "pillow", 0, 0, { surface = "mount", parentUid = sofa, mountPoint = "seat_left" })
			room.items[sofa].colors.frame = "#112233"
			local cmd, info = GroupOps.selectionOp(
				{ op = "duplicate", uids = { sofa }, delta = { x = 0, y = 0, z = 12 } },
				deps()
			)
			T.expect((cmd.apply(room))).toBe(true)
			T.expect(#info.uids).toBe(2)
			local copy = room.items[info.uids[1]]
			local copyPillow = room.items[info.uids[2]]
			T.expect(copy.colors.frame).toBe("#112233")
			T.expect(copyPillow.parentUid).toBe(copy.uid)
			T.expect(room.itemCount).toBe(4)
			T.expect(room.items[pillow].parentUid).toBe(sofa)
			cmd.revert(room)
			T.expect(room.itemCount).toBe(2)
		end)
		T.it("duplicate default delta is one group width", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local b = place(room, "crate", 6, 2)
			local d = GroupOps.duplicateDelta(room, { a, b }, F.catalog, u())
			T.expect(d.x).toBe(8)
		end)
		T.it("group remove and recolor", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local s = place(room, "sofa", 10, 10)
			local cmd = GroupOps.selectionOp(
				{ op = "recolor", uids = { a, s }, slot = "frame", color = "#abcdef" },
				deps()
			)
			T.expect((cmd.apply(room))).toBe(true)
			T.expect(room.items[s].colors.frame).toBe("#ABCDEF")
			T.expect(room.items[a].colors.frame).toBe(nil) -- crate has no frame slot
			local rm = GroupOps.selectionOp({ op = "remove", uids = { a, s }, delta = nil }, deps())
			T.expect((rm.apply(room))).toBe(true)
			T.expect(room.itemCount).toBe(0)
			rm.revert(room)
			T.expect(room.itemCount).toBe(2)
		end)
		T.it("rejects unknown uids and bad ops", function()
			local room = F.room()
			T.expect(
				select(
					2,
					GroupOps.selectionOp(
						{ op = "move", uids = { 42 }, delta = { x = 1, y = 0, z = 0 } },
						deps()
					)
						.apply(room)
				)
			).toBe("unknown_uid")
			local a = place(room, "crate", 2, 2)
			T.expect(select(2, GroupOps.selectionOp({ op = "explode", uids = { a } }, deps()).apply(room)))
				.toBe("bad_op")
		end)
		T.it("clipboard paste keeps the relative layout, honours rotation and redo reuses uids", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local b = place(room, "crate", 6, 2)
			local clip = GroupOps.makeClipboard(room, { a, b }, F.catalog, u())
			T.expect(clip ~= nil).toBe(true)
			local h = History.new(30)
			local cmd, info = GroupOps.paste(clip, { cell = { x = 10, y = 0, z = 20 }, rotation = 0 }, deps())
			T.expect((h:execute(room, cmd))).toBe(true)
			local p1, p2 = room.items[info.uids[1]], room.items[info.uids[2]]
			T.expect(p1.cell.x).toBe(10)
			T.expect(p2.cell.x - p1.cell.x).toBe(4)
			local first = info.uids[1]
			h:undo(room)
			T.expect(room.items[first]).toBe(nil)
			h:redo(room)
			T.expect(room.items[first] ~= nil).toBe(true)
			local cmd2, info2 =
				GroupOps.paste(clip, { cell = { x = 20, y = 0, z = 20 }, rotation = 1 }, deps())
			T.expect((cmd2.apply(room))).toBe(true)
			local q1, q2 = room.items[info2.uids[1]], room.items[info2.uids[2]]
			T.expect(q1.cell.x).toBe(q2.cell.x) -- row became a column
		end)
		T.it("paste onto occupied cells fails without side effects", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			local clip = GroupOps.makeClipboard(room, { a }, F.catalog, u())
			local before = State.clone(room)
			local ok, reason = GroupOps.paste(clip, { cell = { x = 2, y = 0, z = 2 }, rotation = 0 }, deps())
				.apply(room)
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("overlap")
			T.expect(State.equal(before, room)).toBe(true)
		end)
		T.it("fine transform validates ranges and sets fields", function()
			local room = F.room()
			local a = place(room, "crate", 2, 2)
			T.expect(select(2, GroupOps.checkFine({ uid = a, angle = 360 }))).toBe("bad_angle")
			T.expect(select(2, GroupOps.checkFine({ uid = a, angle = 12.5 }))).toBe("bad_angle")
			T.expect(select(2, GroupOps.checkFine({ uid = a, fine = { dx = 4, dz = 0 } }))).toBe("bad_fine")
			T.expect(select(2, GroupOps.checkFine({ uid = a, scale = 1.3 }))).toBe("bad_scale")
			T.expect(select(2, GroupOps.checkFine({ uid = a }))).toBe("empty_op")
			local cmd = GroupOps.fineTransform(
				{ uid = a, angle = 45, fine = { dx = -2, dz = 3 }, scale = 1.1 },
				deps()
			)
			T.expect((cmd.apply(room))).toBe(true)
			T.expect(room.items[a].angle).toBe(45)
			T.expect(room.items[a].fine[2]).toBe(3)
			T.expect(room.items[a].scale).toBe(1.1)
			cmd.revert(room)
			T.expect(room.items[a].angle).toBe(nil)
		end)
		T.it("snapAngle snaps to the step and wraps", function()
			T.expect(GroupOps.snapAngle(52, 15)).toBe(45)
			T.expect(GroupOps.snapAngle(353, 15)).toBe(0)
			T.expect(GroupOps.snapAngle(-20, 15)).toBe(345)
			T.expect(GroupOps.snapAngle(37.4, 0)).toBe(37)
		end)
	end)
end
