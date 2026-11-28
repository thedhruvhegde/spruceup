--!nocheck
--[[
	windows_export — runs Decor/Windows.spec (the in-game window spec) for a list
	of finishes and openings so the Blender showcase draws the same windows.

	  ~/.cargo/bin/lune run tools/art/windows_export.luau <request.json> <out.json>

	request: [{ key, finish = WindowFinish, opening = { width, height, sill, wallThickness } }]
	out:     { [key] = Spec } (Windows.spec parts in opening-local space)
]]
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local process = require("@lune/process")

local Config = require("../../src/shared/Config")
local Windows = require("../../src/shared/Decor/Windows")

local req = serde.decode("json", fs.readFile(process.args[1]))
local wcfg, mcfg = Config.get("windows"), Config.get("materials")
local out = {}
for _, r in req do
	local finish = Windows.validate(r.finish, wcfg, r.finish.style == "skylight")
	assert(finish, "invalid finish for " .. r.key)
	out[r.key] = Windows.spec(finish, r.opening, wcfg, mcfg)
end
fs.writeFile(process.args[2], serde.encode("json", out, false))
print(`windows_export: {#req} windows -> {process.args[2]}`)
