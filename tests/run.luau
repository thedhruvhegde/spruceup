--!strict
local process = require("@lune/process")
local T = require("./TinyTest")

local suites = {
	require("./unit/Guard.spec"),
	require("./unit/RateLimiter.spec"),
	require("./unit/Definitions.spec"),
}
for _, suite in suites do
	suite(T)
end

for _, f in T.failures do
	print("FAIL " .. f)
end
print(`{T.passed} passed, {T.failed} failed`)
process.exit(if T.failed == 0 then 0 else 1)
