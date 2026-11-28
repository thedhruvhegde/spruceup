--!strict
--[[
	tools/uisim/lint.luau — runs the real client through every UI state on every screen size and
	text scale, lints the computed layout and writes the report (and optionally screenshots).

	  lune run tools/uisim/lint                       -- full matrix -> docs/uisim/report.md
	  lune run tools/uisim/lint -- --quick            -- 844x390 + 390x844 at 1.0 only
	  lune run tools/uisim/lint -- --screens          -- also write HTML for 844x390 / 390x844
	                                                     (then: node tools/uisim/capture.js)
	  lune run tools/uisim/lint -- --states build     -- only states whose id contains "build"
	                                                     (comma-separated; --exact for exact ids)
	  lune run tools/uisim/lint -- --screens --uploaded-icons
	                                                  -- draw art/ui/icons/png/* (tinted) where the
	                                                     Icon component would show an uploaded image;
	                                                     screenshots get the suffix _icons
	  lune run tools/uisim/lint -- --json out.json    -- machine-readable findings

	Screens: docs/uisim/html/<state>_<landscape|portrait>.html and a capture manifest at
	docs/uisim/html/manifest.json; tools/uisim/screens.sh turns them into
	docs/uisim/screens/*.png.
]]
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local Runner = require("./Runner")

local args = process.args
local opts = {
	screens = false,
	quick = false,
	states = nil :: string?,
	json = nil :: string?,
	out = "docs/uisim/report.md",
	worker = nil :: { any }?,
	jobs = 4,
	icons = false,
	exact = false,
	manifest = "docs/uisim/html/manifest.json",
}
local i = 1
while i <= #args do
	local a = args[i]
	if a == "--screens" then
		opts.screens = true
	elseif a == "--uploaded-icons" then
		opts.icons = true
	elseif a == "--exact" then
		opts.exact = true
	elseif a == "--quick" then
		opts.quick = true
	elseif a == "--states" then
		i += 1
		opts.states = args[i]
	elseif a == "--json" then
		i += 1
		opts.json = args[i]
	elseif a == "--out" then
		i += 1
		opts.out = args[i]
	elseif a == "--manifest" then
		i += 1
		opts.manifest = args[i]
	elseif a == "--jobs" then
		i += 1
		opts.jobs = tonumber(args[i]) or 4
	elseif a == "--worker" then
		-- internal: --worker <device> <scale> <out.json>
		opts.worker = { args[i + 1], tonumber(args[i + 2]), args[i + 3] }
		i += 3
	end
	i += 1
end

if opts.worker then
	local w = opts.worker
	local part = Runner.runOne(w[1], w[2], {
		stateFilter = opts.states,
		screens = opts.screens,
		uploadedIcons = opts.icons,
		exact = opts.exact,
	})
	fs.writeFile(w[3], serde.encode("json", part))
	return
end

local t0 = os.clock()
local devices = if opts.quick then { "phone_landscape", "phone_portrait" } else Runner.DEVICES
local scales = if opts.quick then { 1.0 } else Runner.SCALES
if opts.screens then
	Runner.prepareScreens()
end
-- one worker process per device x scale, opts.jobs at a time
-- a private folder per run: other agents may run the lint at the same time
local cache = string.format("tools/uisim/.cache/run-%d-%d", os.time(), math.random(1, 1e9))
fs.writeDir(cache)
local jobs = {}
for _, d in devices do
	for _, s in scales do
		table.insert(
			jobs,
			{ device = d, scale = s, out = string.format("%s/%s_%s.json", cache, d, tostring(s)) }
		)
	end
end
local running, nextJob, failed = 0, 1, {}
local function launch(job: any)
	running += 1
	task.spawn(function()
		local a = { "run", "tools/uisim/lint", "--", "--worker", job.device, tostring(job.scale), job.out }
		if opts.screens then
			table.insert(a, "--screens")
		end
		if opts.states then
			table.insert(a, "--states")
			table.insert(a, opts.states)
		end
		if opts.icons then
			table.insert(a, "--uploaded-icons")
		end
		if opts.exact then
			table.insert(a, "--exact")
		end
		local res = process.exec("lune", a)
		if not res.ok then
			-- one retry: files being edited mid-run (other agents) can fail a worker transiently
			task.wait(2)
			res = process.exec("lune", a)
		end
		if not res.ok then
			table.insert(
				failed,
				job.device .. "@" .. job.scale .. ": " .. string.sub(res.stderr .. res.stdout, -800)
			)
		end
		print(string.format("%-16s x%.1f done", job.device, job.scale))
		running -= 1
	end)
end
while nextJob <= #jobs or running > 0 do
	while running < opts.jobs and nextJob <= #jobs do
		launch(jobs[nextJob])
		nextJob += 1
	end
	task.wait(0.05)
end
for _, f in failed do
	print("WORKER FAILED " .. f)
end
local parts = {}
for _, job in jobs do
	local ok, src = pcall(fs.readFile, job.out)
	if ok then
		table.insert(parts, serde.decode("json", src))
		fs.removeFile(job.out)
	end
end
pcall(fs.removeDir, cache)
if #parts < #jobs then
	print(string.format("WARNING: only %d of %d workers produced results", #parts, #jobs))
end
local result = Runner.merge(parts, devices, scales, opts.screens, opts.manifest)
local md = Runner.report(result)
fs.writeFile(opts.out, md)
if opts.json then
	fs.writeFile(opts.json, serde.encode("json", Runner.summary(result), true))
end
print(
	string.format(
		"wrote %s in %.1fs (%d unique findings, %d state errors)",
		opts.out,
		os.clock() - t0,
		#result.groups,
		#result.stateErrors
	)
)
if opts.screens then
	print("now: NODE_PATH=/opt/node-tools/node_modules node tools/uisim/capture.js " .. opts.manifest)
end
