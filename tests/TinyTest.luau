--!strict
-- Minimal test harness for pure-Luau modules under Lune. Swap for Jest-Lua
-- once the Wally dependency is pinned (D-007); the describe/it/expect surface
-- is kept compatible.
local T = { passed = 0, failed = 0, failures = {} :: { string } }
local prefix: { string } = {}

function T.describe(name: string, fn: () -> ())
	table.insert(prefix, name)
	fn()
	table.remove(prefix)
end

function T.it(name: string, fn: () -> ())
	local full = table.concat(prefix, " > ") .. " > " .. name
	local ok, err = pcall(fn)
	if ok then
		T.passed += 1
	else
		T.failed += 1
		table.insert(T.failures, full .. "\n    " .. tostring(err))
	end
end

function T.expect(actual: any)
	return {
		toBe = function(expected: any)
			if actual ~= expected then
				error(`expected {tostring(expected)}, got {tostring(actual)}`, 2)
			end
		end,
		toBeTruthy = function()
			if not actual then
				error(`expected truthy, got {tostring(actual)}`, 2)
			end
		end,
		toBeFalsy = function()
			if actual then
				error(`expected falsy, got {tostring(actual)}`, 2)
			end
		end,
	}
end

return T
