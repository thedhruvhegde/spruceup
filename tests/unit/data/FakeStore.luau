--!strict
-- In-memory stand-in for a DataStore with UpdateAsync semantics, used by the
-- Session / shutdown tests. Values are JSON round-tripped like the real
-- service, so shared references and non-JSON shapes are caught.
--
-- Failure injection (consumed one per update call):
--   store:failNext("before")  error, nothing committed (request never landed)
--   store:failNext("after")   commit, then error (response lost)
--   store:failNext("crash")   error, nothing committed, and every later call
--                             fails until store:recover() (simulates the
--                             server dying mid-save: none of its retries land;
--                             recover() = a new server takes over)
local serde = require("@lune/serde")

local FakeStore = {}

export type Fake = {
	mem: { [string]: string },
	failures: { string },
	calls: number,
	crashed: boolean,
	update: (self: Fake, key: string, transform: (any) -> any) -> (boolean, any),
	failNext: (self: Fake, mode: string) -> (),
	read: (self: Fake, key: string) -> any,
	write: (self: Fake, key: string, value: any) -> (),
	recover: (self: Fake) -> (),
}

function FakeStore.new(): Fake
	local self = {
		mem = {},
		failures = {},
		calls = 0,
		crashed = false,
	} :: any

	function self.update(s: Fake, key: string, transform: (any) -> any): (boolean, any)
		s.calls += 1
		if s.crashed then
			return false, "server is gone"
		end
		local mode = table.remove(s.failures, 1)
		if mode == "before" or mode == "crash" then
			if mode == "crash" then
				s.crashed = true
			end
			return false, "502: simulated DataStore failure"
		end
		local raw = s.mem[key]
		local old = if raw then serde.decode("json", raw) else nil
		local ok, new = pcall(transform, old)
		if not ok then
			return false, new
		end
		if new ~= nil then
			s.mem[key] = serde.encode("json", new)
		end
		if mode == "after" then
			return false, "timeout: response lost after commit"
		end
		return true, if new ~= nil then serde.decode("json", s.mem[key]) else nil
	end

	function self.failNext(s: Fake, mode: string)
		table.insert(s.failures, mode)
	end

	function self.recover(s: Fake)
		s.crashed = false
	end

	function self.read(s: Fake, key: string): any
		local raw = s.mem[key]
		return if raw then serde.decode("json", raw) else nil
	end

	function self.write(s: Fake, key: string, value: any)
		s.mem[key] = serde.encode("json", value)
	end

	return self
end

return FakeStore
