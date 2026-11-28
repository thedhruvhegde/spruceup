--!strict
--[[
	TelemetrySchema — event whitelist + field sanitizer + batch buffer (pure).

	Events are brief §18 plus remote_rejected, round_phase, anomaly_flag,
	report_filed and moderation_hide. Every field is typed:
	  "number"  finite number (rounded to 3 decimals)
	  "boolean"
	  "id"      snake_case id  ^[a-z][a-z0-9_]*$  (<= 32 chars)
	  "name"    code identifier ^[A-Za-z][A-Za-z0-9_]*$ (<= 32 chars), e.g. a remote or phase
	Free text can never pass these patterns, so player text, names, chat and
	Guard failure details (which echo payload values) are structurally
	impossible to log. User ids are never fields: AnalyticsService receives
	the Player object directly and Studio prints omit it.

	TelemetrySchema.sanitize(event, fields) -> (ok, clean?, dropped)
	TelemetrySchema.newBuffer(maxEvents) -> buffer with :push(rec) -> boolean, :drain(n) -> {rec}
]]

export type FieldType = "number" | "boolean" | "id" | "name"
export type EventSpec = { fields: { [string]: FieldType }, value: string?, dims: { string }? }

local TelemetrySchema = {}

local ID = "^[a-z][a-z0-9_]*$"
local NAME = "^[A-Za-z][A-Za-z0-9_]*$"
local MAX_STR = 32

TelemetrySchema.events = {
	session_start = { fields = { platform = "id" }, dims = { "platform" } },
	round_join = { fields = { mode = "name", role = "id" }, dims = { "mode", "role" } },
	first_placement = { fields = { seconds = "number" }, value = "seconds" },
	items_per_minute = { fields = { value = "number", mode = "name" }, value = "value", dims = { "mode" } },
	theme_match_distribution = {
		fields = { themeId = "id", total = "number" },
		value = "total",
		dims = { "themeId" },
	},
	vote_cast = {
		fields = { stars = "number", dwell = "number", eligible = "boolean" },
		value = "dwell",
		dims = { "eligible" },
	},
	tour_abandon = { fields = { slotIndex = "number", slots = "number" }, value = "slotIndex" },
	store_view = { fields = { tab = "id" }, dims = { "tab" } },
	purchase = {
		fields = { productKey = "id", robux = "number", kind = "id" },
		value = "robux",
		dims = { "productKey", "kind" },
	},
	d1_return = { fields = {} },
	d7_return = { fields = {} },
	session_length = { fields = { seconds = "number" }, value = "seconds" },
	remote_rejected = { fields = { remote = "name", reason = "id" }, dims = { "remote", "reason" } },
	round_phase = {
		fields = {
			phase = "name",
			from = "name",
			to = "name",
			mode = "name",
			players = "number",
			builders = "number",
		},
		value = "builders",
		dims = { "to", "mode" },
	},
	-- emitted by Round/Controller (userId / roundId fields are dropped by design)
	tour_start = { fields = { rooms = "number", voters = "number" }, value = "rooms" },
	round_end = { fields = { mode = "name", entries = "number" }, value = "entries", dims = { "mode" } },
	round_presence = { fields = { role = "id", phase = "name" }, dims = { "role", "phase" } },
	round_leave = {
		fields = { phase = "name", wasBuilder = "boolean", keptRoom = "boolean", completeness = "number" },
		value = "completeness",
		dims = { "phase", "wasBuilder", "keptRoom" },
	},
	-- emitted by Scoring (userId / roundId / free-text reasons are dropped by design)
	theme_match = { fields = { total = "number" }, value = "total" },
	vote_flagged = { fields = {} },
	-- emitted by Economy / Store
	round_rewards = { fields = { coins = "number", xp = "number" }, value = "coins" },
	coin_purchase = { fields = { itemId = "id" }, dims = { "itemId" } },
	pass_purchase = { fields = { passKey = "id" }, dims = { "passKey" } },
	freeplay_enter = { fields = {} },
	freeplay_exit = { fields = {} },
	round_hook_error = { fields = { hook = "name" }, dims = { "hook" } },
	anomaly_flag = { fields = { kind = "id", count = "number" }, value = "count", dims = { "kind" } },
	report_filed = {
		fields = { target = "id", reason = "id", serverHidden = "boolean" },
		dims = { "target", "reason", "serverHidden" },
	},
	moderation_hide = { fields = { kind = "id", by = "id", scope = "id" }, dims = { "kind", "by", "scope" } },
} :: { [string]: EventSpec }

local function clean(t: FieldType, v: any): (boolean, any)
	if t == "number" then
		if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
			return false, nil
		end
		return true, math.round(v * 1000) / 1000
	elseif t == "boolean" then
		return type(v) == "boolean", v
	elseif t == "id" then
		return type(v) == "string" and #v <= MAX_STR and string.match(v, ID) ~= nil, v
	elseif t == "name" then
		return type(v) == "string" and #v <= MAX_STR and string.match(v, NAME) ~= nil, v
	end
	return false, nil
end

function TelemetrySchema.sanitize(event: any, fields: any): (boolean, { [string]: any }?, number)
	if type(event) ~= "string" then
		return false, nil, 0
	end
	local spec = TelemetrySchema.events[event]
	if spec == nil then
		return false, nil, 0
	end
	local out: { [string]: any } = {}
	local dropped = 0
	if type(fields) == "table" then
		for k, v in fields do
			local t = if type(k) == "string" then spec.fields[k] else nil
			if t == nil then
				dropped += 1
			else
				local ok, cv = clean(t, v)
				if ok then
					out[k] = cv
				else
					dropped += 1
				end
			end
		end
	end
	return true, out, dropped
end

export type Record = { event: string, fields: { [string]: any }, player: any }

export type Buffer = {
	items: { Record },
	max: number,
	dropped: number,
	push: (self: Buffer, rec: Record) -> boolean,
	drain: (self: Buffer, n: number) -> { Record },
	size: (self: Buffer) -> number,
}

local function push(self: Buffer, rec: Record): boolean
	if #self.items >= self.max then
		self.dropped += 1
		return false
	end
	table.insert(self.items, rec)
	return true
end

local function drain(self: Buffer, n: number): { Record }
	local take = math.min(n, #self.items)
	local out = table.move(self.items, 1, take, 1, {})
	local rest = table.move(self.items, take + 1, #self.items, 1, {})
	self.items = rest
	return out
end

local function size(self: Buffer): number
	return #self.items
end

function TelemetrySchema.newBuffer(maxEvents: number): Buffer
	return { items = {}, max = maxEvents, dropped = 0, push = push, drain = drain, size = size }
end

return TelemetrySchema
