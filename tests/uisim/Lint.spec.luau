--!strict
-- UI regression gate: runs the REAL client through every UI state at 844x390 and 390x844
-- (text scale 1.0) under the layout simulator and fails on any HIGH finding
-- (overlapping text, text pushed out of its button, controls mostly off-screen).
-- Full matrix and details: `lune run tools/uisim/lint` -> docs/uisim/report.md.
local Runner = require("../../tools/uisim/Runner")

return function(T)
	T.describe("uisim lint (real client, 844x390 + 390x844)", function()
		local r = Runner.run({ devices = { "phone_landscape", "phone_portrait" }, scales = { 1.0 } })
		T.it("every UI state is reachable", function()
			for _, e in r.stateErrors do
				print(`  state {e.state} @ {e.device}: {string.sub(e.err, 1, 200)}`)
			end
			T.expect(#r.stateErrors).toBe(0)
		end)
		T.it("no HIGH layout findings (overlap, spill, off-screen)", function()
			local high = 0
			for _, g in r.groups do
				if g.severity == "HIGH" then
					high += 1
					if high <= 15 then
						print(`  HIGH {g.rule}: {g.sample.msg}\n       at {g.sample.site}`)
					end
				end
			end
			T.expect(high).toBe(0)
		end)
	end)
end
