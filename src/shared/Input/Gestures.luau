--!strict
--[[
	Input/Gestures — pure touch gesture recogniser (no Roblox APIs).

	  local g = Gestures.new(cfg)            cfg = data/input.json "gestures" (missing keys use DEFAULTS)
	  g:feed(ev) -> { Gesture }              ev = { id, phase = "began"|"moved"|"ended"|"cancelled",
	                                                pos = {x, y}, t, radius? }
	  g:update(t) -> { Gesture }             call every frame (long-press and deferred drag start)
	  g:cancel(t?) -> { Gesture }            abort whatever is running (mode switch, UI took over)
	  g:setOneFingerKind("drag" | "lasso")   default kind of a one-finger drag (top view = lasso)
	  g:setKindResolver(fn(pos) -> kind?)    per-touch override, e.g. "drag" when the finger starts on
	                                         the selection even in lasso mode
	  g:state() -> string                    "idle"|"one"|"longpressed"|"drag"|"lasso"|"two"|"pinch"|
	                                         "twist"|"pan"|"wait"
	  g:activeCount() -> number              live fingers that are not palm-rejected

	Gestures (all carry `type`, `pos` and `t`):
	  tap            { pos }                       short press without movement
	  doubletap      { pos }                       second tap close in time and space (no tap is emitted for it)
	  longpress      { pos }                       held still for longPressTime
	  drag           { phase = "begin"|"change"|"end"|"cancel", pos, start, delta, translation, fromLongPress }
	  lasso          { phase, pos, points }        same as drag in lasso mode; points = the path so far
	  pinch          { phase, pos (centre), scale (cumulative d/d0), scaleDelta (since last) }
	  twist          { phase, pos, angle (cumulative radians, + = clockwise on screen), angleDelta }
	  pan            { phase, pos, translation, delta }   both fingers moving the same way

	Disambiguation rules
	  * One finger: a drag only starts after it leaves dragSlopPx AND twoFingerWindow has passed since it
	    went down, so two fingers that land almost together never flash a one-finger drag.
	  * A second finger cancels a running drag/lasso ("cancel" phase) and starts the two-finger stage.
	  * Two fingers: pinch, twist and pan each get a score (movement / threshold). The first to reach 1
	    locks; the others are suppressed until the fingers lift. Twist needs the fingers at least
	    twistMinRadiusPx from the centre; pan needs both fingers to move the same way.
	  * Extra fingers during a two-finger gesture are ignored. When one of the two lifts, the gesture
	    ends and the recogniser waits for every finger to lift (no surprise drag from the leftover).
	  * Palm rejection: a contact with radius > palmRadiusPx is ignored for its lifetime; a burst of
	    palmBurstCount contacts within palmBurstWindow cancels everything and waits for all-up.
]]

export type Vec = { x: number, y: number }

export type TouchEvent = {
	id: any,
	phase: string,
	pos: Vec,
	t: number,
	radius: number?,
}

export type Gesture = {
	type: string,
	phase: string?,
	pos: Vec,
	t: number,
	start: Vec?,
	delta: Vec?,
	translation: Vec?,
	scale: number?,
	scaleDelta: number?,
	angle: number?,
	angleDelta: number?,
	points: { Vec }?,
	fromLongPress: boolean?,
}

export type Config = {
	tapMaxTime: number,
	tapSlopPx: number,
	doubleTapTime: number,
	doubleTapDistPx: number,
	longPressTime: number,
	dragSlopPx: number,
	twoFingerWindow: number,
	pinchThresholdPx: number,
	twistThresholdDeg: number,
	twistMinRadiusPx: number,
	panThresholdPx: number,
	palmRadiusPx: number,
	palmBurstCount: number,
	palmBurstWindow: number,
	lassoMinStepPx: number,
	lassoMaxPoints: number,
}

type Touch = { id: any, start: Vec, pos: Vec, last: Vec, t0: number }

type TwoState = {
	a: any,
	b: any,
	d0: number,
	dLast: number,
	angle: number, -- cumulative
	aLast: number, -- raw atan2 at last sample
	c0: Vec,
	cLast: Vec,
	locked: string?,
}

