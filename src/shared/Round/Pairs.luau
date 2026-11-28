--!strict
--[[
	Round/Pairs — duo pairing (pure).

	Pairs.make(ids, areFriends, rng) -> (pairs, solos)
	  ids         builders in join order
	  areFriends  (a, b) -> boolean   party / friend links (friends pair first)
	  rng         Rng for shuffling the rest
	  pairs       { {lead, partner} }  lead = the member who joined first
	  solos       { id }               the odd one out (at most one)
	Pairs.index(pairs) -> { [UserId]: lead }   every paired member -> lead
	Pairs.members(pairs) -> { [lead]: { UserId } }
]]

local Rng = require("./Rng")

local Pairs = {}

export type Pair = { number }

function Pairs.make(
	ids: { number },
	areFriends: ((number, number) -> boolean)?,
	rng: Rng.Rng
): ({ Pair }, { number })
	local order: { [number]: number } = {}
	for i, id in ids do
		order[id] = i
	end
	local taken: { [number]: boolean } = {}
	local pairs: { Pair } = {}
	local function pairUp(a: number, b: number)
		taken[a], taken[b] = true, true
		if order[a] < order[b] then
			table.insert(pairs, { a, b })
		else
			table.insert(pairs, { b, a })
		end
	end
	if areFriends ~= nil then
		for i, a in ids do
			if not taken[a] then
				for j = i + 1, #ids do
					local b = ids[j]
					if not taken[b] and b ~= a then
						local ok, friends = pcall(areFriends, a, b)
						if ok and friends then
							pairUp(a, b)
							break
						end
					end
				end
			end
		end
	end
	local rest: { number } = {}
	for _, id in ids do
		if not taken[id] then
			taken[id] = true
			table.insert(rest, id)
		end
	end
	Rng.shuffle(rest, rng)
	local solos: { number } = {}
	local i = 1
	while i + 1 <= #rest do
		pairUp(rest[i], rest[i + 1])
		i += 2
	end
	if i == #rest then
		table.insert(solos, rest[i])
	end
	return pairs, solos
end

function Pairs.index(pairs: { Pair }): { [number]: number }
	local out: { [number]: number } = {}
	for _, p in pairs do
		for _, id in p do
			out[id] = p[1]
		end
	end
	return out
end

function Pairs.members(pairs: { Pair }): { [number]: { number } }
	local out: { [number]: { number } } = {}
	for _, p in pairs do
		out[p[1]] = table.clone(p)
	end
	return out
end

return Pairs
