--!strict
--[[
	System test: the whole server under Lune (tests/stubs/Roblox.luau) with 8
	fake players for SYSTEM_ROUNDS (default 10) full rounds, with:
	  leaves (Build, Tour, Results), late joins (Build, Tour), rejoins,
	  an exploiter storming every remote each phase, developer-product
	  purchases + replays + a purchase while offline, gallery save / share /
	  visit / like / top, reports, Freeplay + GalleryLoad, filter outages,
	  DataStore random failures, a DataStore outage, ambiguous ("committed but
	  failed") writes, a MemoryStore outage.
	Invariants: see tests/system/Sim.luau. A failing test here is a real bug
	(see docs/qa/wave2-bugs.md); do not weaken it.
]]
local process = require("@lune/process")
local Sim = require("./Sim")

local ROUNDS = tonumber(process.env.SYSTEM_ROUNDS or "") or 10

local function show(rep: any): string
	return table.concat(rep.violations, "\n      ")
end

local function chaos(sim: any, round: number, phase: string)
	local w = sim.w
	local once = sim.onceFlags or {}
	sim.onceFlags = once
	local function at(key: string, cond: boolean, fn: () -> ())
		if cond and not once[key] then
			once[key] = true
			fn()
		end
	end
	local build = phase == "Build" or phase == "Practice"
	local P = function(i: number)
		return sim.players[9100000 + i]
	end
	-- purchases every round; replay an old receipt; buy while the DataStore fails
	at("buy" .. round, phase == "Results", function()
		local a = P(1 + (round % 7))
		if a.online then
			local pid = sim:purchase(a, if round % 2 == 0 then 1002 else 1001)
			sim.lastPid = pid
		end
	end)
	at("replay" .. round, phase == "Intermission" and sim.lastPid ~= nil, function()
		w.market:replay(sim.lastPid)
	end)
	-- round 2: leave mid-build, rejoin during the tour (spectator), late join
	at("r2leave", round == 2 and build, function()
		sim:leave(9100002)
	end)
	at("r2late", round == 2 and build, function()
		sim:join(9100009)
	end)
	at("r2rejoin", round == 2 and phase == "Tour", function()
		sim:join(9100002)
	end)
	-- round 3: leave mid-tour (room kept), rejoin next intermission
	at("r3leave", round == 3 and phase == "Tour", function()
		sim:leave(9100003)
	end)
	at("r4rejoin", round == 4 and phase == "Intermission", function()
		sim:join(9100003)
	end)
	-- round 4: late join during the tour; purchase for an offline player
	at("r4late", round == 4 and phase == "Tour", function()
		sim:join(9100010)
	end)
	at("r4offbuy", round == 4 and build, function()
		sim:leave(9100004)
		sim.offlinePid = w.market:purchase(9100004, 1002)
		sim.purchases[sim.offlinePid] = { userId = 9100004, productId = 1002 }
	end)
	at("r5rejoin", round == 5 and phase == "Intermission", function()
		sim:join(9100004)
	end)
	-- round 5: random DataStore failures (incl. ambiguous commits) all round
	at("r5dsfail", round == 5 and phase == "Briefing", function()
		w.ds.rate = 0.3
		w.ds.ambiguousRate = 0.3
	end)
	at("r5leave", round == 5 and build, function()
		sim:leave(9100005)
		sim:purchase(P(6), 1002)
	end)
	at("r5dsok", round == 5 and phase == "Results", function()
		w.ds.rate = 0
		w.ds.ambiguousRate = 0
	end)
	at("r6rejoin", round == 6 and phase == "Briefing", function()
		sim:join(9100005)
	end)
	-- round 6: MemoryStore outage around Results (gallery top, leaderboard)
	at("r6ms", round == 6 and phase == "Tour", function()
		w.ms.outage = true
	end)
	at("r6msok", round == 6 and phase == "Intermission", function()
		w.ms.outage = false
	end)
	at("r6msok2", round == 7 and phase == "Briefing", function()
		w.ms.outage = false
	end)
	-- round 7: Freeplay player loads a saved room, goes back next round
	at("r7fp", round == 7 and phase == "Intermission", function()
		local a = P(7)
		if a.online then
			a.c:invoke("SetMode", { mode = "Freeplay" })
			local list = a.c:invoke("GalleryList", {})
			if type(list) == "table" and list.rooms and list.rooms[1] then
				a.c:invoke("GalleryLoad", { slotId = list.rooms[1].id })
			end
		end
	end)
	at("r8back", round == 8 and phase == "Intermission", function()
		local a = P(7)
		if a.online then
			a.c:invoke("SetMode", { mode = "Competitive" })
		end
	end)
	-- round 8: text filter outage during build (names fall back, never raw)
	at("r8text", round == 8 and build, function()
		w.text.outage = true
	end)
	at("r8textok", round == 8 and phase == "Lockout", function()
		w.text.outage = false
	end)
	-- round 9: DataStore outage during Results (rewards, saves, receipts)
	at("r9out", round == 9 and phase == "Results", function()
		w.ds.outage = true
		sim:purchase(P(1), 1002)
	end)
	at("r9in", round == 10 and phase == "Intermission", function()
		w.ds.outage = false
	end)
	-- round 10: leave during Results, chat during build
	at("r10leave", round == 10 and phase == "Results", function()
		sim:leave(9100006)
	end)
	at("chat" .. round, build, function()
		local a = P(1)
		if a.online then
			sim.chatDuringBuild = (sim.chatDuringBuild or 0) + w:chat(a.p, "hello")
		end
	end)
end

return function(T: any)
	T.describe("system: 8 players x " .. ROUNDS .. " rounds with chaos (real server)", function()
		local sim = Sim.new({ seed = 2026 })
		for i = 1, 8 do
			sim:join(9100000 + i, { exploiter = i == 8 })
		end
		sim:runRounds(ROUNDS, chaos)
		local rep = sim:finish()

		T.it("completes every round", function()
			T.expect(rep.rounds >= ROUNDS).toBe(true)
		end)
		T.it(
			"holds every invariant (errors, phases, balance, receipts, votes, authorship, canvas, saves, growth)",
			function()
				if #rep.violations > 0 then
					print("    violations:\n      " .. show(rep))
				end
				T.expect(#rep.violations).toBe(0)
			end
		)
		T.it("actually exercised voting, receipts and the gallery", function()
			T.expect(rep.votes > 0).toBe(true)
			T.expect(rep.receiptChecks > 0).toBe(true)
			local codes = 0
			for _ in sim.shareCodes do
				codes += 1
			end
			T.expect(codes > 0).toBe(true)
		end)
		T.it("blocks chat delivery during Build", function()
			T.expect(sim.chatDuringBuild or 0).toBe(0)
		end)
		T.it("reports no Roblox API misuse", function()
			local list = {}
			for _, m in rep.misuse do
				table.insert(list, m.kind .. ": " .. m.detail)
			end
			if #list > 0 then
				print("    misuse:\n      " .. table.concat(list, "\n      "))
			end
			T.expect(#list).toBe(0)
		end)
		T.it("sends nothing that Roblox would mangle on the wire (S->C)", function()
			local list = {}
			for k, n in rep.wire do
				if string.sub(k, 1, 4) == "S->C" then
					table.insert(list, `{k} x{n}`)
				end
			end
			table.sort(list)
			if #list > 0 then
				print("    wire:\n      " .. table.concat(list, "\n      "))
			end
			T.expect(#list).toBe(0)
		end)
		local m = rep.metrics[#rep.metrics]
		if m then
			print(
				string.format(
					"    [system] %d rounds, %d votes, heap %.0f KB, %d instances, %d connections, %d threads, %d DS keys",
					rep.rounds,
					rep.votes,
					m.kb,
					m.instances,
					m.connections,
					m.threads,
					m.dsKeys
				)
			)
		end
	end)
end