local Gestures = {}
Gestures.__index = Gestures

Gestures.DEFAULTS = {
	tapMaxTime = 0.3,
	tapSlopPx = 12,
	doubleTapTime = 0.32,
	doubleTapDistPx = 40,
	longPressTime = 0.5,
	dragSlopPx = 12,
	twoFingerWindow = 0.12,
	pinchThresholdPx = 24,
	twistThresholdDeg = 14,
	twistMinRadiusPx = 30,
	panThresholdPx = 22,
	palmRadiusPx = 45,
	palmBurstCount = 4,
	palmBurstWindow = 0.08,
	lassoMinStepPx = 6,
	lassoMaxPoints = 256,
} :: Config

local function v(x: number, y: number): Vec
	return { x = x, y = y }
end

local function sub(a: Vec, b: Vec): Vec
	return { x = a.x - b.x, y = a.y - b.y }
end

local function len(a: Vec): number
	return math.sqrt(a.x * a.x + a.y * a.y)
end

local function dist(a: Vec, b: Vec): number
	return len(sub(a, b))
end

local function mid(a: Vec, b: Vec): Vec
	return { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }
end

local function copy(a: Vec): Vec
	return { x = a.x, y = a.y }
end

local function wrapPi(a: number): number
	while a > math.pi do
		a -= 2 * math.pi
	end
	while a < -math.pi do
		a += 2 * math.pi
	end
	return a
end

function Gestures.mergeConfig(cfg: { [string]: any }?): Config
	local out: { [string]: any } = table.clone(Gestures.DEFAULTS :: any)
	if cfg then
		for k, val in cfg :: { [string]: any } do
			if out[k] ~= nil and type(val) == type(out[k]) then
				out[k] = val
			end
		end
	end
	return (out :: any) :: Config
end

export type Recogniser = typeof(setmetatable(
	{} :: {
		cfg: Config,
		touches: { [any]: Touch },
		rejected: { [any]: boolean },
		mode: string,
		primary: any,
		oneKind: string,
		touchKind: string,
		resolver: ((Vec) -> string?)?,
		fromLongPress: boolean,
		lassoPts: { Vec },
		two: TwoState?,
		lastTap: { pos: Vec, t: number }?,
		burst: { number },
		lastT: number,
	},
	Gestures
))

function Gestures.new(cfg: { [string]: any }?): Recogniser
	local self = setmetatable({
		cfg = Gestures.mergeConfig(cfg),
		touches = {},
		rejected = {},
		mode = "idle",
		primary = nil :: any,
		oneKind = "drag",
		touchKind = "drag",
		resolver = nil :: ((Vec) -> string?)?,
		fromLongPress = false,
		lassoPts = {},
		two = nil :: TwoState?,
		lastTap = nil :: { pos: Vec, t: number }?,
		burst = {},
		lastT = 0,
	}, Gestures)
	return self
end

function Gestures.state(self: Recogniser): string
	return self.mode
end

function Gestures.activeCount(self: Recogniser): number
	local n = 0
	for _ in self.touches do
		n += 1
	end
	return n
end

function Gestures.setOneFingerKind(self: Recogniser, kind: string)
	self.oneKind = if kind == "lasso" then "lasso" else "drag"
end

function Gestures.setKindResolver(self: Recogniser, fn: ((Vec) -> string?)?)
	self.resolver = fn
end

-- ------------------------------------------------------------ helpers

local function emitOne(self: Recogniser, out: { Gesture }, phase: string, t: number)
	local tc = self.touches[self.primary]
	if tc == nil then
		return
	end
	local g: Gesture = {
		type = self.touchKind,
		phase = phase,
		pos = copy(tc.pos),
		t = t,
		start = copy(tc.start),
		delta = sub(tc.pos, tc.last),
		translation = sub(tc.pos, tc.start),
		fromLongPress = self.fromLongPress,
	}
	if self.touchKind == "lasso" then
		g.points = table.clone(self.lassoPts)
	end
	table.insert(out, g)
end

