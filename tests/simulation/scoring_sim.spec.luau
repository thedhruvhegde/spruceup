--!strict
-- Fast version of tools/scoring-simulator/sim (few seeds); same assertions.
local Config = require("../../src/shared/Config")
local Checks = require("../../tools/scoring-simulator/Checks")

return function(T)
	T.describe("scoring simulator (fast)", function()
		local report: any = nil
		T.it("runs a reduced simulation", function()
			report = Checks.run(Config.get("scoring"), {
				seeds = 3,
				rounds = 24,
				varianceSeeds = 80,
				items = Config.items(),
				themes = Config.themes(),
				themeLimit = 8,
			})
			T.expect(report.checks > 30).toBe(true)
		end)
		T.it("passes every simulator assertion", function()
			assert(report, "simulation did not run")
			if #report.failures > 0 then
				error(table.concat(report.failures, "\n    "))
			end
		end)
	end)
end
