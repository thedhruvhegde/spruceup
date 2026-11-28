--!strict
--[[
	Round/Roster — who builds, who spectates, whose room survives (pure).

	Lifecycle per round
	  Intermission   everyone present (not in Freeplay) is "pending".
	  lockIn()       at Briefing: the first `maxBuilders` pending players, by join
	                 order, become builders; the rest spectate.
	  join() later   late joiners spectate and become pending at the next reset().
	  leave()        a builder leaving during Briefing/Build/Practice keeps their
	                 room only if completeness >= leaveKeepsRoomIfCompleteness
	                 (completeness is supplied lazily by the caller). From Lockout
	                 on the room is already submitted and is kept.
	  reset()        at Intermission: unlock, drop departed rooms, all present pending.

	Ids are UserIds (numbers); bots use negative ids.
]]

export type Role = "pending" | "builder" | "spectator" | "freeplay"

export type Roster = {
	order: { number }, -- present players in join order
	present: { [number]: boolean },
	builders: { [number]: boolean },
	spectators: { [number]: boolean },
	freeplay: { [number]: boolean },
	keptRooms: { [number]: boolean }, -- builders who left but whose room stays in the round
	locked: boolean,
}

export type LeaveConfig = { leaveKeepsRoomIfCompleteness: number }

export type LeaveResult = { wasBuilder: boolean, keepRoom: boolean, completeness: number? }

local Roster = {}

function Roster.new(): Roster
	return {
		order = {},
		present = {},
		builders = {},
		spectators = {},
		freeplay = {},
		keptRooms = {},
		locked = false,
	}
end

function Roster.role(r: Roster, id: number): Role?
	if not r.present[id] then
		return nil
	elseif r.freeplay[id] then
		return "freeplay"
	elseif r.builders[id] then
		return "builder"
	elseif r.spectators[id] then
		return "spectator"
	end
	return "pending"
end

function Roster.join(r: Roster, id: number): Role
	if not r.present[id] then
		r.present[id] = true
		table.insert(r.order, id)
	end
	if r.freeplay[id] then
		return "freeplay"
	end
	if r.locked and not r.builders[id] then
		r.spectators[id] = true
		return "spectator"
	end
	return if r.builders[id] then "builder" else "pending"
end

local function pending(r: Roster): { number }
	local out = {}
	for _, id in r.order do
		if not r.freeplay[id] and not r.builders[id] and not r.spectators[id] then
			table.insert(out, id)
		end
	end
	return out
end

-- Builders the next lockIn would produce (used for the Practice decision).
function Roster.eligibleCount(r: Roster, maxBuilders: number): number
	if r.locked then
		local n = 0
		for _ in r.builders do
			n += 1
		end
		return n
	end
	return math.min(#pending(r), maxBuilders)
end

-- `groupOf` (optional, the party queue): id -> its party members. A party is
-- placed as a whole, in the join order of its first member: it builds if all
-- its pending members fit under the cap, otherwise it spectates together
-- (unless nobody builds yet, then it fills the cap in join order).
function Roster.lockIn(
	r: Roster,
	maxBuilders: number,
	groupOf: ((id: number) -> { number })?
): ({ number }, { number })
	local builders, spectators = {}, {}
	local list = pending(r)
	local isPending: { [number]: boolean } = {}
	for _, id in list do
		isPending[id] = true
	end
	local done: { [number]: boolean } = {}
	for _, id in list do
		if not done[id] then
			local group = { id }
			if groupOf ~= nil then
				local ok, g = pcall(groupOf, id)
				if ok and type(g) == "table" then
					group = {}
					for _, m in list do -- join order
						if table.find(g, m) and isPending[m] and not done[m] then
							table.insert(group, m)
						end
					end
					if not table.find(group, id) then
						table.insert(group, 1, id)
					end
				end
			end
			local takeAll = #builders + #group <= maxBuilders or #builders == 0
			for _, m in group do
				done[m] = true
				if takeAll and #builders < maxBuilders then
					r.builders[m] = true
					table.insert(builders, m)
				else
					r.spectators[m] = true
					table.insert(spectators, m)
				end
			end
		end
	end
	r.locked = true
	return builders, spectators
end

-- Promote a present spectator to builder (party join during Briefing).
function Roster.promote(r: Roster, id: number): boolean
	if not r.present[id] or r.freeplay[id] or r.builders[id] then
		return false
	end
	r.spectators[id] = nil
	r.builders[id] = true
	return true
end

function Roster.leave(
	r: Roster,
	id: number,
	phase: string,
	completeness: (() -> number)?,
	cfg: LeaveConfig
): LeaveResult
	if not r.present[id] then
		return { wasBuilder = false, keepRoom = false }
	end
	r.present[id] = nil
	local idx = table.find(r.order, id)
	if idx then
		table.remove(r.order, idx)
	end
	r.spectators[id] = nil
	r.freeplay[id] = nil
	if not r.builders[id] then
		return { wasBuilder = false, keepRoom = false }
	end
	r.builders[id] = nil

	local keep: boolean
	local c: number? = nil
	if phase == "Lockout" or phase == "Tour" or phase == "Results" then
		keep = true
	elseif phase == "Intermission" then
		keep = false
	else -- Briefing / Build / Practice
		local ok, v = pcall(completeness or function()
			return 0
		end)
		c = if ok and type(v) == "number" then v else 0
		keep = (c :: number) >= cfg.leaveKeepsRoomIfCompleteness
	end
	if keep then
		r.keptRooms[id] = true
	end
	return { wasBuilder = true, keepRoom = keep, completeness = c }
end

function Roster.reset(r: Roster)
	table.clear(r.builders)
	table.clear(r.spectators)
	table.clear(r.keptRooms)
	r.locked = false
end

-- Enter/leave Freeplay. Builders of a running round can't switch until it ends.
function Roster.setFreeplay(r: Roster, id: number, on: boolean): (boolean, string?)
	if not r.present[id] then
		return false, "not_present"
	end
	if on then
		if r.builders[id] then
			return false, "in_round"
		end
		r.spectators[id] = nil
		r.freeplay[id] = true
	else
		if not r.freeplay[id] then
			return true, nil
		end
		r.freeplay[id] = nil
		if r.locked then
			r.spectators[id] = true
		end
	end
	return true, nil
end

local function sortedKeys(...: { [number]: boolean }): { number }
	local seen: { [number]: boolean } = {}
	local out = {}
	for _, set in { ... } do
		for id in set do
			if not seen[id] then
				seen[id] = true
				table.insert(out, id)
			end
		end
	end
	table.sort(out)
	return out
end

-- Rooms that belong in this round's tour: present builders plus kept rooms.
function Roster.roomOwners(r: Roster): { number }
	return sortedKeys(r.builders, r.keptRooms)
end

-- Present builders and spectators (Freeplay players don't tour or vote).
function Roster.voters(r: Roster): { number }
	return sortedKeys(r.builders, r.spectators)
end

function Roster.list(r: Roster, role: Role): { number }
	local out = {}
	for _, id in r.order do
		if Roster.role(r, id) == role then
			table.insert(out, id)
		end
	end
	return out
end

return Roster