local function lassoAppend(self: Recogniser, p: Vec, force: boolean)
	local pts = self.lassoPts
	local lastP = pts[#pts]
	if #pts >= self.cfg.lassoMaxPoints then
		return
	end
	if lastP == nil or force or dist(lastP, p) >= self.cfg.lassoMinStepPx then
		table.insert(pts, copy(p))
	end
end

local function beginOne(self: Recogniser, out: { Gesture }, t: number)
	local tc = self.touches[self.primary]
	self.mode = self.touchKind
	if self.touchKind == "lasso" then
		self.lassoPts = { copy(tc.start) }
		lassoAppend(self, tc.pos, false)
	end
	-- "begin" reports the move from the start point; change deltas are per event afterwards
	tc.last = copy(tc.start)
	emitOne(self, out, "begin", t)
	tc.last = copy(tc.pos)
end

local function twoMetrics(self: Recogniser): (Vec, Vec, number, number)
	local two = self.two :: TwoState
	local pa = self.touches[two.a].pos
	local pb = self.touches[two.b].pos
	local d = dist(pa, pb)
	local ang = math.atan2(pb.y - pa.y, pb.x - pa.x)
	return pa, pb, d, ang
end

local function startTwo(self: Recogniser, a: any, b: any)
	local pa = self.touches[a].pos
	local pb = self.touches[b].pos
	local c = mid(pa, pb)
	local d = math.max(dist(pa, pb), 1e-3)
	local ang = math.atan2(pb.y - pa.y, pb.x - pa.x)
	self.two = {
		a = a,
		b = b,
		d0 = d,
		dLast = d,
		angle = 0,
		aLast = ang,
		c0 = c,
		cLast = copy(c),
		locked = nil,
	}
	-- per-finger baselines for the pan direction test
	self.touches[a].start = copy(pa)
	self.touches[b].start = copy(pb)
	self.mode = "two"
end

local function emitTwo(self: Recogniser, out: { Gesture }, phase: string, t: number, d: number, dAng: number)
	local two = self.two :: TwoState
	local pa, pb = self.touches[two.a].pos, self.touches[two.b].pos
	local c = mid(pa, pb)
	local kind = two.locked :: string
	local g: Gesture = { type = kind, phase = phase, pos = c, t = t }
	if kind == "pinch" then
		g.scale = d / two.d0
		g.scaleDelta = if phase == "begin" then d / two.d0 else d / math.max(two.dLast, 1e-3)
	elseif kind == "twist" then
		g.angle = two.angle
		g.angleDelta = if phase == "begin" then two.angle else dAng
	else
		g.translation = sub(c, two.c0)
		g.delta = if phase == "begin" then sub(c, two.c0) else sub(c, two.cLast)
	end
	table.insert(out, g)
end

local function endTwo(self: Recogniser, out: { Gesture }, phase: string, t: number)
	local two = self.two
	if two and two.locked then
		local pa = self.touches[two.a]
		local pb = self.touches[two.b]
		local c = if pa and pb then mid(pa.pos, pb.pos) else two.cLast
		local g: Gesture = { type = two.locked :: string, phase = phase, pos = c, t = t }
		if two.locked == "pinch" then
			g.scale = two.dLast / two.d0
			g.scaleDelta = 1
		elseif two.locked == "twist" then
			g.angle = two.angle
			g.angleDelta = 0
		else
			g.translation = sub(two.cLast, two.c0)
			g.delta = v(0, 0)
		end
		table.insert(out, g)
	end
	self.two = nil
end

-- Ends whatever is running. `phase` is "cancel" or "end".
local function stopAll(self: Recogniser, out: { Gesture }, phase: string, t: number)
	if self.mode == "drag" or self.mode == "lasso" then
		emitOne(self, out, phase, t)
	elseif self.two then
		endTwo(self, out, phase, t)
	end
	self.two = nil
	self.fromLongPress = false
end

local function settle(self: Recogniser)
	if next(self.touches) == nil then
		self.mode = "idle"
		self.primary = nil
		self.two = nil
		self.fromLongPress = false
	end
end

-- ------------------------------------------------------------ feed

local function onBegan(self: Recogniser, ev: TouchEvent, out: { Gesture })
	local cfg = self.cfg
	if ev.radius and (ev.radius :: number) > cfg.palmRadiusPx then
		self.rejected[ev.id] = true
		return
	end
	-- palm burst: several contacts landing at once
	local kept: { number } = {}
	for _, bt in self.burst do
		if ev.t - bt <= cfg.palmBurstWindow then
			table.insert(kept, bt)
		end
	end
	table.insert(kept, ev.t)
	self.burst = kept
	self.touches[ev.id] =
		{ id = ev.id, start = copy(ev.pos), pos = copy(ev.pos), last = copy(ev.pos), t0 = ev.t }
	if #kept >= cfg.palmBurstCount then
		stopAll(self, out, "cancel", ev.t)
		self.mode = "wait"
		return
	end

	local m = self.mode
	if m == "idle" then
		self.mode = "one"
		self.primary = ev.id
		self.fromLongPress = false
		local kind = self.oneKind
		if self.resolver then
			local k = (self.resolver :: (Vec) -> string?)(copy(ev.pos))
			if k == "drag" or k == "lasso" then
				kind = k
			end
		end
		self.touchKind = kind
	elseif m == "one" or m == "longpressed" or m == "drag" or m == "lasso" then
		if m == "drag" or m == "lasso" then
			emitOne(self, out, "cancel", ev.t)
		end
		self.fromLongPress = false
		startTwo(self, self.primary, ev.id)
	end
	-- "two"/"pinch"/"twist"/"pan"/"wait": extra fingers are tracked but ignored
end

local function onMoved(self: Recogniser, ev: TouchEvent, out: { Gesture })
	local tc = self.touches[ev.id]
	if tc == nil then
		return
	end
	tc.pos = copy(ev.pos)
	local cfg = self.cfg
	local m = self.mode
	if m == "one" or m == "longpressed" then
		if ev.id == self.primary and dist(tc.pos, tc.start) > cfg.dragSlopPx then
			if m == "longpressed" then
				self.fromLongPress = true
				beginOne(self, out, ev.t)
			elseif ev.t - tc.t0 >= cfg.twoFingerWindow then
				beginOne(self, out, ev.t)
			end
		end
	elseif m == "drag" or m == "lasso" then
		if ev.id == self.primary then
			if m == "lasso" then
				lassoAppend(self, tc.pos, false)
			end
			emitOne(self, out, "change", ev.t)
			tc.last = copy(tc.pos)
		end
	elseif self.two then
		local two = self.two :: TwoState
		if ev.id ~= two.a and ev.id ~= two.b then
			return
		end
		local pa, pb, d, ang = twoMetrics(self)
		local dAng = wrapPi(ang - two.aLast)
		two.angle += dAng
		two.aLast = ang
		local c = mid(pa, pb)
		if two.locked == nil then
			local pinchScore = math.abs(d - two.d0) / cfg.pinchThresholdPx
			local twistScore = 0
			if d / 2 >= cfg.twistMinRadiusPx then
				twistScore = math.abs(math.deg(two.angle)) / cfg.twistThresholdDeg
			end
			local panScore = 0
			local ma = sub(pa, self.touches[two.a].start)
			local mb = sub(pb, self.touches[two.b].start)
			if ma.x * mb.x + ma.y * mb.y > 0 then
				panScore = len(sub(c, two.c0)) / cfg.panThresholdPx
			end
			local best, kind = 0, nil :: string?
			for _, cand in { { pinchScore, "pinch" }, { twistScore, "twist" }, { panScore, "pan" } } do
				local s = cand[1] :: number
				if s > best then
					best, kind = s, cand[2] :: string
				end
			end
			if kind and best >= 1 then
				two.locked = kind
				self.mode = kind :: string
				emitTwo(self, out, "begin", ev.t, d, dAng)
			end
		else
			emitTwo(self, out, "change", ev.t, d, dAng)
		end
		two.dLast = d
		two.cLast = c
	end
end

local function onEnded(self: Recogniser, ev: TouchEvent, out: { Gesture })
	if self.rejected[ev.id] then
		self.rejected[ev.id] = nil
		return
	end
	local tc = self.touches[ev.id]
	if tc == nil then
		return
	end
	tc.pos = copy(ev.pos)
	local cfg = self.cfg
	local m = self.mode
	local cancelled = ev.phase == "cancelled"
	if m == "one" and ev.id == self.primary then
		local moved = dist(tc.pos, tc.start)
		if not cancelled and ev.t - tc.t0 <= cfg.tapMaxTime and moved <= cfg.tapSlopPx then
			local lt = self.lastTap
			if lt and ev.t - lt.t <= cfg.doubleTapTime and dist(lt.pos, tc.pos) <= cfg.doubleTapDistPx then
				table.insert(out, { type = "doubletap", pos = copy(tc.pos), t = ev.t })
				self.lastTap = nil
			else
				table.insert(out, { type = "tap", pos = copy(tc.pos), t = ev.t })
				self.lastTap = { pos = copy(tc.pos), t = ev.t }
			end
		elseif moved > cfg.dragSlopPx and not cancelled then
			-- a quick flick that never got past the two-finger window: still a drag
			beginOne(self, out, ev.t)
			emitOne(self, out, "end", ev.t)
		end
		self.mode = "idle"
	elseif m == "longpressed" and ev.id == self.primary then
		self.mode = "idle"
	elseif (m == "drag" or m == "lasso") and ev.id == self.primary then
		if m == "lasso" then
			lassoAppend(self, tc.pos, true)
		end
		emitOne(self, out, if cancelled then "cancel" else "end", ev.t)
		self.mode = "idle"
	elseif self.two and (ev.id == (self.two :: TwoState).a or ev.id == (self.two :: TwoState).b) then
		endTwo(self, out, if cancelled then "cancel" else "end", ev.t)
		self.mode = "wait"
	end
	self.touches[ev.id] = nil
	if self.mode == "idle" then
		self.fromLongPress = false
	end
	settle(self)
end

function Gestures.feed(self: Recogniser, ev: TouchEvent): { Gesture }
	local out: { Gesture } = {}
	self.lastT = ev.t
	if ev.phase == "began" then
		onBegan(self, ev, out)
	elseif self.rejected[ev.id] then
		if ev.phase == "ended" or ev.phase == "cancelled" then
			self.rejected[ev.id] = nil
		end
	elseif ev.phase == "moved" then
		onMoved(self, ev, out)
	elseif ev.phase == "ended" or ev.phase == "cancelled" then
		onEnded(self, ev, out)
	end
	return out
end

function Gestures.update(self: Recogniser, t: number): { Gesture }
	local out: { Gesture } = {}
	self.lastT = t
	if self.mode == "one" then
		local tc = self.touches[self.primary]
		if tc then
			local moved = dist(tc.pos, tc.start)
			if moved > self.cfg.dragSlopPx then
				if t - tc.t0 >= self.cfg.twoFingerWindow then
					beginOne(self, out, t)
				end
			elseif t - tc.t0 >= self.cfg.longPressTime then
				self.mode = "longpressed"
				table.insert(out, { type = "longpress", pos = copy(tc.pos), t = t })
			end
		end
	end
	return out
end

function Gestures.cancel(self: Recogniser, t: number?): { Gesture }
	local out: { Gesture } = {}
	stopAll(self, out, "cancel", t or self.lastT)
	if next(self.touches) ~= nil then
		self.mode = "wait"
	else
		self.mode = "idle"
	end
	return out
end

-- ------------------------------------------------------------ lasso helpers

-- Even-odd point-in-polygon on screen points (the lasso closes itself).
function Gestures.pointInLasso(points: { Vec }, p: Vec): boolean
	local n = #points
	if n < 3 then
		return false
	end
	local inside = false
	local j = n
	for i = 1, n do
		local a, b = points[i], points[j]
		if (a.y > p.y) ~= (b.y > p.y) then
			local x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
			if p.x < x then
				inside = not inside
			end
		end
		j = i
	end
	return inside
end

-- Area of the lasso polygon (px^2); tiny lassos are treated as taps by the host.
function Gestures.lassoArea(points: { Vec }): number
	local n = #points
	if n < 3 then
		return 0
	end
	local s = 0
	local j = n
	for i = 1, n do
		s += (points[j].x + points[i].x) * (points[j].y - points[i].y)
		j = i
	end
	return math.abs(s) / 2
end

return Gestures
