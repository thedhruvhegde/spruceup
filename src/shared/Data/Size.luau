--!strict
--[[
	Data/Size — JSON size estimate and budget checks (pure).

	DataStore values are stored as JSON, max 4 MiB per key (D-004). We keep
	profiles under a much smaller soft budget (economy.json profile.softMaxBytes)
	and refuse mutations that would cross it, with a friendly error code the
	UI can explain ("your gallery is full — delete a room to save this one").

	Size.estimate(value) -> bytes   upper-bound-ish JSON byte length
	Size.check(value, budget) -> (ok, bytes, errorCode?)  "over_budget" | "unserializable"
]]

local Size = {}

local function strLen(s: string): number
	-- quotes + raw bytes + one extra byte per escaped char; control chars
	-- become \u00XX (6 bytes).
	local n = 2 + #s
	for i = 1, #s do
		local b = string.byte(s, i)
		if b == 34 or b == 92 then
			n += 1
		elseif b < 32 then
			n += 5
		end
	end
	return n
end

local function numLen(v: number): number
	if v ~= v or v == math.huge or v == -math.huge then
		return -1
	end
	if v % 1 == 0 and math.abs(v) < 1e15 then
		return #string.format("%d", v)
	end
	return #string.format("%.17g", v)
end

local function isArray(t: { [any]: any }): boolean
	local n = 0
	for k in t do
		if type(k) ~= "number" then
			return false
		end
		n += 1
	end
	return n == #t
end

local function estimate(v: any, depth: number): number
	if depth > 64 then
		return -1
	end
	local t = type(v)
	if t == "nil" then
		return 4
	elseif t == "boolean" then
		return if v then 4 else 5
	elseif t == "number" then
		return numLen(v)
	elseif t == "string" then
		return strLen(v)
	elseif t == "table" then
		if getmetatable(v) ~= nil then
			return -1
		end
		local total = 2
		local count = 0
		local arr = isArray(v)
		for k, item in v do
			local sz = estimate(item, depth + 1)
			if sz < 0 then
				return -1
			end
			if not arr then
				if type(k) ~= "string" then
					return -1 -- mixed / numeric-keyed dictionaries don't serialise
				end
				sz += strLen(k) + 1
			end
			total += sz
			count += 1
		end
		if count > 1 then
			total += count - 1
		end
		return total
	end
	return -1 -- functions, userdata, threads
end

function Size.estimate(value: any): number
	return estimate(value, 0)
end

function Size.check(value: any, budget: number): (boolean, number, string?)
	local bytes = estimate(value, 0)
	if bytes < 0 then
		return false, bytes, "unserializable"
	end
	if bytes > budget then
		return false, bytes, "over_budget"
	end
	return true, bytes, nil
end

return Size
