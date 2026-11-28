--!strict
local Roster = require("../../../src/shared/Round/Roster")

local CFG = { leaveKeepsRoomIfCompleteness = 0.4 }
local function c(v: number): () -> number
	return function()
		return v
	end
end

return function(T: any)
	T.describe("Round.Roster", function()
		T.it("locks in builders up to maxBuilders by join order; overflow spectates", function()
			local r = Roster.new()
			for id = 1, 5 do
				T.expect(Roster.join(r, id)).toBe("pending")
			end
			T.expect(Roster.eligibleCount(r, 3)).toBe(3)
			local b, s = Roster.lockIn(r, 3)
			T.expect(#b).toBe(3)
			T.expect(b[1]).toBe(1)
			T.expect(#s).toBe(2)
			T.expect(Roster.role(r, 4)).toBe("spectator")
			T.expect(#Roster.voters(r)).toBe(5)
			T.expect(#Roster.roomOwners(r)).toBe(3)
		end)

		T.it("late joiners spectate and build next round", function()
			local r = Roster.new()
			Roster.join(r, 1)
			Roster.lockIn(r, 12)
			T.expect(Roster.join(r, 2)).toBe("spectator")
			Roster.reset(r)
			T.expect(Roster.role(r, 2)).toBe("pending")
			Roster.lockIn(r, 12)
			T.expect(Roster.role(r, 2)).toBe("builder")
		end)

		T.it("mid-build leave keeps the room only at >= 40% completeness", function()
			local r = Roster.new()
			for id = 1, 4 do
				Roster.join(r, id)
			end
			Roster.lockIn(r, 12)
			T.expect(Roster.leave(r, 1, "Build", c(0.39), CFG).keepRoom).toBe(false)
			T.expect(Roster.leave(r, 2, "Build", c(0.40), CFG).keepRoom).toBe(true)
			T.expect(Roster.leave(r, 3, "Practice", function(): number
				error("service down")
			end, CFG).keepRoom).toBe(false)
			local owners = Roster.roomOwners(r)
			T.expect(#owners).toBe(2)
			T.expect(owners[1]).toBe(2)
			T.expect(owners[2]).toBe(4)
			T.expect(table.find(Roster.voters(r), 2)).toBe(nil)
		end)

		T.it("leaving after Lockout keeps the submitted room; spectators leave cleanly", function()
			local r = Roster.new()
			Roster.join(r, 1)
			Roster.join(r, 2)
			Roster.lockIn(r, 1)
			T.expect(Roster.leave(r, 1, "Tour", nil, CFG).keepRoom).toBe(true)
			local res = Roster.leave(r, 2, "Tour", nil, CFG)
			T.expect(res.wasBuilder).toBe(false)
			T.expect(#Roster.roomOwners(r)).toBe(1)
			Roster.reset(r)
			T.expect(#Roster.roomOwners(r)).toBe(0)
			T.expect(Roster.leave(r, 99, "Build", nil, CFG).wasBuilder).toBe(false)
		end)

		T.it(
			"freeplay: builders can't switch mid-round; spectators can; freeplayers are not builders",
			function()
				local r = Roster.new()
				Roster.join(r, 1)
				Roster.join(r, 2)
				T.expect((Roster.setFreeplay(r, 2, true))).toBe(true)
				Roster.lockIn(r, 12)
				T.expect(Roster.role(r, 2)).toBe("freeplay")
				T.expect(select(2, Roster.setFreeplay(r, 1, true))).toBe("in_round")
				T.expect(#Roster.voters(r)).toBe(1)
				Roster.setFreeplay(r, 2, false)
				T.expect(Roster.role(r, 2)).toBe("spectator")
				T.expect(select(2, Roster.setFreeplay(r, 50, true))).toBe("not_present")
			end
		)
	end)
end
