--!strict
--[[
	tools/uisim/inspect.luau — debug one state: prints the laid-out nodes (rect, text, paint order,
	creation site) whose path contains a filter, plus that state's findings.

	  lune run tools/uisim/inspect -- <device> <scale> <stateId> [pathFilter]
	  e.g. lune run tools/uisim/inspect -- phone_landscape 1.5 settings Modal
]]
local process = require("@lune/process")
local ClientStub = require("./ClientStub")
local States = require("./States")
local Checks = require("./Checks")

local argv = table.clone(process.args)
if argv[1] == "--" then
	table.remove(argv, 1)
end
local device, scale, stateId, filter = argv[1], tonumber(argv[2]) or 1, argv[3], argv[4]
assert(device and stateId, "usage: inspect <device> <scale> <stateId> [pathFilter]")

for _, track in States.TRACKS do
	local found = false
	for _, st in track.states do
		if st.id == stateId then
			found = true
		end
	end
	if found then
		local cs = ClientStub.new({ device = device, textScale = scale, fixture = track.fixture })
		local pv = cs.fixture.invokes and cs.fixture.invokes.GetProfileView
		if pv and pv.settings then
			pv.settings.textScale = scale
			cs:_installDefaultHandlers()
		end
		if track.boot then
			track.boot(cs)
		end
		cs:boot()
		local h = States.helpers(cs)
		for _, st in track.states do
			local ok, err = pcall(st.run, h)
			if not ok then
				print("state error", st.id, err)
			end
			if st.id == stateId then
				break
			end
		end
		local L = cs:layout()
		for _, n in L.nodes do
			local p = Checks.path(n)
			if filter == nil or string.find(p, filter, 1, true) then
				local t = ""
				if n.text then
					t = string.format(
						" text=%q size=%d ink=[%d,%d %dx%d] box=%dx%d%s",
						n.text.str,
						n.text.size,
						n.text.x,
						n.text.y,
						n.text.w,
						n.text.h,
						n.text.box.w,
						n.text.box.h,
						if n.text.truncated then " TRUNC" else ""
					)
				end
				print(
					string.format(
						"#%d %s [%d,%d %dx%d]%s  @ %s",
						n.paint,
						p,
						n.x,
						n.y,
						n.w,
						n.h,
						t,
						table.concat(cs.sites[n.inst] or {}, " < ")
					)
				)
			end
		end
		print("--- findings")
		for _, f in Checks.run(L, { touch = cs.dev.touch, sites = cs.sites }) do
			print(f.severity, f.rule, f.msg, "@", f.site)
		end
		for _, e in cs:errorsAndWarnings() do
			print(e)
		end
		return
	end
end
error("unknown state " .. stateId)
