--!strict
-- Minimal synchronous signal usable in Roblox and under Lune.
export type Connection = { disconnect: (self: Connection) -> () }
export type Signal<T...> = {
	connect: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	fire: (self: Signal<T...>, T...) -> (),
	_handlers: { [number]: (T...) -> () },
	_nextId: number,
}

local Signal = {}

function Signal.new<T...>(): Signal<T...>
	local self = { _handlers = {}, _nextId = 0 } :: any
	function self.connect(s, fn)
		s._nextId += 1
		local id = s._nextId
		s._handlers[id] = fn
		return {
			disconnect = function()
				s._handlers[id] = nil
			end,
		}
	end
	function self.fire(s, ...)
		local snapshot = table.clone(s._handlers)
		for _, fn in snapshot do
			fn(...)
		end
	end
	return self
end

return Signal
