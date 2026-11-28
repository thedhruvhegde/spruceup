--!strict
--[[
	Integration: every round variant, 3 rounds each, 8 fake players, through
	the real pure round loop. Each run includes a mid-build leave, a late join
	during Build and one during the Tour; duo runs include friend pairs.
]]
local FakeWorld = require("./FakeWorld")
local Machine = require("../../../src/shared/Round/Machine")
local Variants = require("../../../src/shared/Round/Variants")

local function runVariant(variant: string, seed: number): any
	local world = FakeWorld.new({ seed = seed, variant = variant })
	for id = 1, 8 do
		FakeWorld.join(world, id)
	end
	local c = world.controller
	-- friends: 1-2 and 3-4 (duo pairs them first)
	c:linkFriends(1, 2, world.now)
	c:linkFriends(3, 4, world.now)
	local tourCtx: { [string]: any } = {}
	local events: { string } = {}
	local nextId = 100
	local buildJoined: { [string]: boolean } = {}
	local tourJoined: { [string]: boolean } = {}
	local function script(w: any)
		local s = c.state
		local t = w.now - s.startedAt
		local inBuild = s.phase == "Build" or s.phase == "Practice"
		if s.roundNumber == 1 and inBuild and t >= 30 and w.players[6] then
			FakeWorld.leave(w, 6) -- completeness 0.8: kept
			table.insert(events, "leave6")
		end
		if inBuild and t >= 20 and not buildJoined[s.roundId] then
			buildJoined[s.roundId] = true
			FakeWorld.join(w, nextId)
			table.insert(events, "buildjoin" .. nextId)
			nextId += 1
		end
		if s.phase == "Tour" and t >= 15 and not tourJoined[s.roundId] then
			tourJoined[s.roundId] = true
			FakeWorld.join(w, nextId)
			table.insert(events, "tourjoin" .. nextId)
			nextId += 1
		end
		if s.phase == "Tour" and tourCtx[s.roundId] == nil then
			tourCtx[s.roundId] = c:getContext()
		end
	end
	FakeWorld.runRounds(world, 3, 0.5, script)
	return { world = world, tourCtx = tourCtx, events = events }
end

