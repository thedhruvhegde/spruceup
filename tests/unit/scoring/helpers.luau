--!strict
-- Shared helpers for scoring specs (not a spec itself).
local Config = require("../../../src/shared/Config")
local Fixtures = require("../../../tools/scoring-simulator/Fixtures")

local H = {}

function H.cfg(): any
	return Config.get("scoring")
end

function H.near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

function H.vote(voter: number, owner: number, stars: number, o: { [string]: any }?): any
	local opts = o or {}
	return {
		roundId = opts.roundId or "r1",
		voterUserId = voter,
		ownerUserId = owner,
		stars = stars,
		weight = opts.weight or 1,
		dwellSeconds = opts.dwell or 6,
		receivedAt = opts.at or 0,
	}
end

H.Fixtures = Fixtures

return H
