--!strict
--[[
	UI/Format — pure string formatting for HUD, tour and results.
	No Roblox APIs (runs under Lune).
]]

local Format = {}

-- 185 -> "3:05"; 9.2 -> "0:10" (always rounds UP so "0:00" only shows at the end).
function Format.clock(seconds: number): string
	if seconds ~= seconds or seconds <= 0 then
		return "0:00"
	end
	local s = math.ceil(seconds)
	if s >= 3600 then
		return string.format("%d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
	end
	return string.format("%d:%02d", s // 60, s % 60)
end

-- Short form for tight spaces: "4m", "45s".
function Format.short(seconds: number): string
	if seconds ~= seconds or seconds <= 0 then
		return "0s"
	end
	local s = math.ceil(seconds)
	if s >= 60 then
		return `{math.ceil(s / 60)}m`
	end
	return `{s}s`
end

-- "42/150"
function Format.count(n: number, cap: number): string
	return `{math.max(0, math.floor(n))}/{math.max(0, math.floor(cap))}`
end

-- 0..1 fraction of a cap used; >1 clamps.
function Format.capFraction(n: number, cap: number): number
	if cap <= 0 then
		return 1
	end
	return math.clamp(n / cap, 0, 1)
end

-- "near" when within 10% of the cap, "full" when at/over.
function Format.capLevel(n: number, cap: number): "ok" | "near" | "full"
	if n >= cap then
		return "full"
	elseif cap > 0 and n >= cap * 0.9 then
		return "near"
	end
	return "ok"
end

function Format.plural(n: number, one: string, many: string?): string
	if n == 1 then
		return `1 {one}`
	end
	return `{n} {many or (one .. "s")}`
end

-- "wall_decor" -> "Wall decor"; "sofa_round_cozy" -> "Sofa round cozy"
function Format.prettyId(id: string): string
	local s = string.gsub(id, "_", " ")
	return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2)
end

-- Truncates on UTF-8 boundaries, appending "…" when cut.
function Format.truncate(s: string, maxChars: number): string
	local len = utf8.len(s)
	if len == nil or len <= maxChars then
		return s
	end
	local cut = utf8.offset(s, maxChars) -- byte index of the maxChars-th char
	if cut == nil then
		return s
	end
	return string.sub(s, 1, cut - 1) .. "…"
end

-- "+120" / "-5" / "0"
function Format.delta(n: number): string
	local r = math.floor(n + 0.5)
	if r > 0 then
		return `+{r}`
	end
	return tostring(r)
end

-- 1.37 -> "×1.4"
function Format.multiplier(m: number): string
	return string.format("×%.1f", m)
end

-- Fills "{1}", "{2}" placeholders from args (used for Notice codes).
-- Case-insensitive de-duplication (first spelling wins) capped at `max`;
-- returns the kept labels and how many more there were (for a "+N" chip).
function Format.uniqueCapped(list: { string }, max: number): ({ string }, number)
	local seen: { [string]: boolean } = {}
	local uniq: { string } = {}
	for _, s in list do
		local k = string.lower(s)
		if s ~= "" and not seen[k] then
			seen[k] = true
			table.insert(uniq, s)
		end
	end
	local out = {}
	for i = 1, math.min(max, #uniq) do
		out[i] = uniq[i]
	end
	return out, math.max(0, #uniq - max)
end

-- Fills "{1}" (positional) and "{name}" (named) placeholders; missing
-- values become "" so a notice never shows raw braces.
function Format.template(tpl: string, args: { [any]: any }?): string
	if not args then
		return tpl
	end
	return (
		string.gsub(tpl, "{([%w_]+)}", function(k: string)
			local n = tonumber(k)
			local v = if n then args[n] else args[k]
			return if v == nil then "" else tostring(v)
		end)
	)
end

-- 1 -> "1st", 2 -> "2nd", 11 -> "11th"
function Format.ordinal(n: number): string
	local suffix = "th"
	local m100 = n % 100
	if m100 < 11 or m100 > 13 then
		local m10 = n % 10
		if m10 == 1 then
			suffix = "st"
		elseif m10 == 2 then
			suffix = "nd"
		elseif m10 == 3 then
			suffix = "rd"
		end
	end
	return `{n}{suffix}`
end

return Format
