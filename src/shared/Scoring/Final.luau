--!strict
--[[
	Scoring/Final — final score and ranking (brief §11 + §11.1 step 8), pure.

	Final.score(peer, themeMatchTotal, craftTotal, cfg) -> 0..100
	Final.rank(entries, cfg) -> {RoundEntry}
	  Fills finalScore and rank, sorts best first. Tie-break order comes from
	  cfg.tieBreak (default themeMatch, craft, submittedAt); ownerUserId is the
	  last resort so the order is always deterministic. Equal finalScores
	  (within 1e-6) are treated as ties.
]]

local Types = require("../Types")
local Stats = require("./Stats")

type RoundEntry = Types.RoundEntry

local Final = {}

local EPS = 1e-6

function Final.score(peer: number, themeMatch: number, craft: number, cfg: any): number
	local w = assert(cfg and cfg.weights, "Final: cfg.weights missing")
	return Stats.clamp(w.peer * peer + w.themeMatch * themeMatch + w.craft * craft, 0, 100)
end

local function keyOf(e: RoundEntry, k: string): (number, boolean)
	-- returns value, higherIsBetter
	if k == "themeMatch" then
		return e.themeMatch.total, true
	elseif k == "craft" then
		return e.craft.total, true
	elseif k == "submittedAt" then
		return e.submittedAt, false
	elseif k == "peer" then
		return e.peerScore, true
	end
	error("Final: unknown tieBreak key " .. k)
end

function Final.rank(entries: { RoundEntry }, cfg: any): { RoundEntry }
	local order: { string } = cfg.tieBreak or { "themeMatch", "craft", "submittedAt" }
	local out = table.clone(entries)
	for _, e in out do
		e.finalScore = Final.score(e.peerScore, e.themeMatch.total, e.craft.total, cfg)
	end
	table.sort(out, function(a: RoundEntry, b: RoundEntry): boolean
		if math.abs(a.finalScore - b.finalScore) > EPS then
			return a.finalScore > b.finalScore
		end
		for _, k in order do
			local va, hi = keyOf(a, k)
			local vb = keyOf(b, k)
			if math.abs(va - vb) > EPS then
				if hi then
					return va > vb
				end
				return va < vb
			end
		end
		return a.ownerUserId < b.ownerUserId
	end)
	for i, e in out do
		e.rank = i
	end
	return out
end

return Final
