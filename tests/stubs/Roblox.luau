--!strict
--[[
	tests/stubs/Roblox.luau — an engine-less Roblox server for Lune (QA, wave 2).

	It runs the REAL server bootstrap (src/server/init.server.luau) and every
	real service module, loaded from the Rojo tree described by
	default.project.json, against faithful fakes of the engine services.

	  local Roblox = require("../stubs/Roblox")
	  local w = Roblox.new({ seed = 1 })
	  w:boot()                                   -- runs ServerScriptService scripts
	  local p, c = w:addPlayer({ userId = 9100001 })
	  c:fire("VoteThemeChoice", { choice = 1 })  -- client -> server (loopback)
	  local res = c:invoke("PlaceItem", {...})   -- pumps the world until it returns
	  w:advance(30)                              -- virtual seconds
	  w:removePlayer(p)
	  w:shutdown()                               -- BindToClose

	What is REAL
	  * Script/ModuleScript tree built from default.project.json with Rojo's
	    file rules (init.luau / init.server.luau / *.server.luau / *.json ...).
	  * require(instance) and require-by-string ("./X", "../X", "@self/X")
	    resolved through the Instance tree, each module with its own `script`.
	    Recursive requires, non-single returns and load errors behave as in
	    Roblox. `@lune/*` requires are refused.
	  * Instance properties are validated against Lune's Roblox reflection
	    database (unknown member, read-only, not scriptable, wrong type,
	    deprecated); defaults come from real Lune instances.
	  * Enum, Vector3, CFrame, Color3, UDim2 ... are @lune/roblox datatypes.
	What is FAKED (deterministic, virtual clock)
	  * task.spawn/defer/delay/wait/cancel, legacy wait/delay/spawn, os.clock,
	    os.time, tick, time, workspace:GetServerTimeNow, DateTime, Random.
	  * RBXScriptSignal (Immediate or Deferred behaviour), Remote/Bindable
	    events and functions with a client loopback that applies Roblox's
	    remote serialisation rules (metatables/functions dropped, mixed tables
	    lose string keys, non-string keys become strings).
	  * Players + fake Player objects (UserId, Name, DisplayName, AccountAge,
	    Kick, IsFriendsWith, Character), DataStoreService (JSON storage,
	    UTF-8/size/key checks, yields, budgets, failure injection including
	    "write committed but call failed"), MemoryStoreService sorted maps
	    (expiry, ranges), TextService filter, MarketplaceService receipts
	    (ProcessReceipt invoker with Roblox-style retries and replays),
	    TextChatService channels, AnalyticsService, HttpService (GUIDs, JSON
	    through @lune/serde), RunService, Lighting, Workspace, CollectionService,
	    TweenService, Debris, MessagingService, BadgeService, PolicyService.
	  * Any other service that exists in the reflection database is returned
	    as a generic instance; calling a method on it records a "gap".
	Recorded findings: w.errors (uncaught thread errors), w.logs (print/warn),
	w.misuse (API misuse), w.gaps (harness gaps), w.wireIssues (remote
	serialisation surprises), w.infiniteYields.
]]
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local DB = roblox.getReflectionDatabase()
local REnum = roblox.Enum
local nativeTypeof = typeof

local Roblox = {}
local BASE_CM: { [string]: { [string]: any } } = {}

-- ===================================================================== reflection

local classCache: { [string]: any } = {}
local function classInfo(name: string): any
	local c = classCache[name]
	if c ~= nil then
		return c or nil
	end
	local dc = DB:GetClass(name)
	if dc == nil then
		classCache[name] = false
		return nil
	end
	local info = { name = name, chain = {}, chainSet = {}, props = {}, tags = {} }
	for _, t in dc.Tags or {} do
		info.tags[t] = true
	end
	local cur = dc
	while cur do
		table.insert(info.chain, cur.Name)
		info.chainSet[cur.Name] = true
		for pname, p in cur.Properties do
			if info.props[pname] == nil then
				info.props[pname] = p
			end
		end
		local sup = cur.Superclass
		cur = if sup and sup ~= "" then DB:GetClass(sup) else nil
	end
	classCache[name] = info
	return info
end

local protoCache: { [string]: any } = {}
local function defaultOf(className: string, prop: string): any
	local proto = protoCache[className]
	if proto == nil then
		local ok, inst = pcall(roblox.Instance.new, className)
		proto = if ok then inst else false
		protoCache[className] = proto
	end
	if proto then
		local ok, v = pcall(function()
			return proto[prop]
		end)
		if ok and nativeTypeof(v) ~= "Instance" then
			return v
		end
	end
	return nil
end

local NUMERIC =
	{ Float32 = true, Float64 = true, Int32 = true, Int64 = true, int = true, float = true, double = true }

-- ===================================================================== helpers

local function isInst(v: any): boolean
	return type(v) == "table" and rawget(v, "__typeof") == "Instance"
end

local function typeofX(v: any): string
	if type(v) == "table" then
		local t = rawget(v, "__typeof")
		if type(t) == "string" then
			return t
		end
	end
	return nativeTypeof(v)
end

local function cleanMsg(s: any): string
	return (string.gsub(tostring(s), '%[string "(.-)"%]', "%1"))
end

-- deterministic 32-bit LCG
local function newRng(seed: number)
	local state = math.floor(math.abs(seed or 1)) % 4294967296
	local r = {}
	function r.next(): number
		state = (state * 1664525 + 1013904223) % 4294967296
		return state / 4294967296
	end
	function r.int(a: number, b: number): number
		return a + math.floor(r.next() * (b - a + 1))
	end
	return r
end

-- Roblox remote serialisation (Remote argument limitations).
local function wireCopy(w: any, v: any, ctx: string, depth: number, seen: { [any]: boolean }): any
	local t = type(v)
	if t == "nil" or t == "boolean" or t == "number" or t == "string" then
		return v
	end
	if t == "function" or t == "thread" then
		w:_wireIssue(ctx, "function/thread dropped")
		return nil
	end
	if t == "userdata" or t == "vector" or t == "buffer" then
		return v
	end
	if isInst(v) then
		if string.sub(ctx, 1, 4) == "S->C" then
			local anc = v
			while anc do
				local n = rawget(anc, "__class")
				if n == "ServerStorage" or n == "ServerScriptService" then
					w:_wireIssue(ctx, "server-only Instance sent to client (arrives as nil)")
					return nil
				end
				anc = rawget(anc, "__parent")
			end
		end
		return v
	end
	local ty = rawget(v, "__typeof")
	if ty ~= nil then
		w:_wireIssue(ctx, "non-replicable " .. tostring(ty) .. " dropped")
		return nil
	end
	if seen[v] then
		error("RobloxStub wire: tables cannot be cyclic (" .. ctx .. ")", 0)
	end
	seen[v] = true
	if depth == 201 then
		w:_wireIssue(ctx, "table nested deeper than 200")
	end
	local n = 0
	local hasString, hasOther = false, false
	for k in v do
		n += 1
		local kt = type(k)
		if kt == "string" then
			hasString = true
		elseif not (kt == "number" and k % 1 == 0 and k >= 1) then
			hasOther = true
		end
	end
	local len = rawlen(v)
	local out = {}
	if not hasString and not hasOther and n == len then
		for i = 1, len do
			out[i] = wireCopy(w, rawget(v, i), ctx, depth + 1, seen)
		end
	elseif len > 0 and (hasString or hasOther) then
		w:_wireIssue(ctx, "mixed table: string keys lost")
		for i = 1, len do
			out[i] = wireCopy(w, rawget(v, i), ctx, depth + 1, seen)
		end
	else
		for k, x in next, v do
			local key = k
			if type(k) ~= "string" then
				w:_wireIssue(ctx, "non-string key converted to string")
				key = tostring(k)
			end
			out[key] = wireCopy(w, x, ctx, depth + 1, seen)
		end
	end
	seen[v] = nil
	return out
end

-- DataStore / JSON storability (strict, like Roblox error 104).
local function storable(v: any, path: string, depth: number): (boolean, string?)
	local t = type(v)
	if t == "boolean" or t == "nil" then
		return true
	elseif t == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			return false, "104: Cannot store NaN/inf at " .. path
		end
		return true
	elseif t == "string" then
		if utf8.len(v) == nil then
			return false,
				"104: Cannot store string in data store. Data stores can only accept valid UTF-8 characters. ("
					.. path
					.. ")"
		end
		return true
	elseif t == "table" then
		if isInst(v) or rawget(v, "__typeof") then
			return false, "104: Cannot store Instance in data store (" .. path .. ")"
		end
		if getmetatable(v) ~= nil then
			return false, "104: Cannot store table with metatable (" .. path .. ")"
		end
		if depth > 100 then
			return false, "104: table too deep (" .. path .. ")"
		end
		local n, strKeys, numKeys = 0, 0, 0
		for k in v do
			n += 1
			if type(k) == "string" then
				if utf8.len(k) == nil then
					return false, "104: invalid UTF-8 key at " .. path
				end
				strKeys += 1
			elseif type(k) == "number" then
				numKeys += 1
			else
				return false, "104: Cannot store table with " .. type(k) .. " keys (" .. path .. ")"
			end
		end
		if numKeys > 0 and strKeys > 0 then
			return false, "104: Cannot store mixed table (" .. path .. ")"
		end
		if numKeys > 0 and numKeys ~= rawlen(v) then
			return false, "104: Cannot store Array with holes / numeric keys (" .. path .. ")"
		end
		for k, x in v do
			local ok, err = storable(x, path .. "." .. tostring(k), depth + 1)
			if not ok then
				return false, err
			end
		end
		return true
	end
	return false, "104: Cannot store " .. t .. " in data store (" .. path .. ")"
end

local function jsonEncode(v: any): string
	if type(v) ~= "table" then
		return serde.encode("json", { __v = v })
	end
	return serde.encode("json", v)
end
local function jsonDecode(s: string?): any
	if s == nil then
		return nil
	end
	local d = serde.decode("json", s)
	if type(d) == "table" and d.__v ~= nil and next(d, next(d)) == nil then
		return d.__v
	end
	if type(d) == "table" and next(d) == "__v" then
		return d.__v
	end
	return d
end

-- ===================================================================== world

local World = {}
World.__index = World

function Roblox.new(opts: any?): any
	local o = opts or {}
	local w = setmetatable({}, World)
	w.opts = o
	w.root = o.root or "."
	w.seed = o.seed or 1
	w.rng = newRng(w.seed)
	w.now = 0
	w.epoch = o.epoch or 1_795_000_000
	w.frame = o.frame or (1 / 60)
	w.heartbeatStep = o.heartbeatStep or (1 / 10)
	w.signalBehavior = o.signalBehavior or "Immediate"
	w.studio = o.studio == true
	w.strictProps = o.strictProps ~= false
	w.heap = {}
	w.seq = 0
	w.waitTok = setmetatable({}, { __mode = "k" })
	w.current = nil
	w.errors = {}
	w.logs = {}
	w.logCount = 0
	w.maxLogs = o.maxLogs or 4000
	w.misuse = {}
	w.misuseSeen = {}
	w.gaps = {}
	w.gapSeen = {}
	w.wireIssues = {}
	w.infiniteYields = {}
	w.modules = {}
	w.spies = o.spies or {}
	w.dataPatch = o.dataPatch or {}
	w.clients = {}
	w.playersById = {}
	w.kicks = {}
	w.bindToClose = {}
	w.stats = { connections = 0, instancesCreated = 0, threadsSpawned = 0, pops = 0 }
	w.shared = {}
	w.G = {}
	w.fileIndex = {}
	w.analytics = {}
	w.analyticsCount = 0
	w.chatLog = {}
	w.messaging = {}
	w.listeners = { clientEvent = {}, receipt = {} }
	w.perf = {}
	w.CM = {}
	for k, v in BASE_CM do
		w.CM[k] = v
	end
	w:_initServices()
	w:_buildTree(o.project or "default.project.json")
	return w
end

-- ---------------------------------------------------------------- recording

function World:_log(level: string, msg: string)
	self.logCount += 1
	table.insert(self.logs, { level = level, msg = msg, t = self.now })
	if #self.logs > self.maxLogs then
		table.remove(self.logs, 1)
	end
	if self.opts.verbose then
		print(`[{level} {string.format("%.2f", self.now)}] {msg}`)
	end
	if self.opts.onLog then
		self.opts.onLog(level, msg)
	end
end

function World:_recordError(where: string, msg: any, co: thread?)
	local m = cleanMsg(msg)
	local trace = if co then cleanMsg(debug.traceback(co, m)) else m
	table.insert(self.errors, { where = where, msg = m, trace = trace, t = self.now })
	self:_log("error", where .. ": " .. m)
end

function World:_misuse(kind: string, detail: string)
	local key = kind .. "|" .. detail
	if self.misuseSeen[key] then
		self.misuseSeen[key] += 1
		return
	end
	self.misuseSeen[key] = 1
	table.insert(self.misuse, { kind = kind, detail = detail, t = self.now })
end

function World:_gap(detail: string)
	if not self.gapSeen[detail] then
		self.gapSeen[detail] = true
		table.insert(self.gaps, detail)
	end
end

function World:_wireIssue(ctx: string, kind: string)
	local key = ctx .. ": " .. kind
	self.wireIssues[key] = (self.wireIssues[key] or 0) + 1
end

-- ---------------------------------------------------------------- scheduler

local function heapPush(h: { any }, e: any)
	table.insert(h, e)
	local i = #h
	while i > 1 do
		local p = i // 2
		local a, b = h[p], h[i]
		if a.at < b.at or (a.at == b.at and a.seq < b.seq) then
			break
		end
		h[p], h[i] = b, a
		i = p
	end
end

