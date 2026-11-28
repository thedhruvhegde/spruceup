--!strict
--[[
	tools/uisim/capture_fixtures.luau — records REAL server payloads for the UI simulator.

	  lune run tools/uisim/capture_fixtures

	Runs the real server (tests/stubs/Roblox.luau via tests/system/Sim.luau) for one round per
	variant with five scripted players and records, for the first player:
	  * every server->client event (RoomSync and EmoteShown are thinned to the last per phase)
	  * the responses to the read-only RemoteFunctions the client calls (GetRoundState per phase,
	    GetProfileView, RequestThemePreview, RequestResync, GalleryList, GetStoreCatalog, ...)
	Output: tools/uisim/fixtures/<variant>.json. The client simulator replays these, so the UI is
	fed the same shapes and values the real server sends.
]]
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Sim = require("../../tests/system/Sim")

local READ_ONLY = {
	GetRoundState = {},
	GetProfileView = {},
	RequestThemePreview = {},
	RequestResync = {},
	GalleryList = {},
	GetStoreCatalog = {},
	GetLeaderboard = {},
	GalleryTop = {},
}

local function capture(variant: string, players: number)
	local sim = Sim.new({ seed = 11, variant = variant })
	local ids = {}
	for i = 1, players do
		local id = 9_100_000 + i
		sim:join(id, { name = ({ "Maple", "Juniper", "Wren", "Basil", "Clover", "Sage" })[i] or ("P" .. i) })
		table.insert(ids, id)
	end
	local me = ids[1]
	local info = sim.players[me]
	local events = {}
	local lastByPhase: { [string]: any } = {}
	local phase = "Intermission"
	sim.w:onClientEvent(function(c, name, args)
		if c.userId ~= me then
			return
		end
		local payload = args[1]
		if name == "PhaseChanged" and type(payload) == "table" then
			phase = payload.phase
		end
		if name == "RoomSync" or name == "EmoteShown" then
			lastByPhase[phase .. ":" .. name] =
				{ t = sim.w.now, name = name, phase = phase, payload = payload }
			return
		end
		table.insert(events, { t = sim.w.now, name = name, phase = phase, payload = payload })
	end)
	local invokes: { [string]: any } = {}
	local roundState: { [string]: any } = {}
	local pending: { any } = {}
	local donePhase: { [string]: boolean } = {}
	local buildProbe = false
	sim:runRounds(1, function(s, _n, ph)
		if not donePhase[ph] then
			donePhase[ph] = true
			table.insert(
				pending,
				{ key = "GetRoundState:" .. ph, h = info.c:invokeAsync("GetRoundState", {}) }
			)
		end
		if ph == "Build" and not buildProbe and s.w.now > 0 then
			buildProbe = true
			for name, payload in READ_ONLY do
				table.insert(pending, { key = name, h = info.c:invokeAsync(name, payload) })
			end
		end
		for i = #pending, 1, -1 do
			local p = pending[i]
			if p.h.done then
				local k = p.key
				if string.sub(k, 1, 14) == "GetRoundState:" then
					roundState[string.sub(k, 15)] = p.h.value
				else
					invokes[k] = p.h.value
				end
				table.remove(pending, i)
			end
		end
	end)
	for _, e in lastByPhase do
		table.insert(events, e)
	end
	table.sort(events, function(a, b)
		return a.t < b.t
	end)
	local names = {}
	for i, id in ids do
		names[tostring(id)] = sim.players[id].name
	end
	local out = {
		variant = variant,
		userId = me,
		names = names,
		events = events,
		invokes = invokes,
		roundState = roundState,
	}
	fs.writeFile(`tools/uisim/fixtures/{variant}.json`, serde.encode("json", out, true))
	local counts = {}
	for _, e in events do
		counts[e.name] = (counts[e.name] or 0) + 1
	end
	local parts = {}
	for k, v in counts do
		table.insert(parts, k .. "=" .. v)
	end
	table.sort(parts)
	print(variant, #events, "events;", table.concat(parts, " "))
	local inv = {}
	for k in invokes do
		table.insert(inv, k)
	end
	table.sort(inv)
	print("  invokes:", table.concat(inv, " "))
end

capture("classic", 5)
capture("twist", 5)
capture("secret", 4)
capture("tournament", 5)
