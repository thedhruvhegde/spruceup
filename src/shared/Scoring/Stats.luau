--!strict
--[[
	Scoring/Stats — small deterministic statistics helpers shared by the
	scoring modules, the simulator and the theme linter. Pure Luau.
]]

local Stats = {}

function Stats.mean(xs: { number }): number
	local n = #xs
	if n == 0 then
		return 0
	end
	local s = 0
	for _, x in xs do
		s += x
	end
	return s / n
end

-- Population standard deviation.
function Stats.sd(xs: { number }): number
	local n = #xs
	if n < 2 then
		return 0
	end
	local m = Stats.mean(xs)
	local s = 0
	for _, x in xs do
		s += (x - m) * (x - m)
	end
	return math.sqrt(s / n)
end

function Stats.clamp(x: number, lo: number, hi: number): number
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

-- Average ranks (1-based); ties share the mean of their rank positions.
function Stats.ranks(xs: { number }): { number }
	local n = #xs
	local idx: { number } = {}
	for i = 1, n do
		idx[i] = i
	end
	table.sort(idx, function(a: number, b: number): boolean
		if xs[a] == xs[b] then
			return a < b
		end
		return xs[a] < xs[b]
	end)
	local out: { number } = table.create(n, 0)
	local i = 1
	while i <= n do
		local j = i
		while j < n and xs[idx[j + 1]] == xs[idx[i]] do
			j += 1
		end
		local r = (i + j) / 2
		for k = i, j do
			out[idx[k]] = r
		end
		i = j + 1
	end
	return out
end

-- Pearson correlation; nil when either side has (near) zero variance or n < 2.
function Stats.pearson(xs: { number }, ys: { number }): number?
	local n = #xs
	if n < 2 or #ys ~= n then
		return nil
	end
	local mx, my = Stats.mean(xs), Stats.mean(ys)
	local sxy, sxx, syy = 0, 0, 0
	for i = 1, n do
		local dx, dy = xs[i] - mx, ys[i] - my
		sxy += dx * dy
		sxx += dx * dx
		syy += dy * dy
	end
	if sxx < 1e-12 or syy < 1e-12 then
		return nil
	end
	return sxy / math.sqrt(sxx * syy)
end

-- Spearman rank correlation with average ranks for ties.
function Stats.spearman(xs: { number }, ys: { number }): number?
	if #xs ~= #ys then
		return nil
	end
	return Stats.pearson(Stats.ranks(xs), Stats.ranks(ys))
end

-- Sorted copy of the keys of a number-keyed map (deterministic iteration).
function Stats.sortedKeys<V>(map: { [number]: V }): { number }
	local keys = {}
	for k in map do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys
end

function Stats.sortedStringKeys<V>(map: { [string]: V }): { string }
	local keys = {}
	for k in map do
		table.insert(keys, k)
	end
	table.sort(keys)
	return keys
end

return Stats
