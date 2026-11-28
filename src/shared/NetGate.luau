--!strict
--[[
	NetGate — the pure part of the server network layer (no Roblox APIs), so
	the full gate pipeline is unit-testable and exploit-testable under Lune.

	gate:check(playerKey, remoteName, payload, phase, now) -> (ok, reasonCode)
	reason codes: "unknown_remote" | "wrong_direction" | "wrong_phase" |
	              "rate_limited" | "bad_payload"
]]
local Guard = require("./Guard")
local RateLimiter = require("./RateLimiter")

export type Gate = {
	defs: { [string]: any },
	limiters: { [string]: RateLimiter.RateLimiter },
	anomalies: { [any]: number },
	check: (
		self: Gate,
		playerKey: any,
		remote: string,
		payload: any,
		phase: string,
		now: number
	) -> (boolean, string?, string?),
	forgetPlayer: (self: Gate, playerKey: any) -> (),
}

local NetGate = {}

local function check(
	self: Gate,
	playerKey: any,
	remote: string,
	payload: any,
	phase: string,
	now: number
): (boolean, string?, string?)
	local def = self.defs[remote]
	if def == nil then
		self.anomalies[playerKey] = (self.anomalies[playerKey] or 0) + 1
		return false, "unknown_remote", nil
	end
	if def.direction ~= "ClientToServer" then
		self.anomalies[playerKey] = (self.anomalies[playerKey] or 0) + 1
		return false, "wrong_direction", nil
	end
	if def.phases then
		local allowed = false
		for _, p in def.phases do
			if p == phase then
				allowed = true
				break
			end
		end
		if not allowed then
			return false, "wrong_phase", nil -- common for laggy clients; not an anomaly
		end
	end
	if not self.limiters[remote]:allow(playerKey, now) then
		self.anomalies[playerKey] = (self.anomalies[playerKey] or 0) + 1
		return false, "rate_limited", nil
	end
	local ok, detail = Guard.validate(def.schema, payload)
	if not ok then
		self.anomalies[playerKey] = (self.anomalies[playerKey] or 0) + 1
		return false, "bad_payload", detail
	end
	return true, nil, nil
end

local function forgetPlayer(self: Gate, playerKey: any)
	for _, l in self.limiters do
		l:forget(playerKey)
	end
	self.anomalies[playerKey] = nil
end

function NetGate.new(defs: { [string]: any }): Gate
	local limiters = {}
	for name, def in defs do
		if def.direction == "ClientToServer" then
			limiters[name] = RateLimiter.new(def.rate)
		end
	end
	return {
		defs = defs,
		limiters = limiters,
		anomalies = {},
		check = check,
		forgetPlayer = forgetPlayer,
	}
end

return NetGate
