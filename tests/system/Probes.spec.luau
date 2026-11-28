--!strict
--[[
	Targeted system probes for specific failure modes, against the REAL server.
	Tests marked "BUG" expose real defects (see docs/qa/wave2-bugs.md); they are
	expected to fail until the owning service is fixed. Do not weaken them.
]]
local Roblox = require("../stubs/Roblox")

local STORE = "SpruceUpProfiles_v1"

local function world(seed: number, patch: any?): any
	local w = Roblox.new({ seed = seed, dataPatch = patch })
	w:boot()
	return w
end

local function freeplay(w: any, c: any)
	local r = c:invoke("SetMode", { mode = "Freeplay" })
	w:advance(1)
	return r
end

return function(T: any)
	T.describe("system probes (real services)", function()
		T.it(
			"BUG W2-01: a GallerySave name with invalid UTF-8 must not poison every later profile save",
			function()
				local w = world(31)
				local p, c = w:addPlayer({ userId = 9400001 })
				w:advance(3)
				freeplay(w, c)
				local res = c:invoke("GallerySave", { name = "Cozy \xff\xfe room" })
				T.expect(type(res) == "table").toBe(true)
				local Data = w:service("Data")
				local ok, err = w:run(function()
					Data:update(p, function(prof)
						prof.coins += 1
						return true
					end)
					return Data:saveNow(p)
				end)
				if not ok then
					print("    W2-01 saveNow after poisoned name: " .. tostring(err))
				end
				T.expect(ok).toBe(true)
			end
		)

		T.it(
			"BUG W2-02: GalleryVisit must not reveal the author's user id inside the encoded room",
			function()
				local w = world(32)
				local pa, a = w:addPlayer({ userId = 9400011 })
				local _, b = w:addPlayer({ userId = 9400012 })
				w:advance(3)
				freeplay(w, a)
				local saved = a:invoke("GallerySave", { name = "Share me" })
				T.expect(saved.ok).toBe(true)
				local code = a:invoke("GalleryShareCode", { slotId = saved.room.id })
				T.expect(code.ok).toBe(true)
				freeplay(w, b)
				local v = b:invoke("GalleryVisit", { code = code.code })
				T.expect(v.ok).toBe(true)
				local Codec = w:requireModule("ReplicatedStorage.Shared.Room.Codec")
				local room = Codec.decode(v.room.encoded)
				T.expect(room.ownerUserId).toBe(0)
				local _ = pa
			end
		)

		T.it(
			"a leave during a DataStore outage loses nothing that was saved and recovers on rejoin",
			function()
				local w = world(33)
				local p, c = w:addPlayer({ userId = 9400021 })
				w:advance(3)
				local Data = w:service("Data")
				local coins = w:run(function()
					Data:update(p, function(prof)
						prof.coins += 100
						return true
					end)
					Data:saveNow(p)
					return Data:getProfile(p).coins
				end)
				w.ds.outage = true
				w:removePlayer(p)
				w:advance(60)
				w.ds.outage = false
				local p2, c2 = w:addPlayer({ userId = 9400021 })
				w:advance(90)
				local prof = Data:getProfile(p2)
				T.expect(prof ~= nil).toBe(true)
				T.expect(prof and prof.coins).toBe(coins)
				T.expect(#w.kicks).toBe(0)
				local _ = c
				local _2 = c2
			end
		)

		T.it(
			"BUG W2-03: a builder who rejoins mid-Build into a kept room is sent its room (RoomAssigned) and keeps item ownership",
			function()
				local w = world(34, {
					round = function(t)
						t.leaveKeepsRoomIfCompleteness = 0
						if t.variants then
							t.variants.pinned = "classic"
						end
						return t
					end,
				})
				local ps = {}
				for i = 1, 3 do
					local p, c = w:addPlayer({ userId = 9400030 + i })
					ps[i] = { p = p, c = c }
				end
				local Round = w:service("Round")
				local guard = 0
				while Round:getPhase() ~= "Build" and guard < 100 do
					w:advance(1)
					guard += 1
				end
				T.expect(Round:getPhase()).toBe("Build")
				w:removePlayer(ps[1].p)
				w:advance(5)
				local p2, c2 = w:addPlayer({ userId = 9400031 })
				w:advance(5)
				T.expect(w:service("Room"):getRoomByUserId(9400031) ~= nil).toBe(true)
				-- the returning client must be told about its room without having to act first
				local told = #c2:events("RoomAssigned") + #c2:events("RoomSync")
				print("    W2-03 RoomAssigned/RoomSync within 5 s of rejoining:", told)
				-- an owned paid item must still be placeable by the returning owner
				local Config = w:requireModule("ReplicatedStorage.Shared.Config")
				local paid
				for id, d in Config.items() do
					if d.unlock and d.unlock.type == "coins" and table.find(d.surfaces or {}, "floor") then
						if paid == nil or id < paid then
							paid = id
						end
					end
				end
				local Data = w:service("Data")
				w:run(function()
					Data:update(p2, function(prof)
						prof.owned[paid] = true
						return true
					end)
				end)
				local Economy = w:service("Economy")
				T.expect(Economy:ownsItem(p2, paid)).toBe(true)
				local geo = w:service("Room"):getGeometry(9400031)
				local res = c2:invoke("PlaceItem", {
					itemId = paid,
					surface = "floor",
					cell = {
						x = math.floor(geo.bounds.minX) + 2,
						y = 0,
						z = math.floor(geo.bounds.minZ) + 2,
					},
					rotation = 0,
				})
				local reason = type(res) == "table" and res.reason
				print("    W2-03 PlaceItem(owned paid item) after rejoin:", reason)
				T.expect(reason ~= "not_owned" and reason ~= "locked_item").toBe(true)
				c2:clear()
				local u = c2:invoke("Undo", {})
				w:advance(1)
				local names = {}
				for _, e in c2.inbox do
					table.insert(names, e.name)
				end
				T.expect(c2:last("RoomSync") ~= nil).toBe(true)
				T.expect(told > 0).toBe(true)
				local _ = names
				local _2 = u
			end
		)
	end)
end
