--!strict
local Machine = require("../../../src/shared/Round/Machine")
local Config = require("../../../src/shared/Config")

local function cfg(): any
	return Config.get("round")
end

-- Run the machine to the end of the current phase.
local function finish(s: any, ctx: { [string]: any }?): any
	local c: any = table.clone(ctx or {})
	c.now = s.endsAt
	return Machine.next(s, c, cfg())
end

return function(T: any)
	T.describe("Round.Machine", function()
		T.it("runs the full competitive cycle with durations from data/round.json", function()
			local c = cfg()
			local s = Machine.initial(c, 100, "srv")
			T.expect(s.phase).toBe("Intermission")
			T.expect(s.endsAt).toBe(100 + c.phases.Intermission)
			s = finish(s, { builderCount = 8 })
			T.expect(s.phase).toBe("Briefing")
			T.expect(s.mode).toBe("Competitive")
			T.expect(s.endsAt - s.startedAt).toBe(c.phases.Briefing)
			s = finish(s, { builderCount = 8 })
			T.expect(s.phase).toBe("Build")
			T.expect(s.endsAt - s.startedAt).toBe(c.phases.Build)
			s = finish(s, { builderCount = 8 })
			T.expect(s.phase).toBe("Lockout")
			T.expect(s.endsAt - s.startedAt).toBe(c.phases.Lockout)
			s = finish(s, { roomCount = 7 })
			T.expect(s.phase).toBe("Tour")
			T.expect(s.endsAt - s.startedAt).toBe(7 * c.phases.TourPerRoom + c.phases.FinalVoteWindow)
			s = finish(s)
			T.expect(s.phase).toBe("Results")
			T.expect(s.endsAt - s.startedAt).toBe(c.phases.Results)
			local roundId = s.roundId
			s = finish(s)
			T.expect(s.phase).toBe("Intermission")
			T.expect(s.roundNumber).toBe(2)
			assert(s.roundId ~= roundId, "new round id")
			T.expect(string.sub(s.roundId, 1, 3)).toBe("srv")
		end)

		T.it("every transition follows the table", function()
			for from, to in Machine.TRANSITIONS do
				assert(type(from) == "string" and type(to) == "string", "transition table types")
			end
			T.expect(Machine.TRANSITIONS.Results).toBe("Intermission")
			T.expect(Machine.TRANSITIONS.Lockout).toBe("Tour")
		end)

		T.it("does not move before the timer ends and returns the same state", function()
			local s = Machine.initial(cfg(), 0)
			local s2 = Machine.next(s, { now = s.endsAt - 0.01, builderCount = 5 }, cfg())
			T.expect(s2).toBe(s)
			local forced = Machine.next(s, { now = 1, builderCount = 5, force = true }, cfg())
			T.expect(forced.phase).toBe("Briefing")
		end)

		T.it("falls back to Practice with fewer than 3 builders", function()
			local c = cfg()
			T.expect(Machine.modeFor(2, c)).toBe("Practice")
			T.expect(Machine.modeFor(3, c)).toBe("Competitive")
			local s = finish(Machine.initial(c, 0), { builderCount = 2 })
			T.expect(s.mode).toBe("Practice")
			s = finish(s, { builderCount = 2 })
			T.expect(s.phase).toBe("Practice")
			T.expect(s.endsAt - s.startedAt).toBe(c.phases.Build)
			s = finish(s, { builderCount = 2 })
			T.expect(s.phase).toBe("Lockout")
			s = finish(s, { roomCount = 2 })
			T.expect(s.phase).toBe("Tour")
			T.expect(s.mode).toBe("Practice")
		end)

		T.it("downgrades to Practice when leavers drop the room count below the minimum", function()
			local s = finish(Machine.initial(cfg(), 0), { builderCount = 4 })
			s = finish(finish(s, { builderCount = 4 }), { builderCount = 2 })
			T.expect(s.phase).toBe("Lockout")
			T.expect(s.mode).toBe("Competitive")
			s = finish(s, { roomCount = 2 })
			T.expect(s.phase).toBe("Tour")
			T.expect(s.mode).toBe("Practice")
		end)

		T.it("tour length is rooms x TourPerRoom + FinalVoteWindow", function()
			local c = cfg()
			for rooms = 1, 12 do
				T.expect(Machine.duration("Tour", c, rooms))
					.toBe(rooms * c.phases.TourPerRoom + c.phases.FinalVoteWindow)
			end
		end)

		T.it("an empty server keeps restarting Intermission within the same round", function()
			local s = Machine.initial(cfg(), 0)
			local s2 = finish(s, { builderCount = 0 })
			T.expect(s2.phase).toBe("Intermission")
			T.expect(s2.roundNumber).toBe(1)
			T.expect(s2.startedAt).toBe(s.endsAt)
			local s3 = finish(s2, { builderCount = 5, canStart = false })
			T.expect(s3.phase).toBe("Intermission")
		end)

		T.it("aborts to the next Intermission when every builder leaves mid-build", function()
			local s = finish(finish(Machine.initial(cfg(), 0), { builderCount = 3 }), { builderCount = 3 })
			T.expect(s.phase).toBe("Build")
			local s2 = Machine.next(s, { now = s.startedAt + 5, builderCount = 0 }, cfg())
			T.expect(s2.phase).toBe("Intermission")
			T.expect(s2.roundNumber).toBe(2)
		end)

		T.it("skips Tour and Results when no rooms survive Lockout", function()
			local s = finish(
				finish(finish(Machine.initial(cfg(), 0), { builderCount = 3 }), { builderCount = 3 }),
				{
					builderCount = 3,
				}
			)
			T.expect(s.phase).toBe("Lockout")
			local s2 = finish(s, { roomCount = 0 })
			T.expect(s2.phase).toBe("Intermission")
		end)

		T.it("Freeplay has no timer and only leaves on request", function()
			local s = Machine.freeplay(10, "fp1")
			T.expect(s.endsAt).toBe(math.huge)
			T.expect(Machine.next(s, { now = 1e12, force = true }, cfg())).toBe(s)
			T.expect(Machine.toPhaseInfo(s).endsAt).toBe(0)
			T.expect(Machine.toPhaseInfo(s).mode).toBe("Freeplay")
			local back = Machine.next(s, { now = 20, leaveFreeplay = true }, cfg())
			T.expect(back.phase).toBe("Intermission")
			T.expect(Machine.isBuildPhase("Freeplay")).toBe(true)
			T.expect(Machine.isBuildPhase("Tour")).toBe(false)
		end)
	end)
end
