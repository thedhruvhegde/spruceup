--!strict
--[[
	UI/Inventory/Tokenize — text normalisation for inventory search (pure).

	Tokenize.normalize(s) -> "lower case words"   (_ - / and punctuation become spaces)
	Tokenize.stem(word) -> word without a simple plural ("lamps" -> "lamp",
	  "benches" -> "bench", "glass" stays "glass")
	Tokenize.tokens(s) -> { word }   normalised, stemmed, unique, in order
	Tokenize.maxEdits(len) -> 0 (1-3 letters) | 1 (4-7) | 2 (8+)
	Tokenize.distance(a, b, max) -> number   edit distance (optimal string
	  alignment: insert, delete, substitute, swap two neighbours) with an
	  early exit: any distance above `max` is reported as max + 1. Runs in
	  O(len * (2 * max + 1)) using a diagonal band.
]]

local Tokenize = {}

function Tokenize.normalize(s: string?): string
	if type(s) ~= "string" then
		return ""
	end
	local t = string.lower(s)
	t = string.gsub(t, "[_%-/&,%.]", " ")
	t = string.gsub(t, "[^%w%s]", "")
	t = string.gsub(t, "%s+", " ")
	t = string.gsub(t, "^ ", "")
	t = string.gsub(t, " $", "")
	return t
end

function Tokenize.stem(w: string): string
	local n = #w
	if n > 4 then
		local tail3 = string.sub(w, -4)
		if tail3 == "ches" or tail3 == "shes" or tail3 == "sses" or string.sub(w, -3) == "xes" then
			return string.sub(w, 1, n - 2)
		end
		if string.sub(w, -3) == "ies" then
			return string.sub(w, 1, n - 3) .. "y"
		end
	end
	if n > 3 and string.sub(w, -1) == "s" and string.sub(w, -2) ~= "ss" and string.sub(w, -2) ~= "us" then
		return string.sub(w, 1, n - 1)
	end
	return w
end

function Tokenize.tokens(s: string?): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for w in string.gmatch(Tokenize.normalize(s), "%S+") do
		local t = Tokenize.stem(w)
		if not seen[t] then
			seen[t] = true
			table.insert(out, t)
		end
	end
	return out
end

function Tokenize.maxEdits(len: number): number
	if len < 4 then
		return 0
	elseif len < 8 then
		return 1
	end
	return 2
end

function Tokenize.distance(a: string, b: string, max: number): number
	local la, lb = #a, #b
	if math.abs(la - lb) > max then
		return max + 1
	end
	if a == b then
		return 0
	end
	if la == 0 or lb == 0 then
		return math.min(math.max(la, lb), max + 1)
	end
	local big = max + 1
	local prev2: { number } = table.create(lb + 1, big)
	local prev: { number } = table.create(lb + 1, big)
	local cur: { number } = table.create(lb + 1, big)
	for j = 0, math.min(lb, max) do
		prev[j + 1] = j
	end
	for i = 1, la do
		local lo = math.max(1, i - max)
		local hi = math.min(lb, i + max)
		for j = 1, lb + 1 do
			cur[j] = big
		end
		if i <= max then
			cur[1] = i
		end
		local rowMin = cur[1]
		local ca = string.byte(a, i)
		for j = lo, hi do
			local cost = if ca == string.byte(b, j) then 0 else 1
			local v = prev[j] + cost -- substitution (prev[j] is d[i-1][j-1])
			local del = prev[j + 1] + 1
			if del < v then
				v = del
			end
			local ins = cur[j] + 1
			if ins < v then
				v = ins
			end
			if
				i > 1
				and j > 1
				and ca == string.byte(b, j - 1)
				and string.byte(a, i - 1) == string.byte(b, j)
			then
				local tr = prev2[j - 1] + 1
				if tr < v then
					v = tr
				end
			end
			if v > big then
				v = big
			end
			cur[j + 1] = v
			if v < rowMin then
				rowMin = v
			end
		end
		if rowMin > max then
			return big
		end
		prev2, prev, cur = prev, cur, prev2
	end
	local d = prev[lb + 1]
	return if d > max then big else d
end

return Tokenize
