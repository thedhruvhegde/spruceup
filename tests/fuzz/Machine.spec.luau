--!strict
--[[
	Fuzz: Round/Machine.
	  M1  every transition Machine.next makes is Machine.isLegal (and follows
	      TRANSITIONS unless it is a restart/abort to Intermission)
	  M2  timers: startedAt = now on entry, endsAt >= startedAt and finite
	      (Freeplay: endsAt = math.huge), never NaN, even with odd overrides
	  M3  roundNumber only grows, by exactly 1, when a new Intermission starts
	  M4  the variant/overrides chosen at Intermission end are carried
	      unchanged until the next Intermission
	  M5  mode: Practice iff builders < minBuildersCompetitive (or rooms
	      downgrade at Lockout); Freeplay is left only with leaveFreeplay
]]
local Gen = require("./Gen")
local Config = require("../../src/shared/Config")
local Machine = require("../../src/shared/Round/Machine")

local cfg = Config.get("round")
local VARIANTS = { "classic", "speed", "twist", "duo", "remix", "secret", "tournament" }

return function(T: any)
	T.describe("fuzz: Round/Machine", function()
		T.it("M1-M5: random contexts never produce an illegal transition or a bad timer", function()
			local counts: { [string]: number } = {}
			local fail = Gen.forAll("machine", Gen.n(300), function(r, _)
				local now = r.int(0, 1e6)
				local s = Machine.initial(cfg, now, "fz")
				local chosenVariant, chosenOverrides = nil, nil
				for step = 1, 200 do
					now += if r.chance(0.7) then r.next() * 60 else r.int(0, 600)
					local overrides: any = nil
					if r.chance(0.3) then
						overrides = {
							Build = r.pick({ 60, 90, 600, 0, -5, 1e9, 0 / 0 }),
							TourPerRoom = r.pick({ 5, 12, -1 }),
						}
					end
					local ctx: any = {
						now = now,
						builderCount = r.int(0, 12),
						roomCount = r.int(0, 12),
						canStart = r.chance(0.95),
						force = r.chance(0.1),
						abort = r.chance(0.02),
						variant = r.pick(VARIANTS),
						overrides = overrides,
					}
					local nx = Machine.next(s, ctx, cfg)
					if nx ~= s then
						local key = s.phase .. ">" .. nx.phase
						counts[key] = (counts[key] or 0) + 1
						if not Machine.isLegal(s.phase, nx.phase) then
							return false, `illegal {key} at step {step}`
						end
						if nx.startedAt ~= now then
							return false, `{nx.phase}.startedAt {nx.startedAt} ~= now {now}`
						end
						if
							nx.endsAt ~= nx.endsAt
							or nx.endsAt < nx.startedAt
							or (nx.endsAt == math.huge and nx.phase ~= "Freeplay")
						then
							return false,
								`{nx.phase} endsAt {nx.endsAt} (start {nx.startedAt}, overrides Build={tostring(
									overrides and overrides.Build
								)})`
						end
						if nx.phase == "Intermission" and s.phase ~= "Intermission" then
							if nx.roundNumber ~= s.roundNumber + 1 then
								return false, `roundNumber {s.roundNumber} -> {nx.roundNumber}`
							end
							chosenVariant, chosenOverrides = nil, nil
						elseif
							nx.phase == "Intermission"
							and (
								nx.roundNumber == s.roundNumber
								or (ctx.abort and nx.roundNumber == s.roundNumber + 1)
							)
						then
							-- restart of an empty Intermission keeps the number; an abort starts a new one
							chosenVariant, chosenOverrides = nil, nil
						elseif nx.roundNumber ~= s.roundNumber then
							return false, `roundNumber changed outside Intermission ({key})`
						end
						if s.phase == "Intermission" and nx.phase == "Briefing" then
							chosenVariant, chosenOverrides = nx.variant, nx.overrides
							local want = if ctx.builderCount >= cfg.minBuildersCompetitive
								then "Competitive"
								else "Practice"
							if nx.mode ~= want then
								return false, `mode {nx.mode} with {ctx.builderCount} builders`
							end
						elseif chosenVariant ~= nil and nx.phase ~= "Intermission" then
							if nx.variant ~= chosenVariant or nx.overrides ~= chosenOverrides then
								return false, `variant/overrides changed mid-round ({key})`
							end
						end
						if s.phase == "Lockout" and nx.phase == "Tour" and s.mode == "Competitive" then
							local want = if ctx.roomCount >= cfg.minBuildersCompetitive
								then "Competitive"
								else "Practice"
							if nx.mode ~= want then
								return false, `tour mode {nx.mode} with {ctx.roomCount} rooms`
							end
						end
					end
					s = nx
				end
				-- Freeplay never leaves without leaveFreeplay
				local fp = Machine.freeplay(now, "fp1")
				for _ = 1, 20 do
					now += r.int(0, 1e5)
					if
						Machine.next(
							fp,
							{ now = now, force = r.chance(0.5), abort = r.chance(0.5), builderCount = 0 },
							cfg
						) ~= fp
					then
						return false, "Freeplay left without leaveFreeplay"
					end
				end
				if Machine.next(fp, { now = now, leaveFreeplay = true }, cfg).phase ~= "Intermission" then
					return false, "leaveFreeplay did not return to Intermission"
				end
				return true
			end)
			if fail then
				print("    " .. fail)
			end
			T.expect(fail).toBe(nil)
			T.expect((counts["Tour>Results"] or 0) > 0).toBe(true)
		end)
	end)
end
