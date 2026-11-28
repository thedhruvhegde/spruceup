--!strict
--[[
	Round/Schedule — per-voter blind tour schedules (pure). See decisions D on
	tokens: every (voter, room) pair gets its own freshly drawn token, so a
	token says nothing about the author and two voters' tokens for the same
	room cannot be linked.

	Schedule.build(voters, rooms, startAt, perRoom, rng, opts?) -> Schedules
	  voters   { UserId }  builders AND spectators (spectators vote at reduced weight)
	  rooms    { UserId }  room owners in the tour
	  startAt  server time the tour begins; slot i runs [startAt+(i-1)*perRoom, +perRoom)
	  rng      Rng (Round/Rng); used for the order shuffle and for tokens
	  opts     { tokenLength: number?, finalWindow: number?, tokenRng: Rng? }
	Every voter sees every room once (their own included, flagged isOwn) in an
	independently shuffled order. All voters' slot i share the same clock, so
	the tour stays in sync; only the order differs.

	Schedule.index(schedules) -> { [UserId]: { [token]: Slot } }
	Schedule.endsAt(roomCount, startAt, perRoom, finalWindow) -> number
]]

local Rng = require("./Rng")

export type Slot = {
	token: string,
	ownerUserId: number,
	startsAt: number,
	endsAt: number,
	voteClosesAt: number, -- end of the final vote window (re-votes allowed until then)
	isOwn: boolean,
}

export type Schedules = { [number]: { Slot } }

export type Options = {
	tokenLength: number?,
	finalWindow: number?,
	tokenRng: Rng.Rng?,
}

local Schedule = {}

local DEFAULT_TOKEN_LENGTH = 16
local MAX_TOKEN_LENGTH = 32 -- Guard.token

function Schedule.endsAt(roomCount: number, startAt: number, perRoom: number, finalWindow: number): number
	return startAt + roomCount * perRoom + finalWindow
end

function Schedule.build(
	voters: { number },
	rooms: { number },
	startAt: number,
	perRoom: number,
	rng: Rng.Rng,
	opts: Options?
): Schedules
	local o: Options = opts or {}
	local len = math.clamp(o.tokenLength or DEFAULT_TOKEN_LENGTH, 8, MAX_TOKEN_LENGTH)
	local tokenRng = o.tokenRng or rng
	local closesAt = Schedule.endsAt(#rooms, startAt, perRoom, o.finalWindow or 0)

	local used: { [string]: boolean } = {}
	local function freshToken(): string
		while true do
			local t = Rng.token(tokenRng, len)
			if not used[t] then
				used[t] = true
				return t
			end
		end
	end

	local out: Schedules = {}
	local seen: { [number]: boolean } = {}
	for _, voter in voters do
		if not seen[voter] then
			seen[voter] = true
			local order = Rng.shuffle(table.clone(rooms), rng)
			local slots: { Slot } = {}
			for i, owner in order do
				local s = startAt + (i - 1) * perRoom
				slots[i] = {
					token = freshToken(),
					ownerUserId = owner,
					startsAt = s,
					endsAt = s + perRoom,
					voteClosesAt = closesAt,
					isOwn = owner == voter,
				}
			end
			out[voter] = slots
		end
	end
	return out
end

function Schedule.index(schedules: Schedules): { [number]: { [string]: Slot } }
	local idx: { [number]: { [string]: Slot } } = {}
	for voter, slots in schedules do
		local m: { [string]: Slot } = {}
		for _, s in slots do
			m[s.token] = s
		end
		idx[voter] = m
	end
	return idx
end

return Schedule
