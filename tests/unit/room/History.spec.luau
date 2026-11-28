--!strict
local F = require("../placement/Fixtures")
local History = require("../../../src/shared/Room/History")
local Commands = require("../../../src/shared/Room/Commands")
local State = require("../../../src/shared/Room/State")

return function(T)
	local function deps(templateId: string?): any
		return { catalog = F.catalog, template = F.templates[templateId or "square_small"], limits = F.limits }
	end

	T.describe("Room.History", function()
		T.it("keeps at least 30 undo steps", function()
			local room = F.room("long_rect", "L")
			local h = History.new(F.limits.undoDepth)
			local placed = 0
			for i = 0, 39 do
				local ok = h:execute(
					room,
					Commands.place(F.req("stand", (i % 20) * 3, math.floor(i / 20) * 3), deps("long_rect"))
				)
				if ok then
					placed += 1
				end
			end
			T.expect(placed).toBe(40)
			T.expect(h:undoCount()).toBe(30)
			for _ = 1, 30 do
				T.expect((h:undo(room))).toBe(true)
			end
			T.expect((h:undo(room))).toBe(false)
			T.expect(room.itemCount).toBe(10)
			for _ = 1, 30 do
				T.expect((h:redo(room))).toBe(true)
			end
			T.expect(room.itemCount).toBe(40)
		end)

		T.it("never allows a depth below 30", function()
			local h = History.new(5)
			T.expect(h.maxDepth).toBe(30)
		end)

		T.it("clears redo on a new command", function()
			local room = F.room()
			local h = History.new(30)
			h:execute(room, Commands.place(F.req("crate", 2, 2), deps()))
			h:execute(room, Commands.place(F.req("crate", 10, 2), deps()))
			h:undo(room)
			T.expect(h:canRedo()).toBe(true)
			h:execute(room, Commands.place(F.req("crate", 20, 10), deps()))
			T.expect(h:canRedo()).toBe(false)
			T.expect(room.itemCount).toBe(2)
		end)

		T.it("does not record failed commands", function()
			local room = F.room()
			local h = History.new(30)
			local ok, reason = h:execute(room, Commands.place(F.req("crate", 39, 2), deps()))
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("out_of_bounds")
			T.expect(h:canUndo()).toBe(false)
		end)

		T.it("reuses the uid on redo and keeps nextUid monotonic", function()
			local room = F.room()
			local h = History.new(30)
			local _, _, uid = h:execute(room, Commands.place(F.req("crate", 2, 2), deps()))
			h:undo(room)
			T.expect(room.items[uid] == nil).toBe(true)
			h:redo(room)
			T.expect(room.items[uid] ~= nil).toBe(true)
			T.expect(room.nextUid).toBe(uid + 1)
		end)

		T.it("drops the redo stack when redo becomes invalid", function()
			local room = F.room()
			local h = History.new(30)
			h:execute(room, Commands.place(F.req("crate", 2, 2), deps()))
			h:undo(room)
			-- something else now occupies the spot (e.g. another command path)
			Commands.place(F.req("crate", 3, 3), deps()).apply(room)
			local ok, reason = h:redo(room)
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("overlap")
			T.expect(h:canRedo()).toBe(false)
		end)
	end)

	T.describe("Room.Commands", function()
		T.it("removes mounted children with the parent as one undo step", function()
			local room = F.room()
			local h = History.new(30)
			local _, _, sofa = h:execute(room, Commands.place(F.req("sofa", 10, 20), deps()))
			for _, p in { "seat_left", "seat_right" } do
				h:execute(
					room,
					Commands.place(
						F.req("pillow", 0, 0, { surface = "mount", parentUid = sofa, mountPoint = p }),
						deps()
					)
				)
			end
			local before = State.clone(room)
			T.expect(room.itemCount).toBe(3)
			T.expect((h:execute(room, Commands.remove(sofa, deps())))).toBe(true)
			T.expect(room.itemCount).toBe(0)
			h:undo(room)
			T.expect(State.equal(room, before)).toBe(true)
		end)

		T.it("moves items and restores the old spot on undo", function()
			local room = F.room()
			local h = History.new(30)
			local _, _, uid = h:execute(room, Commands.place(F.req("crate", 2, 2), deps()))
			local mv = { uid = uid, surface = "floor", cell = { x = 20, y = 0, z = 20 }, rotation = 1 }
			T.expect((h:execute(room, Commands.move(mv :: any, deps())))).toBe(true)
			T.expect(room.items[uid].cell.x).toBe(20)
			h:undo(room)
			T.expect(room.items[uid].cell.x).toBe(2)
			T.expect(room.items[uid].rotation).toBe(0)
		end)

		T.it("duplicates with colours and finds a free mount point", function()
			local room = F.room()
			local h = History.new(30)
			local _, _, sofa = h:execute(room, Commands.place(F.req("sofa", 10, 20), deps()))
			local _, _, pillow = h:execute(
				room,
				Commands.place(
					F.req("pillow", 0, 0, { surface = "mount", parentUid = sofa, mountPoint = "seat_left" }),
					deps()
				)
			)
			h:execute(room, Commands.setSlot({ uid = sofa, slot = "frame", color = "#112233" }, deps()))
			local ok, _, copy = h:execute(
				room,
				Commands.duplicate({ uid = sofa, cell = { x = 10, y = 0, z = 5 }, rotation = 0 }, deps())
			)
			T.expect(ok).toBe(true)
			T.expect(room.items[copy].colors.frame).toBe("#112233")
			local ok2, _, p2 = h:execute(
				room,
				Commands.duplicate({ uid = pillow, cell = { x = 0, y = 0, z = 0 }, rotation = 0 }, deps())
			)
			T.expect(ok2).toBe(true)
			T.expect(room.items[p2].mountPoint).toBe("seat_right")
			local ok3, why = h:execute(
				room,
				Commands.duplicate({ uid = pillow, cell = { x = 0, y = 0, z = 0 }, rotation = 0 }, deps())
			)
			T.expect(ok3).toBe(false)
			T.expect(why).toBe("no_free_mount")
		end)

		T.it("validates colour slots and materials", function()
			local room = F.room()
			local d = deps()
			local _, _, sofa = Commands.place(F.req("sofa", 10, 20), d).apply(room)
			local function set(req: any): string?
				local _, why = Commands.setSlot(req, d).apply(room)
				return why
			end
			T.expect(set({ uid = sofa, slot = "legs", color = "#000000" })).toBe("bad_slot")
			T.expect(set({ uid = sofa, slot = "cushion", material = { material = "metal" } }))
				.toBe("bad_material")
			T.expect(set({ uid = sofa, slot = "frame", material = { material = "fabric", wood = "oak" } }))
				.toBe("bad_material")
			T.expect(set({ uid = sofa, slot = "frame" })).toBe("empty_op")
			T.expect(set({ uid = 99, slot = "frame", color = "#000000" })).toBe("unknown_uid")
			local locked = table.clone(d)
			locked.canUseMaterial = function(m: any): boolean
				return m.wood ~= "ebony"
			end
			local _, why = Commands.setSlot(
				{ uid = sofa, slot = "frame", material = { material = "wood", wood = "ebony" } },
				locked
			).apply(room)
			T.expect(why).toBe("material_locked")
			T.expect(set({ uid = sofa, slot = "frame", material = { material = "wood", wood = "walnut" } }))
				.toBe(nil)
			T.expect(room.items[sofa].materials.frame.wood).toBe("walnut")
		end)

		T.it("rejects layout tweaks that would strand items", function()
			local room = F.room()
			local h = History.new(30)
			h:execute(room, Commands.place(F.req("crate", 34, 10), deps()))
			local ok, why = h:execute(room, Commands.tweak({ wallLengthDeltas = { [2] = -4 } }, deps()))
			T.expect(ok).toBe(false)
			T.expect(why).toBe("items_blocked")
			T.expect(room.tweaks.wallLengthDeltas == nil).toBe(true)
			T.expect((h:execute(room, Commands.tweak({ wallLengthDeltas = { [2] = 4 } }, deps())))).toBe(true)
			T.expect(room.tweaks.wallLengthDeltas[2]).toBe(4)
			h:undo(room)
			T.expect(room.tweaks.wallLengthDeltas == nil).toBe(true)
			local _, why2 = h:execute(room, Commands.tweak({ ceilingHeight = 99 }, deps()))
			T.expect(why2).toBe("ceiling_limit")
		end)

		T.it("rejects a ceiling drop that makes a wall item stick out", function()
			local room = F.room()
			local wall = F.req("frame", 2, 0, { surface = "wall", wallIndex = 2 })
			wall.cell = { x = 2, y = 18, z = 0 }
			T.expect((Commands.place(wall, deps()).apply(room))).toBe(true)
			local _, why = Commands.tweak({ ceilingHeight = 20 }, deps()).apply(room)
			T.expect(why).toBe("items_blocked")
		end)
	end)
end