local function heapPop(h: { any }): any
	local n = #h
	if n == 0 then
		return nil
	end
	local top = h[1]
	h[1] = h[n]
	h[n] = nil
	n -= 1
	local i = 1
	while true do
		local l, r = i * 2, i * 2 + 1
		local s = i
		local function less(x, y)
			return h[x].at < h[y].at or (h[x].at == h[y].at and h[x].seq < h[y].seq)
		end
		if l <= n and less(l, s) then
			s = l
		end
		if r <= n and less(r, s) then
			s = r
		end
		if s == i then
			break
		end
		h[s], h[i] = h[i], h[s]
		i = s
	end
	return top
end

function World:_resume(co: thread, ...: any)
	local prev = self.current
	self.current = co
	local ok, err = coroutine.resume(co, ...)
	self.current = prev
	if not ok then
		self:_recordError("thread", err, co)
	end
end

function World:_schedule(at: number, co: thread, token: any, args: any)
	self.seq += 1
	heapPush(self.heap, { at = at, seq = self.seq, co = co, token = token, args = args })
end

-- Yield the running world thread until woken with this token.
function World:_yield(token: any): ...any
	local co = coroutine.running()
	if not coroutine.isyieldable() then
		error("RobloxStub: attempt to yield from a non-yieldable context (test driver must use w:run)", 3)
	end
	self.waitTok[co] = token
	return coroutine.yield()
end

function World:_wakeAt(at: number, co: thread, token: any, ...: any)
	self:_schedule(at, co, token, table.pack(...))
end

function World:sleep(dt: number): number
	local start = self.now
	local token = {}
	self:_wakeAt(self.now + math.max(dt or 0, self.frame), coroutine.running(), token)
	self:_yield(token)
	return self.now - start
end

function World:spawn(fn: any, ...: any): thread
	local co = if type(fn) == "thread" then fn else coroutine.create(fn)
	self.stats.threadsSpawned += 1
	self.waitTok[co] = nil
	self:_resume(co, ...)
	return co
end

function World:defer(fn: any, ...: any): thread
	local co = if type(fn) == "thread" then fn else coroutine.create(fn)
	local token = {}
	self.waitTok[co] = token
	self:_wakeAt(self.now, co, token, ...)
	return co
end

function World:delay(dt: number, fn: any, ...: any): thread
	local co = if type(fn) == "thread" then fn else coroutine.create(fn)
	local token = {}
	self.waitTok[co] = token
	self:_wakeAt(self.now + math.max(dt or 0, 0), co, token, ...)
	return co
end

function World:pump(untilT: number)
	local h = self.heap
	local guard = 0
	while true do
		local top = h[1]
		if top == nil or top.at > untilT then
			break
		end
		heapPop(h)
		if top.at > self.now then
			self.now = top.at
		end
		guard += 1
		if guard > 3_000_000 then
			error("RobloxStub: scheduler livelock (3M resumptions without time passing the target)")
		end
		local co = top.co
		if self.waitTok[co] == top.token and coroutine.status(co) == "suspended" then
			self.waitTok[co] = nil
			self.stats.pops += 1
			if top.args then
				self:_resume(co, table.unpack(top.args, 1, top.args.n))
			else
				self:_resume(co)
			end
		end
	end
	if untilT > self.now then
		self.now = untilT
	end
end

function World:advance(dt: number)
	assert(self.current == nil, "RobloxStub: w:advance must be called from the test driver")
	local target = self.now + dt
	local hb = self.services.RunService
	while self.now < target - 1e-9 do
		local stepEnd = math.min(target, self.now + self.heartbeatStep)
		self:pump(stepEnd)
		local sig = rawget(hb, "__events").Heartbeat
		if sig and next(sig.__conns) then
			self:_fire(sig, self.heartbeatStep)
			self:pump(self.now)
		end
	end
end

-- Run fn in a world thread and pump until it finishes (or timeout).
function World:run(fn: any, timeout: number?): ...any
	assert(self.current == nil, "RobloxStub: w:run must be called from the test driver")
	local done, res = false, nil
	self:spawn(function()
		res = table.pack(pcall(fn))
		done = true
	end)
	local deadline = self.now + (timeout or 120)
	while not done and self.now < deadline do
		local top = self.heap[1]
		local nextAt = if top then math.min(top.at, deadline) else deadline
		self:pump(math.max(nextAt, self.now))
		if top == nil then
			break
		end
	end
	if not done then
		error("RobloxStub: w:run timed out", 2)
	end
	if not res[1] then
		error(res[2], 0)
	end
	return table.unpack(res, 2, res.n)
end

-- Call fn in a coroutine that is not allowed to yield (UpdateAsync transforms,
-- non-yielding callbacks). Yielding is recorded as misuse and raises.
function World:_noYield(label: string, fn: any, ...: any): ...any
	local co = coroutine.create(fn)
	local prev = self.current
	self.current = co
	local res = table.pack(coroutine.resume(co, ...))
	self.current = prev
	if coroutine.status(co) ~= "dead" then
		self.waitTok[co] = nil
		pcall(coroutine.close, co)
		self:_misuse("yield-in-callback", label)
		error(label .. ": callback yielded (not allowed in Roblox)", 0)
	end
	if not res[1] then
		error(res[2], 0)
	end
	return table.unpack(res, 2, res.n)
end

-- ---------------------------------------------------------------- signals

local SignalMT = {}
SignalMT.__index = SignalMT

function World:_signal(name: string, opts: any?): any
	local s =
		setmetatable({ __typeof = "RBXScriptSignal", __w = self, __conns = {}, __name = name }, SignalMT)
	if opts then
		for k, v in opts do
			rawset(s, k, v)
		end
	end
	return s
end

function SignalMT.Connect(s: any, fn: any): any
	assert(type(fn) == "function", "Attempt to connect failed: Passed value is not a function")
	local w = s.__w
	local conn = { __typeof = "RBXScriptConnection", Connected = true }
	conn.fn = fn
	function conn.Disconnect(c: any)
		if c.Connected then
			c.Connected = false
			s.__conns[c] = nil
			w.stats.connections -= 1
		end
	end
	s.__conns[conn] = true
	s.__order = (s.__order or 0) + 1
	conn.order = s.__order
	w.stats.connections += 1
	if s.__onConnect then
		s.__onConnect(s, conn)
	end
	return conn
end

function SignalMT.Once(s: any, fn: any): any
	local conn
	conn = s:Connect(function(...)
		conn:Disconnect()
		fn(...)
	end)
	return conn
end

function SignalMT.ConnectParallel(s: any, fn: any): any
	return s:Connect(fn)
end

function SignalMT.Wait(s: any): ...any
	local w = s.__w
	local co = coroutine.running()
	local token = {}
	local conn
	conn = s:Connect(function(...)
		conn:Disconnect()
		w:_wakeAt(w.now, co, token, ...)
	end)
	return w:_yield(token)
end

function World:_fire(s: any, ...: any)
	local list = {}
	for c in s.__conns do
		table.insert(list, c)
	end
	table.sort(list, function(a, b)
		return a.order < b.order
	end)
	for _, c in list do
		if c.Connected then
			if self.signalBehavior == "Deferred" then
				self:defer(c.fn, ...)
			else
				self:spawn(c.fn, ...)
			end
		end
	end
end

function World:_disconnectAll(s: any)
	for c in s.__conns do
		c:Disconnect()
	end
end

-- ===================================================================== instances

local M = {} -- methods on every Instance
-- BASE_CM (class-specific methods, copied per world into w.CM) is declared at the top
local EV: { [string]: { string } } = {} -- class-specific events
local CB: { [string]: { [string]: boolean } } = {} -- writable callbacks
local COMMON_EVENTS = {
	"ChildAdded",
	"ChildRemoved",
	"DescendantAdded",
	"DescendantRemoving",
	"AncestryChanged",
	"Changed",
	"Destroying",
	"AttributeChanged",
}

local InstanceMT = {}

local function fullName(inst: any): string
	local parts = {}
	local cur = inst
	while cur and rawget(cur, "__class") ~= "DataModel" do
		table.insert(parts, 1, rawget(cur, "__props").Name)
		cur = rawget(cur, "__parent")
	end
	return table.concat(parts, ".")
end

local function lookupChain(info: any, map: { [string]: any }, key: string): any
	if info == nil then
		return nil
	end
	for _, cn in info.chain do
		local t = map[cn]
		if t and t[key] ~= nil then
			return t[key]
		end
	end
	return nil
end

local function hasEvent(info: any, className: string, key: string): boolean
	if table.find(COMMON_EVENTS, key) then
		return true
	end
	local chain = if info then info.chain else { className }
	for _, cn in chain do
		local list = EV[cn]
		if list and table.find(list, key) then
			return true
		end
	end
	return false
end

local function findChild(inst: any, name: string): any
	for _, c in rawget(inst, "__children") do
		if rawget(c, "__props").Name == name then
			return c
		end
	end
	return nil
end

function InstanceMT.__index(self: any, k: any): any
	local w = rawget(self, "__w")
	local className = rawget(self, "__class")
	local info = rawget(self, "__info")
	local CMw = rawget(w, "CM")
	local cm = lookupChain(info, CMw, k) or (CMw[className] and CMw[className][k])
	if cm ~= nil then
		return cm
	end
	if M[k] ~= nil then
		return M[k]
	end
	if k == "Parent" then
		return rawget(self, "__parent")
	elseif k == "ClassName" then
		return className
	end
	local props = rawget(self, "__props")
	local v = props[k]
	if v ~= nil then
		return v
	end
	if (k == "Position" or k == "Orientation" or k == "Rotation") and info and info.chainSet.BasePart then
		local cf = props.CFrame or roblox.CFrame.new()
		if k == "Position" then
			return cf.Position
		end
		local rx, ry, rz = cf:ToOrientation()
		return roblox.Vector3.new(math.deg(rx), math.deg(ry), math.deg(rz))
	end
	if type(k) == "string" and hasEvent(info, className, k) then
		local evs = rawget(self, "__events")
		local s = evs[k]
		if s == nil then
			s = w:_signal(className .. "." .. k)
			evs[k] = s
			local hook = rawget(self, "__onEvent")
			if hook then
				hook(self, k, s)
			end
		end
		return s
	end
	local cbs = lookupChain(info, CB, k)
	if cbs then
		error(
			`{k} is a callback member of {className}; you can only set the callback value, get is not available`,
			2
		)
	end
	if type(k) == "string" then
		local child = findChild(self, k)
		if child then
			return child
		end
	end
	if info and info.props[k] then
		local p = info.props[k]
		if p.Tags and table.find(p.Tags, "Deprecated") then
			w:_misuse("deprecated-property", `{className}.{k} (read)`)
		end
		return defaultOf(className, k)
	end
	if rawget(self, "__generic") then
		w:_gap(`{className}.{tostring(k)} is not stubbed`)
		error(`RobloxStub gap: {className}.{tostring(k)} is not stubbed`, 2)
	end
	error(`{tostring(k)} is not a valid member of {className} "{fullName(self)}"`, 2)
end

local function typeOk(dt: string, v: any): boolean
	if dt == "Bool" then
		return type(v) == "boolean"
	elseif NUMERIC[dt] then
		return type(v) == "number"
	elseif dt == "String" then
		return type(v) == "string" or type(v) == "number"
	elseif dt == "Content" then
		return type(v) == "string" or nativeTypeof(v) == "Content"
	elseif dt == "Ref" then
		return v == nil or isInst(v)
	end
	local enumName = string.match(dt, "^Enum%.(.+)$")
	if enumName then
		if nativeTypeof(v) == "EnumItem" then
			return v.EnumType == REnum[enumName]
		elseif type(v) == "string" then
			return (pcall(function()
				return REnum[enumName][v]
			end))
		elseif type(v) == "number" then
			return true
		end
		return false
	end
	local known = {
		Vector3 = true,
		Vector2 = true,
		CFrame = true,
		Color3 = true,
		UDim = true,
		UDim2 = true,
		BrickColor = true,
		NumberSequence = true,
		ColorSequence = true,
		NumberRange = true,
		Rect = true,
		Font = true,
	}
	if known[dt] then
		return nativeTypeof(v) == dt
	end
	return true
end

