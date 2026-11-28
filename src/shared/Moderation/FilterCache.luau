--!strict
--[[
	FilterCache — bounded, expiring cache of TextService broadcast results.

	Only SUCCESSFUL filter results are stored. Roblox guidance is to filter at
	display time and not persist filtered text, so entries expire after
	cfg.cacheSeconds; the raw text is what gets saved (Room.name), and it is
	re-filtered when shown again. Capacity is bounded (FIFO eviction) so an
	attacker renaming a room repeatedly cannot grow server memory.

	cache:get(fromUserId, text, now) -> string?
	cache:put(fromUserId, text, filtered, now)
]]

export type Config = { cacheSeconds: number, cacheMaxEntries: number }

type Entry = { value: string, at: number }

export type Cache = {
	cfg: Config,
	entries: { [string]: Entry },
	order: { [number]: string },
	head: number,
	tail: number,
	get: (self: Cache, fromUserId: number, text: string, now: number) -> string?,
	put: (self: Cache, fromUserId: number, text: string, filtered: string, now: number) -> (),
	size: (self: Cache) -> number,
}

local FilterCache = {}

local function keyOf(fromUserId: number, text: string): string
	return tostring(fromUserId) .. "\0" .. text
end

local function get(self: Cache, fromUserId: number, text: string, now: number): string?
	local k = keyOf(fromUserId, text)
	local e = self.entries[k]
	if e == nil then
		return nil
	end
	if now - e.at > self.cfg.cacheSeconds then
		self.entries[k] = nil
		return nil
	end
	return e.value
end

local function count(self: Cache): number
	local n = 0
	for _ in self.entries do
		n += 1
	end
	return n
end

local function put(self: Cache, fromUserId: number, text: string, filtered: string, now: number)
	local k = keyOf(fromUserId, text)
	if self.entries[k] == nil then
		self.tail += 1
		self.order[self.tail] = k
	end
	self.entries[k] = { value = filtered, at = now }
	-- evict oldest while over capacity (FIFO over insertion order)
	while self.tail - self.head + 1 > self.cfg.cacheMaxEntries do
		local old = self.order[self.head]
		self.order[self.head] = nil
		self.head += 1
		if old ~= nil and old ~= k then
			self.entries[old] = nil
		end
	end
end

function FilterCache.new(cfg: Config): Cache
	return {
		cfg = cfg,
		entries = {},
		order = {},
		head = 1,
		tail = 0,
		get = get,
		put = put,
		size = count,
	}
end

return FilterCache
