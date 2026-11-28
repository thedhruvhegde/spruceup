--!strict
--[[
	ui/Fx — the UI's bridge to the World & Visuals controllers, through the
	client registry. Every call is guarded: a missing controller, a missing
	method or an error inside it never breaks the UI.

	Fx.setRegistry(registry)                     UIShell:Init does this
	Fx.play(name, at?, opts?) -> boolean         Effects:play(name, at, opts)
	Fx.preset(themeIdOrPreset, phase) -> boolean World:applyPreset(themeIdOrPreset, phase)

	Effects owns reduced motion and the quality tier; the UI still passes
	`reducedMotion` in opts as a hint.
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any

local Fx = {}

local registry: any = nil
local warned: { [string]: boolean } = {}

function Fx.setRegistry(reg: any)
	registry = reg
end

local function call(ctrlName: string, method: string, ...: any): boolean
	local ctrl = registry and registry[ctrlName]
	if type(ctrl) ~= "table" or type(ctrl[method]) ~= "function" then
		return false
	end
	local ok, err = pcall(ctrl[method], ctrl, ...)
	if not ok then
		local key = ctrlName .. "." .. method
		if not warned[key] then
			warned[key] = true
			warn(`[UI] {key} failed: {err}`)
		end
		return false
	end
	return true
end

function Fx.play(name: string, at: any?, opts: { [string]: any }?): boolean
	local o: { [string]: any } = if opts then table.clone(opts) else {}
	if o.reducedMotion == nil then
		o.reducedMotion = Theme.reducedMotion()
	end
	o.source = o.source or "ui"
	return call("Effects", "play", name, at, o)
end

function Fx.preset(themeIdOrPreset: any, phase: string): boolean
	if themeIdOrPreset == nil then
		return false
	end
	return call("World", "applyPreset", themeIdOrPreset, phase)
end

return Fx
