--!strict
-- Server bootstrap: require every ModuleScript in services/, Init all, then Start all.
local Services = require(script:WaitForChild("Services")) :: any
local folder = script:WaitForChild("services")

local loaded = {}
for _, m in folder:GetChildren() do
	if m:IsA("ModuleScript") then
		local svc = (require :: any)(m)
		Services.register(m.Name, svc)
		table.insert(loaded, { name = m.Name, svc = svc })
	end
end
table.sort(loaded, function(a, b)
	return (a.svc.Priority or 100) < (b.svc.Priority or 100)
end)
for _, s in loaded do
	if s.svc.Init then
		s.svc:Init()
	end
end
for _, s in loaded do
	if s.svc.Start then
		task.spawn(function()
			s.svc:Start()
		end)
	end
end
print(`[SpruceUp] server started with {#loaded} services`)