function InstanceMT.__newindex(self: any, k: any, v: any)
	local w = rawget(self, "__w")
	local className = rawget(self, "__class")
	local info = rawget(self, "__info")
	if k == "Parent" then
		M._setParent(self, v)
		return
	end
	if lookupChain(info, CB, k) then
		if v ~= nil and type(v) ~= "function" then
			error(`{k} must be a function`, 2)
		end
		rawget(self, "__callbacks")[k] = v
		local hook = rawget(self, "__onCallback")
		if hook then
			hook(self, k, v)
		end
		return
	end
	if rawget(self, "__destroyed") and k ~= "Name" then
		-- Roblox allows property writes on destroyed instances; nothing to do
	end
	local p = info and info.props[k]
	if p == nil then
		if rawget(self, "__generic") or info == nil then
			rawget(self, "__props")[k] = v
			return
		end
		error(`{tostring(k)} is not a valid member of {className} "{fullName(self)}"`, 2)
	end
	if w.strictProps then
		local scr = p.Scriptability
		if scr == "None" then
			w:_misuse("not-scriptable", `{className}.{k}`)
			error(`The current thread cannot write '{k}' (not scriptable) on {className}`, 2)
		elseif scr == "Read" or (p.Tags and table.find(p.Tags, "ReadOnly")) then
			w:_misuse("read-only", `{className}.{k}`)
			error(`Unable to assign property {k}. Property is read only`, 2)
		end
		if p.Tags and table.find(p.Tags, "Deprecated") then
			w:_misuse("deprecated-property", `{className}.{k}`)
		end
		if not typeOk(p.Datatype, v) then
			w:_misuse("bad-type", `{className}.{k} = {typeofX(v)} (expects {p.Datatype})`)
			error(`Unable to assign property {k}. {p.Datatype} expected, got {typeofX(v)}`, 2)
		end
	end
	local enumName = string.match(p.Datatype or "", "^Enum%.(.+)$")
	if enumName and type(v) == "string" then
		v = REnum[enumName][v]
	end
	local props = rawget(self, "__props")
	if info and info.chainSet.BasePart and (k == "Position" or k == "Orientation" or k == "Rotation") then
		local cf = props.CFrame or roblox.CFrame.new()
		if k == "Position" then
			props.CFrame = roblox.CFrame.new(v) * (cf - cf.Position)
		else
			props.CFrame = roblox.CFrame.new(cf.Position)
				* roblox.CFrame.fromOrientation(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
		end
		return
	end
	if props[k] == v then
		return
	end
	props[k] = v
	local evs = rawget(self, "__events")
	if evs.Changed then
		w:_fire(evs.Changed, k)
	end
	local pcs = rawget(self, "__propSignals")
	if pcs and pcs[k] then
		w:_fire(pcs[k])
	end
end

InstanceMT.__tostring = function(self: any)
	return rawget(self, "__props").Name
end

function World:_newInstance(className: string, name: string?, generic: boolean?): any
	local inst = {
		__typeof = "Instance",
		__w = self,
		__class = className,
		__info = classInfo(className),
		__props = { Name = name or className },
		__children = {},
		__parent = nil,
		__attrs = {},
		__events = {},
		__callbacks = {},
		__generic = generic,
	}
	self.stats.instancesCreated += 1
	return setmetatable(inst, InstanceMT)
end

-- -------------------------------------------------------- generic methods

local function descendants(inst: any, out: { any })
	for _, c in rawget(inst, "__children") do
		table.insert(out, c)
		descendants(c, out)
	end
	return out
end

local function isA(inst: any, cls: string): boolean
	local info = rawget(inst, "__info")
	if info then
		return info.chainSet[cls] == true
	end
	return rawget(inst, "__class") == cls or cls == "Instance"
end

function M._setParent(self: any, newParent: any)
	local w = rawget(self, "__w")
	if rawget(self, "__parentLocked") then
		error(
			`The Parent property of {rawget(self, "__props").Name} is locked, current parent: NULL, new parent {if newParent
				then rawget(newParent, "__props").Name
				else "NULL"}`,
			3
		)
	end
	if newParent ~= nil and not isInst(newParent) then
		error("Parent must be an Instance or nil", 3)
	end
	local old = rawget(self, "__parent")
	if old == newParent then
		return
	end
	local cur = newParent
	while cur do
		if cur == self then
			error(
				"Attempt to set parent of "
					.. fullName(self)
					.. " to "
					.. fullName(newParent)
					.. " would result in circular reference",
				3
			)
		end
		cur = rawget(cur, "__parent")
	end
	if old then
		local kids = rawget(old, "__children")
		local i = table.find(kids, self)
		if i then
			table.remove(kids, i)
		end
		local a = old
		while a do
			local ev = rawget(a, "__events").DescendantRemoving
			if ev then
				w:_fire(ev, self)
			end
			a = rawget(a, "__parent")
		end
		local ev = rawget(old, "__events").ChildRemoved
		if ev then
			w:_fire(ev, self)
		end
	end
	rawset(self, "__parent", newParent)
	if newParent then
		table.insert(rawget(newParent, "__children"), self)
		local ev = rawget(newParent, "__events").ChildAdded
		if ev then
			w:_fire(ev, self)
		end
		local a = newParent
		while a do
			local dev = rawget(a, "__events").DescendantAdded
			if dev then
				w:_fire(dev, self)
			end
			a = rawget(a, "__parent")
		end
		local waiters = rawget(newParent, "__waiters")
		if waiters then
			local name = rawget(self, "__props").Name
			for i = #waiters, 1, -1 do
				local wt = waiters[i]
				if wt.name == name then
					table.remove(waiters, i)
					wt.done = true
					w:_wakeAt(w.now, wt.co, wt.token, self)
				end
			end
		end
	end
	local ac = rawget(self, "__events").AncestryChanged
	if ac then
		w:_fire(ac, self, newParent)
	end
end

function M.GetChildren(self: any): { any }
	return table.clone(rawget(self, "__children"))
end
function M.GetDescendants(self: any): { any }
	return descendants(self, {})
end
function M.FindFirstChild(self: any, name: string, recursive: boolean?): any
	if recursive then
		for _, d in descendants(self, {}) do
			if rawget(d, "__props").Name == name then
				return d
			end
		end
		return nil
	end
	return findChild(self, name)
end
function M.FindFirstChildOfClass(self: any, cls: string): any
	for _, c in rawget(self, "__children") do
		if rawget(c, "__class") == cls then
			return c
		end
	end
	return nil
end
function M.FindFirstChildWhichIsA(self: any, cls: string, recursive: boolean?): any
	local list = if recursive then descendants(self, {}) else rawget(self, "__children")
	for _, c in list do
		if isA(c, cls) then
			return c
		end
	end
	return nil
end
function M.FindFirstAncestor(self: any, name: string): any
	local a = rawget(self, "__parent")
	while a do
		if rawget(a, "__props").Name == name then
			return a
		end
		a = rawget(a, "__parent")
	end
	return nil
end
function M.FindFirstAncestorOfClass(self: any, cls: string): any
	local a = rawget(self, "__parent")
	while a do
		if rawget(a, "__class") == cls then
			return a
		end
		a = rawget(a, "__parent")
	end
	return nil
end
function M.FindFirstAncestorWhichIsA(self: any, cls: string): any
	local a = rawget(self, "__parent")
	while a do
		if isA(a, cls) then
			return a
		end
		a = rawget(a, "__parent")
	end
	return nil
end
function M.IsA(self: any, cls: string): boolean
	return isA(self, cls)
end
function M.IsDescendantOf(self: any, anc: any): boolean
	local a = rawget(self, "__parent")
	while a do
		if a == anc then
			return true
		end
		a = rawget(a, "__parent")
	end
	return false
end
function M.IsAncestorOf(self: any, d: any): boolean
	return isInst(d) and M.IsDescendantOf(d, self)
end
function M.GetFullName(self: any): string
	return fullName(self)
end
function M.WaitForChild(self: any, name: string, timeout: number?): any
	local w = rawget(self, "__w")
	if type(name) ~= "string" then
		error("Argument 1 missing or nil", 2)
	end
	local c = findChild(self, name)
	if c then
		return c
	end
	if not coroutine.isyieldable() then
		error(`RobloxStub: {fullName(self)}:WaitForChild("{name}") would yield in a non-yieldable context`, 2)
	end
	local co = coroutine.running()
	local token = {}
	local waiters = rawget(self, "__waiters")
	if waiters == nil then
		waiters = {}
		rawset(self, "__waiters", waiters)
	end
	local entry = { name = name, co = co, token = token, done = false }
	table.insert(waiters, entry)
	if timeout then
		w:_wakeAt(w.now + timeout, co, token, nil)
	else
		w:delay(5, function()
			if not entry.done then
				local msg = `Infinite yield possible on '{fullName(self)}:WaitForChild("{name}")'`
				table.insert(w.infiniteYields, msg)
				w:_log("warn", msg)
			end
		end)
	end
	local res = w:_yield(token)
	entry.done = true
	local i = table.find(waiters, entry)
	if i then
		table.remove(waiters, i)
	end
	return res
end
function M.ClearAllChildren(self: any)
	for _, c in table.clone(rawget(self, "__children")) do
		c:Destroy()
	end
end
function M.Destroy(self: any)
	local w = rawget(self, "__w")
	if rawget(self, "__destroyed") then
		return
	end
	local ev = rawget(self, "__events").Destroying
	if ev then
		w:_fire(ev)
	end
	for _, c in table.clone(rawget(self, "__children")) do
		M.Destroy(c)
	end
	rawset(self, "__destroyed", true)
	if rawget(self, "__parent") then
		M._setParent(self, nil)
	end
	rawset(self, "__parentLocked", true)
	for _, s in rawget(self, "__events") do
		w:_disconnectAll(s)
	end
	local pcs = rawget(self, "__propSignals")
	if pcs then
		for _, s in pcs do
			w:_disconnectAll(s)
		end
	end
	local ac = rawget(self, "__attrSignals")
	if ac then
		for _, s in ac do
			w:_disconnectAll(s)
		end
	end
end
function M.Remove(self: any)
	rawget(self, "__w"):_misuse("deprecated-method", "Instance:Remove")
	M._setParent(self, nil)
end
function M.Clone(self: any): any
	if rawget(self, "__props").Archivable == false then
		return nil
	end
	local w = rawget(self, "__w")
	local c = w:_newInstance(rawget(self, "__class"), rawget(self, "__props").Name)
	for k, v in rawget(self, "__props") do
		rawget(c, "__props")[k] = v
	end
	for k, v in rawget(self, "__attrs") do
		rawget(c, "__attrs")[k] = v
	end
	for _, ch in rawget(self, "__children") do
		local cc = M.Clone(ch)
		if cc then
			M._setParent(cc, c)
		end
	end
	rawset(c, "__file", rawget(self, "__file"))
	rawset(c, "__json", rawget(self, "__json"))
	return c
end

local ATTR_TYPES = {
	boolean = true,
	number = true,
	string = true,
	UDim = true,
	UDim2 = true,
	BrickColor = true,
	Color3 = true,
	Vector2 = true,
	Vector3 = true,
	CFrame = true,
	NumberSequence = true,
	ColorSequence = true,
	NumberRange = true,
	Rect = true,
	Font = true,
	EnumItem = true,
}
function M.SetAttribute(self: any, name: string, value: any)
	local w = rawget(self, "__w")
	if
		type(name) ~= "string"
		or #name > 100
		or not string.match(name, "^[%w_]+$")
		or string.sub(name, 1, 3) == "RBX"
	then
		w:_misuse("bad-attribute-name", tostring(name))
		error("Attribute name is invalid: " .. tostring(name), 2)
	end
	if value ~= nil and not ATTR_TYPES[typeofX(value)] then
		w:_misuse("bad-attribute-type", `{name} = {typeofX(value)}`)
		error(`{typeofX(value)} is not a supported attribute type`, 2)
	end
	local attrs = rawget(self, "__attrs")
	if attrs[name] == value then
		return
	end
	attrs[name] = value
	local ev = rawget(self, "__events").AttributeChanged
	if ev then
		w:_fire(ev, name)
	end
	local sigs = rawget(self, "__attrSignals")
	if sigs and sigs[name] then
		w:_fire(sigs[name])
	end
end
function M.GetAttribute(self: any, name: string): any
	return rawget(self, "__attrs")[name]
end
function M.GetAttributes(self: any): any
	return table.clone(rawget(self, "__attrs"))
end
function M.GetAttributeChangedSignal(self: any, name: string): any
	local sigs = rawget(self, "__attrSignals")
	if sigs == nil then
		sigs = {}
		rawset(self, "__attrSignals", sigs)
	end
	if sigs[name] == nil then
		sigs[name] = rawget(self, "__w"):_signal("AttributeChanged:" .. name)
	end
	return sigs[name]
end
function M.GetPropertyChangedSignal(self: any, prop: string): any
	local info = rawget(self, "__info")
	if info and not info.props[prop] and prop ~= "Parent" and prop ~= "Name" then
		error(`{prop} is not a valid property name.`, 2)
	end
	local sigs = rawget(self, "__propSignals")
	if sigs == nil then
		sigs = {}
		rawset(self, "__propSignals", sigs)
	end
	if sigs[prop] == nil then
		sigs[prop] = rawget(self, "__w"):_signal("PropertyChanged:" .. prop)
	end
	return sigs[prop]
end
function M.AddTag(self: any, tag: string)
	local t = rawget(self, "__tags") or {}
	rawset(self, "__tags", t)
	t[tag] = true
end
function M.RemoveTag(self: any, tag: string)
	local t = rawget(self, "__tags")
	if t then
		t[tag] = nil
	end
end
function M.HasTag(self: any, tag: string): boolean
	local t = rawget(self, "__tags")
	return t ~= nil and t[tag] == true
end
function M.GetTags(self: any): { string }
	local out = {}
	for k in rawget(self, "__tags") or {} do
		table.insert(out, k)
	end
	return out
end
function M.GetActor(_self: any): any
	return nil
end

-- -------------------------------------------------------- class methods

BASE_CM.PVInstance = {
	PivotTo = function(self: any, cf: any)
		if nativeTypeof(cf) ~= "CFrame" then
			error("Unable to cast to CFrame", 2)
		end
		rawset(self, "__pivot", cf)
		local props = rawget(self, "__props")
		if isA(self, "BasePart") then
			props.CFrame = cf
		elseif props.PrimaryPart then
			rawget(props.PrimaryPart, "__props").CFrame = cf
		end
	end,
	GetPivot = function(self: any): any
		local props = rawget(self, "__props")
		if props.PrimaryPart then
			return rawget(props.PrimaryPart, "__props").CFrame or roblox.CFrame.new()
		end
		return rawget(self, "__pivot") or props.CFrame or roblox.CFrame.new()
	end,
}
BASE_CM.Model = {
	SetPrimaryPartCFrame = function(self: any, cf: any)
		rawget(self, "__w"):_misuse("deprecated-method", "Model:SetPrimaryPartCFrame")
		rawset(self, "__pivot", cf)
	end,
	GetBoundingBox = function(self: any): (any, any)
		return BASE_CM.PVInstance.GetPivot(self), roblox.Vector3.new(4, 4, 4)
	end,
	GetExtentsSize = function(_self: any): any
		return roblox.Vector3.new(4, 4, 4)
	end,
	ScaleTo = function(self: any, s: number)
		rawset(self, "__scale", s)
	end,
	GetScale = function(self: any): number
		return rawget(self, "__scale") or 1
	end,
}
BASE_CM.BasePart = {
	GetTouchingParts = function()
		return {}
	end,
	ApplyImpulse = function() end,
	SetNetworkOwner = function() end,
	GetMass = function()
		return 1
	end,
}
BASE_CM.Humanoid = {
	TakeDamage = function() end,
	MoveTo = function() end,
}

-- RemoteEvent
EV.RemoteEvent = { "OnServerEvent", "OnClientEvent" }
EV.UnreliableRemoteEvent = { "OnServerEvent", "OnClientEvent" }
local function remoteFireClient(self: any, player: any, ...: any)
	local w = rawget(self, "__w")
	if not (isInst(player) and rawget(player, "__class") == "Player") then
		w:_misuse("FireClient", "non-Player argument to " .. rawget(self, "__props").Name)
		error("FireClient: player argument must be a Player object", 2)
	end
	w:_deliverToClient(player, rawget(self, "__props").Name, table.pack(...))
end
local function remoteFireAll(self: any, ...: any)
	local w = rawget(self, "__w")
	local args = table.pack(...)
	for _, p in rawget(w.services.Players, "__children") do
		if rawget(p, "__class") == "Player" then
			w:_deliverToClient(p, rawget(self, "__props").Name, args)
		end
	end
end
local function remoteFireServer(self: any)
	rawget(self, "__w"):_misuse(
		"FireServer",
		"FireServer called on the server: " .. rawget(self, "__props").Name
	)
	error("FireServer can only be called from the client", 2)
end
BASE_CM.RemoteEvent =
	{ FireClient = remoteFireClient, FireAllClients = remoteFireAll, FireServer = remoteFireServer }
BASE_CM.UnreliableRemoteEvent = BASE_CM.RemoteEvent
CB.RemoteFunction = { OnServerInvoke = true, OnClientInvoke = true }
BASE_CM.RemoteFunction = {
	InvokeClient = function(self: any)
		rawget(self, "__w"):_misuse(
			"InvokeClient",
			"server InvokeClient (can hang forever): " .. rawget(self, "__props").Name
		)
		error("RobloxStub: InvokeClient is not supported (and unsafe on the server)", 2)
	end,
	InvokeServer = function(self: any)
		error("InvokeServer can only be called from the client", 2)
	end,
}
EV.BindableEvent = { "Event" }
BASE_CM.BindableEvent = {
	Fire = function(self: any, ...: any)
		local s = InstanceMT.__index(self, "Event")
		rawget(self, "__w"):_fire(s, ...)
	end,
}
CB.BindableFunction = { OnInvoke = true }
BASE_CM.BindableFunction = {
	Invoke = function(self: any, ...: any): ...any
		local cb = rawget(self, "__callbacks").OnInvoke
		if cb == nil then
			error("RobloxStub: BindableFunction has no OnInvoke (would yield forever)", 2)
		end
		return cb(...)
	end,
}
CB.TextChannel = { ShouldDeliverCallback = true, OnIncomingMessage = true }
EV.TextChannel = { "MessageReceived" }
BASE_CM.TextChannel = {
	AddUserAsync = function(self: any, userId: number): (any, boolean)
		local w = rawget(self, "__w")
		local p = w.playersById[userId]
		local src = w:_newInstance("TextSource", if p then rawget(p, "__props").Name else tostring(userId))
		rawget(src, "__props").UserId = userId
		M._setParent(src, self)
		return src, true
	end,
	SendAsync = function(self: any) end,
	DisplaySystemMessage = function() end,
}
EV.Player =
	{ "CharacterAdded", "CharacterRemoving", "CharacterAppearanceLoaded", "Chatted", "Idled", "OnTeleport" }
BASE_CM.Player = {
	Kick = function(self: any, msg: string?)
		local w = rawget(self, "__w")
		table.insert(w.kicks, { userId = rawget(self, "__props").UserId, msg = msg, t = w.now })
		w:_log("kick", `{rawget(self, "__props").UserId}: {tostring(msg)}`)
		w:defer(function()
			w:removePlayer(self)
		end)
	end,
	IsFriendsWith = function(self: any, userId: number): boolean
		local w = rawget(self, "__w")
		w:sleep(0.05)
		local a, b = rawget(self, "__props").UserId, userId
		local key = if a < b then `{a}:{b}` else `{b}:{a}`
		return w.friends ~= nil and w.friends[key] == true
	end,
	GetRankInGroup = function(self: any)
		rawget(self, "__w"):sleep(0.05)
		return 0
	end,
	IsInGroup = function(self: any)
		rawget(self, "__w"):sleep(0.05)
		return false
	end,
	GetRoleInGroup = function(self: any)
		rawget(self, "__w"):sleep(0.05)
		return "Guest"
	end,
	LoadCharacter = function(self: any)
		rawget(self, "__w"):_spawnCharacter(self)
	end,
	GetNetworkPing = function()
		return 0.05
	end,
	GetJoinData = function()
		return {}
	end,
}
EV.Players = { "PlayerAdded", "PlayerRemoving", "PlayerMembershipChanged" }
BASE_CM.Players = {
	GetPlayers = function(self: any): { any }
		local out = {}
		for _, c in rawget(self, "__children") do
			if rawget(c, "__class") == "Player" then
				table.insert(out, c)
			end
		end
		return out
	end,
	GetPlayerByUserId = function(self: any, id: number): any
		local w = rawget(self, "__w")
		if type(id) ~= "number" then
			error("Unable to cast value to std::string / int64", 2)
		end
		return w.playersById[id]
	end,
	GetPlayerFromCharacter = function(self: any, ch: any): any
		local w = rawget(self, "__w")
		for _, p in w.playersById do
			if rawget(p, "__props").Character == ch then
				return p
			end
		end
		return nil
	end,
	GetNameFromUserIdAsync = function(self: any, id: number): string
		rawget(self, "__w"):sleep(0.05)
		return "User" .. tostring(id)
	end,
	GetUserIdFromNameAsync = function(self: any): number
		rawget(self, "__w"):sleep(0.05)
		return 1
	end,
	GetFriendsAsync = function(self: any): any
		rawget(self, "__w"):_gap("Players:GetFriendsAsync")
		error("RobloxStub gap: Players:GetFriendsAsync", 2)
	end,
	BanAsync = function(self: any)
		rawget(self, "__w"):_gap("Players:BanAsync")
	end,
}

-- ===================================================================== services

local SERVICE_NAMES = {
	"Workspace",
	"Players",
	"Lighting",
	"ReplicatedStorage",
	"ReplicatedFirst",
	"ServerScriptService",
	"ServerStorage",
	"StarterPlayer",
	"StarterGui",
	"StarterPack",
	"SoundService",
	"Teams",
	"Chat",
	"RunService",
	"HttpService",
	"DataStoreService",
	"MemoryStoreService",
	"TextService",
	"MarketplaceService",
	"TextChatService",
	"AnalyticsService",
	"CollectionService",
	"TweenService",
	"Debris",
	"MessagingService",
	"BadgeService",
	"PolicyService",
	"PhysicsService",
	"MaterialService",
	"LocalizationService",
	"GroupService",
	"SocialService",
	"TeleportService",
	"ContentProvider",
	"UserInputService",
	"GuiService",
	"HapticService",
	"ProximityPromptService",
	"PathfindingService",
	"AssetService",
	"AvatarEditorService",
	"ContextActionService",
	"VoiceChatService",
	"ExperienceNotificationService",
}

function World:_initServices()
	local w = self
	local game = self:_newInstance("DataModel", "Game")
	self.game = game
	local gp = rawget(game, "__props")
	gp.JobId = self.opts.jobId or "job-0000"
	gp.PlaceId = self.opts.placeId or 1111
	gp.GameId = self.opts.gameId or 2222
	gp.PlaceVersion = 1
	gp.PrivateServerId = self.opts.privateServerId or ""
	gp.PrivateServerOwnerId = self.opts.privateServerOwnerId or 0
	gp.CreatorId = 1
	gp.CreatorType = REnum.CreatorType.User
	self.services = {}
	for _, n in SERVICE_NAMES do
		local s = self:_newInstance(n, n)
		rawset(s, "__isService", true)
		self.services[n] = s
		rawset(s, "__parent", game)
		table.insert(rawget(game, "__children"), s)
	end
	self.workspace = self.services.Workspace
	w.CM.DataModel = {
		GetService = function(g: any, name: string): any
			local s = w.services[name]
			if s then
				return s
			end
			local info = classInfo(name)
			if info and info.tags.Service then
				w:_gap("service " .. name .. " is generic (methods not stubbed)")
				s = w:_newInstance(name, name, true)
				rawset(s, "__isService", true)
				w.services[name] = s
				rawset(s, "__parent", g)
				table.insert(rawget(g, "__children"), s)
				return s
			end
			error(`'{tostring(name)}' is not a valid Service name`, 2)
		end,
		FindService = function(_g: any, name: string): any
			return w.services[name]
		end,
		BindToClose = function(_g: any, fn: any)
			table.insert(w.bindToClose, fn)
		end,
		IsLoaded = function()
			return true
		end,
	}
	EV.DataModel = { "Loaded", "Close" }
	w.CM.Workspace = {
		GetServerTimeNow = function(): number
			return w.epoch + w.now
		end,
		Raycast = function()
			return nil
		end,
		GetPartBoundsInBox = function()
			return {}
		end,
		GetPartBoundsInRadius = function()
			return {}
		end,
		GetPartsInPart = function()
			return {}
		end,
		Blockcast = function()
			return nil
		end,
		Spherecast = function()
			return nil
		end,
	}
	self:_initRunService()
	self:_initHttp()
	self:_initDataStore()
	self:_initMemoryStore()
	self:_initText()
	self:_initMarket()
	self:_initChat()
	self:_initMisc()
end

function World:_initRunService()
	local w = self
	EV.RunService = {
		"Heartbeat",
		"Stepped",
		"PreSimulation",
		"PostSimulation",
		"PreAnimation",
		"PreRender",
		"RenderStepped",
	}
	w.CM.RunService = {
		IsStudio = function()
			return w.studio
		end,
		IsServer = function()
			return true
		end,
		IsClient = function()
			return false
		end,
		IsRunning = function()
			return true
		end,
		IsRunMode = function()
			return false
		end,
		IsEdit = function()
			return false
		end,
		BindToRenderStep = function()
			w:_misuse("server-only", "RunService:BindToRenderStep on the server")
			error("BindToRenderStep can only be called from local scripts", 2)
		end,
	}
	rawset(self.services.RunService, "__onEvent", function(_s, k)
		if k == "RenderStepped" or k == "PreRender" then
			w:_misuse("server-only", "RunService." .. k .. " used on the server")
		end
	end)
end

function World:_initHttp()
	local w = self
	w.CM.HttpService = {
		GenerateGUID = function(_s: any, wrap: boolean?): string
			local hex = "0123456789ABCDEF"
			local function h(n)
				local t = {}
				for i = 1, n do
					local d = w.rng.int(1, 16)
					t[i] = string.sub(hex, d, d)
				end
				return table.concat(t)
			end
			local g = `{h(8)}-{h(4)}-4{h(3)}-{h(4)}-{h(12)}`
			if wrap == nil or wrap == true then
				return "{" .. g .. "}"
			end
			return g
		end,
		JSONEncode = function(_s: any, v: any): string
			local ok, err = storable(v, "value", 0)
			if not ok and type(v) == "table" then
				error("Can't convert to JSON: " .. tostring(err), 2)
			end
			return jsonEncode(v)
		end,
		JSONDecode = function(_s: any, s: string): any
			if type(s) ~= "string" then
				error("Can't parse JSON", 2)
			end
			local ok, v = pcall(jsonDecode, s)
			if not ok then
				error("Can't parse JSON", 2)
			end
			return v
		end,
		UrlEncode = function(_s: any, s: string): string
			return (
				string.gsub(s, "[^%w%-_%.~]", function(c)
					return string.format("%%%02X", string.byte(c))
				end)
			)
		end,
		GetAsync = function()
			error("Http requests are not enabled. Enable via game settings", 2)
		end,
		PostAsync = function()
			error("Http requests are not enabled. Enable via game settings", 2)
		end,
		RequestAsync = function()
			error("Http requests are not enabled. Enable via game settings", 2)
		end,
	}
end

-- ---------------------------------------------------------------- failures

-- A failure source shared by DataStore / MemoryStore / Text / Market fakes.
local function newFailures(w: any, prefix: string)
	local f = { rules = {}, rate = 0, outage = false, calls = 0, failures = 0, prefix = prefix }
	-- rule = { count = n, op = pattern?, store = pattern?, afterCommit = bool?, message = string? }
	function f.failNext(_self: any, n: number, rule: any?)
		local r = table.clone(rule or {})
		r.count = n
		table.insert(f.rules, r)
	end
	function f.check(op: string, store: string?): (boolean, string?, boolean?)
		f.calls += 1
		if f.outage then
			f.failures += 1
			return true, prefix .. " outage (injected)", false
		end
		for i, r in f.rules do
			if
				(r.op == nil or string.find(op, r.op))
				and (r.store == nil or (store and string.find(store, r.store)))
			then
				r.count -= 1
				if r.count <= 0 then
					table.remove(f.rules, i)
				end
				f.failures += 1
				return true, r.message or (prefix .. " " .. op .. " failed (injected)"), r.afterCommit == true
			end
		end
		if f.rate > 0 and w.rng.next() < f.rate then
			f.failures += 1
			return true,
				prefix .. " " .. op .. " failed (random injected)",
				(f.ambiguousRate or 0) > w.rng.next()
		end
		return false
	end
	return f
end

-- ---------------------------------------------------------------- DataStore

function World:_initDataStore()
	local w = self
	local ds =
		newFailures(w, "502: API Services rejected request with error. HTTP 500 (Internal Server Error).")
	ds.data = {} -- [storeName] = { [key] = json }
	ds.latency = self.opts.dsLatency or 0.05
	ds.budget = 300
	ds.doubleTransformRate = self.opts.dsDoubleTransformRate or 0
	ds.ops = 0
	ds.log = {}
	self.ds = ds
	local function checkKey(key: any, label: string)
		if type(key) ~= "string" and type(key) ~= "number" then
			error(label .. ": key must be a string", 3)
		end
		local k = tostring(key)
		if #k == 0 then
			error("101: Key name can't be empty.", 3)
		end
		if #k > 50 then
			w:_misuse("datastore-key", "key longer than 50 chars: " .. string.sub(k, 1, 60))
			error("102: Key name exceeds the 50 character limit.", 3)
		end
		return k
	end
	local function store(name: string)
		ds.data[name] = ds.data[name] or {}
		return ds.data[name]
	end
	local function begin(op: string, name: string)
		if not coroutine.isyieldable() then
			w:_misuse("yield-in-callback", "DataStore " .. op .. " called from a non-yieldable context")
			error("DataStore " .. op .. ": cannot yield here", 3)
		end
		ds.ops += 1
		if ds.budget <= 0 then
			w:_log(
				"warn",
				"DataStore request was added to queue. If request queue fills, further requests will be dropped. Try sending fewer requests. Key = "
					.. name
			)
		end
		w:sleep(ds.latency)
		local fail, msg, after = ds.check(op, name)
		return fail, msg, after
	end
	local function checkValue(v: any)
		local ok, err = storable(v, "value", 0)
		if not ok then
			w:_misuse("datastore-value", err)
			error(err, 0)
		end
		local enc = jsonEncode(v)
		if #enc > 4_194_304 then
			error("105: Serialized value exceeds 4MB limit.", 0)
		end
		return enc
	end
	local function keyInfo()
		return {
			Version = tostring(ds.ops),
			CreatedTime = 0,
			UpdatedTime = (w.epoch + w.now) * 1000,
			GetMetadata = function()
				return {}
			end,
			GetUserIds = function()
				return {}
			end,
		}
	end
	local function newStore(name: string, scope: string?): any
		local full = name .. (if scope then "/" .. scope else "")
		if #name > 50 then
			error("DataStore name exceeds 50 characters", 3)
		end
		local inst = w:_newInstance("DataStore", full)
		local api = {}
		function api.GetAsync(_s: any, key: any): (any, any)
			local k = checkKey(key, "GetAsync")
			local fail, msg = begin("GetAsync", full)
			if fail then
				error(msg, 2)
			end
			return jsonDecode(store(full)[k]), keyInfo()
		end
		function api.SetAsync(_s: any, key: any, value: any): string
			local k = checkKey(key, "SetAsync")
			if value == nil then
				error("Argument 2 missing or nil", 2)
			end
			local enc = checkValue(value)
			local fail, msg, after = begin("SetAsync", full)
			if fail and not after then
				error(msg, 2)
			end
			store(full)[k] = enc
			if fail then
				error(msg, 2)
			end
			return tostring(ds.ops)
		end
		function api.UpdateAsync(_s: any, key: any, fn: any): (any, any)
			local k = checkKey(key, "UpdateAsync")
			if type(fn) ~= "function" then
				error("UpdateAsync: transform must be a function", 2)
			end
			local fail, msg, after = begin("UpdateAsync", full)
			if fail and not after then
				error(msg, 2)
			end
			local s = store(full)
			if ds.doubleTransformRate > 0 and w.rng.next() < ds.doubleTransformRate then
				-- Roblox may call the transform more than once (conflicting writes).
				w:_noYield("UpdateAsync transform (" .. full .. ")", fn, jsonDecode(s[k]), keyInfo())
			end
			local new = w:_noYield("UpdateAsync transform (" .. full .. ")", fn, jsonDecode(s[k]), keyInfo())
			if new == nil then
				if fail then
					error(msg, 2)
				end
				return nil, nil
			end
			local enc = checkValue(new)
			s[k] = enc
			if fail then
				error(msg, 2)
			end
			return jsonDecode(enc), keyInfo()
		end
		function api.RemoveAsync(_s: any, key: any): (any, any)
			local k = checkKey(key, "RemoveAsync")
			local fail, msg, after = begin("RemoveAsync", full)
			if fail and not after then
				error(msg, 2)
			end
			local s = store(full)
			local old = s[k]
			s[k] = nil
			if fail then
				error(msg, 2)
			end
			return jsonDecode(old), keyInfo()
		end
		function api.IncrementAsync(_s: any, key: any, delta: number?): number
			local k = checkKey(key, "IncrementAsync")
			local fail, msg = begin("IncrementAsync", full)
			if fail then
				error(msg, 2)
			end
			local s = store(full)
			local v = (jsonDecode(s[k]) or 0) + (delta or 1)
			s[k] = jsonEncode(v)
			return v
		end
		function api.GetVersionAsync()
			w:_gap("DataStore:GetVersionAsync")
			error("RobloxStub gap: GetVersionAsync", 2)
		end
		function api.ListKeysAsync()
			w:_gap("DataStore:ListKeysAsync")
			error("RobloxStub gap: ListKeysAsync", 2)
		end
		rawset(inst, "__info", nil)
		rawset(inst, "__generic", nil)
		-- per-instance methods: look up through a private class key
		setmetatable(inst, {
			__index = function(t, k2)
				if api[k2] then
					return api[k2]
				end
				return InstanceMT.__index(t, k2)
			end,
			__newindex = InstanceMT.__newindex,
			__tostring = InstanceMT.__tostring,
		})
		return inst
	end
	local storesCache = {}
	w.CM.DataStoreService = {
		GetDataStore = function(_s: any, name: string, scope: string?): any
			if type(name) ~= "string" then
				error("GetDataStore: name must be a string", 2)
			end
			local key = name .. "\0" .. tostring(scope)
			storesCache[key] = storesCache[key] or newStore(name, scope)
			return storesCache[key]
		end,
		GetGlobalDataStore = function(s: any): any
			return w.CM.DataStoreService.GetDataStore(s, "__global")
		end,
		GetOrderedDataStore = function(_s: any, name: string): any
			w:_gap("DataStoreService:GetOrderedDataStore")
			return newStore("ordered:" .. name)
		end,
		GetRequestBudgetForRequestType = function(_s: any, kind: any): number
			if nativeTypeof(kind) ~= "EnumItem" or kind.EnumType ~= REnum.DataStoreRequestType then
				w:_misuse("enum", "GetRequestBudgetForRequestType expects Enum.DataStoreRequestType")
				error("Unable to cast to Enum.DataStoreRequestType", 2)
			end
			return ds.budget
		end,
	}
	-- test helpers
	function ds.read(_self: any, storeName: string, key: string): any
		local s = ds.data[storeName]
		return s and jsonDecode(s[key])
	end
	function ds.write(_self: any, storeName: string, key: string, value: any)
		store(storeName)[key] = jsonEncode(value)
	end
	function ds.keyCount(_self: any): number
		local n = 0
		for _, s in ds.data do
			for _ in s do
				n += 1
			end
		end
		return n
	end
end

-- ---------------------------------------------------------------- MemoryStore

function World:_initMemoryStore()
	local w = self
	local ms = newFailures(w, "MemoryStore request failed (injected)")
	ms.maps = {}
	ms.latency = self.opts.msLatency or 0.02
	self.ms = ms
	local MAX_EXP = 3_888_000
	local function begin(op: string, name: string)
		if not coroutine.isyieldable() then
			w:_misuse("yield-in-callback", "MemoryStore " .. op .. " called from a non-yieldable context")
			error("MemoryStore " .. op .. ": cannot yield here", 3)
		end
		w:sleep(ms.latency)
		local fail, msg = ms.check(op, name)
		if fail then
			error(msg, 3)
		end
	end
	local function checkExp(e: any)
		if type(e) ~= "number" or e <= 0 or e > MAX_EXP then
			w:_misuse("memorystore-expiration", "expiration " .. tostring(e) .. " outside (0, 3888000]")
			error("MemoryStore: expiration must be within (0, 45 days]", 3)
		end
	end
	local function checkVal(v: any)
		local ok, err = storable(v, "value", 0)
		if not ok then
			w:_misuse("memorystore-value", tostring(err))
			error(err, 3)
		end
		local enc = jsonEncode(v)
		if #enc > 32 * 1024 then
			error("MemoryStore: value exceeds 32KB", 3)
		end
		return enc
	end
	local function live(map: any, key: string): any
		local e = map[key]
		if e and e.expires <= w.now then
			map[key] = nil
			return nil
		end
		return e
	end
	local function newMap(name: string): any
		local data = {}
		ms.maps[name] = data
		local inst = w:_newInstance("MemoryStoreSortedMap", name)
		local api = {}
		function api.SetAsync(_s: any, key: string, value: any, expiration: number, sortKey: any): boolean
			if type(key) ~= "string" or #key == 0 or #key > 128 then
				error("MemoryStore: invalid key", 2)
			end
			checkExp(expiration)
			local enc = checkVal(value)
			begin("SetAsync", name)
			data[key] = { value = enc, sortKey = sortKey, expires = w.now + expiration }
			return true
		end
		function api.GetAsync(_s: any, key: string): (any, any)
			begin("GetAsync", name)
			local e = live(data, key)
			if e == nil then
				return nil, nil
			end
			return jsonDecode(e.value), e.sortKey
		end
		function api.RemoveAsync(_s: any, key: string)
			begin("RemoveAsync", name)
			data[key] = nil
		end
		function api.UpdateAsync(_s: any, key: string, fn: any, expiration: number): any
			checkExp(expiration)
			begin("UpdateAsync", name)
			local e = live(data, key)
			local newV, newSort = w:_noYield(
				"MemoryStore UpdateAsync transform (" .. name .. ")",
				fn,
				if e then jsonDecode(e.value) else nil,
				if e then e.sortKey else nil
			)
			if newV == nil then
				return nil
			end
			local enc = checkVal(newV)
			data[key] = { value = enc, sortKey = newSort, expires = w.now + expiration }
			return jsonDecode(enc)
		end
		function api.GetRangeAsync(_s: any, direction: any, count: number, lower: any?, upper: any?): { any }
			if nativeTypeof(direction) ~= "EnumItem" or direction.EnumType ~= REnum.SortDirection then
				error("GetRangeAsync: direction must be Enum.SortDirection", 2)
			end
			if type(count) ~= "number" or count < 1 or count > 200 then
				w:_misuse("memorystore-range", "GetRangeAsync count " .. tostring(count) .. " outside 1..200")
				error("GetRangeAsync: count must be 1..200", 2)
			end
			begin("GetRangeAsync", name)
			local rows = {}
			for k in data do
				local e = live(data, k)
				if e then
					table.insert(rows, { key = k, value = jsonDecode(e.value), sortKey = e.sortKey })
				end
			end
			table.sort(rows, function(a, b)
				local sa, sb = a.sortKey, b.sortKey
				if sa ~= sb then
					if sa == nil then
						return true
					elseif sb == nil then
						return false
					end
					if type(sa) == type(sb) then
						return sa < sb
					end
					return type(sa) == "number"
				end
				return a.key < b.key
			end)
			if direction == REnum.SortDirection.Descending then
				local rev = {}
				for i = #rows, 1, -1 do
					table.insert(rev, rows[i])
				end
				rows = rev
			end
			local out = {}
			for _, r in rows do
				if #out >= count then
					break
				end
				table.insert(out, r)
			end
			return out
		end
		setmetatable(inst, {
			__index = function(t, k2)
				if api[k2] then
					return api[k2]
				end
				return InstanceMT.__index(t, k2)
			end,
			__newindex = InstanceMT.__newindex,
		})
		return inst
	end
	local maps = {}
	w.CM.MemoryStoreService = {
		GetSortedMap = function(_s: any, name: string): any
			maps[name] = maps[name] or newMap(name)
			return maps[name]
		end,
		GetQueue = function()
			w:_gap("MemoryStoreService:GetQueue")
			error("RobloxStub gap: GetQueue", 2)
		end,
		GetHashMap = function()
			w:_gap("MemoryStoreService:GetHashMap")
			error("RobloxStub gap: GetHashMap", 2)
		end,
	}
	function ms.entryCount(_self: any): number
		local n = 0
		for _, m in ms.maps do
			for k in m do
				if live(m, k) then
					n += 1
				end
			end
		end
		return n
	end
end

-- ---------------------------------------------------------------- TextService

function World:_initText()
	local w = self
	local text = newFailures(w, "TextService: filtering failed (injected)")
	text.banned = { "badword", "darn", "secretname" }
	text.calls = 0
	self.text = text
	local function filter(s: string): string
		local out = s
		for _, word in text.banned do
			out = string.gsub(out, word, string.rep("#", #word))
			out = string.gsub(out, string.upper(word), string.rep("#", #word))
		end
		-- the real filter hashes long digit runs (phone numbers etc.)
		out = string.gsub(out, "%d%d%d%d%d+", function(d)
			return string.rep("#", #d)
		end)
		return out
	end
	w.CM.TextService = {
		FilterStringAsync = function(_s: any, s: any, fromUserId: any, context: any): any
			if type(s) ~= "string" then
				error("Unable to cast value to std::string", 2)
			end
			if type(fromUserId) ~= "number" then
				error("Unable to cast value to int64", 2)
			end
			if
				context ~= nil
				and (nativeTypeof(context) ~= "EnumItem" or context.EnumType ~= REnum.TextFilterContext)
			then
				w:_misuse("enum", "FilterStringAsync context must be Enum.TextFilterContext")
				error("Unable to cast to Enum.TextFilterContext", 2)
			end
			if not coroutine.isyieldable() then
				error("FilterStringAsync cannot yield here", 2)
			end
			text.calls += 1
			w:sleep(0.03)
			local fail, msg = text.check("FilterStringAsync")
			if fail then
				error(msg, 2)
			end
			if w.playersById[fromUserId] == nil then
				error("Player " .. tostring(fromUserId) .. " is not in the game", 2)
			end
			if utf8.len(s) == nil then
				error("TextService: invalid UTF-8 string", 2)
			end
			local res = w:_newInstance("TextFilterResult", "TextFilterResult")
			local filtered = filter(s)
			setmetatable(res, {
				__index = function(t, k)
					if k == "GetNonChatStringForBroadcastAsync" then
						return function()
							w:sleep(0.02)
							return filtered
						end
					elseif k == "GetNonChatStringForUserAsync" or k == "GetChatForUserAsync" then
						return function(_r, toUserId: number)
							w:sleep(0.02)
							if w.playersById[toUserId] == nil then
								error("Player is not in the game", 2)
							end
							return filtered
						end
					end
					return InstanceMT.__index(t, k)
				end,
				__newindex = InstanceMT.__newindex,
			})
			return res
		end,
		GetTextSize = function()
			return roblox.Vector2.new(10, 10)
		end,
	}
	text.filter = filter
end

-- ---------------------------------------------------------------- Marketplace

function World:_initMarket()
	local w = self
	local market = newFailures(w, "MarketplaceService: HTTP 500 (injected)")
	market.passes = {} -- ["userId:passId"] = true
	market.receipts = {} -- [purchaseId] = record
	market.order = {}
	market.retrySeconds = 10
	market.prompts = {}
	self.market = market
	CB.MarketplaceService = { ProcessReceipt = true }
	EV.MarketplaceService = {
		"PromptGamePassPurchaseFinished",
		"PromptProductPurchaseFinished",
		"PromptPurchaseFinished",
		"PromptBundlePurchaseFinished",
		"PromptSubscriptionPurchaseFinished",
	}
	w.CM.MarketplaceService = {
		UserOwnsGamePassAsync = function(_s: any, userId: number, passId: number): boolean
			if type(userId) ~= "number" or type(passId) ~= "number" then
				error("UserOwnsGamePassAsync: bad arguments", 2)
			end
			w:sleep(0.05)
			local fail, msg = market.check("UserOwnsGamePassAsync")
			if fail then
				error(msg, 2)
			end
			return market.passes[`{userId}:{passId}`] == true
		end,
		PlayerOwnsAsset = function(_s: any)
			w:sleep(0.05)
			return false
		end,
		GetProductInfo = function(_s: any, id: number): any
			w:sleep(0.05)
			local fail, msg = market.check("GetProductInfo")
			if fail then
				error(msg, 2)
			end
			return { Name = "Product " .. tostring(id), PriceInRobux = 49, ProductId = id }
		end,
		PromptProductPurchase = function(_s: any, player: any, id: number)
			table.insert(market.prompts, { kind = "product", player = player, id = id })
		end,
		PromptGamePassPurchase = function(_s: any, player: any, id: number)
			table.insert(market.prompts, { kind = "pass", player = player, id = id })
		end,
		PromptPurchase = function(_s: any, player: any, id: number)
			table.insert(market.prompts, { kind = "asset", player = player, id = id })
		end,
	}
	local mp = self.services.MarketplaceService

	local function attempt(rec: any)
		if rec.inFlight then
			return
		end
		local player = w.playersById[rec.info.PlayerId]
		if player == nil then
			return
		end
		local cb = rawget(mp, "__callbacks").ProcessReceipt
		if cb == nil then
			return
		end
		rec.inFlight = true
		rec.attempts += 1
		w:spawn(function()
			local ok, decision = pcall(cb, table.clone(rec.info))
			rec.inFlight = false
			if not ok then
				w:_recordError("ProcessReceipt", decision)
				table.insert(rec.decisions, "error")
				return
			end
			if nativeTypeof(decision) ~= "EnumItem" or decision.EnumType ~= REnum.ProductPurchaseDecision then
				w:_misuse(
					"ProcessReceipt",
					"returned " .. typeofX(decision) .. " (must be Enum.ProductPurchaseDecision)"
				)
				table.insert(rec.decisions, "invalid")
				return
			end
			table.insert(rec.decisions, decision.Name)
			if decision == REnum.ProductPurchaseDecision.PurchaseGranted then
				rec.grants += 1
				if rec.status ~= "granted" then
					rec.status = "granted"
				end
				for _, fn in w.listeners.receipt do
					fn(rec)
				end
			end
		end)
	end
	market.attempt = attempt

	-- Simulate a completed developer-product purchase. Roblox then calls
	-- ProcessReceipt until it gets PurchaseGranted (retrying while the buyer is
	-- in a server and whenever they join one).
	function market.purchase(_self: any, playerOrId: any, productId: number, opts: any?): string
		local o = opts or {}
		local userId = if isInst(playerOrId) then rawget(playerOrId, "__props").UserId else playerOrId
		local pid = o.purchaseId or ("P" .. tostring(w.rng.int(100000000, 999999999)))
		local rec = market.receipts[pid]
		if rec == nil then
			rec = {
				info = {
					PlayerId = userId,
					PlaceIdWherePurchased = rawget(w.game, "__props").PlaceId,
					PurchaseId = pid,
					ProductId = productId,
					CurrencyType = REnum.CurrencyType.Robux,
					CurrencySpent = o.spent or 49,
				},
				status = "pending",
				attempts = 0,
				grants = 0,
				decisions = {},
				inFlight = false,
			}
			market.receipts[pid] = rec
			table.insert(market.order, pid)
		end
		attempt(rec)
		return pid
	end
	-- Deliver an already-granted receipt again (Roblox does this when the
	-- PurchaseGranted acknowledgement was lost).
	function market.replay(_self: any, pid: string)
		local rec = market.receipts[pid]
		if rec then
			attempt(rec)
		end
	end
	function market.retryPending(_self: any, userId: number?)
		for _, pid in market.order do
			local rec = market.receipts[pid]
			if rec.status ~= "granted" and (userId == nil or rec.info.PlayerId == userId) then
				attempt(rec)
			end
		end
	end
end

-- ---------------------------------------------------------------- TextChat

function World:_initChat()
	local w = self
	local tcs = self.services.TextChatService
	local channels = self:_newInstance("Folder", "TextChannels")
	M._setParent(channels, tcs)
	for _, n in { "RBXGeneral", "RBXSystem" } do
		local ch = self:_newInstance("TextChannel", n)
		M._setParent(ch, channels)
	end
	self.chatChannels = channels
	-- w:chat(player, text) -> number of recipients that received it
	function self.chat(_self: any, player: any, msg: string): number
		local ch = findChild(channels, "RBXGeneral")
		local cb = rawget(ch, "__callbacks").ShouldDeliverCallback
		local uid = rawget(player, "__props").UserId
		local source = nil
		for _, s in rawget(ch, "__children") do
			if rawget(s, "__props").UserId == uid then
				source = s
			end
		end
		local message = {
			TextSource = source,
			Text = msg,
			MessageId = tostring(w.rng.int(1, 1e9)),
			__typeof = "TextChatMessage",
		}
		local delivered = 0
		for _, s in rawget(ch, "__children") do
			if s ~= source then
				local ok = true
				if cb then
					local okCall, res = pcall(function()
						return w:_noYield("TextChannel.ShouldDeliverCallback", cb, message, s)
					end)
					if not okCall then
						w:_recordError("ShouldDeliverCallback", res)
						ok = true
					else
						ok = res ~= false
					end
				end
				if ok then
					delivered += 1
				end
			end
		end
		table.insert(w.chatLog, { userId = uid, text = msg, delivered = delivered, t = w.now })
		return delivered
	end
end

-- ---------------------------------------------------------------- misc services

function World:_initMisc()
	local w = self
	w.CM.AnalyticsService = {
		LogCustomEvent = function(_s: any, player: any, name: string, value: number?, fields: any?)
			if not (isInst(player) and rawget(player, "__class") == "Player") then
				w:_misuse("AnalyticsService", "LogCustomEvent without a Player")
				error("LogCustomEvent: player must be a Player", 2)
			end
			if type(name) ~= "string" then
				error("LogCustomEvent: eventName must be a string", 2)
			end
			if value ~= nil and type(value) ~= "number" then
				w:_misuse("AnalyticsService", "LogCustomEvent value must be a number (" .. name .. ")")
				error("LogCustomEvent: value must be a number", 2)
			end
			if fields ~= nil then
				for k, v in fields do
					if type(k) ~= "string" or (type(v) ~= "string" and type(v) ~= "number") then
						w:_misuse("AnalyticsService", "bad custom field in " .. name)
					end
				end
			end
			w.analyticsCount += 1
			table.insert(
				w.analytics,
				{ userId = rawget(player, "__props").UserId, name = name, value = value, fields = fields }
			)
			if #w.analytics > 500 then
				table.remove(w.analytics, 1)
			end
		end,
		LogEconomyEvent = function() end,
		LogFunnelStepEvent = function() end,
		LogOnboardingFunnelStepEvent = function() end,
		LogProgressionEvent = function() end,
		LogProgressionCompleteEvent = function() end,
		LogProgressionStartEvent = function() end,
		LogProgressionFailEvent = function() end,
	}
	local tags: { [string]: { [any]: boolean } } = {}
	w.CM.CollectionService = {
		AddTag = function(_s: any, inst: any, tag: string)
			tags[tag] = tags[tag] or setmetatable({}, { __mode = "k" })
			tags[tag][inst] = true
			M.AddTag(inst, tag)
		end,
		RemoveTag = function(_s: any, inst: any, tag: string)
			if tags[tag] then
				tags[tag][inst] = nil
			end
			M.RemoveTag(inst, tag)
		end,
		HasTag = function(_s: any, inst: any, tag: string): boolean
			return M.HasTag(inst, tag)
		end,
		GetTagged = function(_s: any, tag: string): { any }
			local out = {}
			for inst in tags[tag] or {} do
				if not rawget(inst, "__destroyed") then
					table.insert(out, inst)
				end
			end
			return out
		end,
		GetInstanceAddedSignal = function(_s: any, tag: string): any
			return w:_signal("Tag+" .. tag)
		end,
		GetInstanceRemovedSignal = function(_s: any, tag: string): any
			return w:_signal("Tag-" .. tag)
		end,
		GetTags = function(_s: any, inst: any): { string }
			return M.GetTags(inst)
		end,
	}
	w.CM.Tween = {
		Play = function(self: any)
			local info = rawget(self, "__tweenInfo")
			rawget(self, "__props").PlaybackState = REnum.PlaybackState.Playing
			w:delay(info and info.Time or 0.25, function()
				if rawget(self, "__cancelled") then
					return
				end
				local target = rawget(self, "__target")
				for k, v in rawget(self, "__goal") do
					pcall(function()
						target[k] = v
					end)
				end
				rawget(self, "__props").PlaybackState = REnum.PlaybackState.Completed
				w:_fire(InstanceMT.__index(self, "Completed"), REnum.PlaybackState.Completed)
			end)
		end,
		Cancel = function(self: any)
			rawset(self, "__cancelled", true)
		end,
		Pause = function(self: any)
			rawset(self, "__cancelled", true)
		end,
	}
	EV.Tween = { "Completed" }
	w.CM.TweenService = {
		Create = function(_s: any, target: any, info: any, goal: any): any
			if not isInst(target) then
				error("TweenService:Create: target must be an Instance", 2)
			end
			for k in goal do
				local inf = rawget(target, "__info")
				if inf and not inf.props[k] then
					w:_misuse("tween", "tweening unknown property " .. tostring(k))
					error("TweenService:Create no property named '" .. tostring(k) .. "' for object", 2)
				end
			end
			local t = w:_newInstance("Tween", "Tween")
			rawset(t, "__target", target)
			rawset(t, "__goal", goal)
			rawset(t, "__tweenInfo", info)
			return t
		end,
		GetValue = function(_s: any, a: number)
			return a
		end,
	}
	w.CM.Debris = {
		AddItem = function(_s: any, inst: any, t: number?)
			w:delay(t or 10, function()
				if isInst(inst) then
					inst:Destroy()
				end
			end)
		end,
	}
	w.CM.MessagingService = {
		PublishAsync = function(_s: any, topic: string, msg: any)
			w:sleep(0.05)
			local subs = w.messaging[topic] or {}
			for fn in subs do
				w:spawn(fn, { Data = msg, Sent = w.epoch + w.now })
			end
		end,
		SubscribeAsync = function(_s: any, topic: string, fn: any): any
			w:sleep(0.05)
			w.messaging[topic] = w.messaging[topic] or {}
			w.messaging[topic][fn] = true
			return {
				__typeof = "RBXScriptConnection",
				Connected = true,
				Disconnect = function(c)
					c.Connected = false
					w.messaging[topic][fn] = nil
				end,
			}
		end,
	}
	w.CM.BadgeService = {
		AwardBadge = function()
			w:sleep(0.05)
			return true
		end,
		UserHasBadgeAsync = function()
			w:sleep(0.05)
			return false
		end,
		GetBadgeInfoAsync = function()
			w:sleep(0.05)
			return { IsEnabled = true, Name = "Badge" }
		end,
	}
	w.CM.PolicyService = {
		GetPolicyInfoForPlayerAsync = function()
			w:sleep(0.05)
			return {
				AreAdsAllowed = false,
				ArePaidRandomItemsRestricted = false,
				AllowedExternalLinkReferences = {},
				IsPaidItemTradingAllowed = true,
				IsSubjectToChinaPolicies = false,
				IsContentSharingAllowed = true,
			}
		end,
	}
	w.CM.PhysicsService = {
		RegisterCollisionGroup = function() end,
		CollisionGroupSetCollidable = function() end,
		IsCollisionGroupRegistered = function()
			return true
		end,
		UnregisterCollisionGroup = function() end,
	}
	w.CM.GroupService = {
		GetGroupsAsync = function()
			w:sleep(0.05)
			return {}
		end,
	}
	w.CM.ContentProvider = {
		PreloadAsync = function()
			w:sleep(0.1)
		end,
	}
	w.CM.TeleportService = {
		TeleportAsync = function()
			w:_misuse("teleport", "TeleportService:TeleportAsync called")
		end,
	}
	w.CM.LocalizationService = {
		GetTranslatorForPlayerAsync = function()
			w:sleep(0.05)
			error("RobloxStub: translators unavailable", 2)
		end,
	}
end

-- ===================================================================== Instance.new etc

function World:_makeInstanceLib(): any
	local w = self
	return {
		new = function(className: string, parent: any?): any
			if type(className) ~= "string" then
				error("Unable to create an Instance of type " .. tostring(className), 2)
			end
			local info = classInfo(className)
			if info == nil or info.tags.NotCreatable or info.tags.Service then
				w:_misuse("Instance.new", "cannot create " .. className)
				error(`Unable to create an Instance of type "{className}"`, 2)
			end
			if info.tags.Deprecated then
				w:_misuse("deprecated-class", className)
			end
			local inst = w:_newInstance(className, className)
			if parent ~= nil then
				w:_misuse("perf", "Instance.new(" .. className .. ", parent): set Parent last")
				M._setParent(inst, parent)
			end
			return inst
		end,
		fromExisting = function(inst: any): any
			return M.Clone(inst)
		end,
	}
end

local function makeRandom(w: any)
	local Random = {}
	local function construct(seed: number?)
		local rng = newRng(seed or w.rng.int(1, 2 ^ 31))
		local r = { __typeof = "Random" }
		function r.NextNumber(_s: any, a: number?, b: number?): number
			local x = rng.next()
			if a == nil then
				return x
			end
			return a + (b - a) * x
		end
		function r.NextInteger(_s: any, a: number, b: number): number
			if type(a) ~= "number" or type(b) ~= "number" then
				error("invalid argument to 'NextInteger' (number expected)", 2)
			end
			a, b = math.floor(a), math.floor(b)
			if a > b then
				error("invalid argument #2 to 'NextInteger' (interval is empty)", 2)
			end
			return rng.int(a, b)
		end
		function r.Shuffle(_s: any, t: { any })
			for i = #t, 2, -1 do
				local j = rng.int(1, i)
				t[i], t[j] = t[j], t[i]
			end
		end
		function r.NextUnitVector(_s: any): any
			local x, y, z = rng.next() - 0.5, rng.next() - 0.5, rng.next() - 0.5
			local m = math.sqrt(x * x + y * y + z * z)
			return roblox.Vector3.new(x / m, y / m, z / m)
		end
		function r.Clone(_s: any): any
			return construct(rng.int(1, 2 ^ 31))
		end
		return r
	end
	Random.new = construct
	return Random
end

local function makeDateTime(w: any)
	local DT = {}
	local function from(ms: number)
		local d = { __typeof = "DateTime", UnixTimestampMillis = ms, UnixTimestamp = math.floor(ms / 1000) }
		function d.ToIsoDate(_s: any): string
			return os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(ms / 1000))
		end
		function d.ToUniversalTime(_s: any): any
			return os.date("!*t", math.floor(ms / 1000))
		end
		function d.ToLocalTime(_s: any): any
			return os.date("!*t", math.floor(ms / 1000))
		end
		function d.FormatUniversalTime(_s: any): string
			return os.date("!%Y-%m-%d", math.floor(ms / 1000))
		end
		return d
	end
	function DT.now()
		return from(math.floor((w.epoch + w.now) * 1000))
	end
	function DT.fromUnixTimestamp(s: number)
		return from(s * 1000)
	end
	function DT.fromUnixTimestampMillis(ms: number)
		return from(ms)
	end
	return DT
end

-- ===================================================================== module loader

function World:_env(scriptInst: any): any
	local w = self
	if w._shared == nil then
		local taskLib = {
			spawn = function(fn: any, ...: any): thread
				return w:spawn(fn, ...)
			end,
			defer = function(fn: any, ...: any): thread
				return w:defer(fn, ...)
			end,
			delay = function(t: number?, fn: any, ...: any): thread
				return w:delay(t or 0, fn, ...)
			end,
			wait = function(t: number?): number
				return w:sleep(t or 0)
			end,
			cancel = function(co: thread)
				w.waitTok[co] = nil
				pcall(coroutine.close, co)
			end,
			synchronize = function() end,
			desynchronize = function() end,
		}
		local osLib = {
			clock = function(): number
				return w.now
			end,
			time = function(t: any?): number
				if t ~= nil then
					return os.time(t)
				end
				return math.floor(w.epoch + w.now)
			end,
			date = function(fmt: string?, t: number?): any
				return os.date(fmt, t or math.floor(w.epoch + w.now))
			end,
			difftime = os.difftime,
		}
		w._shared = {
			game = w.game,
			workspace = w.workspace,
			Workspace = w.workspace,
			Instance = w:_makeInstanceLib(),
			Enum = REnum,
			task = taskLib,
			os = osLib,
			typeof = typeofX,
			Random = makeRandom(w),
			DateTime = makeDateTime(w),
			Vector3 = roblox.Vector3,
			Vector2 = roblox.Vector2,
			CFrame = roblox.CFrame,
			Color3 = roblox.Color3,
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			BrickColor = roblox.BrickColor,
			NumberSequence = roblox.NumberSequence,
			NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
			ColorSequence = roblox.ColorSequence,
			ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
			NumberRange = roblox.NumberRange,
			Rect = roblox.Rect,
			Region3 = roblox.Region3,
			Ray = roblox.Ray,
			Font = roblox.Font,
			PhysicalProperties = roblox.PhysicalProperties,
			Faces = roblox.Faces,
			Axes = roblox.Axes,
			TweenInfo = {
				new = function(
					t: number?,
					style: any?,
					dir: any?,
					rep: number?,
					rev: boolean?,
					delayT: number?
				)
					return {
						__typeof = "TweenInfo",
						Time = t or 1,
						EasingStyle = style,
						EasingDirection = dir,
						RepeatCount = rep or 0,
						Reverses = rev or false,
						DelayTime = delayT or 0,
					}
				end,
			},
			RaycastParams = {
				new = function()
					return { __typeof = "RaycastParams", FilterDescendantsInstances = {} }
				end,
			},
			OverlapParams = {
				new = function()
					return { __typeof = "OverlapParams", FilterDescendantsInstances = {} }
				end,
			},
			tick = function(): number
				return w.epoch + w.now
			end,
			time = function(): number
				return w.now
			end,
			elapsedTime = function(): number
				return w.now
			end,
			wait = function(t: number?)
				w:_misuse("deprecated-global", "wait()")
				local d = w:sleep(t or 0)
				return d, w.now
			end,
			delay = function(t: number?, fn: any)
				w:_misuse("deprecated-global", "delay()")
				w:delay(t or 0, fn)
			end,
			spawn = function(fn: any)
				w:_misuse("deprecated-global", "spawn()")
				w:defer(fn)
			end,
			version = function(): string
				return "0.650.0.6500000"
			end,
			shared = w.shared,
			_G = w.G,
			loadstring = nil,
			print = function(...: any)
				local t = table.pack(...)
				for i = 1, t.n do
					t[i] = tostring(t[i])
				end
				w:_log("print", table.concat(t, " ", 1, t.n))
			end,
			warn = function(...: any)
				local t = table.pack(...)
				for i = 1, t.n do
					t[i] = tostring(t[i])
				end
				w:_log("warn", table.concat(t, " ", 1, t.n))
			end,
		}
	end
	-- Lune copies `environment` into a fresh table on top of its globals, so
	-- the environment must be flat (no __index fallbacks).
	local env = {}
	for k, v in w._shared do
		env[k] = v
	end
	env.script = scriptInst
	env.getfenv = function(_l: any?)
		return env
	end
	env.setfenv = function()
		error("setfenv is not supported by RobloxStub", 2)
	end
	env.require = function(target: any): any
		if type(target) == "string" then
			return w:_requireString(scriptInst, target)
		end
		return w:require(target)
	end
	return env
end

function World:_requireString(from: any, path: string): any
	if string.sub(path, 1, 6) == "@lune/" then
		self:_misuse("require", `'{path}' (Lune-only) required from {fullName(from)}`)
		error(`RobloxStub: '{path}' does not exist in Roblox (required from {fullName(from)})`, 3)
	end
	local base: any
	local rest: string
	if string.sub(path, 1, 6) == "@self/" then
		base, rest = from, string.sub(path, 7)
	elseif path == "@self" then
		return self:require(from)
	elseif string.sub(path, 1, 2) == "./" then
		base, rest = rawget(from, "__parent"), string.sub(path, 3)
	elseif string.sub(path, 1, 3) == "../" then
		base, rest = rawget(from, "__parent"), path
		while string.sub(rest, 1, 3) == "../" do
			base = base and rawget(base, "__parent")
			rest = string.sub(rest, 4)
		end
	elseif string.sub(path, 1, 1) == "@" then
		local alias, tail = string.match(path, "^@([%w_]+)/?(.*)$")
		local dir = self.aliases and self.aliases[alias or ""]
		if dir == nil then
			error(`RobloxStub: unknown require alias '{path}'`, 3)
		end
		local inst = self.fileIndex[dir]
		if inst == nil then
			error(`RobloxStub: alias '{alias}' points outside the Rojo tree ({dir})`, 3)
		end
		base, rest = inst, tail
	else
		error(`RobloxStub: require path must start with ./, ../ or @: '{path}' (from {fullName(from)})`, 3)
	end
	for seg in string.gmatch(rest, "[^/]+") do
		if base == nil then
			break
		end
		if seg == ".." then
			base = rawget(base, "__parent")
		elseif seg ~= "." then
			seg = string.gsub(seg, "%.luau?$", "")
			local nxt = findChild(base, seg)
			if nxt == nil then
				error(
					`RobloxStub: could not resolve require '{path}' from {fullName(from)} (no child '{seg}' under {fullName(
						base
					)})`,
					3
				)
			end
			base = nxt
		end
	end
	if base == nil then
		error(`RobloxStub: could not resolve require '{path}' from {fullName(from)}`, 3)
	end
	return self:require(base)
end

function World:require(inst: any): any
	if not isInst(inst) or rawget(inst, "__class") ~= "ModuleScript" then
		error("Attempted to call require with invalid argument(s).", 3)
	end
	local m = self.modules[inst]
	if m then
		if m.state == "loading" then
			error("Requested module was required recursively: " .. fullName(inst), 3)
		elseif m.state == "failed" then
			error(
				"Requested module experienced an error while loading: " .. fullName(inst) .. ": " .. m.err,
				3
			)
		end
		return m.value
	end
	m = { state = "loading" }
	self.modules[inst] = m
	local name = fullName(inst)
	local ok, value = pcall(function()
		local jsonPath = rawget(inst, "__json")
		if jsonPath then
			local v = serde.decode("json", rawget(inst, "__sourceText"))
			local stem = string.match(jsonPath, "([^/]+)%.json$")
			local patch = self.dataPatch[stem] or self.dataPatch[name]
			if patch then
				v = patch(v) or v
			end
			return v
		end
		local file = rawget(inst, "__file")
		local src = rawget(inst, "__sourceText")
		if src == nil then
			error("ModuleScript has no source: " .. name)
		end
		local chunk = luau.load(src, { debugName = file or name, environment = self:_env(inst) })
		local res = table.pack(chunk())
		if res.n ~= 1 then
			error("Module code did not return exactly one value: " .. name)
		end
		return res[1]
	end)
	if not ok then
		m.state = "failed"
		m.err = cleanMsg(value)
		self.modules[inst] = m
		error(cleanMsg(value), 0)
	end
	local spy = self.spies[name]
	if spy then
		value = spy(value) or value
	end
	m.state = "done"
	m.value = value
	return value
end

-- dotted path from game, e.g. "ServerScriptService.Server.Services"
function World:find(path: string): any
	local cur = self.game
	for seg in string.gmatch(path, "[^%.]+") do
		cur = findChild(cur, seg)
		if cur == nil then
			return nil
		end
	end
	return cur
end

function World:requireModule(path: string): any
	local inst = self:find(path)
	assert(inst, "RobloxStub: no module at " .. path)
	return self:require(inst)
end

function World:runScript(inst: any)
	local file = rawget(inst, "__file")
	local src = rawget(inst, "__sourceText")
	local chunk = luau.load(src, { debugName = file, environment = self:_env(inst) })
	self:spawn(function()
		local ok, err = pcall(chunk)
		if not ok then
			self:_recordError("script " .. fullName(inst), err)
		end
	end)
end

-- ===================================================================== Rojo tree

local function splitExt(name: string): (string, string)
	for _, ext in
		{
			".server.luau",
			".server.lua",
			".client.luau",
			".client.lua",
			".model.json",
			".meta.json",
			".project.json",
			".luau",
			".lua",
			".json",
			".txt",
			".toml",
			".csv",
			".rbxm",
			".rbxmx",
		}
	do
		if string.sub(name, -#ext) == ext then
			return string.sub(name, 1, -#ext - 1), ext
		end
	end
	return name, ""
end

function World:_fromPath(path: string, name: string, classOverride: string?): any
	local w = self
	if fs.isDir(path) then
		local entries = fs.readDir(path)
		table.sort(entries)
		local initFile, initClass = nil, nil
		for _, e in entries do
			if e == "init.luau" or e == "init.lua" then
				initFile, initClass = path .. "/" .. e, "ModuleScript"
			elseif e == "init.server.luau" or e == "init.server.lua" then
				initFile, initClass = path .. "/" .. e, "Script"
			elseif e == "init.client.luau" or e == "init.client.lua" then
				initFile, initClass = path .. "/" .. e, "LocalScript"
			end
		end
		local inst = w:_newInstance(classOverride or initClass or "Folder", name)
		if initFile then
			rawset(inst, "__file", initFile)
			-- Lune's fs is async (it yields coroutines), so read sources up front
			rawset(inst, "__sourceText", fs.readFile(initFile))
			w.fileIndex[initFile] = inst
		end
		w.fileIndex[path] = inst
		for _, e in entries do
			if not string.match(e, "^init%.") and string.sub(e, 1, 1) ~= "." then
				local child = w:_fromPath(path .. "/" .. e, (splitExt(e)), nil)
				if child then
					M._setParent(child, inst)
				end
			end
		end
		return inst
	end
	local base, ext = splitExt(string.match(path, "[^/]+$") :: string)
	local inst
	if ext == ".server.luau" or ext == ".server.lua" then
		inst = w:_newInstance("Script", base)
	elseif ext == ".client.luau" or ext == ".client.lua" then
		inst = w:_newInstance("LocalScript", base)
	elseif ext == ".luau" or ext == ".lua" then
		inst = w:_newInstance("ModuleScript", base)
	elseif ext == ".json" then
		inst = w:_newInstance("ModuleScript", base)
		rawset(inst, "__json", path)
		rawset(inst, "__sourceText", fs.readFile(path))
		w.fileIndex[path] = inst
		return inst
	elseif ext == ".txt" then
		inst = w:_newInstance("StringValue", base)
		rawget(inst, "__props").Value = fs.readFile(path)
		return inst
	elseif ext == ".meta.json" or ext == ".project.json" or ext == "" then
		return nil
	else
		w:_gap("Rojo file type not modelled: " .. path)
		return nil
	end
	rawset(inst, "__file", path)
	rawset(inst, "__sourceText", fs.readFile(path))
	w.fileIndex[path] = inst
	return inst
end

local function convertProp(className: string, prop: string, v: any): any
	local info = classInfo(className)
	local p = info and info.props[prop]
	if p == nil then
		return v
	end
	local dt = p.Datatype
	if type(v) == "table" and #v > 0 then
		if dt == "Color3" then
			return roblox.Color3.new(v[1], v[2], v[3])
		elseif dt == "Vector3" then
			return roblox.Vector3.new(v[1], v[2], v[3])
		elseif dt == "Vector2" then
			return roblox.Vector2.new(v[1], v[2])
		end
	end
	if type(v) == "table" then
		local k, x = next(v)
		if k == "Color3" then
			return roblox.Color3.new(x[1], x[2], x[3])
		elseif k == "Vector3" then
			return roblox.Vector3.new(x[1], x[2], x[3])
		elseif k == "Enum" then
			return x
		end
	end
	local enumName = string.match(dt, "^Enum%.(.+)$")
	if enumName and type(v) == "string" then
		return REnum[enumName][v]
	end
	return v
end

function World:_buildNode(node: any, name: string, parent: any)
	local inst
	if parent == self.game and self.services[name] then
		inst = self.services[name]
	elseif parent == self.game and classInfo(name) and classInfo(name).tags.Service then
		inst = self.CM.DataModel.GetService(self.game, name)
	elseif node["$path"] then
		inst = self:_fromPath(self.root .. "/" .. node["$path"], name, node["$className"])
		M._setParent(inst, parent)
	else
		local cls = node["$className"]
		if cls == nil and classInfo(name) and not classInfo(name).tags.Service then
			cls = name -- Rojo infers well-known class names (StarterPlayerScripts, ...)
		end
		inst = self:_newInstance(cls or "Folder", name)
		M._setParent(inst, parent)
	end
	for prop, v in node["$properties"] or {} do
		local cls = rawget(inst, "__class")
		local info = classInfo(cls)
		if info and not info.props[prop] then
			self:_misuse("rojo-property", `{cls}.{prop} is not a property`)
		end
		rawget(inst, "__props")[prop] = convertProp(cls, prop, v)
	end
	for k, v in node do
		if string.sub(k, 1, 1) ~= "$" and type(v) == "table" then
			self:_buildNode(v, k, inst)
		end
	end
	return inst
end

function World:_buildTree(projectFile: string)
	local proj = serde.decode("json", fs.readFile(self.root .. "/" .. projectFile))
	local ok, rc = pcall(function()
		return serde.decode("json", fs.readFile(self.root .. "/.luaurc"))
	end)
	self.aliases = {}
	if ok and type(rc) == "table" and type(rc.aliases) == "table" then
		for k, v in rc.aliases do
			self.aliases[k] = self.root .. "/" .. v
		end
	end
	for k, v in proj.tree do
		if string.sub(k, 1, 1) ~= "$" then
			self:_buildNode(v, k, self.game)
		end
	end
end

-- ===================================================================== players & clients

local Client = {}
Client.__index = Client

function World:_deliverToClient(player: any, remote: string, args: any)
	local c = self.clients[player]
	if c == nil or not c.connected then
		return
	end
	local copy = { n = args.n }
	for i = 1, args.n do
		copy[i] = wireCopy(self, args[i], "S->C " .. remote, 0, {})
	end
	local entry = { name = remote, args = copy, t = self.now }
	table.insert(c.inbox, entry)
	if #c.inbox > c.maxInbox then
		table.remove(c.inbox, 1)
	end
	for _, fn in self.listeners.clientEvent do
		fn(c, remote, copy)
	end
end

function World:_spawnCharacter(player: any)
	local p = rawget(player, "__props")
	if p.Character then
		p.Character:Destroy()
	end
	local ch = self:_newInstance("Model", p.Name)
	local hrp = self:_newInstance("Part", "HumanoidRootPart")
	M._setParent(hrp, ch)
	local hum = self:_newInstance("Humanoid", "Humanoid")
	M._setParent(hum, ch)
	rawget(ch, "__props").PrimaryPart = hrp
	M._setParent(ch, self.workspace)
	p.Character = ch
	local ev = rawget(player, "__events").CharacterAdded
	if ev then
		self:_fire(ev, ch)
	end
end

function World:addPlayer(o: any?): (any, any)
	local opts = o or {}
	local id = opts.userId or (9_100_000 + self.rng.int(1, 99_999))
	assert(self.playersById[id] == nil, "RobloxStub: user already in server " .. tostring(id))
	local p = self:_newInstance("Player", opts.name or ("Builder" .. tostring(id)))
	local pp = rawget(p, "__props")
	pp.UserId = id
	pp.DisplayName = opts.displayName or pp.Name
	pp.AccountAge = opts.accountAge or 400
	pp.MembershipType = REnum.MembershipType.None
	pp.LocaleId = "en-us"
	self.playersById[id] = p
	local client = setmetatable(
		{ w = self, player = p, userId = id, connected = true, inbox = {}, maxInbox = opts.maxInbox or 400 },
		Client
	)
	self.clients[p] = client
	M._setParent(p, self.services.Players)
	for _, ch in rawget(self.chatChannels, "__children") do
		local src = self:_newInstance("TextSource", pp.Name)
		rawget(src, "__props").UserId = id
		rawget(src, "__props").CanSend = true
		M._setParent(src, ch)
	end
	local ev = rawget(self.services.Players, "__events").PlayerAdded
	if ev then
		self:_fire(ev, p)
	end
	if opts.character ~= false then
		self:delay(0.2, function()
			if self.playersById[id] == p then
				self:_spawnCharacter(p)
			end
		end)
	end
	self:delay(1, function()
		if self.playersById[id] == p then
			self.market:retryPending(id)
		end
	end)
	return p, client
end

function World:removePlayer(p: any)
	local pp = rawget(p, "__props")
	if self.playersById[pp.UserId] ~= p then
		return
	end
	local ev = rawget(self.services.Players, "__events").PlayerRemoving
	if ev then
		self:_fire(ev, p)
	end
	self.playersById[pp.UserId] = nil
	local c = self.clients[p]
	if c then
		c.connected = false
		self.clients[p] = nil
	end
	for _, ch in rawget(self.chatChannels, "__children") do
		for _, s in table.clone(rawget(ch, "__children")) do
			if rawget(s, "__props").UserId == pp.UserId then
				s:Destroy()
			end
		end
	end
	if pp.Character then
		pp.Character:Destroy()
	end
	M._setParent(p, nil)
	-- Players are destroyed after PlayerRemoving (PlayerCharacterDestroyBehavior):
	-- connections on the Player object are dropped once handlers have started.
	self:defer(function()
		M.Destroy(p)
	end)
end

function World:remote(name: string): any
	local folder = findChild(self.services.ReplicatedStorage, "Remotes")
	return folder and findChild(folder, name)
end

function World:boot()
	-- Roblox keeps calling ProcessReceipt for unacknowledged receipts
	self:delay(0, function()
		while true do
			self:sleep(self.market.retrySeconds)
			self.market:retryPending()
		end
	end)
	for _, d in descendants(self.services.ServerScriptService, {}) do
		if rawget(d, "__class") == "Script" and rawget(d, "__props").Disabled ~= true then
			self:runScript(d)
		end
	end
	self:pump(self.now)
end

function World:shutdown(budget: number?)
	local pending = #self.bindToClose
	for _, fn in self.bindToClose do
		self:spawn(function()
			local ok, err = pcall(fn)
			if not ok then
				self:_recordError("BindToClose", err)
			end
			pending -= 1
		end)
	end
	local deadline = self.now + (budget or 30)
	while pending > 0 and self.now < deadline do
		self:pump(math.min(deadline, self.now + 0.1))
	end
	return pending == 0
end

-- client -> server (event)
function Client.fire(c: any, name: string, ...: any)
	if not c.connected then
		return
	end
	local w = c.w
	local r = w:remote(name)
	if r == nil then
		return false
	end
	if not isA(r, "RemoteEvent") and rawget(r, "__class") ~= "UnreliableRemoteEvent" then
		return false
	end
	local n = select("#", ...)
	local raw = table.pack(...)
	local args = {}
	for i = 1, n do
		args[i] = wireCopy(w, raw[i], "C->S " .. name, 0, {})
	end
	local sig = InstanceMT.__index(r, "OnServerEvent")
	if next(sig.__conns) == nil then
		-- Roblox queues events until a listener connects; we just drop them
		return true
	end
	w:_fire(sig, c.player, table.unpack(args, 1, n))
	return true
end

-- client -> server (function). From the test driver this pumps the world until
-- the server answers; from a world thread it yields that thread.
function Client.invokeAsync(c: any, name: string, ...: any): any
	local w = c.w
	local h = { done = false, value = nil, err = nil }
	local r = w:remote(name)
	if r == nil or rawget(r, "__class") ~= "RemoteFunction" then
		h.done, h.err = true, "no_remote"
		return h
	end
	if not c.connected then
		h.done, h.err = true, "disconnected"
		return h
	end
	local n = select("#", ...)
	local raw = table.pack(...)
	local args = {}
	for i = 1, n do
		args[i] = wireCopy(w, raw[i], "C->S " .. name, 0, {})
	end
	w:spawn(function()
		local cb = rawget(r, "__callbacks").OnServerInvoke
		local waited = 0
		while cb == nil and waited < 30 do
			waited += w:sleep(0.1)
			cb = rawget(r, "__callbacks").OnServerInvoke
		end
		if cb == nil then
			h.done, h.err = true, "no_callback"
			return
		end
		local t0 = os.clock()
		local v0 = w.now
		local res = table.pack(pcall(cb, c.player, table.unpack(args, 1, n)))
		if w.now == v0 then -- did not yield: wall time is the handler's own CPU time
			local pf = w.perf[name] or { n = 0, t = 0, max = 0 }
			w.perf[name] = pf
			local dt = os.clock() - t0
			pf.n += 1
			pf.t += dt
			pf.max = math.max(pf.max, dt)
		end
		if not res[1] then
			w:_recordError("OnServerInvoke " .. name, res[2])
			h.done, h.err = true, cleanMsg(res[2])
			return
		end
		local out = {}
		for i = 2, res.n do
			out[i - 1] = wireCopy(w, res[i], "S->C return " .. name, 0, {})
		end
		h.value = out[1]
		h.values = out
		h.done = true
	end)
	return h
end

function Client.invoke(c: any, name: string, ...: any): (any, string?)
	local w = c.w
	local h = c:invokeAsync(name, ...)
	if w.current ~= nil then
		while not h.done do
			w:sleep(w.frame)
		end
		return h.value, h.err
	end
	local deadline = w.now + 120
	while not h.done and w.now < deadline do
		local top = w.heap[1]
		if top == nil then
			break
		end
		w:pump(math.min(top.at, deadline))
	end
	if not h.done then
		h.err = "timeout"
	end
	return h.value, h.err
end

function Client.events(c: any, name: string?): { any }
	local out = {}
	for _, e in c.inbox do
		if name == nil or e.name == name then
			table.insert(out, e)
		end
	end
	return out
end

function Client.last(c: any, name: string): any
	for i = #c.inbox, 1, -1 do
		if c.inbox[i].name == name then
			return c.inbox[i].args[1], c.inbox[i]
		end
	end
	return nil
end

function Client.clear(c: any)
	table.clear(c.inbox)
end

-- ===================================================================== introspection

function World:onClientEvent(fn: any)
	table.insert(self.listeners.clientEvent, fn)
end

function World:onReceiptGranted(fn: any)
	table.insert(self.listeners.receipt, fn)
end

function World:service(name: string): any
	local reg = self:requireModule("ServerScriptService.Server.Services")
	local ok, svc = pcall(reg.get, name)
	return if ok then svc else nil
end

function World:logsMatching(pattern: string, level: string?): { any }
	local out = {}
	for _, l in self.logs do
		if (level == nil or l.level == level) and string.find(l.msg, pattern) then
			table.insert(out, l)
		end
	end
	return out
end

function World:instanceCount(): number
	return #descendants(self.game, {})
end

function World:pendingThreads(): number
	return #self.heap
end

Roblox.wireCopy = function(w: any, v: any, ctx: string): any
	return wireCopy(w, v, ctx, 0, {})
end
Roblox.storable = storable
Roblox.isInstance = isInst
Roblox.classInfo = classInfo

return Roblox
