--!strict
local FakeWorld = require("../../integration/round/FakeWorld")

local PLANT_CARD =
	{ { id = "green", text = "Add a plant", check = { type = "category", category = "plants", min = 1 } } }

-- Advance the world until `pred` holds (or fail).
local function until_(w: any, pred: (any) -> boolean, onStep: ((any) -> ())?)
	local guard = 0
	while not pred(w) do
		if onStep then
			onStep(w)
		end
		w.controller:tick(w.now)
		w.now += 0.5
		guard += 1
		assert(guard < 20000, "condition never reached")
	end
end

local function phaseIs(name: string): (any) -> boolean
	return function(w: any): boolean
		return w.controller.state.phase == name
	end
end

local function addItem(w: any, owner: number, itemId: string)
	local st = w.states[owner]
	local uid = st.nextUid
	st.items[uid] = {
		uid = uid,
		itemId = itemId,
		surface = "floor",
		cell = { x = 0, y = 0, z = 0 },
		rotation = 0,
		colors = {},
		materials = {},
		placedAt = 0,
	}
	st.nextUid += 1
	st.itemCount += 1
end

local function entryOf(result: any, owner: number): any
	for _, e in result.entries do
		if e.ownerUserId == owner then
			return e
		end
	end
	return nil
end

return function(T: any)
	T.describe("Round.Controller wave 2", function()
		T.it("a player joining mid-Tour gets a spectator schedule and can vote", function()
			local w = FakeWorld.new({ seed = 21 })
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			until_(w, phaseIs("Tour"))
			w.now += 5
			w.controller:tick(w.now)
			FakeWorld.join(w, 50)
			local slots = FakeWorld.lastSent(w, 50, "TourSchedule")
			assert(slots ~= nil, "schedule sent")
			T.expect(#slots).toBe(4)
			for _, s in slots do
				T.expect(s.isOwn).toBe(false)
				local r = w.controller:resolveToken(50, s.token) :: any
				assert(r ~= nil, "late token resolves")
				T.expect(r.isSpectator).toBe(true)
				assert(r.endsAt <= (w.controller.tourEndsAt :: number), "fits in the tour")
			end
			T.expect(w.controller:stateFor(50).role).toBe("spectator")
			-- leaving and rejoining keeps the same tokens
			FakeWorld.leave(w, 50)
			FakeWorld.join(w, 50)
			T.expect(FakeWorld.lastSent(w, 50, "TourSchedule")[1].token).toBe(slots[1].token)
			FakeWorld.runRounds(w, 1, 0.5)
			local voted = false
			for _, v in w.votes do
				if v.voter == 50 then
					voted = true
				end
			end
			assert(voted, "late spectator voted")
		end)

		T.it("Practice rounds list every room (scoreRoom) without rewards or Scoring", function()
			local w = FakeWorld.new({ seed = 22 })
			FakeWorld.join(w, 1)
			FakeWorld.join(w, 2)
			FakeWorld.runRounds(w, 1, 0.5)
			local r = w.results[1]
			T.expect(r.mode).toBe("Practice")
			T.expect(#r.entries).toBe(2)
			T.expect(#r.voterRewards).toBe(0)
			T.expect(w.calls.computeResults).toBe(nil)
			T.expect(w.calls.grantRewards).toBe(nil)
			T.expect(w.calls.scoreRoom).toBe(2)
			T.expect(r.entries[1].rank).toBe(1)
			assert(r.entries[1].finalScore >= r.entries[2].finalScore, "ranked")
			T.expect(r.entries[1].roomName).toBe("room " .. r.entries[1].ownerUserId)
		end)

		T.it("Practice uses hooks.practiceResults when Scoring provides it, rewards stripped", function()
			local w = FakeWorld.new({ seed = 23 })
			w.controller.hooks.practiceResults = function(ctx: any): any
				local entries = {}
				for i, o in ctx.roomOwners do
					table.insert(entries, { ownerUserId = o, rank = i, finalScore = 10, roomName = "p" })
				end
				return {
					roundId = ctx.roundId,
					themeId = "",
					templateId = "",
					mode = "Practice",
					entries = entries,
					voterRewards = { { userId = 1, coins = 99 } },
					flaggedVoters = {},
				}
			end
			FakeWorld.join(w, 1)
			FakeWorld.join(w, 2)
			FakeWorld.runRounds(w, 1, 0.5)
			T.expect(#w.results[1].entries).toBe(2)
			T.expect(w.results[1].entries[1].roomName).toBe("p")
			T.expect(#w.results[1].voterRewards).toBe(0)
		end)

		T.it("a leaver's kept room appears in Results even when the scorer omits it", function()
			local w = FakeWorld.new({ seed = 24 })
			local inner = w.controller.hooks.computeResults
			w.controller.hooks.computeResults = function(ctx: any): any
				local res = inner(ctx)
				local kept = {}
				for _, e in res.entries do
					if e.ownerUserId ~= 2 then
						table.insert(kept, e)
					end
				end
				res.entries = kept
				return res
			end
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			until_(w, phaseIs("Tour"))
			FakeWorld.leave(w, 2) -- after Lockout: room is kept
			FakeWorld.runRounds(w, 1, 0.5)
			local e = entryOf(w.results[1], 2)
			assert(e ~= nil, "leaver listed")
			T.expect(e.left).toBe(true)
			T.expect(e.rank).toBe(4)
			T.expect(entryOf(w.results[1], 1).left).toBe(false)
		end)

		T.it(
			"twist: a card is dealt mid-build, evaluated at Lockout, late builders get it on join",
			function()
				local w = FakeWorld.new({ seed = 25, variant = "twist", twists = PLANT_CARD })
				for id = 1, 3 do
					FakeWorld.join(w, id)
				end
				until_(w, phaseIs("Build"))
				T.expect(w.controller:twistFor(1)).toBe(nil)
				until_(w, function(x: any): boolean
					return x.controller.twistDealt
				end)
				local tw = FakeWorld.lastSent(w, 1, "TwistDealt")
				T.expect(tw.card.id).toBe("green")
				T.expect(tw.card.check).toBe(nil)
				FakeWorld.join(w, 60)
				T.expect(FakeWorld.lastSent(w, 60, "TwistDealt").card.id).toBe("green")
				addItem(w, 1, "bonsai_fantasy")
				until_(w, phaseIs("Tour"))
				T.expect(w.controller:getContext().twistResults[1]).toBe(true)
				T.expect(w.controller:getContext().twistResults[2]).toBe(false)
				FakeWorld.runRounds(w, 1, 0.5)
				T.expect(entryOf(w.results[1], 1).twistMet).toBe(true)
				T.expect(entryOf(w.results[1], 3).twistMet).toBe(false)
				T.expect(w.results[1].twist.id).toBe("green")
			end
		)

		T.it("secret: cards go only to each room's builders; spectators see none until the tour", function()
			local w = FakeWorld.new({ seed = 26, variant = "secret" })
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			until_(w, phaseIs("Build"))
			FakeWorld.join(w, 70) -- spectator
			T.expect(FakeWorld.lastSent(w, 70, "TwistDealt")).toBe(nil)
			T.expect(w.controller:twistFor(70)).toBe(nil)
			local ids: { [string]: boolean } = {}
			for id = 1, 4 do
				local m = FakeWorld.lastSent(w, id, "TwistDealt")
				T.expect(m.kind).toBe("secret")
				ids[m.card.id] = true
				T.expect(w.controller:twistFor(id).card.id).toBe(m.card.id)
			end
			local distinct = 0
			for _ in ids do
				distinct += 1
			end
			T.expect(distinct).toBe(4) -- 6 fallback cards: no repeats needed
			until_(w, phaseIs("Tour"))
			for _, s in FakeWorld.lastSent(w, 70, "TourSchedule") do
				assert(s.secret ~= nil, "revealed on the tour card")
			end
		end)

		T.it("duo without Room:createSharedRoom falls back to solo rooms", function()
			local w = FakeWorld.new({ seed = 27, variant = "duo", noShared = true })
			for id = 1, 5 do
				FakeWorld.join(w, id)
			end
			FakeWorld.runRounds(w, 1, 0.5)
			local r = w.results[1]
			T.expect(r.variant).toBe("duo")
			T.expect(#r.entries).toBe(5)
			for _, e in r.entries do
				T.expect(#e.members).toBe(1)
			end
		end)

		T.it("duo: the shared room survives a partner leaving; dropped when both leave early", function()
			local w = FakeWorld.new({ seed = 28, variant = "duo" })
			for id = 1, 4 do
				FakeWorld.join(w, id, 0.1) -- low completeness
			end
			w.controller:linkFriends(1, 2, w.now)
			until_(w, phaseIs("Build"))
			T.expect(w.controller.pairLead[2]).toBe(1)
			FakeWorld.leave(w, 1) -- the lead leaves, partner 2 still building
			T.expect(table.find(w.dropped, 1)).toBe(nil)
			assert(table.find(w.controller:getContext().roomOwners, 1), "pair room still in the round")
			local lead2 = w.controller.pairLead[3]
			FakeWorld.leave(w, 3)
			FakeWorld.leave(w, 4)
			assert(table.find(w.dropped, lead2), "both left below 40%: dropped")
			-- the pair can't vote for its own room
			until_(w, phaseIs("Tour"))
			for _, s in FakeWorld.lastSent(w, 2, "TourSchedule") do
				local r = w.controller:resolveToken(2, s.token) :: any
				T.expect(r.isOwn).toBe(r.ownerUserId == 1)
			end
		end)

		T.it("VIP host settings pin variant, theme and build time; votes are then ignored", function()
			local w = FakeWorld.new({ seed = 29, variant = false :: any })
			for id = 1, 3 do
				FakeWorld.join(w, id)
			end
			local c = w.controller
			local themeId = next(c.deps.themes) :: string
			local ok, why, s = c:setHost({ variant = "speed", themeId = themeId, buildSeconds = 120 })
			assert(ok, tostring(why))
			T.expect(s.variant).toBe("speed")
			T.expect(#FakeWorld.lastSent(w, 1, "ThemeChoices")).toBe(1)
			T.expect(FakeWorld.lastSent(w, 1, "VariantChoices").pinned).toBe(true)
			T.expect(FakeWorld.lastSent(w, 1, "VariantChoices").choices[1].buildSeconds).toBe(120)
			T.expect(c:voteTheme(w.players[1], 1)).toBe(false)
			T.expect(c:voteVariant(w.players[1], 1)).toBe(false)
			T.expect((c:setHost({ buildSeconds = 5 }))).toBe(false)
			until_(w, phaseIs("Build"))
			T.expect(c.state.variant).toBe("speed")
			T.expect(c.theme.id).toBe(themeId)
			T.expect(c.state.endsAt - c.state.startedAt).toBe(120)
			T.expect(c:stateFor(1).host.variant).toBe("speed")
		end)

		T.it("players vote the variant; the majority wins", function()
			local w = FakeWorld.new({ seed = 30, variant = false :: any })
			for id = 1, 5 do
				FakeWorld.join(w, id)
			end
			local c = w.controller
			local vc = FakeWorld.lastSent(w, 1, "VariantChoices")
			T.expect(vc.pinned).toBe(false)
			T.expect(#vc.choices).toBe(3)
			local want = vc.choices[3].variant
			for id = 1, 4 do
				T.expect(c:voteVariant(w.players[id], 3)).toBe(true)
			end
			c:voteVariant(w.players[5], 1)
			T.expect(c:voteVariant(w.players[5], 9)).toBe(false)
			T.expect(c:stateFor(1).variantChoices.choices[3].variant).toBe(want)
			w.now += 21
			c:tick(w.now)
			T.expect(c.state.phase).toBe("Briefing")
			T.expect(c.state.variant).toBe(want)
			T.expect(FakeWorld.lastSent(w, 1, "Briefing").variant).toBe(want)
			T.expect(FakeWorld.lastSent(w, 1, "PhaseChanged").variant).toBe(want)
		end)

		T.it("party queue: a friend joining during Briefing builds; a stranger spectates", function()
			local w = FakeWorld.new({ seed = 31 })
			for id = 1, 3 do
				FakeWorld.join(w, id)
			end
			until_(w, phaseIs("Briefing"))
			FakeWorld.join(w, 80)
			FakeWorld.join(w, 81)
			T.expect(w.controller:stateFor(80).role).toBe("spectator")
			w.controller:linkFriends(80, 2, w.now)
			T.expect(w.controller:stateFor(80).role).toBe("builder")
			T.expect(w.controller:stateFor(81).role).toBe("spectator")
			assert(w.rooms[80] ~= nil, "room created for the friend")
			FakeWorld.runRounds(w, 1, 0.5)
			assert(entryOf(w.results[1], 80) ~= nil, "friend's room scored")
			T.expect(entryOf(w.results[1], 81)).toBe(nil)
		end)

		T.it("tournament ends early with final standings when players drop below 3", function()
			local w = FakeWorld.new({ seed = 32, variant = "tournament" })
			for id = 1, 4 do
				FakeWorld.join(w, id)
			end
			FakeWorld.runRounds(w, 1, 0.5)
			local st = FakeWorld.lastSent(w, 1, "SeriesStandings")
			T.expect(st.final).toBe(false)
			T.expect(st.round).toBe(1)
			T.expect(w.controller:getPhaseInfo(1).series.of).toBe(3)
			FakeWorld.leave(w, 3)
			FakeWorld.leave(w, 4)
			until_(w, phaseIs("Briefing"))
			local fin = FakeWorld.lastSent(w, 1, "SeriesStandings")
			T.expect(fin.final).toBe(true)
			T.expect(w.controller.series).toBe(nil)
			T.expect(w.controller.state.variant).toBe("classic")
		end)

		T.it("remix: every builder gets an identical copy of one seed", function()
			local w = FakeWorld.new({
				seed = 33,
				variant = "remix",
				themes = (function()
					local Config = require("../../../src/shared/Config")
					return Config.themes()
				end)(),
			})
			for id = 1, 3 do
				FakeWorld.join(w, id)
			end
			until_(w, phaseIs("Build"))
			local a, b = w.seeded[1], w.seeded[3]
			assert(a ~= nil and b ~= nil, "seeded")
			T.expect(a.itemCount).toBe(b.itemCount)
			assert(a.itemCount >= 3, "items placed")
			for uid, it in a.items do
				T.expect(b.items[uid].itemId).toBe(it.itemId)
			end
			T.expect(a.ownerUserId).toBe(1)
			T.expect(b.ownerUserId).toBe(3)
		end)
	end)
end
