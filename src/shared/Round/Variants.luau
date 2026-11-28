--!strict
--[[
	Round/Variants — which competitive variant a round plays (pure).

	Config: data/round.json `variants`
	  mode        "vote"     players vote among `offered` weighted draws
	              "weighted" one weighted draw, no vote
	              "sequence" walk `sequence` by round number, no vote
	  pinned      a RoundVariant: every round plays it (the lead's pin)
	  offered     how many choices a vote shows
	  alwaysOffer a variant always included in the vote (normally "classic")
	  defs[v]     { title, blurb, weight, minPlayers, phases?, ... } per variant

	Variants.ALL                                 every RoundVariant
	Variants.isVariant(v) -> boolean
	Variants.def(cfg, v) -> VariantDef           ({} when missing)
	Variants.eligible(cfg, playerCount) -> { RoundVariant }   enabled (weight > 0) and minPlayers met
	Variants.pickWeighted(cfg, list, rng) -> RoundVariant?
	Variants.choices(cfg, opts) -> (choices, pinned)
	    opts = { playerCount, rng, roundNumber, forced: RoundVariant? }
	    pinned = true means there is nothing to vote on (choices has one entry)
	Variants.overrides(cfg, v, buildSeconds?) -> Machine.Overrides?
	Variants.payload(cfg, choices, base) -> { VariantChoice }   for the VariantChoices remote
]]

local Rng = require("./Rng")

export type VariantDef = {
	title: string?,
	blurb: string?,
	weight: number?,
	minPlayers: number?,
	phases: { [string]: number }?,
	dealAtFraction: number?,
	seedItems: number?,
	seedTries: number?,
	rounds: number?,
	maxAttempts: number?,
	pointsByRank: { number }?,
	participationPoints: number?,
}

export type Config = {
	mode: string?,
	pinned: string?,
	sequence: { string }?,
	offered: number?,
	alwaysOffer: string?,
	defs: { [string]: VariantDef }?,
}

export type VariantChoice = {
	variant: string,
	title: string,
	blurb: string,
	buildSeconds: number,
}

export type ChoiceOptions = {
	playerCount: number,
	rng: Rng.Rng,
	roundNumber: number?,
	forced: string?,
}

local Variants = {}

Variants.ALL = { "classic", "speed", "twist", "duo", "remix", "secret", "tournament" }

local VALID: { [string]: boolean } = {}
for _, v in Variants.ALL do
	VALID[v] = true
end

function Variants.isVariant(v: any): boolean
	return type(v) == "string" and VALID[v] == true
end

function Variants.def(cfg: Config?, v: string): VariantDef
	local defs = if cfg then cfg.defs else nil
	local d = if defs then defs[v] else nil
	return d or {}
end

local function weightOf(cfg: Config?, v: string): number
	local d = Variants.def(cfg, v)
	if d.weight == nil then
		return if v == "classic" then 1 else 0
	end
	return math.max(0, d.weight :: number)
end

local function minPlayers(cfg: Config?, v: string): number
	return Variants.def(cfg, v).minPlayers or 1
end

function Variants.allowedFor(cfg: Config?, v: string, playerCount: number): boolean
	return Variants.isVariant(v) and playerCount >= minPlayers(cfg, v)
end

function Variants.eligible(cfg: Config?, playerCount: number): { string }
	local out = {}
	for _, v in Variants.ALL do
		if weightOf(cfg, v) > 0 and playerCount >= minPlayers(cfg, v) then
			table.insert(out, v)
		end
	end
	return out
end

function Variants.pickWeighted(cfg: Config?, list: { string }, rng: Rng.Rng): string?
	local total = 0
	for _, v in list do
		total += math.floor(weightOf(cfg, v) * 100 + 0.5)
	end
	if #list == 0 then
		return nil
	end
	if total <= 0 then
		return list[rng(1, #list)]
	end
	local roll = rng(1, total)
	for _, v in list do
		roll -= math.floor(weightOf(cfg, v) * 100 + 0.5)
		if roll <= 0 then
			return v
		end
	end
	return list[#list]
end

function Variants.choices(cfg: Config?, opts: ChoiceOptions): ({ string }, boolean)
	local n = opts.playerCount
	if opts.forced ~= nil and Variants.allowedFor(cfg, opts.forced :: string, n) then
		return { opts.forced :: string }, true
	end
	local c: Config = cfg or {}
	if c.pinned ~= nil and Variants.allowedFor(cfg, c.pinned :: string, n) then
		return { c.pinned :: string }, true
	end
	if c.mode == "sequence" and c.sequence and #(c.sequence :: { string }) > 0 then
		local seq = c.sequence :: { string }
		local start = ((opts.roundNumber or 1) - 1) % #seq + 1
		for k = 0, #seq - 1 do
			local v = seq[(start - 1 + k) % #seq + 1]
			if Variants.allowedFor(cfg, v, n) then
				return { v }, true
			end
		end
		return { "classic" }, true
	end
	local pool = Variants.eligible(cfg, n)
	if #pool == 0 then
		return { "classic" }, true
	end
	if c.mode == "weighted" then
		return { Variants.pickWeighted(cfg, pool, opts.rng) or "classic" }, true
	end
	-- vote: `offered` distinct weighted draws, alwaysOffer first
	local want = math.max(1, c.offered or 3)
	local out: { string } = {}
	local always = c.alwaysOffer
	if always ~= nil and table.find(pool, always) then
		table.insert(out, always :: string)
		table.remove(pool, table.find(pool, always) :: number)
	end
	while #out < want and #pool > 0 do
		local v = Variants.pickWeighted(cfg, pool, opts.rng) :: string
		table.insert(out, v)
		table.remove(pool, table.find(pool, v) :: number)
	end
	return out, #out <= 1
end

function Variants.overrides(cfg: Config?, v: string, buildSeconds: number?): { [string]: number }?
	local phases = Variants.def(cfg, v).phases
	local out: { [string]: number }? = nil
	if phases ~= nil then
		out = table.clone(phases :: { [string]: number })
	end
	if buildSeconds ~= nil then
		local o: { [string]: number } = out or {}
		o.Build = buildSeconds
		out = o
	end
	return out
end

function Variants.payload(
	cfg: Config?,
	choices: { string },
	baseBuild: number,
	buildSeconds: number?
): { VariantChoice }
	local out = {}
	for _, v in choices do
		local d = Variants.def(cfg, v)
		local o = Variants.overrides(cfg, v, buildSeconds)
		table.insert(out, {
			variant = v,
			title = d.title or v,
			blurb = d.blurb or "",
			buildSeconds = if o ~= nil and o.Build ~= nil then o.Build :: number else baseBuild,
		})
	end
	return out
end

return Variants
