--!strict
local Schedule = require("../../../src/shared/Round/Schedule")
local Rng = require("../../../src/shared/Round/Rng")
local Guard = require("../../../src/shared/Guard")

local function ids(n: number, base: number): { number }
	local out = {}
	for i = 1, n do
		out[i] = base + i
	end
	return out
end

return function(T: any)
	T.describe("Round.Schedule", function()
		local rooms = ids(8, 1000)
		local voters = table.clone(rooms)
		table.insert(voters, 5001) -- spectator
		table.insert(voters, 5002)

		T.it("gives every voter every room exactly once, own room flagged", function()
			local sch = Schedule.build(voters, rooms, 50, 12, Rng.seeded(1), { finalWindow = 10 })
			for _, v in voters do
				local slots = sch[v]
				T.expect(#slots).toBe(#rooms)
				local seen = {}
				local own = 0
				for _, s in slots do
					assert(not seen[s.ownerUserId], "room repeated")
					seen[s.ownerUserId] = true
					if s.isOwn then
						own += 1
						T.expect(s.ownerUserId).toBe(v)
					end
				end
				T.expect(own).toBe(if v >= 5000 then 0 else 1)
			end
		end)

		T.it(
			"slot i runs [start + (i-1)*perRoom, +perRoom) and votes close after the final window",
			function()
				local sch = Schedule.build(voters, rooms, 50, 12, Rng.seeded(2), { finalWindow = 10 })
				for _, slots in sch do
					for i, s in slots do
						T.expect(s.startsAt).toBe(50 + (i - 1) * 12)
						T.expect(s.endsAt).toBe(s.startsAt + 12)
						T.expect(s.voteClosesAt).toBe(50 + 8 * 12 + 10)
					end
				end
				T.expect(Schedule.endsAt(8, 50, 12, 10)).toBe(156)
			end
		)

		T.it(
			"tokens are alphanumeric, <= 32 chars, accepted by Guard.token and unique in the round",
			function()
				local sch = Schedule.build(voters, rooms, 0, 12, Rng.seeded(3), { tokenLength = 99 })
				local all = {}
				for _, slots in sch do
					for _, s in slots do
						assert(#s.token <= 32 and #s.token >= 8, "length")
						assert(string.match(s.token, "^[A-Za-z0-9]+$"), "alphabet")
						assert((Guard.validate(Guard.token, s.token)), "Guard.token")
						assert(not all[s.token], "duplicate token")
						all[s.token] = true
					end
				end
			end
		)

		T.it("tokens are unlinkable: different per voter, and independent of who owns the room", function()
			local sch = Schedule.build(voters, rooms, 0, 12, Rng.seeded(4))
			-- same room, different voters => different tokens
			local byRoom: { [number]: { [string]: boolean } } = {}
			for _, slots in sch do
				for _, s in slots do
					byRoom[s.ownerUserId] = byRoom[s.ownerUserId] or {}
					assert(not byRoom[s.ownerUserId][s.token], "token reused across voters")
					byRoom[s.ownerUserId][s.token] = true
					assert(not string.find(s.token, tostring(s.ownerUserId), 1, true), "owner id leaked")
				end
			end
			-- Same RNG streams with different owner ids produce the exact same tokens in the
			-- same order: tokens carry no information about the author.
			local otherRooms = ids(8, 777000)
			local function tokens(r: { number }): { string }
				local orderRng, tokenRng = Rng.seeded(9), Rng.seeded(10)
				local out = {}
				local s = Schedule.build({ 1, 2, 3 }, r, 0, 12, orderRng, { tokenRng = tokenRng })
				for _, v in { 1, 2, 3 } do
					for _, slot in s[v] do
						table.insert(out, slot.token)
					end
				end
				return out
			end
			local a, b = tokens(rooms), tokens(otherRooms)
			for i = 1, #a do
				T.expect(a[i]).toBe(b[i])
			end
		end)

		T.it("orders are randomized per voter with no position bias", function()
			local firstCount: { [number]: number } = {}
			local identical = 0
			local trials = 400
			for seed = 1, trials do
				local sch = Schedule.build({ 1, 2 }, rooms, 0, 12, Rng.seeded(seed * 7919))
				local o1, o2 = sch[1], sch[2]
				local same = true
				for i = 1, #o1 do
					if o1[i].ownerUserId ~= o2[i].ownerUserId then
						same = false
					end
				end
				if same then
					identical += 1
				end
				local f = o1[1].ownerUserId
				firstCount[f] = (firstCount[f] or 0) + 1
			end
			assert(identical <= 2, "voter orders should differ")
			local expected = trials / #rooms
			for _, r in rooms do
				local c = firstCount[r] or 0
				assert(
					math.abs(c - expected) < expected * 0.5,
					`room {r} first {c} times, expected ~{expected}`
				)
			end
		end)

		T.it("index resolves tokens per voter only", function()
			local sch = Schedule.build(voters, rooms, 0, 12, Rng.seeded(5))
			local idx = Schedule.index(sch)
			local tok = sch[1001][3].token
			T.expect(idx[1001][tok].ownerUserId).toBe(sch[1001][3].ownerUserId)
			T.expect(idx[1002][tok]).toBe(nil)
		end)

		T.it("ignores duplicate voters and handles an empty tour", function()
			local sch = Schedule.build({ 1, 1 }, {}, 0, 12, Rng.seeded(6))
			T.expect(#sch[1]).toBe(0)
		end)
	end)
end
