--!strict
local RoomDiff = require("../../../src/shared/Visuals/RoomDiff")

local function room(items: { [number]: any }): any
	return { ownerUserId = 1, templateId = "square_small", size = "M", items = items }
end

local function item(uid: number, x: number, color: string): any
	return {
		uid = uid,
		itemId = "chair",
		surface = "floor",
		cell = { x = x, y = 0, z = 1 },
		rotation = 0,
		colors = { body = color, legs = "#000000" },
		materials = {},
	}
end

return function(T)
	T.describe("Visuals.RoomDiff", function()
		T.it("first view and owner change are bulk", function()
			local s = RoomDiff.snapshot(room({ [1] = item(1, 0, "#FF0000") }))
			T.expect(RoomDiff.diff(nil, s).bulk).toBe(true)
			local other = room({})
			other.ownerUserId = 2
			T.expect(RoomDiff.diff(s, RoomDiff.snapshot(other)).bulk).toBe(true)
		end)
		T.it("detects placed, removed, recoloured and moved items", function()
			local a = RoomDiff.snapshot(
				room({ [1] = item(1, 0, "#FF0000"), [2] = item(2, 4, "#00FF00"), [3] = item(3, 8, "#0000FF") })
			)
			local nextItems =
				{ [1] = item(1, 0, "#FFFFFF"), [3] = item(3, 9, "#0000FF"), [4] = item(4, 2, "#123456") }
			local d = RoomDiff.diff(a, RoomDiff.snapshot(room(nextItems)))
			T.expect(d.bulk).toBe(false)
			T.expect(#d.placed == 1 and d.placed[1] == 4).toBe(true)
			T.expect(#d.removed == 1 and d.removed[1] == 2).toBe(true)
			T.expect(#d.recolored == 1 and d.recolored[1] == 1).toBe(true)
			T.expect(d.colors[1]).toBe("#FFFFFF")
			T.expect(#d.moved == 1 and d.moved[1] == 3).toBe(true)
		end)
		T.it("material changes count as recolour; no change is empty", function()
			local base = item(1, 0, "#FF0000")
			local a = RoomDiff.snapshot(room({ [1] = base }))
			local changed = item(1, 0, "#FF0000")
			changed.materials = { body = { base = "wood", variant = "oak" } }
			local d = RoomDiff.diff(a, RoomDiff.snapshot(room({ [1] = changed })))
			T.expect(#d.recolored).toBe(1)
			T.expect(d.colors[1]).toBe(nil)
			local same = RoomDiff.diff(a, RoomDiff.snapshot(room({ [1] = item(1, 0, "#FF0000") })))
			T.expect(#same.placed + #same.removed + #same.recolored + #same.moved).toBe(0)
		end)
		T.it("large batches (resync, template load) are bulk", function()
			local a = RoomDiff.snapshot(room({}))
			local many = {}
			for i = 1, 20 do
				many[i] = item(i, i, "#FFFFFF")
			end
			T.expect(RoomDiff.diff(a, RoomDiff.snapshot(room(many)), 3).bulk).toBe(true)
		end)
		T.it("survives junk input", function()
			local s = RoomDiff.snapshot(nil)
			T.expect(next(s.items)).toBe(nil)
			local s2 = RoomDiff.snapshot({ items = { a = 1, [2] = "x" } })
			T.expect(next(s2.items)).toBe(nil)
		end)
	end)
end