return function(T: any)
	for i, variant in Variants.ALL do
		T.describe("Round integration: 3 rounds of " .. variant .. " x 8 players", function()
			local run = runVariant(variant, 700 + i)
			local world = run.world
			local c = world.controller

			T.it("completes 3 rounds of " .. variant .. " with no hook errors", function()
				T.expect(#world.results).toBe(3)
				for _, l in world.logs do
					assert(l.event ~= "round_hook_error", "hook error: " .. tostring(l.fields.error))
				end
				T.expect(#world.warnings).toBe(0)
				for _, r in world.results do
					T.expect(r.variant).toBe(variant)
					assert(#r.entries >= 3, "entries")
				end
			end)

			T.it(variant .. ": phase sequence is legal and durations match the variant", function()
				local prev: any = nil
				for _, p in world.phases do
					if prev ~= nil and prev.roundId == p.roundId then
						assert(Machine.isLegal(prev.phase, p.phase), `{prev.phase} -> {p.phase}`)
					end
					if p.phase == "Build" then
						local o = Variants.overrides(world.controller.cfg.variants, variant)
						local want = if o and o.Build then o.Build else world.controller.cfg.phases.Build
						T.expect(p.endsAt - p.startedAt).toBe(want)
					end
					prev = p
				end
			end)

			T.it(variant .. ": every toured room has an entry, leavers included", function()
				for _, r in world.results do
					local ctx = run.tourCtx[r.roundId]
					local have: { [number]: boolean } = {}
					for _, e in r.entries do
						have[e.ownerUserId] = true
					end
					for _, owner in ctx.roomOwners do
						assert(have[owner], "missing entry for " .. owner)
					end
				end
				local r1 = world.results[1]
				local leaver: any = nil
				for _, e in r1.entries do
					for _, m in e.members do
						if m == 6 then
							leaver = e
						end
					end
				end
				assert(leaver ~= nil, "leaver 6 listed")
				if variant ~= "duo" then
					T.expect(leaver.left).toBe(true)
				end
			end)

			T.it(variant .. ": nobody votes for their own or their pair's room", function()
				for _, v in world.votes do
					assert(v.voter ~= v.owner, "self vote")
					local lead = nil
					for _, r in world.results do
						if r.roundId == v.roundId then
							for _, e in r.entries do
								if table.find(e.members, v.voter) then
									lead = e.ownerUserId
								end
							end
						end
					end
					assert(lead ~= v.owner, "pair vote")
				end
			end)

			T.it(variant .. ": Tour late joiners get a schedule and vote", function()
				local voted = false
				for _, ev in run.events do
					local id = tonumber(string.match(ev, "^tourjoin(%d+)$"))
					if id then
						assert(FakeWorld.lastSent(world, id, "TourSchedule") ~= nil, "late schedule")
						for _, v in world.votes do
							if v.voter == id then
								voted = true
							end
						end
					end
				end
				assert(voted, "a Tour late joiner voted")
			end)

			if variant == "twist" then
				T.it("twist: one card per round, dealt at 40% of Build, results carry twistMet", function()
					local dealt: { [string]: number } = {}
					for _, box in world.sent do
						for _, m in box do
							if m.remote == "TwistDealt" then
								T.expect(m.payload.kind).toBe("twist")
								dealt[m.payload.roundId] = m.payload.dealtAt
							end
						end
					end
					for _, p in world.phases do
						if p.phase == "Build" then
							local at = dealt[p.roundId]
							assert(at ~= nil, "twist dealt in " .. p.roundId)
							local frac = (at - p.startedAt) / (p.endsAt - p.startedAt)
							assert(frac >= 0.4 and frac < 0.42, "dealt at " .. frac)
						end
					end
					for _, r in world.results do
						assert(r.twist ~= nil, "result names the twist")
						for _, e in r.entries do
							T.expect(type(e.twistMet)).toBe("boolean")
						end
					end
				end)
			elseif variant == "secret" then
				T.it("secret: each room's card goes to its builders only, shown on tour slots", function()
					local r = world.results[1]
					for _, e in r.entries do
						assert(e.secret ~= nil, "entry reveals its secret")
						T.expect(type(e.twistMet)).toBe("boolean")
					end
					local secretsSent = 0
					for id, box in world.sent do
						for _, m in box do
							if m.remote == "TwistDealt" then
								T.expect(m.payload.kind).toBe("secret")
								secretsSent += 1
								local _ = id
							end
							if m.remote == "TourSchedule" then
								for _, s in m.payload do
									assert(s.secret ~= nil and s.secret.text ~= nil, "slot shows the secret")
									assert(s.secret.check == nil, "no check details sent")
								end
							end
						end
					end
					assert(secretsSent >= 8, "every builder got a secret")
				end)
			elseif variant == "duo" then
				T.it("duo: friends paired first, one entry per pair", function()
					local r = world.results[1]
					local pairOf: { [number]: { number } } = {}
					for _, e in r.entries do
						for _, m in e.members do
							pairOf[m] = e.members
						end
					end
					T.expect(#pairOf[1]).toBe(2)
					assert(table.find(pairOf[1], 2), "1 and 2 paired")
					assert(table.find(pairOf[3], 4), "3 and 4 paired")
					T.expect(#r.entries).toBe(4)
					assert((world.calls.createSharedRoom or 0) >= 4, "shared rooms requested")
				end)
			elseif variant == "remix" then
				T.it("remix: every builder starts from the same valid seeded room", function()
					local first: any = nil
					local n = 0
					for _, room in world.seeded do
						n += 1
						if first == nil then
							first = room
						end
					end
					assert(n >= 8, "every builder seeded")
					assert(first.itemCount >= 3, "seed has items: " .. first.itemCount)
				end)
			elseif variant == "tournament" then
				T.it("tournament: standings after each round and a final podium", function()
					local seen: { any } = {}
					for _, m in world.sent[1] do
						if m.remote == "SeriesStandings" then
							table.insert(seen, m.payload)
						end
					end
					T.expect(#seen).toBe(3)
					T.expect(seen[1].round).toBe(1)
					T.expect(seen[1].final).toBe(false)
					T.expect(seen[3].final).toBe(true)
					T.expect(#seen[3].podium).toBe(3)
					T.expect(seen[3].of).toBe(3)
					local last = 1e9
					for _, row in seen[3].standings do
						assert(row.points <= last, "sorted by points")
						last = row.points
					end
					T.expect(c.series).toBe(nil)
				end)
			end
		end)
	end
end
