--!strict
--[[
	tools/uisim/Runner.luau — the lint matrix: devices x text scales x tracks/states.

	  local r = Runner.run({ devices?, scales?, stateFilter?, screens?, log? })
	  r.cases      -- { device, scale, track, state, findings, errors, nodes }
	  r.groups     -- unique findings (rule + creation site + message shape), with where they occur
	  Runner.report(r) -> markdown
]]
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local ClientStub = require("./ClientStub")
local States = require("./States")
local Checks = require("./Checks")
local Render = require("./render_html")

local Runner = {}

Runner.DEVICES = { "phone_small", "phone_portrait", "phone_landscape", "tablet", "laptop", "desktop" }
Runner.SCALES = { 1.0, 1.5 }
Runner.SCREEN_DEVICES = { phone_landscape = "landscape", phone_portrait = "portrait" }

local SEV_ORDER = { HIGH = 1, MEDIUM = 2, LOW = 3, INFO = 4 }

-- room renders used as backdrops for the screenshots (composited behind the UI)
local BACKDROPS = {
	lobby_theme_vote = "docs/art/showcase/cabin.png",
	briefing = "docs/art/showcase/attic.png",
	tour = "docs/snapshots/rooms/wizard_study_corner.png",
	results = "docs/art/showcase/bakery.png",
	lobby_next_round = "docs/art/showcase/greenhouse.png",
	standings = "docs/art/showcase/space.png",
	host_settings = "docs/art/showcase/beach.png",
	tutorial = "docs/snapshots/rooms/greenhouse_conservatory_corner.png",
	photo_mode = "docs/snapshots/rooms/cozy_cabin_showcase.png",
}
local BUILD_BACKDROP = "docs/snapshots/rooms/cozy_cabin_corner.png"

-- "--uploaded-icons": pretend every icon in the data/ui.json registry has been uploaded, so the
-- real Icon component takes its ImageLabel path (tinted through ImageColor3). Returns the
-- dataPatch for data/ui.json and a map from the fake rbxassetid to the local PNG.
function Runner.uploadedIcons(): (any, { [string]: string })
	local manifest = serde.decode("json", fs.readFile("art/ui/icons/manifest.json"))
	local ids = {}
	for id in manifest.icons do
		table.insert(ids, id)
	end
	table.sort(ids)
	local assetOf, map = {}, {}
	for i, id in ids do
		local files = manifest.icons[id].files or {}
		local f = files["128"] or files["64"]
		if f then
			local asset = 9_000_000 + i
			assetOf[id] = asset
			map["rbxassetid://" .. asset] = f.path
		end
	end
	local patch = function(ui: any): any
		for id, entry in ui.icons or {} do
			if assetOf[id] then
				entry.assetId = assetOf[id]
			end
		end
		return ui
	end
	return patch, map
end

local function newClient(device: string, scale: number, track: any, iconPatch: any?): any
	local cs = ClientStub.new({
		device = device,
		textScale = scale,
		fixture = track.fixture,
		dataPatch = if iconPatch then { ui = iconPatch } else nil,
	})
	local pv = cs.fixture.invokes and cs.fixture.invokes.GetProfileView
	if pv and pv.settings then
		pv.settings.textScale = scale
		cs:_installDefaultHandlers()
	end
	if track.boot then
		track.boot(cs)
	end
	cs:boot()
	return cs
end

local function shapeKey(f: any): string
	-- message with numbers removed so the same problem at other sizes groups together
	local m = string.gsub(f.msg, "%d+", "#")
	return f.rule .. "|" .. f.site .. "|" .. (f.otherSite or "") .. "|" .. m
end

