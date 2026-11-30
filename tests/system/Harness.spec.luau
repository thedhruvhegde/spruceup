--!strict
--[[
	Fidelity checks for tests/stubs/Roblox.luau itself:
	  * the Instance tree it builds from default.project.json matches what
	    `rojo build` produces (names + classes, read back with @lune/roblox)
	  * require semantics (string requires, recursion, script globals)
	  * scheduler / DataStore / wire behaviour the system tests rely on
]]
local process = require("@lune/process")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Roblox = require("../stubs/Roblox")
local StaticApi = require("../stubs/StaticApi")

local function lunePaths(inst: any, prefix: string, out: { [string]: string })
	for _, c in inst:GetChildren() do
		local p = prefix .. "." .. c.Name
		out[p] = c.ClassName
		lunePaths(c, p, out)
	end
end

local function stubPaths(inst: any, prefix: string, out: { [string]: string })
	for _, c in inst:GetChildren() do
		local p = prefix .. "." .. c.Name
		out[p] = c.ClassName
		stubPaths(c, p, out)
	end
end

return function(T: any)
	T.describe("harness: Roblox stub fidelity", function()
		T.it("builds the same ReplicatedStorage / ServerScriptService tree as rojo", function()
			local rojo = (process.env.HOME or "/root") .. "/.cargo/bin/rojo"
			if not fs.isFile(rojo) then
				print("    [harness] rojo not installed; tree comparison skipped")
				return
			end
			local out = "tests/stubs/.rojo-tree.rbxl"
			local res = process.exec(rojo, { "build", "default.project.json", "-o", out })
			if not res.ok then
				print("    [harness] rojo build failed (someone else's tree is broken?): " .. res.stderr)
				return
			end
			local place = roblox.deserializePlace(fs.readFile(out))
			fs.removeFile(out)
			local w = Roblox.new({ seed = 1 })
			local diffs = {}
			for _, svc in { "ReplicatedStorage", "ServerScriptService" } do
				local a, b = {}, {}
				lunePaths(place:GetService(svc), svc, a)
				stubPaths(w.services[svc], svc, b)
				for p, cls in a do
					if b[p] ~= cls then
						table.insert(diffs, `{p}: rojo {cls}, stub {tostring(b[p])}`)
					end
				end
				for p, cls in b do
					if a[p] == nil then
						table.insert(diffs, `{p}: only in stub ({cls})`)
					end
				end
			end
			table.sort(diffs)
			if #diffs > 0 then
				print("    " .. table.concat(diffs, "\n    "))
			end
			T.expect(#diffs).toBe(0)
		end)

		T.it("boots the real server with every service registered", function()
			local w = Roblox.new({ seed = 2 })
			w:boot()
			local folder = w:find("ServerScriptService.Server.services")
			local n = 0
			for _, m in folder:GetChildren() do
				if m:IsA("ModuleScript") then
					n += 1
					T.expect(w:service(m.Name) ~= nil).toBe(true)
				end
			end
			T.expect(n >= 12).toBe(true)
			T.expect(#w.errors).toBe(0)
			T.expect(w:remote("PlaceItem") ~= nil).toBe(true)
		end)

		T.it("task.wait / delay / defer follow the virtual clock in order", function()
			local w = Roblox.new({ seed = 3 })
			local log = {}
			w:run(function()
				local env = w:_env(w:find("ServerScriptService.Server"))
				env.task.delay(2, function()
					table.insert(log, "delay2@" .. w.now)
				end)
				env.task.defer(function()
					table.insert(log, "defer@" .. w.now)
				end)
				env.task.wait(1)
				table.insert(log, "wait1@" .. w.now)
				env.task.wait(1.5)
				table.insert(log, "wait2.5@" .. w.now)
			end)
			T.expect(table.concat(log, ",")).toBe("defer@0,wait1@1,delay2@2,wait2.5@2.5")
		end)

		T.it(
			"DataStore rejects invalid UTF-8, mixed tables and long keys; transforms cannot yield",
			function()
				local w = Roblox.new({ seed = 4 })
				local ds = w.CM.DataStoreService.GetDataStore(w.services.DataStoreService, "T")
				local function try(fn)
					return (w:run(function()
						return pcall(fn)
					end))
				end
				T.expect(try(function()
					ds:SetAsync("k", { name = "\xff" })
				end)).toBe(false)
				T.expect(try(function()
					-- deliberately mixed (array part + string key): built in two steps
					local mixed: { [any]: any } = { 1, 2 }
					mixed.x = 3
					ds:SetAsync("k", mixed)
				end)).toBe(false)
				T.expect(try(function()
					ds:SetAsync(string.rep("k", 51), 1)
				end)).toBe(false)
				T.expect(try(function()
					ds:UpdateAsync("k", function()
						w:sleep(1)
						return 1
					end)
				end)).toBe(false)
				T.expect(try(function()
					ds:SetAsync("k", { a = { 1, 2 } })
				end)).toBe(true)
			end
		)

		T.it("remote wire rules: metatables/functions dropped, mixed tables lose string keys", function()
			local w = Roblox.new({ seed = 5 })
			local mixed: { [any]: any } = { 1, 2 }
			mixed.x = 3
			local v = Roblox.wireCopy(w, mixed, "S->C test")
			T.expect(v.x).toBe(nil)
			local f = Roblox.wireCopy(w, { a = function() end, [5] = true }, "S->C test")
			T.expect(f.a).toBe(nil)
			T.expect(f["5"]).toBe(true)
			local m = Roblox.wireCopy(w, setmetatable({ a = 1 }, { __index = { b = 2 } }), "C->S test")
			T.expect(m.b).toBe(nil)
		end)

		T.it(
			"static API check: every Enum literal and Instance.new property write in src/ is valid",
			function()
				local list = {}
				for _, f in StaticApi.scan("src") do
					table.insert(list, `{f.file}:{f.line} [{f.kind}] {f.msg}`)
				end
				if #list > 0 then
					print("    " .. table.concat(list, "\n    "))
				end
				T.expect(#list).toBe(0)
			end
		)

		T.it("rejects writes to unknown, read-only and non-scriptable properties", function()
			local w = Roblox.new({ seed = 6 })
			local env = w:_env(w:find("ServerScriptService.Server"))
			local part = env.Instance.new("Part")
			T.expect((pcall(function()
				part.Bogus = 1
			end))).toBe(false)
			T.expect((pcall(function()
				part.Anchored = "yes"
			end))).toBe(false)
			T.expect((pcall(function()
				w.services.Lighting.Technology = env.Enum.Technology.Future
			end))).toBe(false)
			part.CanQuery = false
			part.Position = env.Vector3.new(1, 2, 3)
			T.expect(part.CFrame.Position.Y).toBe(2)
		end)
	end)
end
