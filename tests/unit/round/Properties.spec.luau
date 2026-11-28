--!strict
--[[
	Property tests for the round loop: random worlds (variants, joins, leaves,
	friend links, freeplay switches, host changes) checked against invariants.
]]
local FakeWorld = require("../../integration/round/FakeWorld")
local Machine = require("../../../src/shared/Round/Machine")
local Schedule = require("../../../src/shared/Round/Schedule")
local Variants = require("../../../src/shared/Round/Variants")
local Rng = require("../../../src/shared/Round/Rng")
local Guard = require("../../../src/shared/Guard")
local Config = require("../../../src/shared/Config")

-- One chaotic world per seed; returns the world after `rounds` rounds.
local function chaos(seed: number, rounds: number): any
	local rng = Rng.seeded(seed * 7 + 3)
	local variant = Variants.ALL[rng(1, #Variants.ALL)]
	local w = FakeWorld.new({ seed = seed, variant = if rng(1, 4) == 1 then false :: any else variant })
	local nextId = 1
	for _ = 1, rng(1, 9) do
		FakeWorld.join(w, nextId, rng(0, 10) / 10)
		nextId += 1
	end
	local function step(x: any)
		local r = rng(1, 400)
		if r == 1 then
			FakeWorld.join(x, nextId, rng(0, 10) / 10)
			nextId += 1
		elseif r == 2 then
			local ids = {}
			for id in x.players do
				table.insert(ids, id)
			end
			table.sort(ids)
			if #ids > 0 then
				FakeWorld.leave(x, ids[rng(1, #ids)])
			end
		elseif r == 3 and nextId > 2 then
			x.controller:linkFriends(rng(1, nextId - 1), rng(1, nextId - 1), x.now)
		elseif r == 4 then
			local p = x.players[rng(1, math.max(1, nextId - 1))]
			if p then
				x.controller:setMode(p, if rng(1, 2) == 1 then "Freeplay" else "Competitive", x.now)
			end
		elseif r == 5 then
			x.controller:setHost({ variant = Variants.ALL[rng(1, #Variants.ALL)] })
		end
	end
	-- bounded: an empty world idles, so cap the clock instead of insisting on N rounds
	local stop = w.now + rounds * 700
	while w.now < stop and #w.results < rounds do
		step(w)
		w.controller:tick(w.now)
		w.now += 0.5
		-- keep at least one player so rounds keep happening
		if next(w.players) == nil then
			FakeWorld.join(w, nextId)
			nextId += 1
		end
	end
	return w
end

return function(T: any)
	T.describe("Round properties", function()
		T.it("the phase sequence is always legal (random worlds, every variant)", function()
			local rounds = 0
			local variants: { [string]: boolean } = {}
			for seed = 1, 25 do
				local w = chaos(seed, 3)
				rounds += #w.results
				for _, r in w.results do
					variants[r.variant] = true
				end
				local last: { [string]: string } = {}
				local prevRound = ""
				for _, p in w.phases do
					local from = last[p.roundId]
					if from == nil and prevRound ~= "" and prevRound ~= p.roundId then
						from = last[prevRound]
					end
					if from ~= nil then
						assert(Machine.isLegal(from, p.phase), `seed {seed}: {from} -> {p.phase}`)
					end
					last[p.roundId] = p.phase
					prevRound = p.roundId
				end
				for _, l in w.logs do
					assert(l.event ~= "round_hook_error", `seed {seed}: {l.fields.error}`)
				end
			end
			assert(rounds >= 40, "random worlds played rounds: " .. rounds)
			local nv = 0
			for _ in variants do
				nv += 1
			end
			assert(nv >= 4, "several variants exercised: " .. nv)
		end)

		T.it("Machine.next never produces an illegal transition for random inputs", function()
			local cfg = Config.get("round")
			local rng = Rng.seeded(99)
			local s = Machine.initial(cfg, 0)
			local t = 0
			for _ = 1, 5000 do
				t += rng(0, 300)
				local ctx: any = {
					now = t,
					builderCount = rng(0, 6),
					roomCount = rng(0, 6),
					canStart = rng(1, 5) ~= 1,
					force = rng(1, 3) == 1,
					abort = rng(1, 40) == 1,
					variant = Variants.ALL[rng(1, #Variants.ALL)],
					overrides = if rng(1, 2) == 1 then { Build = rng(-10, 400) } else nil,
				}
				local n = Machine.next(s, ctx, cfg)
				if n ~= s then
					assert(Machine.isLegal(s.phase, n.phase), `{s.phase} -> {n.phase}`)
					assert(n.endsAt >= n.startedAt, "time runs forward")
					assert(Variants.isVariant(n.variant), "variant valid")
				end
				s = n
			end
		end)

		T.it("tokens are never linkable: unique, well-formed, independent of authors and order", function()
			local rng = Rng.seeded(5)
			for trial = 1, 60 do
				local nRooms, nVoters = rng(1, 12), rng(1, 16)
				local roomsA, roomsB, voters = {}, {}, {}
				for i = 1, nRooms do
					roomsA[i] = i
					roomsB[i] = 1000 + i * 37
				end
				for i = 1, nVoters do
					voters[i] = i
				end
				local function tokens(rooms: { number }): ({ string }, any)
					local sch = Schedule.build(voters, rooms, 0, 12, Rng.seeded(trial), {
						tokenRng = Rng.seeded(trial * 13),
					})
					local list = {}
					for _, v in voters do
						for _, s in sch[v] do
							table.insert(list, s.token)
						end
					end
					table.sort(list)
					return list, sch
				end
				local a, schA = tokens(roomsA)
				local b = tokens(roomsB)
				-- the token stream does not depend on who owns which room
				T.expect(table.concat(a, ",")).toBe(table.concat(b, ","))
				local seen: { [string]: boolean } = {}
				for _, tok in a do
					assert(not seen[tok], "token repeated")
					seen[tok] = true
					assert((Guard.token(tok, "t")), "bad token format")
				end
				-- same room, different voters: different tokens; a voter's own tokens differ too
				local byOwner: { [number]: { [string]: boolean } } = {}
				for _, v in voters do
					for _, s in schA[v] do
						byOwner[s.ownerUserId] = byOwner[s.ownerUserId] or {}
						assert(not byOwner[s.ownerUserId][s.token], "shared token for a room")
						byOwner[s.ownerUserId][s.token] = true
					end
				end
			end
			-- across rounds of a real controller, no token is ever reused
			local w = FakeWorld.new({ seed = 41, variant = "duo" })
			for id = 1, 8 do
				FakeWorld.join(w, id)
			end
			FakeWorld.runRounds(w, 3, 0.5)
			local all: { [string]: boolean } = {}
			for _, box in w.sent do
				for _, m in box do
					if m.remote == "TourSchedule" then
						for _, s in m.payload do
							assert(not all[s.token], "token reused across rounds/voters")
							all[s.token] = true
							assert(s.ownerUserId == nil, "author id leaked")
						end
					end
				end
			end
		end)

		T.it("nobody can vote for their own or their pair's room (random duo worlds)", function()
			for seed = 1, 15 do
				local w = FakeWorld.new({ seed = 300 + seed, variant = "duo" })
				local rng = Rng.seeded(seed)
				local n = rng(4, 11)
				for id = 1, n do
					FakeWorld.join(w, id)
				end
				for _ = 1, rng(0, 4) do
					w.controller:linkFriends(rng(1, n), rng(1, n), w.now)
				end
				local c = w.controller
				local checked = 0
				FakeWorld.runRounds(w, 1, 0.5, function(x: any)
					if c.state.phase == "Tour" and checked == 0 then
						for voter, idx in c.tokenIndex do
							local mine = c.pairLead[voter] or voter
							for tok in idx do
								local r = c:resolveToken(voter, tok) :: any
								checked += 1
								if r.ownerUserId == voter or r.ownerUserId == mine then
									T.expect(r.isOwn).toBe(true)
								else
									T.expect(r.isOwn).toBe(false)
								end
							end
						end
					end
					local _ = x
				end)
				assert(checked > 0, "tour checked")
				for _, v in w.votes do
					local mine = nil
					for _, e in w.results[1].entries do
						if table.find(e.members, v.voter) then
							mine = e.ownerUserId
						end
					end
					assert(v.owner ~= v.voter and v.owner ~= mine, "own/pair vote recorded")
				end
			end
		end)
	end)
end
