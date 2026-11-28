--!strict
--[[
	Integration: 8 fake players play 5 consecutive rounds through the real pure
	round loop (Controller + Machine + Roster + Schedule + ThemePicker) with fake
	Room / Scoring / Economy / Telemetry / Net hooks. Includes a mid-build leave
	that keeps its room (>= 40%), one that drops it (< 40%), a late join during
	Build (spectates, builds next round) and a late join during the Tour.
]]
local FakeWorld = require("./FakeWorld")
local Config = require("../../../src/shared/Config")

local EXPECTED = { "Intermission", "Briefing", "Build", "Lockout", "Tour", "Results" }

return function(T: any)
	T.describe("Round integration: 5 rounds x 8 players", function()
		local cfg = Config.get("round")
		local world = FakeWorld.new({ seed = 2026 })
		for id = 1, 8 do
			-- player 5 builds very little (completeness 0.1); everyone else 0.8
			FakeWorld.join(world, id, if id == 5 then 0.1 else nil)
		end
		local c = world.controller

		local events: { string } = {}
		local roundOfJoin9: string? = nil
		local tourCtx: { [string]: any } = {}
		local function script(w: any)
			local s = c.state
			local inBuild = s.phase == "Build"
			local t = w.now - s.startedAt
			if s.roundNumber == 2 and inBuild and t >= 60 and w.players[3] then
				FakeWorld.leave(w, 3) -- completeness 0.8: room kept
				table.insert(events, "leave3")
			end
			if s.roundNumber == 2 and inBuild and t >= 90 and not w.players[9] then
				FakeWorld.join(w, 9)
				table.insert(events, "join9:" .. tostring(c:stateFor(9).role))
				roundOfJoin9 = s.roundId
			end
			if s.roundNumber == 3 and inBuild and t >= 30 and w.players[5] then
				FakeWorld.leave(w, 5) -- completeness 0.1: room dropped
				table.insert(events, "leave5")
			end
			if s.roundNumber == 3 and s.phase == "Tour" and t >= 20 and not w.players[10] then
				FakeWorld.join(w, 10)
				table.insert(events, "join10")
			end
			if s.phase == "Tour" and tourCtx[s.roundId] == nil then
				tourCtx[s.roundId] = c:getContext()
			end
		end

		FakeWorld.runRounds(world, 5, 0.5, script)

		T.it("completes 5 competitive rounds without hook errors", function()
			T.expect(#world.results).toBe(5)
			for _, r in world.results do
				T.expect(r.mode).toBe("Competitive")
				assert(#r.entries >= 3, "entries")
				for _, e in r.entries do
					assert(e.voteCount > 0, "every room got votes")
				end
			end
			for _, l in world.logs do
				assert(l.event ~= "round_hook_error", "hook error: " .. tostring(l.fields.error))
			end
			T.expect(#world.warnings).toBe(0)
			T.expect(world.calls.computeResults).toBe(5)
			T.expect(world.calls.grantRewards).toBe(5)
			T.expect(world.calls.beginRound).toBe(5)
			T.expect(world.calls.lockAll).toBe(5)
		end)

		T.it("each round runs the phases in order with configured durations", function()
			local byRound: { [string]: { any } } = {}
			local order: { string } = {}
			for _, p in world.phases do
				if byRound[p.roundId] == nil then
					byRound[p.roundId] = {}
					table.insert(order, p.roundId)
				end
				table.insert(byRound[p.roundId], p)
			end
			-- round 1's Intermission was the initial state (no PhaseChanged), others include it
			for i = 1, 5 do
				local seq = byRound[order[i]]
				local names = {}
				for _, p in seq do
					table.insert(names, p.phase)
				end
				local expected = if i == 1 then { table.unpack(EXPECTED, 2) } else EXPECTED
				T.expect(table.concat(names, ",")).toBe(table.concat(expected, ","))
				for _, p in seq do
					local d = p.endsAt - p.startedAt
					if p.phase == "Tour" then
						local rooms = #tourCtx[p.roundId].roomOwners
						T.expect(d).toBe(rooms * cfg.phases.TourPerRoom + cfg.phases.FinalVoteWindow)
					elseif p.phase == "Build" then
						T.expect(d).toBe(cfg.phases.Build)
					end
				end
			end
		end)

		T.it("mid-build leave at >= 40% keeps the room in the tour and results", function()
			T.expect(table.concat(events, ",")).toBe("leave3,join9:spectator,leave5,join10")
			local r2 = world.results[2]
			local found = false
			for _, e in r2.entries do
				if e.ownerUserId == 3 then
					found = true
				end
			end
			assert(found, "player 3's kept room must be scored")
			assert(table.find(tourCtx[r2.roundId].roomOwners, 3), "kept room toured")
		end)

		T.it("mid-build leave below 40% drops the room", function()
			local r3 = world.results[3]
			for _, e in r3.entries do
				assert(e.ownerUserId ~= 5, "dropped room must not be scored")
			end
			assert(table.find(world.dropped, 5), "Room:dropRoom called")
			T.expect(table.find(tourCtx[r3.roundId].roomOwners, 5)).toBe(nil)
		end)

		T.it("late joiner spectates (and votes) this round, builds the next", function()
			local r2 = world.results[2]
			T.expect(roundOfJoin9).toBe(r2.roundId)
			for _, e in r2.entries do
				assert(e.ownerUserId ~= 9, "late joiner must not have a room")
			end
			local spectated = false
			for _, v in world.votes do
				if v.voter == 9 and v.roundId == r2.roundId then
					spectated = true
				end
			end
			assert(spectated, "spectator got a schedule and voted")
			local built = false
			for _, e in world.results[3].entries do
				if e.ownerUserId == 9 then
					built = true
				end
			end
			assert(built, "late joiner builds next round")
			-- joined mid-Tour: a spectator schedule that round (wave 2), builds in round 4
			assert(FakeWorld.lastSent(world, 10, "TourSchedule") ~= nil, "mid-Tour joiner got a schedule")
			local in4 = false
			for _, e in world.results[4].entries do
				if e.ownerUserId == 10 then
					in4 = true
				end
			end
			assert(in4, "player 10 builds in round 4")
		end)

		T.it("blind tour: own room flagged, tokens unique per round and never reused", function()
			local seen: { [string]: boolean } = {}
			for id, box in world.sent do
				for _, m in box do
					if m.remote == "TourSchedule" then
						local own = 0
						for _, s in m.payload do
							assert(not seen[s.token], "token reused")
							seen[s.token] = true
							if s.isOwn then
								own += 1
							end
							assert(s.room ~= nil, "slot has a snapshot")
							assert(s.ownerUserId == nil, "author id must not be sent")
						end
						assert(own <= 1, "at most one own room for " .. id)
					end
				end
			end
			for _, v in world.votes do
				assert(v.voter ~= v.owner, "self vote")
				assert(v.dwell >= 3, "dwell")
			end
		end)

		T.it("results sent to clients hide flagged voters and other players' rewards", function()
			for id, box in world.sent do
				for _, m in box do
					if m.remote == "Results" then
						T.expect(#m.payload.flaggedVoters).toBe(0)
						for _, r in m.payload.voterRewards do
							T.expect(r.userId).toBe(id)
						end
					end
				end
			end
			T.expect(world.results[1].flaggedVoters[1]).toBe(-999) -- server copy intact
		end)

		T.it("results carry winner then runner-up highlight snapshots with drawings", function()
			local checked = 0
			for _, box in world.sent do
				for _, m in box do
					if m.remote == "Results" then
						local entries = table.clone(m.payload.entries)
						table.sort(entries, function(a: any, b: any): boolean
							return a.rank < b.rank
						end)
						T.expect(#m.payload.highlights).toBe(2)
						T.expect(m.payload.highlights[1].encoded).toBe("results:" .. entries[1].ownerUserId)
						T.expect(m.payload.highlights[2].encoded).toBe("results:" .. entries[2].ownerUserId)
						checked += 1
					end
				end
			end
			assert(checked > 0, "no Results payloads")
		end)

		T.it("every PhaseChanged a player receives carries their role", function()
			for id, box in world.sent do
				for _, m in box do
					if m.remote == "PhaseChanged" then
						local r = m.payload.role
						assert(r == "builder" or r == "spectator" or r == "freeplay", `bad role {r} for {id}`)
					end
				end
			end
			-- player 9 joined round 2 mid-build: spectator then, builder in round 3's Briefing
			local roles: { [string]: string } = {}
			for _, m in world.sent[9] do
				if m.remote == "PhaseChanged" then
					roles[m.payload.roundId .. ":" .. m.payload.phase] = m.payload.role
				end
			end
			T.expect(roles[world.results[2].roundId .. ":Tour"]).toBe("spectator")
			T.expect(roles[world.results[3].roundId .. ":Briefing"]).toBe("builder")
		end)

		T.it("themes are not repeated in consecutive rounds and every transition is logged", function()
			for i = 2, 5 do
				assert(world.results[i].themeId ~= world.results[i - 1].themeId, "theme repeated")
			end
			local transitions = 0
			for _, l in world.logs do
				if l.event == "round_phase" then
					transitions += 1
				end
			end
			T.expect(transitions).toBe(#world.phases)
		end)
	end)
end
