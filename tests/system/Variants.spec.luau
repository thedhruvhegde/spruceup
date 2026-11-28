--!strict
--[[
	System test per round variant: for every variant in data/round.json
	(`variants.defs`, pinned one at a time) run 8 fake players through
	SYSTEM_ROUNDS (default 10) full rounds on the real server, with a leave, a
	late join, a rejoin, a purchase + replay and one exploiter, and check the
	same invariants as Rounds.spec (tests/system/Sim.luau). Also runs the
	Practice path (2 players) and Deferred signal behaviour.
	SYSTEM_VARIANTS=classic,duo limits the list.
]]
local process = require("@lune/process")
local Sim = require("./Sim")
local Config = require("../../src/shared/Config")

local ROUNDS = tonumber(process.env.SYSTEM_ROUNDS or "") or 10

local function variantList(): { string }
	Config.setSource(nil)
	local cfg = Config.get("round")
	local out = {}
	if type(cfg.variants) == "table" and type(cfg.variants.defs) == "table" then
		for v in cfg.variants.defs do
			table.insert(out, v)
		end
	end
	table.sort(out)
	local only = process.env.SYSTEM_VARIANTS
	if only and only ~= "" then
		local keep = {}
		for v in string.gmatch(only, "[^,]+") do
			if table.find(out, v) then
				table.insert(keep, v)
			end
		end
		out = keep
	end
	if #out == 0 then
		out = { false :: any }
	end
	return out
end

local function light(sim: any, round: number, phase: string)
	local once = sim.onceFlags or {}
	sim.onceFlags = once
	local function at(key: string, cond: boolean, fn: () -> ())
		if cond and not once[key] then
			once[key] = true
			fn()
		end
	end
	local build = phase == "Build" or phase == "Practice"
	at("leave", round == 2 and build, function()
		sim:leave(9100003)
	end)
	at("late", round == 2 and build, function()
		sim:join(9100011)
	end)
	at("rejoin", round == 3 and phase == "Tour", function()
		sim:join(9100003)
	end)
	at("storm" .. round, build, function()
		local x = sim.players[9100008]
		if x and x.online then
			sim:storm(x, 1)
		end
	end)
	at("buy" .. round, phase == "Results", function()
		local a = sim.players[9100001]
		sim.lastPid = sim:purchase(a, 1002)
	end)
	at("replay" .. round, phase == "Intermission" and sim.lastPid ~= nil, function()
		sim.w.market:replay(sim.lastPid)
	end)
end

local function run(T: any, label: string, opts: any, players: number)
	T.describe(label, function()
		local sim = Sim.new(opts)
		for i = 1, players do
			sim:join(9100000 + i)
		end
		local rounds = opts.rounds or ROUNDS
		sim:runRounds(rounds, if players >= 4 then light else nil)
		local rep = sim:finish()
		T.it("completes " .. rounds .. " rounds", function()
			T.expect(rep.rounds >= rounds).toBe(true)
		end)
		T.it("holds every invariant", function()
			if #rep.violations > 0 then
				print("    " .. label .. " violations:\n      " .. table.concat(rep.violations, "\n      "))
			end
			T.expect(#rep.violations).toBe(0)
		end)
		if opts.variant then
			T.it("actually played the pinned variant", function()
				T.expect((rep.variants[opts.variant] or 0) > 0).toBe(true)
			end)
		end
	end)
end

return function(T: any)
	for _, v in variantList() do
		run(T, "system variant " .. tostring(v) .. ": 8 players x " .. ROUNDS .. " rounds", {
			seed = 77,
			variant = v or nil,
			stormRate = 0,
			stormEachPhase = false,
			buildRate = 0.3,
		}, 8)
	end
	run(
		T,
		"system Practice mode: 2 players x " .. ROUNDS .. " rounds",
		{ seed = 78, variant = "classic", stormRate = 0, stormEachPhase = false },
		2
	)
	run(T, "system Deferred signals: 6 players x 3 rounds", {
		seed = 79,
		variant = "classic",
		signalBehavior = "Deferred",
		stormRate = 0,
		stormEachPhase = false,
		rounds = 3,
	}, 6)
end
