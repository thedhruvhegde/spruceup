--!strict
-- Client bootstrap: require every ModuleScript in controllers/, Init all, then Start all.
local folder = script:WaitForChild("controllers")
local registry: { [string]: any } = {}
local loaded = {}
for _, m in folder:GetChildren() do
	if m:IsA("ModuleScript") then
		local c = (require :: any)(m)
		registry[m.Name] = c
		table.insert(loaded, { name = m.Name, c = c })
	end
end
table.sort(loaded, function(a, b)
	return (a.c.Priority or 100) < (b.c.Priority or 100)
end)
for _, x in loaded do
	if x.c.Init then
		x.c:Init(registry)
	end
end
for _, x in loaded do
	if x.c.Start then
		task.spawn(function()
			x.c:Start()
		end)
	end
end
