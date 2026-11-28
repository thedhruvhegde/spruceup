--!strict
--[[
	Simulator scenarios + assertions, shared by sim.luau (many seeds) and
	tests/simulation/scoring_sim.spec.luau (few seeds). Thresholds are on the
	0..100 peer scale unless noted.
]]
local Stats = require("../../src/shared/Scoring/Stats")
local SimLib = require("./SimLib")
local Fixtures = require("./Fixtures")
local Greedy = require("../theme-linter/Greedy")

local Checks = {}

export type Row = {
	name: string,
	spearman: number,
	naive: number,
	influence: number,
	naiveInfluence: number,
	attackerTrust: number?,
	honestTrust: number,
	attackerFlag: number?,
	honestFlag: number,
	weightRatio: number?,
}

local function moodFnFor(theme: any, catalog: any): (any) -> any
	local ok, Lighting = pcall(require, "../../src/shared/Decor/Lighting")
	if ok and type(Lighting) == "table" and Lighting.estimateMood then
		return function(room: any): any
			return Lighting.estimateMood(room, catalog)
		end
	end
	local centre = Greedy.moodCentre(theme)
	return function(_room: any): any
		return centre
	end
end

local function scenario(name: string, spec: { { any } }, kind: string?, party: boolean?, o: any): Row
	local sp, nsp, inf, ninf = {}, {}, {}, {}
	local trust: { [string]: { number } } = {}
	local flag: { [string]: { number } } = {}
	local weight: { [string]: { number } } = {}
	for seed = 1, o.seeds do
		local r = SimLib.league(seed * 7919 + #name, spec, o.rounds, o.cfg, kind :: any, party)
		o.totalRounds += o.rounds
		for _, x in r.spearman do
			table.insert(sp, x)
		end
		for _, x in r.naiveSpearman do
			table.insert(nsp, x)
		end
		for _, x in r.influence do
			table.insert(inf, x)
		end
		for _, x in r.naiveInfluence do
			table.insert(ninf, x)
		end
		for k, ids in r.ids do
			trust[k] = trust[k] or {}
			flag[k] = flag[k] or {}
			weight[k] = weight[k] or {}
			for _, id in ids do
				table.insert(trust[k], r.trust[id] or o.cfg.peer.trust.initial)
				table.insert(flag[k], (r.flaggedRounds[id] or 0) / o.rounds)
				for _, w in r.weights[id] or {} do
					table.insert(weight[k], w)
				end
			end
		end
	end
	local row: Row = {
		name = name,
		spearman = Stats.mean(sp),
		naive = Stats.mean(nsp),
		influence = Stats.mean(inf),
		naiveInfluence = Stats.mean(ninf),
		honestTrust = Stats.mean(trust.honest or {}),
		honestFlag = Stats.mean(flag.honest or {}),
		attackerTrust = if kind and trust[kind] then Stats.mean(trust[kind]) else nil,
		attackerFlag = if kind and flag[kind] then Stats.mean(flag[kind]) else nil,
		weightRatio = if kind
				and weight[kind]
				and weight.honest
			then Stats.mean(weight[kind]) / math.max(1e-9, Stats.mean(weight.honest))
			else nil,
	}
	return row
end

export type Report = {
	rows: { Row },
	failures: { string },
	checks: number,
	varianceMean: number,
	varianceMax: number,
	stuffing: { any },
	totalRounds: number,
}

function Checks.run(cfg: any, opts: any): Report
	local o = { cfg = cfg, seeds = opts.seeds, rounds = opts.rounds, totalRounds = 0 }
	local failures: { string } = {}
	local checks = 0
	local function check(ok: boolean, msg: string)
		checks += 1
		if not ok then
			table.insert(failures, msg)
		end
	end
	local rows: { Row } = {}
	local byName: { [string]: Row } = {}
	local function add(r: Row)
		table.insert(rows, r)
		byName[r.name] = r
	end
	add(
		scenario(
			"honest_majority",
			{ { "honest", 7 }, { "harsh", 1 }, { "generous", 1 }, { "random", 1 } },
			nil,
			nil,
			o
		)
	)
	add(
		scenario(
			"with_spectators",
			{ { "honest", 8 }, { "honest", 3, "spectator" }, { "random", 1 } },
			nil,
			nil,
			o
		)
	)
	add(scenario("bombers", { { "honest", 8 }, { "bomber", 2 } }, "bomber", nil, o))
	add(scenario("colluders", { { "honest", 8 }, { "colluder", 2 } }, "colluder", nil, o))
	add(scenario("pattern_alts", { { "honest", 8 }, { "alt", 2 } }, "alt", nil, o))
	add(scenario("flat_voters", { { "honest", 8 }, { "flat", 2 } }, "flat", nil, o))
	add(scenario("party_no_guard", { { "honest", 8 }, { "friend", 2 } }, "friend", false, o))
	add(scenario("party_guarded", { { "honest", 8 }, { "friend", 2 } }, "friend", true, o))

	local hm = byName.honest_majority
	check(hm.spearman >= 0.85, `honest-majority Spearman {hm.spearman} < 0.85`)
	check(hm.spearman >= hm.naive - 0.01, "honest-majority: defended ranking worse than naive mean")
	check(byName.with_spectators.spearman >= 0.85, "spectator round Spearman < 0.85")
	local b = byName.bombers
	check((b.attackerTrust :: number) <= 0.5, `bomber trust {b.attackerTrust} > 0.5`)
	check(
		b.influence <= 5 and b.influence <= 0.5 * b.naiveInfluence,
		`bomber influence {b.influence} (naive {b.naiveInfluence})`
	)
	check(b.spearman >= 0.8, `Spearman with bombers {b.spearman} < 0.8`)
	local c = byName.colluders
	check((c.attackerFlag :: number) >= 0.9, `colluder flag rate {c.attackerFlag} < 0.9`)
	check((c.attackerTrust :: number) <= 0.5, `colluder trust {c.attackerTrust} > 0.5`)
	check(
		c.influence <= 3 and c.influence <= 0.5 * c.naiveInfluence,
		`colluder influence {c.influence} (naive {c.naiveInfluence})`
	)
	local a = byName.pattern_alts
	check((a.attackerFlag :: number) >= 0.6, `pattern-alt flag rate {a.attackerFlag} < 0.6`)
	check((a.attackerTrust :: number) <= 0.6, `pattern-alt trust {a.attackerTrust} > 0.6`)
	check(
		a.influence <= 0.5 * a.naiveInfluence,
		`pattern-alt influence {a.influence} (naive {a.naiveInfluence})`
	)
	local f = byName.flat_voters
	check((f.weightRatio :: number) <= 0.35, `flat voter weight ratio {f.weightRatio} > 0.35`)
	check(
		f.influence <= 0.3 * f.naiveInfluence,
		`flat voter influence {f.influence} (naive {f.naiveInfluence})`
	)
	check(
		byName.party_guarded.influence < byName.party_no_guard.influence,
		"party guard does not reduce mutual boost"
	)
	for _, r in rows do
		check(r.honestTrust >= 0.95, `{r.name}: honest trust {r.honestTrust} < 0.95`)
		check(r.honestFlag <= 0.02, `{r.name}: honest false-flag rate {r.honestFlag} > 0.02`)
	end

	local vm, vx = SimLib.variance(opts.varianceSeeds, cfg)
	o.totalRounds += opts.varianceSeeds
	check(vm <= 6 and vx <= 9, `score variance too high: mean sd {vm}, max {vx}`)

	-- Anti-stuffing: synthetic catalog on every theme, plus the real catalog when present.
	local stuffing = {}
	local catalogs: { { name: string, cat: any } } =
		{ { name = "fixture", cat = Fixtures.standardCatalog() } }
	local nReal = 0
	for _ in opts.items or {} do
		nReal += 1
	end
	if nReal >= 30 then
		table.insert(catalogs, { name = "data", cat = Fixtures.catalog(opts.items) })
	end
	local themeIds = Stats.sortedStringKeys(opts.themes or {})
	if opts.themeLimit then
		themeIds = { table.unpack(themeIds, 1, math.min(#themeIds, opts.themeLimit)) }
	end
	for _, entry in catalogs do
		for _, id in themeIds do
			local theme = opts.themes[id]
			local res = SimLib.stuffing(theme, entry.cat, cfg, moodFnFor(theme, entry.cat), Greedy)
			res.catalogName = entry.name
			table.insert(stuffing, res)
			for k, v in res.strategies do
				check(
					v < res.balanced,
					`[{entry.name}] {id}: stuffing strategy {k} ({v}) >= balanced ({res.balanced})`
				)
			end
		end
	end

	return {
		rows = rows,
		failures = failures,
		checks = checks,
		varianceMean = vm,
		varianceMax = vx,
		stuffing = stuffing,
		totalRounds = o.totalRounds,
	}
end

return Checks
