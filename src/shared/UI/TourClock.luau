--!strict
--[[
	UI/TourClock — where the local player is in their (per-voter) tour schedule
	at server time `now` (pure). Slots are TourSlot-like {startsAt, endsAt, isOwn}.
]]

export type SlotLike = { startsAt: number, endsAt: number, isOwn: boolean?, token: string? }
export type State = {
	status: "waiting" | "room" | "final" | "empty",
	index: number?, -- 1-based slot index in startsAt order while status == "room"
	elapsed: number, -- seconds into the current slot
	progress: number, -- 0..1 through the current slot
	prefetch: number?, -- slot index that should be rendered now (next one)
}

local TourClock = {}

function TourClock.sorted(slots: { any }): { any }
	local list = table.clone(slots)
	table.sort(list, function(a: any, b: any): boolean
		return a.startsAt < b.startsAt
	end)
	return list
end

-- slots must be sorted by startsAt.
function TourClock.at(slots: { SlotLike }, now: number, prefetchSeconds: number): State
	if #slots == 0 then
		return { status = "empty", elapsed = 0, progress = 0 }
	end
	for i, s in slots do
		if now < s.startsAt then
			local pre = if s.startsAt - now <= prefetchSeconds then i else nil
			if i == 1 then
				return { status = "waiting", elapsed = 0, progress = 0, prefetch = pre }
			end
			-- in a gap between two slots: treat as the end of the previous one
			local prev = slots[i - 1]
			return {
				status = "room",
				index = i - 1,
				elapsed = now - prev.startsAt,
				progress = 1,
				prefetch = pre,
			}
		elseif now < s.endsAt then
			local span = s.endsAt - s.startsAt
			local nextSlot = slots[i + 1]
			local pre = if nextSlot and nextSlot.startsAt - now <= prefetchSeconds then i + 1 else nil
			return {
				status = "room",
				index = i,
				elapsed = now - s.startsAt,
				progress = if span > 0 then math.clamp((now - s.startsAt) / span, 0, 1) else 1,
				prefetch = pre,
			}
		end
	end
	return { status = "final", elapsed = 0, progress = 1 }
end

-- Tokens the player can still rate in the final window (not own, not yet rated).
function TourClock.unrated(slots: { SlotLike }, rated: { [string]: number }): { number }
	local out = {}
	for i, s in slots do
		if not s.isOwn and s.token and rated[s.token] == nil then
			table.insert(out, i)
		end
	end
	return out
end

return TourClock
