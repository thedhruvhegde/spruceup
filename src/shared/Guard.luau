--!strict
--[[
	Guard — tiny runtime schema checker for remote payloads.

	Every RemoteEvent/RemoteFunction declares a Guard schema in
	Remotes/Definitions. The server Net layer runs the schema BEFORE any service
	sees the payload; a failing payload is dropped, counted against the
	player's anomaly score, and never reaches gameplay code.

	Schemas reject: wrong types, NaN/inf, non-integers where integers are
	required, out-of-range numbers, over-long strings, unknown keys, oversized
	arrays and anything with a metatable (exploit clients can send those via
	some serializers; we never accept them).
]]

export type Check = (value: any, path: string) -> (boolean, string?)

local Guard = {}

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function Guard.number(min: number, max: number): Check
	return function(v, path)
		if not isFiniteNumber(v) then
			return false, path .. ": expected finite number"
		end
		if v < min or v > max then
			return false, `{path}: {v} out of range [{min}, {max}]`
		end
		return true, nil
	end
end

function Guard.int(min: number, max: number): Check
	return function(v, path)
		if not isFiniteNumber(v) or v % 1 ~= 0 then
			return false, path .. ": expected integer"
		end
		if v < min or v > max then
			return false, `{path}: {v} out of range [{min}, {max}]`
		end
		return true, nil
	end
end

function Guard.boolean(): Check
	return function(v, path)
		if type(v) ~= "boolean" then
			return false, path .. ": expected boolean"
		end
		return true, nil
	end
end

function Guard.string(maxLen: number, pattern: string?): Check
	return function(v, path)
		if type(v) ~= "string" then
			return false, path .. ": expected string"
		end
		if #v > maxLen then
			return false, `{path}: string longer than {maxLen}`
		end
		-- Invalid UTF-8 can't be stored in DataStores; one bad byte would poison
		-- every later profile save (QA W2-01). Reject it at the network boundary.
		if utf8.len(v) == nil then
			return false, path .. ": invalid UTF-8"
		end
		if pattern and not string.match(v, pattern) then
			return false, path .. ": string does not match pattern"
		end
		return true, nil
	end
end

-- snake_case ids shared by items, themes, templates, stamps
Guard.id = Guard.string(64, "^[a-z][a-z0-9_]*$")
Guard.hexColor = Guard.string(7, "^#%x%x%x%x%x%x$")
Guard.token = Guard.string(32, "^[A-Za-z0-9]+$")

function Guard.enum(values: { string }): Check
	local set: { [string]: boolean } = {}
	for _, s in values do
		set[s] = true
	end
	return function(v, path)
		if type(v) ~= "string" or not set[v] then
			return false, path .. ": not an allowed value"
		end
		return true, nil
	end
end

function Guard.optional(inner: Check): Check
	return function(v, path)
		if v == nil then
			return true, nil
		end
		return inner(v, path)
	end
end

local function isPlainTable(v: any): boolean
	return type(v) == "table" and getmetatable(v) == nil
end

function Guard.array(inner: Check, maxLen: number): Check
	return function(v, path)
		if not isPlainTable(v) then
			return false, path .. ": expected array"
		end
		local n = 0
		for k in v do
			n += 1
			if type(k) ~= "number" or k % 1 ~= 0 or k < 1 then
				return false, path .. ": array has non-sequential key"
			end
		end
		if n ~= #v then
			return false, path .. ": array has holes"
		end
		if n > maxLen then
			return false, `{path}: array longer than {maxLen}`
		end
		for i = 1, n do
			local ok, err = inner(v[i], `{path}[{i}]`)
			if not ok then
				return false, err
			end
		end
		return true, nil
	end
end

-- Fixed-length numeric tuple, e.g. {x, y, paletteIndex}
local function anyValue(_v: any, _p: string): (boolean, string?)
	return true, nil
end

function Guard.tuple(checks: { Check }): Check
	local shape = Guard.array(anyValue, #checks)
	return function(v, path)
		local okArr, errArr = shape(v, path)
		if not okArr then
			return false, errArr
		end
		if #v ~= #checks then
			return false, `{path}: expected tuple of {#checks}`
		end
		for i, c in checks do
			local ok, err = c(v[i], `{path}[{i}]`)
			if not ok then
				return false, err
			end
		end
		return true, nil
	end
end

-- Map with string keys matching keyCheck and values matching valueCheck.
function Guard.map(keyCheck: Check, valueCheck: Check, maxEntries: number): Check
	return function(v, path)
		if not isPlainTable(v) then
			return false, path .. ": expected map"
		end
		local n = 0
		for k, val in v do
			n += 1
			if n > maxEntries then
				return false, `{path}: more than {maxEntries} entries`
			end
			local okK, errK = keyCheck(k, path .. ".<key>")
			if not okK then
				return false, errK
			end
			local okV, errV = valueCheck(val, `{path}.{k}`)
			if not okV then
				return false, errV
			end
		end
		return true, nil
	end
end

-- Struct: exact set of known fields; unknown fields are rejected.
function Guard.struct(fields: { [string]: Check }): Check
	return function(v, path)
		if not isPlainTable(v) then
			return false, path .. ": expected object"
		end
		for k in v do
			if type(k) ~= "string" or fields[k] == nil then
				return false, `{path}: unknown field {tostring(k)}`
			end
		end
		for name, check in fields do
			local ok, err = check(v[name], `{path}.{name}`)
			if not ok then
				return false, err
			end
		end
		return true, nil
	end
end

function Guard.empty(): Check
	return function(v, path)
		if v == nil then
			return true, nil
		end
		if not isPlainTable(v) or next(v) ~= nil then
			return false, path .. ": expected no payload"
		end
		return true, nil
	end
end

function Guard.validate(check: Check, value: any): (boolean, string?)
	return check(value, "payload")
end

return Guard
