--!strict
--[[
	UI/Variants — round-variant presentation, the variant vote, the duo
	partner line and VIP host-settings sanitising (pure). `cfg` is
	data/ui.json "variants"; host cfg is data/ui.json "host".

	Variants.info(cfg, id?) -> Info            unknown/nil ids fall back to classic
	Variants.rules(info, buildSeconds?) -> { string }   rules with the real time
	Variants.isSeries(id?) -> boolean          tournament
	Variants.seriesLabel(round?, of?) -> "Round 2 of 3" | ""
	Variants.tally(votes, n) -> { counts, leader }   votes: { [voter]: choiceIndex }
	Variants.partnerLine(name?) -> string
	Variants.hostSanitize(settings, hostCfg, themeIds?) -> settings
	Variants.formatSeconds(s) -> "4 min" | "90 s" | "2 min 30 s"
]]

export type Info = {
	id: string,
	label: string,
	icon: string,
	tone: string,
	short: string,
	rules: { string },
}

export type HostCfg = { buildTimes: { number }, variants: { string }, themePickLimit: number? }
export type HostSettings = { buildSeconds: number?, variant: string?, themeId: string? }

local Variants = {}

local FALLBACK: Info = {
	id = "classic",
	label = "Classic",
	icon = "🏠",
	tone = "secondary",
	short = "One prompt, your best room.",
	rules = { "Build a room that fits the prompt." },
}

function Variants.info(cfg: { [string]: any }?, id: string?): Info
	local key = id or "classic"
	local raw = cfg and cfg[key]
	if type(raw) ~= "table" then
		raw = cfg and cfg.classic
		key = "classic"
	end
	if type(raw) ~= "table" then
		return table.clone(FALLBACK)
	end
	local rules = {}
	for _, r in raw.rules or {} do
		if type(r) == "string" then
			table.insert(rules, r)
		end
	end
	return {
		id = key,
		label = raw.label or FALLBACK.label,
		icon = raw.icon or FALLBACK.icon,
		tone = raw.tone or FALLBACK.tone,
		short = raw.short or "",
		rules = rules,
	}
end

function Variants.formatSeconds(s: number): string
	local secs = math.max(0, math.floor(s + 0.5))
	if secs < 120 and secs % 60 ~= 0 then
		return `{secs} s`
	end
	local m, r = secs // 60, secs % 60
	if r == 0 then
		return `{m} min`
	end
	return `{m} min {r} s`
end

function Variants.rules(info: Info, buildSeconds: number?): { string }
	local out = table.clone(info.rules)
	if type(buildSeconds) == "number" and buildSeconds > 0 then
		table.insert(out, 1, `Build time: {Variants.formatSeconds(buildSeconds)}.`)
	end
	return out
end

function Variants.isSeries(id: string?): boolean
	return id == "tournament"
end

function Variants.seriesLabel(round: number?, of: number?): string
	if type(round) ~= "number" or type(of) ~= "number" or of <= 1 then
		return ""
	end
	if round >= of then
		return `Final round ({round} of {of})`
	end
	return `Round {round} of {of}`
end

-- Leader = most votes; ties go to the lower index (the server's order).
function Variants.tally(votes: { [any]: number }, n: number): { counts: { number }, leader: number? }
	local counts = {}
	for i = 1, n do
		counts[i] = 0
	end
	for _, choice in votes do
		if type(choice) == "number" and counts[choice] then
			counts[choice] += 1
		end
	end
	local leader: number? = nil
	local best = 0
	for i = 1, n do
		if counts[i] > best then
			best = counts[i]
			leader = i
		end
	end
	return { counts = counts, leader = leader }
end

function Variants.partnerLine(name: string?): string
	if type(name) == "string" and name ~= "" then
		return `Building with {name}`
	end
	return "Finding you a partner…"
end

local function nearest(list: { number }, v: number): number?
	local best: number? = nil
	for _, x in list do
		if best == nil or math.abs(x - v) < math.abs(best - v) then
			best = x
		end
	end
	return best
end

-- Snaps the host's build time to an allowed option, drops unknown variants
-- and theme ids. Missing fields stay nil ("server default").
function Variants.hostSanitize(s: any, cfg: HostCfg, themeIds: { [string]: boolean }?): HostSettings
	local out: HostSettings = {}
	if type(s) ~= "table" then
		return out
	end
	if type(s.buildSeconds) == "number" and s.buildSeconds == s.buildSeconds then
		out.buildSeconds = nearest(cfg.buildTimes, s.buildSeconds)
	end
	if type(s.variant) == "string" and table.find(cfg.variants, s.variant) then
		out.variant = s.variant
	end
	if type(s.themeId) == "string" and (themeIds == nil or themeIds[s.themeId]) then
		out.themeId = s.themeId
	end
	return out
end

return Variants
