--!strict
--[[
	Config — single access point for everything in data/.

	Runtime-agnostic:
	  * In Roblox, data/ is synced by Rojo to ReplicatedStorage.Data, where every
	    .json file is a ModuleScript returning a table.
	  * Under Lune (tests, simulator, tools), files are read from ./data.

	Pure modules MUST NOT call Config themselves; they take the tables they need
	as arguments, so tests can pass fixtures. Services call Config and inject.

	API
	  Config.get("scoring")            -> table   (data/scoring.json)
	  Config.items()                   -> { [ItemId]: ItemDef }
	  Config.themes()                  -> { [ThemeId]: ThemeDef }
	  Config.templates()               -> { [TemplateId]: TemplateDef }
	  Config.require(tbl, "a.b.c")     -> value, errors loudly on a missing key
	  Config.setSource(source)         -> override (tests)
]]

export type Source = {
	file: (name: string) -> any, -- top-level data/<name>.json
	dir: (name: string) -> { [string]: any }, -- data/<name>/*.json keyed by id
}

local Config = {}

local source: Source? = nil
local cache: { [string]: any } = {}

local function robloxSource(): Source
	local g: any = (getfenv :: any)(0).game
	local dataFolder = g:GetService("ReplicatedStorage"):WaitForChild("Data")
	return {
		file = function(name)
			local m = dataFolder:FindFirstChild(name)
			assert(m, "Config: missing data/" .. name .. ".json")
			return (require :: any)(m)
		end,
		dir = function(name)
			local folder = dataFolder:FindFirstChild(name)
			local out = {}
			if folder then
				for _, m in folder:GetChildren() do
					local d = (require :: any)(m)
					out[d.id] = d
				end
			end
			return out
		end,
	}
end

local function luneSource(): Source
	local fs = (require :: any)("@lune/fs")
	local serde = (require :: any)("@lune/serde")
	return {
		file = function(name)
			return serde.decode("json", fs.readFile("data/" .. name .. ".json"))
		end,
		dir = function(name)
			local out = {}
			local path = "data/" .. name
			if fs.isDir(path) then
				for _, f in fs.readDir(path) do
					if string.sub(f, -5) == ".json" then
						local d = serde.decode("json", fs.readFile(path .. "/" .. f))
						out[d.id] = d
					end
				end
			end
			return out
		end,
	}
end

local function getSource(): Source
	if source == nil then
		local isRoblox = (getfenv :: any)(0).game ~= nil
		source = if isRoblox then robloxSource() else luneSource()
	end
	return source :: Source
end

function Config.setSource(s: Source?)
	source = s
	table.clear(cache)
end

function Config.get(name: string): any
	local key = "file:" .. name
	if cache[key] == nil then
		cache[key] = getSource().file(name)
	end
	return cache[key]
end

local function dir(name: string): any
	local key = "dir:" .. name
	if cache[key] == nil then
		cache[key] = getSource().dir(name)
	end
	return cache[key]
end

function Config.items(): { [string]: any }
	return dir("items")
end
function Config.themes(): { [string]: any }
	return dir("themes")
end
function Config.templates(): { [string]: any }
	return dir("templates")
end
function Config.stamps(): { [string]: any }
	return dir("stamps")
end

function Config.require(tbl: any, path: string): any
	local cur = tbl
	for part in string.gmatch(path, "[^%.]+") do
		if type(cur) ~= "table" or cur[part] == nil then
			error("Config: missing key " .. path, 2)
		end
		cur = cur[part]
	end
	return cur
end

return Config
