--!strict
--[[
	Client Net — thin wrapper over ReplicatedStorage.Remotes.
	Net.invoke(name, payload) -> result   (RemoteFunction, yields)
	Net.send(name, payload)               (RemoteEvent, client->server)
	Net.on(name, fn(payload)) -> RBXScriptConnection  (server->client)
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local folder = ReplicatedStorage:WaitForChild("Remotes")

local Net = {}

function Net.invoke(name: string, payload: any?): any
	local r = folder:WaitForChild(name) :: RemoteFunction
	local ok, result = pcall(r.InvokeServer, r, payload)
	if not ok then
		return { ok = false, reason = "network_error" }
	end
	return result
end

function Net.send(name: string, payload: any?)
	(folder:WaitForChild(name) :: RemoteEvent):FireServer(payload)
end

function Net.on(name: string, fn: (any) -> ()): RBXScriptConnection
	return (folder:WaitForChild(name) :: RemoteEvent).OnClientEvent:Connect(fn)
end

return Net
