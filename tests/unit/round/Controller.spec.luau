--!strict
local FakeWorld = require("../../integration/round/FakeWorld")
local Controller = require("../../../src/shared/Round/Controller")

return function(T: any)
	T.describe("Round.Controller", function()
		T.it("2 players => Practice round: entries but no scoring or rewards", function()
			local w = FakeWorld.new({ seed = 3 })
			FakeWorld.join(w, 1)
			FakeWorld.join(w, 2)
			local sawPractice = false
			FakeWorld.runRounds(w, 1, 0.5, function(x: any)
				if x.controller.state.phase == "Practice" then
					sawPractice = true
				end
			end)
			assert(sawPractice, "build phase should be named Practice")
			T.expect(w.results[1].mode).toBe("Practice")
			T.expect(#w.results[1].entries).toBe(2) -- wave 2: practice rooms are listed
			T.expect(#w.results[1].voterRewards).toBe(0)
			T.expect(w.calls.computeResults).toBe(nil)
			T.expect(w.calls.grantRewards).toBe(nil)
			T.expect(w.calls.beginRound).toBe(nil)
			local res = FakeWorld.lastSent(w, 1, "Results")
			assert(res ~= nil, "results sent")
			T.expect(#res.highlights).toBe(2)
		end)

		T.it("an empty server idles in Intermission", function()
			local w = FakeWorld.new()
			FakeWorld.run(w, 200, 1)
			T.expect(w.controller.state.phase).toBe("Intermission")
			T.expect(w.controller.state.roundNumber).toBe(1)
		end)

		T.it("keeps looping when every service hook throws", function()
			local warnings = {}
			local boom = function()
				error("service missing")
			end
			local hooks: any = {
				warn = function(m: string)
					table.insert(warnings, m)
				end,
			}
			for _, name in
				{
					"createRooms",
					"lockAll",
					"clearAll",
					"hasRoom",
					"dropRoom",
					"completeness",
					"snapshot",
					"createFreeplayRoom",
					"beginRound",
					"computeResults",
					"grantRewards",
					"log",
					"send",
				}
			do
				hooks[name] = boom
			end
			local w = FakeWorld.new({ hooks = hooks })
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			FakeWorld.runRounds(w, 2, 1)
			T.expect(#w.results).toBe(2)
			T.expect(w.results[1].mode).toBe("Competitive")
			-- scoring failed => every toured room still listed (here: none, hasRoom throws => kept), no rewards
			T.expect(#w.results[1].voterRewards).toBe(0)
			assert(#warnings > 0, "failures are reported")
		end)

		T.it("works with no hooks at all", function()
			local w = FakeWorld.new({ hooks = {} })
			for id = 1, 3 do
				FakeWorld.join(w, id)
			end
			FakeWorld.runRounds(w, 1, 1)
			T.expect(#w.results).toBe(1)
		end)

		T.it("freeplay: own phase, no timer, kept across rounds, builders can't switch mid-round", function()
			local w = FakeWorld.new({ seed = 5 })
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			local c = w.controller
			T.expect(c:setMode(w.players[4], "Freeplay", w.now).ok).toBe(true)
			T.expect(c:getPhase(4)).toBe("Freeplay")
			T.expect(c:getPhaseInfo(4).endsAt).toBe(0)
			T.expect(c:getPhaseInfo(4).role).toBe("freeplay")
			T.expect(c:getPhaseInfo(1).role).toBe("builder")
			T.expect(c:getPhaseInfo().role).toBe(nil)
			T.expect(w.calls.createFreeplayRoom).toBe(1)
			T.expect(c:voteTheme(w.players[4], 1)).toBe(false)
			FakeWorld.run(w, 40, 0.5) -- into Build
			T.expect(c.state.phase).toBe("Build")
			T.expect(c:getPhase(4)).toBe("Freeplay")
			local r = c:setMode(w.players[1], "Freeplay", w.now)
			T.expect(r.ok).toBe(false)
			T.expect(r.reason).toBe("in_round")
			T.expect(table.find(c:getContext().roomOwners, 4)).toBe(nil)
			T.expect(#c:getContext().roomOwners).toBe(3)
			FakeWorld.runRounds(w, 1, 0.5)
			assert(w.rooms[4] ~= nil, "freeplay room survives Room:clearAll")
			T.expect(c:getPhase(4)).toBe("Freeplay")
			-- freeplayer never got round broadcasts after switching
			local box = w.sent[4]
			local last = box[#box]
			T.expect(last.remote).toBe("PhaseChanged")
			T.expect(last.payload.mode).toBe("Freeplay")
			T.expect(last.payload.role).toBe("freeplay")
			-- back to competitive
			T.expect(c:setMode(w.players[4], "Competitive", w.now).ok).toBe(true)
			T.expect(c:getPhase(4)).toBe("Intermission")
			T.expect(c:setMode(w.players[4], "Bogus", w.now).ok).toBe(false)
		end)

		T.it("leaving Freeplay mid-round makes you a spectator", function()
			local w = FakeWorld.new()
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			local c = w.controller
			c:setMode(w.players[4], "Freeplay", w.now)
			FakeWorld.run(w, 40, 0.5)
			c:setMode(w.players[4], "Competitive", w.now)
			T.expect(c:stateFor(4).role).toBe("spectator")
			T.expect(c:stateFor(4).phase.role).toBe("spectator")
			assert(c:stateFor(4).briefing ~= nil, "gets the briefing to catch up")
		end)

		T.it("resolveToken and stateFor during the tour", function()
			local w = FakeWorld.new({ seed = 8 })
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			local c = w.controller
			FakeWorld.run(w, 20 + 8 + 240 + 3 + 2, 0.5)
			T.expect(c.state.phase).toBe("Tour")
			local st = c:stateFor(2)
			T.expect(#st.tour).toBe(4)
			local slot = st.tour[1]
			local r = c:resolveToken(2, slot.token)
			assert(r ~= nil, "own token resolves")
			T.expect(r.startsAt).toBe(slot.startsAt)
			T.expect(r.isOwn).toBe(slot.isOwn)
			T.expect(c:resolveToken(3, slot.token)).toBe(nil) -- another voter can't use it
			T.expect(c:resolveToken(2, "nope")).toBe(nil)
			T.expect(string.sub(slot.room.encoded, 1, 8) ~= "results:").toBe(true) -- tour: no drawings
			FakeWorld.run(w, 4 * 12 + 10, 0.5)
			T.expect(c.state.phase).toBe("Results")
			local res = c:stateFor(2).tour
			T.expect(#res).toBe(4)
			T.expect(string.sub(res[1].room.encoded, 1, 8)).toBe("results:")
			T.expect(res[1].token).toBe(slot.token)
			FakeWorld.runRounds(w, 1, 0.5)
			T.expect(c:resolveToken(2, slot.token)).toBe(nil) -- cleared next round
		end)

		T.it("publicResult strips flagged voters and others' rewards", function()
			local res: any = {
				roundId = "r",
				themeId = "t",
				templateId = "x",
				mode = "Competitive",
				entries = {},
				voterRewards = { { userId = 1, coins = 5 }, { userId = 2, coins = 9 } },
				flaggedVoters = { 2 },
			}
			local pub = Controller.publicResult(res, 1)
			T.expect(#pub.flaggedVoters).toBe(0)
			T.expect(#pub.voterRewards).toBe(1)
			T.expect(pub.voterRewards[1].coins).toBe(5)
			T.expect(#res.flaggedVoters).toBe(1)
			T.expect(#pub.highlights).toBe(0)
		end)

		T.it("highlights fall back to Room:snapshot when resultsSnapshot is absent", function()
			local w = FakeWorld.new({ seed = 4 })
			w.controller.hooks.resultsSnapshot = nil
			for id = 1, 3 do
				FakeWorld.join(w, id)
			end
			FakeWorld.runRounds(w, 1, 0.5)
			local res = FakeWorld.lastSent(w, 1, "Results")
			T.expect(#res.highlights).toBe(2)
			T.expect(string.sub(res.highlights[1].encoded, 1, 8) ~= "results:").toBe(true)
		end)

		T.it("a joiner gets the current phase and theme choices; a vote counts (last wins)", function()
			local w = FakeWorld.new({ seed = 11 })
			for id = 1, 3 do
				FakeWorld.join(w, id)
			end
			local c = w.controller
			T.expect(FakeWorld.lastSent(w, 1, "PhaseChanged").phase).toBe("Intermission")
			local choices = FakeWorld.lastSent(w, 1, "ThemeChoices")
			T.expect(#choices).toBe(3)
			for id = 1, 3 do
				c:voteTheme(w.players[id], 1)
				c:voteTheme(w.players[id], 2)
			end
			FakeWorld.run(w, 21, 0.5)
			T.expect(c.state.phase).toBe("Briefing")
			T.expect(c.theme.id).toBe(choices[2].themeId)
			T.expect(FakeWorld.lastSent(w, 2, "Briefing").theme.id).toBe(choices[2].themeId)
			T.expect(c:voteTheme(w.players[1], 1)).toBe(false) -- outside Intermission
		end)
	end)
end
