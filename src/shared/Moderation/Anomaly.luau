--!strict
--[[
	Anomaly — pure per-player counters over fixed windows.

	det:record(playerKey, kind, now, amount?) -> (flagged: boolean, count: number)
	  `flagged` is true exactly once per window, when the count first reaches
	  cfg.thresholds[kind]. Kinds without a threshold are counted, never flagged.
	det:flags(playerKey) -> number   total flags raised this session (trust input)
	det:forget(playerKey)

	Kinds used by Telemetry: the Net reject reasons ("bad_payload",
	"rate_limited", "unknown_remote", "wrong_direction") plus
	"placement_speed" (successful item-count growth per window, fed from
	Room.Changed — a human cannot sustain more than the threshold).
]]

export type Config = { windowSeconds: number, thresholds: { [string]: number } }

type Counter = { start: number, n: number, flagged: boolean }

export type Detector = {
	cfg: Config,
	counters: { [any]: { [string]: Counter } },
	totals: { [any]: number },
	record: (self: Detector, key: any, kind: string, now: number, amount: number?) -> (boolean, number),
	flags: (self: Detector, key: any) -> number,
	forget: (self: Detector, key: any) -> (),
}

local Anomaly = {}

local function record(self: Detector, key: any, kind: string, now: number, amount: number?): (boolean, number)
	local a = amount or 1
	if type(a) ~= "number" or a ~= a or a <= 0 then
		return false, 0
	end
	local perKey = self.counters[key]
	if perKey == nil then
		perKey = {}
		self.counters[key] = perKey
	end
	local c = perKey[kind]
	if c == nil or now - c.start >= self.cfg.windowSeconds or now < c.start then
		c = { start = now, n = 0, flagged = false }
		perKey[kind] = c
	end
	c.n += a
	local threshold = self.cfg.thresholds[kind]
	if threshold and not c.flagged and c.n >= threshold then
		c.flagged = true
		self.totals[key] = (self.totals[key] or 0) + 1
		return true, c.n
	end
	return false, c.n
end

local function flags(self: Detector, key: any): number
	return self.totals[key] or 0
end

local function forget(self: Detector, key: any)
	self.counters[key] = nil
	self.totals[key] = nil
end

function Anomaly.new(cfg: Config): Detector
	return {
		cfg = cfg,
		counters = {},
		totals = {},
		record = record,
		flags = flags,
		forget = forget,
	}
end

return Anomaly