-- One device x scale: { cases, stateErrors, runtimeErrors, manifest }. Plain data (JSON-safe),
-- so lint.luau can run several in parallel worker processes and merge them.
function Runner.runOne(device: string, scale: number, o: any): any
	local log = o.log or function() end
	local part = { cases = {}, stateErrors = {}, runtimeErrors = {}, manifest = {} }
	local iconPatch, assetMap = nil, nil
	if o.uploadedIcons then
		iconPatch, assetMap = Runner.uploadedIcons()
	end
	local function wantedState(id: string): boolean
		if o.stateFilter == nil then
			return true
		end
		for pat in string.gmatch(o.stateFilter, "[^,]+") do
			if o.exact then
				if id == pat then
					return true
				end
			elseif string.find(id, pat, 1, true) then
				return true
			end
		end
		return false
	end
	for _, track in States.TRACKS do
		local wanted = {}
		for _, st in track.states do
			if wantedState(st.id) then
				table.insert(wanted, st)
			end
		end
		if #wanted > 0 then
			local cs = newClient(device, scale, track, iconPatch)
			local h = States.helpers(cs)
			for _, st in track.states do
				local ok, err = pcall(st.run, h)
				if not ok then
					table.insert(
						part.stateErrors,
						{ device = device, scale = scale, state = st.id, err = tostring(err) }
					)
				end
				if table.find(wanted, st) then
					local L = cs:layout()
					local findings = Checks.run(L, { touch = cs.dev.touch, sites = cs.sites })
					table.insert(part.cases, {
						device = device,
						scale = scale,
						track = track.id,
						state = st.id,
						title = st.title,
						findings = findings,
						nodes = #L.nodes,
						ok = ok,
					})
					local orient = Runner.SCREEN_DEVICES[device]
					if o.screens and orient and scale == 1.0 then
						local name = st.id .. "_" .. orient .. (if o.uploadedIcons then "_icons" else "")
						local html = "docs/uisim/html/" .. name .. ".html"
						local bg = BACKDROPS[st.id] or BUILD_BACKDROP
						fs.writeFile(
							html,
							Render.page(L, {
								title = st.title,
								background = "../../../" .. bg,
								showInsets = true,
								caption = st.title .. " · " .. cs.dev.label .. (if o.uploadedIcons
									then " · icons as they'll look after upload"
									else ""),
								assetMap = assetMap,
							})
						)
						table.insert(part.manifest, {
							html = html,
							png = "docs/uisim/screens/" .. name .. ".png",
							w = cs.dev.w,
							h = cs.dev.h,
						})
					end
				end
			end
			for _, e in cs.w.errors do
				local key = string.gsub(tostring(e.msg), "\n.*", "")
				part.runtimeErrors[key] = (part.runtimeErrors[key] or 0) + 1
			end
			log(string.format("%-16s x%.1f %-9s %d states", device, scale, track.id, #wanted))
		end
	end
	return part
end

function Runner.prepareScreens()
	fs.writeDir("docs/uisim/html/fonts")
	fs.writeDir("docs/uisim/screens")
	fs.writeFile(
		"docs/uisim/html/fonts/Nunito-latin.woff2",
		fs.readFile("tools/uisim/fonts/Nunito-latin.woff2")
	)
end

function Runner.run(o: any): any
	local devices = o.devices or Runner.DEVICES
	local scales = o.scales or Runner.SCALES
	if o.screens then
		Runner.prepareScreens()
	end
	local parts = {}
	for _, device in devices do
		for _, scale in scales do
			table.insert(parts, Runner.runOne(device, scale, o))
		end
	end
	return Runner.merge(parts, devices, scales, o.screens)
end

function Runner.merge(
	parts: { any },
	devices: { string },
	scales: { number },
	screens: boolean?,
	manifestPath: string?
): any
	local cases, stateErrors, runtimeErrors, manifest = {}, {}, {}, {}
	for _, p in parts do
		for _, c in p.cases do
			table.insert(cases, c)
		end
		for _, e in p.stateErrors do
			table.insert(stateErrors, e)
		end
		for k, n in p.runtimeErrors do
			runtimeErrors[k] = (runtimeErrors[k] or 0) + n
		end
		for _, m in p.manifest do
			table.insert(manifest, m)
		end
	end
	if screens then
		local cwd = string.gsub(process.cwd, "/$", "")
		for _, m in manifest do
			m.html = cwd .. "/" .. m.html
			m.png = cwd .. "/" .. m.png
		end
		fs.writeFile(manifestPath or "docs/uisim/html/manifest.json", serde.encode("json", manifest, true))
	end
	-- group findings
	local groups: { [string]: any } = {}
	local list = {}
	for _, c in cases do
		for _, f in c.findings do
			local k = shapeKey(f)
			local g = groups[k]
			if g == nil then
				g = {
					key = k,
					rule = f.rule,
					severity = f.severity,
					sample = f,
					where = {},
					count = 0,
					states = {},
					devices = {},
				}
				groups[k] = g
				table.insert(list, g)
			end
			if SEV_ORDER[f.severity] < SEV_ORDER[g.severity] then
				g.severity = f.severity
				g.sample = f
			end
			g.count += 1
			g.states[c.state] = true
			g.devices[c.device .. "@" .. c.scale] = true
		end
	end
	table.sort(list, function(a, b)
		if a.severity ~= b.severity then
			return SEV_ORDER[a.severity] < SEV_ORDER[b.severity]
		end
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.key < b.key
	end)
	return {
		cases = cases,
		groups = list,
		stateErrors = stateErrors,
		runtimeErrors = runtimeErrors,
		devices = devices,
		scales = scales,
	}
end

local function keys(t: { [string]: boolean }): { string }
	local out = {}
	for k in t do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

function Runner.counts(r: any): any
	-- per device@scale counts by severity
	local per = {}
	for _, c in r.cases do
		local k = c.device .. "@" .. c.scale
		local e = per[k] or { HIGH = 0, MEDIUM = 0, LOW = 0, INFO = 0 }
		per[k] = e
		for _, f in c.findings do
			e[f.severity] += 1
		end
	end
	return per
end

function Runner.summary(r: any): any
	local out = {
		counts = Runner.counts(r),
		groups = {},
		stateErrors = r.stateErrors,
		runtimeErrors = r.runtimeErrors,
	}
	for _, g in r.groups do
		table.insert(out.groups, {
			severity = g.severity,
			rule = g.rule,
			count = g.count,
			msg = g.sample.msg,
			site = g.sample.site,
			path = g.sample.path,
			otherSite = g.sample.otherSite,
			states = keys(g.states),
			devices = keys(g.devices),
		})
	end
	return out
end

local function mdEsc(s: string): string
	return (string.gsub(s, "|", "\\|"))
end

function Runner.report(r: any): string
	local L = {}
	local function add(s: string)
		table.insert(L, s)
	end
	add("# UI layout lint report")
	add("")
	add("Generated by `lune run tools/uisim/lint` (see [README](README.md)). Every row comes from the REAL")
	add("client code (`src/client`) run under the simulator and laid out by `tools/uisim/Layout.luau`.")
	add(
		"Not an engine capture: text widths come from Nunito font metrics, Roblox's renderer may differ by a few px."
	)
	add("")
	local stateIds = {}
	local seen = {}
	for _, c in r.cases do
		if not seen[c.state] then
			seen[c.state] = true
			table.insert(stateIds, c.state)
		end
	end
	add(string.format("States: %d (%s).", #stateIds, table.concat(stateIds, ", ")))
	add("")
	add("## Findings per screen size")
	add("")
	add("| Device | Text scale | HIGH | MEDIUM | LOW | INFO |")
	add("|---|---|---|---|---|---|")
	local per = Runner.counts(r)
	for _, d in r.devices do
		for _, s in r.scales do
			local e = per[d .. "@" .. s]
			if e then
				local label = ClientStub.DEVICES[d].label
				add(
					string.format(
						"| %s | %.1f | %d | %d | %d | %d |",
						label,
						s,
						e.HIGH,
						e.MEDIUM,
						e.LOW,
						e.INFO
					)
				)
			end
		end
	end
	add("")
	add("Counts are per (state x device x scale) occurrence; the sections below de-duplicate them by the")
	add("code that created the element.")
	add("")
	if #r.stateErrors > 0 or next(r.runtimeErrors) then
		add("## Simulator could not reach / runtime errors")
		add("")
		local seenE = {}
		for _, e in r.stateErrors do
			local k = e.state .. e.err
			if not seenE[k] then
				seenE[k] = true
				add(
					string.format(
						"- state `%s` (%s x%.1f): %s",
						e.state,
						e.device,
						e.scale,
						mdEsc(string.sub(e.err, 1, 300))
					)
				)
			end
		end
		local errs = keys(r.runtimeErrors :: any)
		for _, msg in errs do
			add(
				string.format(
					"- runtime error in client code (x%d): `%s`",
					r.runtimeErrors[msg],
					mdEsc(string.sub(msg, 1, 300))
				)
			)
		end
		add("")
	end
	local sevTitle = { HIGH = "HIGH", MEDIUM = "MEDIUM", LOW = "LOW", INFO = "INFO (deliberate truncation)" }
	for _, sev in { "HIGH", "MEDIUM", "LOW", "INFO" } do
		local rows = {}
		for _, g in r.groups do
			if g.severity == sev then
				table.insert(rows, g)
			end
		end
		add(string.format("## %s (%d)", sevTitle[sev], #rows))
		add("")
		local limit = if sev == "INFO" then 25 elseif sev == "LOW" then 60 else 200
		for idx, g in rows do
			if idx > limit then
				add(string.format("- ... and %d more", #rows - limit))
				break
			end
			local f = g.sample
			local devs = keys(g.devices)
			add(string.format("- **%s** %s", g.rule, mdEsc(f.msg)))
			add(string.format("  - created at `%s`", f.site))
			if f.otherSite then
				add(
					string.format(
						"  - other element created at `%s` (`%s`)",
						f.otherSite,
						mdEsc(f.otherPath or "")
					)
				)
			end
			add(
				string.format(
					"  - element `%s`, states: %s",
					mdEsc(f.path),
					table.concat(keys(g.states), ", ")
				)
			)
			add(string.format("  - seen %d times on: %s", g.count, table.concat(devs, ", ")))
		end
		add("")
	end
	return table.concat(L, "\n")
end

return Runner
