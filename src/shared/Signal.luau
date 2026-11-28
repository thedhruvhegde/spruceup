--!strict
-- Minimal synchronous signal usable in Roblox and under Lune.
export type Connection = { disconnect: () -> () }
export type Signal = {
	connect: (self: Signal, fn: (...any) -> ()) -> Connection,
	fire: (self: Signal, ...any) -> (),
}

local Signal = {}

function Signal.new(): Signal
	local handlers: { [number]: (...any) -> () } = {}
	local nextId = 0
	local self = {}
	function self.connect(_: any, fn: (...any) -> ()): Connection
		nextId += 1
		local id = nextId
		handlers[id] = fn
		return {
			disconnect = function()
				handlers[id] = nil
			end,
		}
	end
	function self.fire(_: any, ...: any)
		-- Each listener is isolated: one failing handler never stops the others.
		for _, fn in table.clone(handlers) do
			local ok, err = pcall(fn, ...)
			if not ok then
				print("[Signal] listener error: " .. tostring(err))
			end
		end
	end
	return self :: any
end

return Signal
