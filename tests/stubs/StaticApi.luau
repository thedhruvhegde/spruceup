--!strict
--[[
	tests/stubs/StaticApi.luau — static Roblox API checks for every
	Roblox-facing Luau file (services, controllers, UI, renderers), against
	Lune's Roblox reflection database:
	  * every `Enum.X.Y` literal names a real enum item
	  * `local v = Instance.new("Class")` followed by `v.Prop = ...` in the
	    same file: Prop is a real, scriptable, writable, non-deprecated
	    property of Class (or a known callback); Instance.new class exists
	  * deprecated globals / methods (wait, spawn, delay, SetPrimaryPartCFrame,
	    Instance:Remove, BodyVelocity, ...)
	StaticApi.scan(root) -> { { file, line, kind, msg } }
]]
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Roblox = require("./Roblox")

local StaticApi = {}

local CALLBACKS = {
	OnServerInvoke = true,
	OnClientInvoke = true,
	OnInvoke = true,
	ProcessReceipt = true,
	ShouldDeliverCallback = true,
	OnIncomingMessage = true,
	OnBubbleAdded = true,
	OnChatWindowAdded = true,
}

local function walk(dir: string, out: { string })
	for _, e in fs.readDir(dir) do
		local p = dir .. "/" .. e
		if fs.isDir(p) then
			walk(p, out)
		elseif string.match(e, "%.luau$") then
			table.insert(out, p)
		end
	end
end

local function isRobloxFacing(src: string): boolean
	return string.find(src, "game:GetService", 1, true) ~= nil
		or string.find(src, "Instance.new", 1, true) ~= nil
		or string.find(src, "workspace", 1, true) ~= nil
		or string.find(src, "script.Parent", 1, true) ~= nil
end

function StaticApi.scan(root: string?): { any }
	local base = root or "src"
	local files = {}
	walk(base, files)
	table.sort(files)
	local findings = {}
	local function add(file: string, line: number, kind: string, msg: string)
		table.insert(findings, { file = file, line = line, kind = kind, msg = msg })
	end
	for _, file in files do
		local src = fs.readFile(file)
		if isRobloxFacing(src) then
			local vars: { [string]: any } = {}
			local lineNo = 0
			for line in string.gmatch(src .. "\n", "([^\n]*)\n") do
				lineNo += 1
				local code = string.gsub(line, "%-%-.*$", "")
				-- Enum literals
				for en, item in string.gmatch(code, "Enum%.([%a_][%w_]*)%.([%a_][%w_]*)") do
					local okE = pcall(function()
						return roblox.Enum[en]
					end)
					if not okE then
						add(file, lineNo, "enum", `Enum.{en} does not exist`)
					elseif item ~= "GetEnumItems" and item ~= "FromName" and item ~= "FromValue" then
						local okI = pcall(function()
							return roblox.Enum[en][item]
						end)
						if not okI then
							add(file, lineNo, "enum", `Enum.{en}.{item} does not exist`)
						end
					end
				end
				-- Instance.new
				for v, cls in string.gmatch(code, '([%a_][%w_]*)%s*=%s*Instance%.new%(%s*"([%w_]+)"') do
					vars[v] = { cls = cls, line = lineNo }
				end
				for cls in string.gmatch(code, 'Instance%.new%(%s*"([%w_]+)"') do
					local info = Roblox.classInfo(cls)
					if info == nil then
						add(file, lineNo, "class", `Instance.new("{cls}"): no such class`)
					elseif info.tags.NotCreatable or info.tags.Service then
						add(file, lineNo, "class", `Instance.new("{cls}"): class is not creatable`)
					elseif info.tags.Deprecated then
						add(file, lineNo, "deprecated", `Instance.new("{cls}"): class is deprecated`)
					end
				end
				if string.match(code, 'Instance%.new%(%s*"[%w_]+"%s*,') then
					add(file, lineNo, "perf", "Instance.new(class, parent): set Parent last")
				end
				-- property writes on known locals: v.Prop = ...
				for v, prop in string.gmatch(code, "([%a_][%w_]*)%.([%a_][%w_]*)%s*=[^=]") do
					local entry = vars[v]
					local cls = entry and lineNo - entry.line <= 25 and entry.cls
					if cls and prop ~= "Parent" then
						local info = Roblox.classInfo(cls)
						local p = info and info.props[prop]
						if info and p == nil and not CALLBACKS[prop] then
							add(file, lineNo, "property", `{cls}.{prop} is not a property`)
						elseif p then
							if
								p.Scriptability == "None"
								or p.Scriptability == "Read"
								or (p.Tags and table.find(p.Tags, "ReadOnly"))
							then
								add(
									file,
									lineNo,
									"property",
									`{cls}.{prop} is not writable from scripts ({p.Scriptability})`
								)
							elseif p.Tags and table.find(p.Tags, "Deprecated") then
								add(file, lineNo, "deprecated", `{cls}.{prop} is deprecated`)
							end
						end
					end
				end
				-- service property writes: Lighting.X = / game.Lighting.X
				for svc, prop in string.gmatch(code, "%f[%w_]([A-Z][%w_]*)%.([A-Z][%w_]*)%s*=[^=]") do
					if svc == "Lighting" or svc == "Workspace" or svc == "SoundService" then
						local info = Roblox.classInfo(svc)
						local p = info and info.props[prop]
						if info and p == nil and not CALLBACKS[prop] then
							-- may be a child instance; only report known non-scriptables below
						elseif p and (p.Scriptability == "None" or p.Scriptability == "Read") then
							add(
								file,
								lineNo,
								"property",
								`{svc}.{prop} is not writable from scripts ({p.Scriptability})`
							)
						end
					end
				end
				-- deprecated APIs
				if string.match(code, "[^%w_%.:]wait%(") and not string.match(code, "task%.wait%(") then
					add(file, lineNo, "deprecated", "global wait()")
				end
				if string.match(code, "^%s*spawn%(") or string.match(code, "[^%w_%.:]spawn%(") then
					add(file, lineNo, "deprecated", "global spawn()")
				end
				if string.match(code, "[^%w_%.:]delay%(") then
					add(file, lineNo, "deprecated", "global delay()")
				end
				for _, pat in
					{
						"SetPrimaryPartCFrame",
						"BodyVelocity",
						"BodyGyro",
						"BodyPosition",
						":Remove%(%)",
						"FindPartOnRay",
						"%.Velocity%s*=",
					}
				do
					if string.find(code, pat) then
						add(file, lineNo, "deprecated", (string.gsub(pat, "%%", "")))
					end
				end
				if
					string.find(code, "RenderStepped", 1, true) and string.find(file, "src/server", 1, true)
				then
					add(file, lineNo, "server-only", "RenderStepped used on the server")
				end
				if string.find(code, ":InvokeClient(", 1, true) then
					add(file, lineNo, "hang", "InvokeClient on the server can yield forever")
				end
			end
		end
	end
	return findings
end

return StaticApi
