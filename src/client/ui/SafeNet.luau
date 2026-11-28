--!strict
--[[
	ui/SafeNet — Net calls that tolerate remotes which don't exist (yet).

	client/Net.luau uses WaitForChild with no timeout, which would hang a UI
	thread forever if another agent's remote isn't defined. SafeNet checks the
	Remotes folder first and degrades: invoke returns
	{ ok = false, reason = "unavailable" }, send returns false, on() waits up
	to 10 s in the background.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(script.Parent.Parent:WaitForChild("Net")) :: any

local SafeNet = {}

local folder: Instance? = nil
local function remotes(): Instance?
	if folder == nil then
		folder = ReplicatedStorage:WaitForChild("Remotes", 10)
	end
	return folder
end

function SafeNet.has(name: string): boolean
	local f = remotes()
	return f ~= nil and f:FindFirstChild(name) ~= nil
end

function SafeNet.isFunction(name: string): boolean
	local f = remotes()
	local r = f and f:FindFirstChild(name)
	return r ~= nil and r:IsA("RemoteFunction")
end

-- Yields. Always returns a table.
function SafeNet.invoke(name: string, payload: any?): any
	if not SafeNet.isFunction(name) then
		return { ok = false, reason = "unavailable" }
	end
	local res = Net.invoke(name, payload)
	if res == nil then
		return { ok = false, reason = "no_result" }
	end
	return res
end

function SafeNet.send(name: string, payload: any?): boolean
	local f = remotes()
	local r = f and f:FindFirstChild(name)
	if r == nil or not r:IsA("RemoteEvent") then
		return false
	end
	(r :: RemoteEvent):FireServer(payload)
	return true
end

-- Connects in the background; the callback is wrapped in pcall so one bad
-- payload never kills the listener.
function SafeNet.on(name: string, fn: (any) -> ())
	task.spawn(function()
		local f = remotes()
		local r = f and f:WaitForChild(name, 10)
		if r == nil or not r:IsA("RemoteEvent") then
			return
		end
		(r :: RemoteEvent).OnClientEvent:Connect(function(payload)
			local ok, err = pcall(fn, payload)
			if not ok then
				warn(`[UI] {name} handler error: {err}`)
			end
		end)
	end)
end

return SafeNet
