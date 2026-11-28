--!strict
--[[
	Round/ThemePicker — choose the Intermission theme vote and tally it (pure).

	ThemePicker.isAvailable(theme, today)          today = "YYYY-MM-DD" (UTC)
	  one-off window startsAt..endsAt (inclusive) AND, when present, the yearly
	  `recurring` window {month, dayFrom, monthTo?, dayTo} (inclusive, UTC). A
	  recurring window whose end is before its start wraps over New Year
	  (e.g. Dec 20 -> Jan 6).
	ThemePicker.inRecurring(rec, today) -> boolean
	ThemePicker.pick(themes, opts)    -> { ThemeDef }  up to opts.count choices
	  * only themes whose `availability` window contains today (inclusive);
	  * themes among the last `recentWindow` entries of opts.recent are avoided,
	    re-admitted oldest-first only when too few themes remain;
	  * choices spread across difficulties and templates ("templates rotate by
	    prompt difficulty"), and a template used last round is de-prioritised;
	  * ties are broken by the injected rng, so equal themes are equally likely;
	  * returned easiest first.
	ThemePicker.vote(ballot, voter, choice, count) -> boolean   last vote wins
	ThemePicker.tally(ballot, count, rng) -> (winnerIndex, counts)   ties random
	ThemePicker.sizeFor(difficulty, cfg) -> "S" | "M" | "L"
	ThemePicker.templateFor(theme, templates, fallback) -> TemplateId
]]

local Rng = require("./Rng")
local Types = require("../Types")

type ThemeDef = Types.ThemeDef

export type PickOptions = {
	today: string,
	count: number,
	rng: Rng.Rng,
	recent: { string }?, -- theme ids played, oldest first
	recentWindow: number?,
	lastTemplate: string?,
}

export type Ballot = { [any]: number }

export type SizeConfig = {
	sizeByDifficulty: { [string]: string }?,
	defaultSize: string?,
}

local ThemePicker = {}

local function datePart(s: string?): string?
	if s == nil or s == "" then
		return nil
	end
	return string.sub(s, 1, 10)
end

export type Recurring = { month: number, dayFrom: number, dayTo: number, monthTo: number? }

function ThemePicker.inRecurring(rec: Recurring, today: string): boolean
	local m = tonumber(string.sub(today, 6, 7))
	local d = tonumber(string.sub(today, 9, 10))
	if m == nil or d == nil or type(rec.month) ~= "number" then
		return false
	end
	local startKey = rec.month * 100 + (rec.dayFrom or 1)
	local endKey = (rec.monthTo or rec.month) * 100 + (rec.dayTo or 31)
	local key = (m :: number) * 100 + (d :: number)
	if startKey <= endKey then
		return key >= startKey and key <= endKey
	end
	return key >= startKey or key <= endKey -- wraps over New Year
end

function ThemePicker.isAvailable(theme: ThemeDef, today: string): boolean
	local a = theme.availability
	if a == nil then
		return true
	end
	local d = string.sub(today, 1, 10)
	local from = datePart(a.startsAt)
	local to = datePart(a.endsAt)
	if from and d < from then
		return false
	end
	if to and d > to then
		return false
	end
	if a.recurring ~= nil and not ThemePicker.inRecurring(a.recurring :: Recurring, d) then
		return false
	end
	return true
end

local function sortedIds(themes: { [string]: ThemeDef }): { string }
	local ids = {}
	for id in themes do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

function ThemePicker.pick(themes: { [string]: ThemeDef }, opts: PickOptions): { ThemeDef }
	local recent = opts.recent or {}
	local window = opts.recentWindow or 0
	-- recency rank: 1 = played longest ago within the window, higher = more recent
	local recency: { [string]: number } = {}
	local first = math.max(1, #recent - window + 1)
	for i = first, #recent do
		recency[recent[i]] = i - first + 1
	end

	local fresh: { ThemeDef } = {}
	local stale: { ThemeDef } = {}
	for _, id in sortedIds(themes) do
		local t = themes[id]
		if ThemePicker.isAvailable(t, opts.today) then
			if recency[id] then
				table.insert(stale, t)
			else
				table.insert(fresh, t)
			end
		end
	end
	Rng.shuffle(fresh, opts.rng)
	if #fresh < opts.count then
		Rng.shuffle(stale, opts.rng)
		table.sort(stale, function(a: ThemeDef, b: ThemeDef): boolean
			return recency[a.id] < recency[b.id]
		end)
		for _, t in stale do
			if #fresh >= opts.count then
				break
			end
			table.insert(fresh, t)
		end
	end

	local chosen: { ThemeDef } = {}
	local usedDifficulty: { [number]: boolean } = {}
	local usedTemplate: { [string]: boolean } = {}
	local taken: { [number]: boolean } = {}
	for _ = 1, math.min(opts.count, #fresh) do
		local bestIdx, bestScore = 0, -math.huge
		for i, t in fresh do
			if not taken[i] then
				local score = 0
				if not usedDifficulty[t.difficulty] then
					score += 2
				end
				if not usedTemplate[t.template] then
					score += 1
				end
				if opts.lastTemplate ~= nil and t.template == opts.lastTemplate then
					score -= 2
				end
				if score > bestScore then
					bestIdx, bestScore = i, score
				end
			end
		end
		taken[bestIdx] = true
		local t = fresh[bestIdx]
		usedDifficulty[t.difficulty] = true
		usedTemplate[t.template] = true
		table.insert(chosen, t)
	end
	table.sort(chosen, function(a: ThemeDef, b: ThemeDef): boolean
		return a.difficulty < b.difficulty
	end)
	return chosen
end

function ThemePicker.vote(ballot: Ballot, voter: any, choice: number, count: number): boolean
	if type(choice) ~= "number" or choice ~= math.floor(choice) or choice < 1 or choice > count then
		return false
	end
	ballot[voter] = choice -- last vote wins
	return true
end

function ThemePicker.tally(ballot: Ballot, count: number, rng: Rng.Rng): (number, { number })
	local counts: { number } = {}
	for i = 1, count do
		counts[i] = 0
	end
	for _, c in ballot do
		if c >= 1 and c <= count then
			counts[c] += 1
		end
	end
	local best = -1
	local tied: { number } = {}
	for i = 1, count do
		if counts[i] > best then
			best = counts[i]
			tied = { i }
		elseif counts[i] == best then
			table.insert(tied, i)
		end
	end
	if #tied == 0 then
		return 0, counts
	end
	return tied[rng(1, #tied)], counts
end

function ThemePicker.sizeFor(difficulty: number, cfg: SizeConfig): string
	local m = cfg.sizeByDifficulty
	local s = if m then m[tostring(difficulty)] else nil
	return s or cfg.defaultSize or "M"
end

function ThemePicker.templateFor(theme: ThemeDef, templates: { [string]: any }, fallback: string): string
	if templates[theme.template] ~= nil then
		return theme.template
	end
	return fallback
end

return ThemePicker
