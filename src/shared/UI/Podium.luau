--!strict
--[[
	UI/Podium — results screen helpers (pure): podium arrangement, own entry,
	highlight reel picks, wallet deltas and Fair Judge tips.
]]

export type EntryLike = { ownerUserId: number, rank: number, roomName: string? }
export type Tip = { below: number, text: string }
export type Wallet = { coins: number?, xp: number?, level: number? }

local Podium = {}

-- Sorted by rank; ties keep server order (the server already tie-broke).
function Podium.ranked(entries: { EntryLike }): { EntryLike }
	local list = table.clone(entries)
	table.sort(list, function(a: EntryLike, b: EntryLike): boolean
		return a.rank < b.rank
	end)
	return list
end

-- Places for the podium in display order (e.g. {2, 1, 3} => 2nd left, 1st centre).
-- Missing places (fewer than 3 entries) are skipped.
function Podium.arrange(entries: { EntryLike }, order: { number }): { { place: number, entry: EntryLike } }
	local ranked = Podium.ranked(entries)
	local out = {}
	for _, place in order do
		local e = ranked[place]
		if e then
			table.insert(out, { place = place, entry = e })
		end
	end
	return out
end

function Podium.find(entries: { EntryLike }, userId: number): EntryLike?
	for _, e in entries do
		if e.ownerUserId == userId then
			return e
		end
	end
	return nil
end

-- Winner then runner-up user ids for the highlight reel.
function Podium.reel(entries: { EntryLike }, count: number): { number }
	local out = {}
	for i, e in Podium.ranked(entries) do
		if i > count then
			break
		end
		table.insert(out, e.ownerUserId)
	end
	return out
end

function Podium.walletDelta(before: Wallet?, after: Wallet?): { coins: number, xp: number, levelUp: boolean }
	local b: Wallet = before or {}
	local a: Wallet = after or {}
	return {
		coins = math.max(0, (a.coins or 0) - (b.coins or a.coins or 0)),
		xp = math.max(0, (a.xp or 0) - (b.xp or a.xp or 0)),
		levelUp = (a.level or 0) > (b.level or a.level or 0),
	}
end

-- Tips are sorted by `below`; the first whose threshold exceeds the multiplier wins.
function Podium.judgeTip(tips: { Tip }, multiplier: number): string
	local list = table.clone(tips)
	table.sort(list, function(a: Tip, b: Tip): boolean
		return a.below < b.below
	end)
	for _, t in list do
		if multiplier < t.below then
			return t.text
		end
	end
	return if #list > 0 then list[#list].text else ""
end

-- 0..1 fill for the multiplier bar (1.0 .. cap).
function Podium.multiplierFill(multiplier: number, cap: number): number
	if cap <= 1 then
		return 1
	end
	return math.clamp((multiplier - 1) / (cap - 1), 0, 1)
end

return Podium
