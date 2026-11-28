--!strict
-- Auto-discovers every tests/**/*.spec.luau. A spec returns function(T).
-- Agents add specs in their own folders; nobody edits this file.
local fs = require("@lune/fs")
local process = require("@lune/process")
local T = require("./TinyTest")

local filter = process.args[1]
local specs: { string } = {}
local function walk(dir: string)
	for _, name in fs.readDir(dir) do
		local p = dir .. "/" .. name
		if fs.isDir(p) then
			walk(p)
		elseif string.sub(name, -10) == ".spec.luau" then
			table.insert(specs, p)
		end
	end
end
walk("tests")
table.sort(specs)

for _, p in specs do
	if filter == nil or string.find(p, filter, 1, true) then
		local modPath = "../" .. string.sub(p, 1, -6) -- relative to tests/
		local ok, suite = pcall(require, modPath)
		if not ok then
			T.failed += 1
			table.insert(T.failures, p .. " failed to load:\n    " .. tostring(suite))
		elseif type(suite) == "function" then
			suite(T)
		end
	end
end

for _, f in T.failures do
	print("FAIL " .. f)
end
print(`{#specs} spec files, {T.passed} passed, {T.failed} failed`)
process.exit(if T.failed == 0 then 0 else 1)
