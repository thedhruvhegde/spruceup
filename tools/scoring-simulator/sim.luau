--!strict
--[[
	Spruce Up scoring simulator (brief §11.4).
	  ~/.cargo/bin/lune run tools/scoring-simulator/sim [seeds]
	Runs the shipped scoring modules on thousands of synthetic rounds, prints a
	summary table and exits non-zero if any assertion fails.
]]
local process = require("@lune/process")
local Config = require("../../src/shared/Config")
local Stats = require("../../src/shared/Scoring/Stats")
local Checks = require("./Checks")

local seeds = tonumber(process.args[1] or "") or 40
local cfg = Config.get("scoring")
local t0 = os.clock()
local report = Checks.run(
	cfg,
	{ seeds = seeds, rounds = 30, varianceSeeds = 400, items = Config.items(), themes = Config.themes() }
)

print(
	string.format(
		"\nSpruce Up scoring simulator: %d leagues x %d rounds per scenario (%d rounds total), %.1fs",
		seeds,
		30,
		report.totalRounds,
		os.clock() - t0
	)
)
print(string.rep("-", 112))
print(
	string.format(
		"%-16s %8s %8s %9s %9s %10s %10s %8s",
		"scenario",
		"spearman",
		"naive",
		"influence",
		"naiveInf",
		"attkTrust",
		"honestTr",
		"flagRate"
	)
)
for _, r in report.rows do
	print(
		string.format(
			"%-16s %8.3f %8.3f %9.2f %9.2f %10s %10.2f %8s",
			r.name,
			r.spearman,
			r.naive,
			r.influence,
			r.naiveInfluence,
			if r.attackerTrust then string.format("%.2f", r.attackerTrust) else "-",
			r.honestTrust,
			if r.attackerFlag then string.format("%.2f", r.attackerFlag) else "-"
		)
	)
end
print(
	string.format(
		"variance: mean per-room score sd %.2f, max %.2f (0..100 scale)",
		report.varianceMean,
		report.varianceMax
	)
)
print(string.rep("-", 112))
print("anti-stuffing (Theme Match total):")
for _, s in report.stuffing do
	local parts = {}
	for _, k in Stats.sortedStringKeys(s.strategies) do
		table.insert(parts, string.format("%s %.1f", k, s.strategies[k]))
	end
	print(
		string.format(
			"  [%s] %-22s balanced %.1f | %s",
			s.catalogName,
			s.theme,
			s.balanced,
			table.concat(parts, ", ")
		)
	)
end
print(string.rep("-", 112))
for _, f in report.failures do
	print("FAIL " .. f)
end
print(string.format("%d checks, %d failed", report.checks, #report.failures))
process.exit(if #report.failures == 0 then 0 else 1)
