--!strict
--[[
	Service registry. Each file in src/server/services/ returns a table with
	optional :Init() (no yielding, no cross-service calls) and :Start()
	(may yield; may call other services). Access others via Services.get("Round").
]]
local Services = {}
local registry: { [string]: any } = {}

function Services.register(name: string, svc: any)
	assert(registry[name] == nil, "duplicate service " .. name)
	registry[name] = svc
end

function Services.get(name: string): any
	local s = registry[name]
	assert(s, "unknown service " .. name)
	return s
end

function Services.all(): { [string]: any }
	return registry
end

return Services
