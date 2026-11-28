--!strict
--[[
	Data/Migrations — versioned profile upgrade chain (pure).

	A step is `steps[n] = function(data, now) -> data` and upgrades version n
	to n + 1. `Migrations.run` applies steps in order until the data reaches
	`target`, then reconciles with Schema defaults.

	Version 0 is the pre-release prototype shape:
	  { Coins = number, XP = number, Items = { itemId }, Rooms = { string }? }
	(also used for any record that has no `version` field at all).

	Data written by a NEWER build (version > target) is never touched: the
	caller must refuse to load it rather than overwrite it with older code.
]]
local Schema = require("./Schema")

export type Step = (data: { [string]: any }, now: number) -> { [string]: any }

local Migrations = {}

local function v0to1(old: { [string]: any }, now: number): { [string]: any }
	local p: { [string]: any } = Schema.new(now) :: any
	if type(old.Coins) == "number" and old.Coins >= 0 then
		p.coins = math.floor(old.Coins)
	end
	if type(old.XP) == "number" and old.XP >= 0 then
		p.xp = math.floor(old.XP)
	end
	if type(old.Items) == "table" then
		for _, id in old.Items do
			if type(id) == "string" then
				p.owned[id] = true
			end
		end
	end
	if type(old.Rooms) == "table" then
		for _, encoded in old.Rooms do
			if type(encoded) == "string" then
				local id = "r" .. p.nextRoomId
				p.nextRoomId += 1
				table.insert(p.gallery, {
					id = id,
					name = "Saved room",
					encoded = encoded,
					savedAt = now,
					likes = 0,
				})
			end
		end
	end
	p.version = 1
	return p
end

Migrations.steps = {
	[0] = v0to1,
} :: { [number]: Step }

-- Returns (data, nil) or (nil, errorCode). Error codes:
--   "future_version"  data is newer than this build understands
--   "missing_step"    no migration registered for some version
--   "migration_failed" a step errored (message appended)
function Migrations.run(
	data: { [string]: any }?,
	now: number,
	steps: { [number]: Step }?,
	target: number?
): ({ [string]: any }?, string?)
	local chain = steps or Migrations.steps
	local goal = target or Schema.VERSION
	if data == nil then
		return Schema.new(now) :: any, nil
	end
	local cur: { [string]: any } = data
	local v = if type(cur.version) == "number" then cur.version else 0
	if v > goal then
		return nil, "future_version"
	end
	while v < goal do
		local step = chain[v]
		if step == nil then
			return nil, "missing_step"
		end
		local ok, res = pcall(step, cur, now)
		if not ok or type(res) ~= "table" then
			return nil, "migration_failed: " .. tostring(res)
		end
		cur = res
		v += 1
		cur.version = v
	end
	if goal == Schema.VERSION then
		Schema.reconcile(cur, now)
	end
	return cur, nil
end

return Migrations
