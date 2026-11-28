--!strict
--[[
	Token-bucket rate limiter, keyed per player per remote.
	Pure logic: the caller passes `now` so tests are deterministic.
]]

export type Bucket = { tokens: number, updatedAt: number }

export type Limit = {
	capacity: number, -- burst size
	refillPerSecond: number,
}

export type RateLimiter = {
	limit: Limit,
	buckets: { [any]: Bucket },
	allow: (self: RateLimiter, key: any, now: number, cost: number?) -> boolean,
	forget: (self: RateLimiter, key: any) -> (),
}

local RateLimiter = {}

local function allow(self: RateLimiter, key: any, now: number, cost: number?): boolean
	local c = cost or 1
	local b = self.buckets[key]
	if b == nil then
		b = { tokens = self.limit.capacity, updatedAt = now }
		self.buckets[key] = b
	end
	local elapsed = math.max(0, now - b.updatedAt)
	b.tokens = math.min(self.limit.capacity, b.tokens + elapsed * self.limit.refillPerSecond)
	b.updatedAt = now
	if b.tokens >= c then
		b.tokens -= c
		return true
	end
	return false
end

local function forget(self: RateLimiter, key: any)
	self.buckets[key] = nil
end

function RateLimiter.new(limit: Limit): RateLimiter
	return {
		limit = limit,
		buckets = {},
		allow = allow,
		forget = forget,
	}
end

return RateLimiter
