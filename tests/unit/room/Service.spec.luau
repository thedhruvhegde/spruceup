--!nocheck
-- Room service (real module under the QA Roblox stub): duo shared rooms,
-- remix seeding and the wave-2 remotes end to end.
local Roblox = require("../../stubs/Roblox")

local function world(seed: number): any
	local w = Roblox.new({ seed = seed })
	w:boot()
	return w
end

local function freeplay(w: any, c: any)
	c:invoke("SetMode", { mode = "Freeplay" })
	w:advance(1)
end

-- a free, floor-placeable, light-less item with a small footprint
local function freeItem(w: any): string
	local Config = w:requireModule("ReplicatedStorage.Shared.Config")
	local ids = {}
	for id, d in Config.items() do
		if
			d.unlock.type == "free"
			and table.find(d.surfaces, "floor")
			and d.light == nil
			and d.footprint[1] <= 2
			and d.footprint[2] <= 2
			and d.height <= 4
			and (d.clearance == nil or (d.clearance[1] or 0) == 0)
			and #d.rotations == 4
		then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids[1]
end

return function(T)
	T.describe("Room service (stubbed engine)", function()
		T.it("createSharedRoom: every member resolves to the lead's room, plot and undo history", function()
			local w = world(71)
			local pa, a = w:addPlayer({ userId = 9500001 })
			local pb, b = w:addPlayer({ userId = 9500002 })
			w:advance(3)
			freeplay(w, a)
			freeplay(w, b)
			local Room = w:service("Room")
			local state = w:run(function()
				return Room:createSharedRoom({ pa, pb }, "square_small", "M", "Freeplay")
			end)
			T.expect(type(state)).toBe("table")
			T.expect(state.ownerUserId).toBe(9500001)
			T.expect(Room:getRoom(pb)).toBe(state)
			T.expect(Room:getRoomByUserId(9500002)).toBe(state)
			T.expect(Room:getPlotOrigin(9500002)).toBe(Room:getPlotOrigin(9500001))
			T.expect(b:last("RoomAssigned") ~= nil).toBe(true)
			local item = freeItem(w)
			-- member B places, member A undoes it: one shared history
			local res = b:invoke(
				"PlaceItem",
				{ itemId = item, surface = "floor", cell = { x = 10, y = 0, z = 10 }, rotation = 0 }
			)
			T.expect(res.ok).toBe(true)
			T.expect(state.itemCount).toBe(1)
			local u = a:invoke("Undo", {})
			T.expect(u.ok).toBe(true)
			T.expect(Room:getRoom(pa).itemCount).toBe(0)
			-- both members get the authoritative RoomSync
			w:advance(1)
			T.expect(a:last("RoomSync") ~= nil).toBe(true)
			T.expect(b:last("RoomSync") ~= nil).toBe(true)
			-- the snapshot is the one shared room
			T.expect(w:run(function()
				return Room:snapshot(9500002, 0)
			end) ~= nil).toBe(true)
			-- a member leaving keeps the room for the other
			w:run(function()
				Room:dropRoom(9500002)
			end)
			T.expect(Room:getRoomByUserId(9500002)).toBe(nil)
			T.expect(Room:getRoomByUserId(9500001) ~= nil).toBe(true)
			T.expect(w:run(function()
				return Room:createSharedRoom({}, "square_small", "M", "Freeplay")
			end)).toBe(false)
		end)

		T.it("seedRoom installs a validated copy, clears history and is not a player action", function()
			local w = world(72)
			local pa, a = w:addPlayer({ userId = 9500011 })
			w:advance(3)
			freeplay(w, a)
			local Room = w:service("Room")
			local item = freeItem(w)
			local res = a:invoke(
				"PlaceItem",
				{ itemId = item, surface = "floor", cell = { x = 4, y = 0, z = 4 }, rotation = 0 }
			)
			T.expect(res.ok).toBe(true)
			local State = w:requireModule("ReplicatedStorage.Shared.Room.State")
			local Config = w:requireModule("ReplicatedStorage.Shared.Config")
			local seed = State.new(1, "square_small", "M", Config.templates().square_small)
			local function add(uid: number, x: number, z: number, itemId: string?)
				seed.items[uid] = {
					uid = uid,
					itemId = itemId or item,
					surface = "floor",
					cell = { x = x, y = 0, z = z },
					rotation = 0,
					colors = {},
					materials = {},
					placedAt = 0,
				}
			end
			add(1, 20, 20)
			add(2, 20, 20) -- overlaps uid 1: dropped by Placement
			add(3, 2, 30, "no_such_item") -- unknown: dropped
			add(4, 300, 300) -- out of bounds: dropped
			seed.nextUid = 5
			local before = Room:getRoom(pa)
			local ok = w:run(function()
				return Room:seedRoom(9500011, seed)
			end)
			T.expect(ok).toBe(true)
			local now = Room:getRoom(pa)
			T.expect(now == before).toBe(false)
			T.expect(now.ownerUserId).toBe(9500011)
			T.expect(now.itemCount).toBe(1)
			T.expect((now.items[1] ~= nil) ~= (now.items[2] ~= nil)).toBe(true) -- one of the overlapping pair
			-- nothing to undo: the seed is not in the history
			local u = a:invoke("Undo", {})
			T.expect(u.ok).toBe(false)
			w:advance(1)
			local seeded = false
			for _, ev in a:events("RoomSync") do
				local payload = if type(ev) == "table" and ev.args then ev.args[1] else ev
				if type(payload) == "table" and payload.reason == "seeded" then
					seeded = true
				end
			end
			T.expect(seeded).toBe(true)
			T.expect(w:run(function()
				return Room:seedRoom(424242, seed)
			end)).toBe(false)
			local bad = State.clone(seed)
			bad.templateId = "nope"
			T.expect(w:run(function()
				return Room:seedRoom(9500011, bad)
			end)).toBe(false)
		end)

		T.it("ReplaceItem keeps the uid; CopyStyle restyles targets (over the wire)", function()
			local w = world(74)
			local _, a = w:addPlayer({ userId = 9500031 })
			w:advance(3)
			freeplay(w, a)
			local Config = w:requireModule("ReplicatedStorage.Shared.Config")
			local free = {}
			for id, d in Config.items() do
				if
					d.unlock.type == "free"
					and table.find(d.surfaces, "floor")
					and d.light == nil
					and d.footprint[1] <= 2
					and d.footprint[2] <= 2
					and d.height <= 4
					and d.clearance == nil
					and #d.rotations == 4
				then
					table.insert(free, id)
				end
			end
			table.sort(free)
			local r1 = a:invoke(
				"PlaceItem",
				{ itemId = free[1], surface = "floor", cell = { x = 4, y = 0, z = 4 }, rotation = 0 }
			)
			local r2 = a:invoke(
				"PlaceItem",
				{ itemId = free[2], surface = "floor", cell = { x = 12, y = 0, z = 4 }, rotation = 0 }
			)
			T.expect(r1.ok and r2.ok).toBe(true)
			local rep = a:invoke("ReplaceItem", { uid = r1.uid, itemId = free[3] })
			T.expect(rep.ok).toBe(true)
			T.expect(rep.uids[1]).toBe(r1.uid)
			local Room = w:service("Room")
			T.expect(Room:getRoomByUserId(9500031).items[r1.uid].itemId).toBe(free[3])
			local bad = a:invoke("ReplaceItem", { uid = r1.uid, itemId = "Not An Id" })
			T.expect(bad.ok).toBe(false)
			local cs = a:invoke("CopyStyle", { fromUid = r1.uid, toUids = { r2.uid } })
			T.expect(cs.ok == true or cs.reason == "no_match").toBe(true)
			local dup = a:invoke("CopyStyle", { fromUid = r1.uid, toUids = { r2.uid, r2.uid } })
			T.expect(dup.ok).toBe(false)
			local undo = a:invoke("Undo", {})
			T.expect(undo.ok).toBe(true)
		end)
		T.it("SelectionOp / Paste / SetFineTransform over the wire (perks fail closed)", function()
			local w = world(73)
			local _, a = w:addPlayer({ userId = 9500021 })
			w:advance(3)
			freeplay(w, a)
			local item = freeItem(w)
			local r1 = a:invoke(
				"PlaceItem",
				{ itemId = item, surface = "floor", cell = { x = 4, y = 0, z = 4 }, rotation = 0 }
			)
			local r2 = a:invoke(
				"PlaceItem",
				{ itemId = item, surface = "floor", cell = { x = 10, y = 0, z = 4 }, rotation = 0 }
			)
			T.expect(r1.ok and r2.ok).toBe(true)
			local Economy = w:service("Economy")
			local hasPerk = type(Economy) == "table" and type(Economy.hasPerk) == "function"
			local mv = a:invoke(
				"SelectionOp",
				{ op = "move", uids = { r1.uid, r2.uid }, delta = { x = 0, y = 0, z = 6 } }
			)
			if hasPerk then
				-- a fresh profile owns no perks
				T.expect(mv.reason == "perk_required" or mv.ok == true).toBe(true)
			end
			-- single-item ops never need a perk
			local one =
				a:invoke("SelectionOp", { op = "move", uids = { r1.uid }, delta = { x = 0, y = 0, z = 6 } })
			T.expect(one.ok).toBe(true)
			local copy = a:invoke("SelectionOp", { op = "copy", uids = { r1.uid } })
			T.expect(copy.ok).toBe(true)
			local paste = a:invoke("Paste", { cell = { x = 20, y = 0, z = 20 }, rotation = 1 })
			T.expect(paste.ok).toBe(true)
			T.expect(#paste.uids).toBe(1)
			-- schema: duplicate uids, empty list, out-of-range fine are rejected before the handler
			local dup = a:invoke("SelectionOp", { op = "remove", uids = { r1.uid, r1.uid } })
			T.expect(dup.ok).toBe(false)
			local empty = a:invoke("SelectionOp", { op = "remove", uids = {} })
			T.expect(empty.ok).toBe(false)
			local badFine = a:invoke("SetFineTransform", { uid = r2.uid, fine = { dx = 9, dz = 0 } })
			T.expect(badFine.ok).toBe(false)
			local ft = a:invoke("SetFineTransform", { uid = r2.uid, angle = 30 })
			if hasPerk then
				T.expect(ft.ok == true or ft.reason == "perk_required").toBe(true)
			end
		end)
	end)
end
