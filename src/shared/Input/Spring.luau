--!strict
--[[
	Input/Spring — critically damped springs (pure, frame-rate independent).

	  Spring.step(x, vel, target, omega, dt) -> (x, vel)
	      exact closed-form solution of x'' = -2ωx' - ω²(x - target); never overshoots when
	      starting from rest, and one big dt gives the same result as many small ones.
	  Spring.stepAngle(x, vel, target, omega, dt) -> (x, vel)    shortest way round (radians)
	  Spring.halfLifeToOmega(h) -> ω                              ω such that the gap halves every h seconds

	  local s = Spring.new(value, omega)       scalar spring object
	  s.target = 5 ; s:update(dt) -> value     s:snap(value?)  (jump, zero velocity)  s:settled(eps?)
	  local vs = Spring.vector({x,y,z}, omega)  same, per component (table of numbers)
]]

local Spring = {}

function Spring.step(x: number, vel: number, target: number, omega: number, dt: number): (number, number)
	if dt <= 0 then
		return x, vel
	end
	if omega <= 0 then
		return x + vel * dt, vel
	end
	local c1 = x - target
	local c2 = vel + omega * c1
	local e = math.exp(-omega * dt)
	local nx = target + (c1 + c2 * dt) * e
	local nv = (c2 - omega * (c1 + c2 * dt)) * e
	return nx, nv
end

local TAU = 2 * math.pi

function Spring.wrapAngle(a: number): number
	a = a % TAU
	if a > math.pi then
		a -= TAU
	end
	return a
end

function Spring.stepAngle(x: number, vel: number, target: number, omega: number, dt: number): (number, number)
	local t = x + Spring.wrapAngle(target - x)
	return Spring.step(x, vel, t, omega, dt)
end

function Spring.halfLifeToOmega(h: number): number
	-- for critical damping the gap decays roughly like e^(-ωt)(1+ωt); 1.6783 solves (1+u)e^-u = 0.5
	return 1.6783469900166 / math.max(h, 1e-6)
end

export type Scalar = {
	value: number,
	velocity: number,
	target: number,
	omega: number,
	angular: boolean,
	update: (self: Scalar, dt: number) -> number,
	snap: (self: Scalar, value: number?) -> (),
	settled: (self: Scalar, eps: number?) -> boolean,
}

local function scalarUpdate(self: Scalar, dt: number): number
	if self.angular then
		self.value, self.velocity = Spring.stepAngle(self.value, self.velocity, self.target, self.omega, dt)
	else
		self.value, self.velocity = Spring.step(self.value, self.velocity, self.target, self.omega, dt)
	end
	return self.value
end

local function scalarSnap(self: Scalar, value: number?)
	if value ~= nil then
		self.target = value
	end
	self.value = self.target
	self.velocity = 0
end

local function scalarSettled(self: Scalar, eps: number?): boolean
	local e = eps or 1e-3
	local gap = if self.angular then Spring.wrapAngle(self.target - self.value) else self.target - self.value
	return math.abs(gap) < e and math.abs(self.velocity) < e
end

function Spring.new(value: number, omega: number, angular: boolean?): Scalar
	return {
		value = value,
		velocity = 0,
		target = value,
		omega = omega,
		angular = angular == true,
		update = scalarUpdate,
		snap = scalarSnap,
		settled = scalarSettled,
	}
end

export type Vector = {
	value: { number },
	velocity: { number },
	target: { number },
	omega: number,
	update: (self: Vector, dt: number) -> { number },
	snap: (self: Vector, value: { number }?) -> (),
	settled: (self: Vector, eps: number?) -> boolean,
}

local function vecUpdate(self: Vector, dt: number): { number }
	for i = 1, #self.value do
		self.value[i], self.velocity[i] =
			Spring.step(self.value[i], self.velocity[i], self.target[i], self.omega, dt)
	end
	return self.value
end

local function vecSnap(self: Vector, value: { number }?)
	if value then
		self.target = table.clone(value)
	end
	self.value = table.clone(self.target)
	for i = 1, #self.velocity do
		self.velocity[i] = 0
	end
end

local function vecSettled(self: Vector, eps: number?): boolean
	local e = eps or 1e-3
	for i = 1, #self.value do
		if math.abs(self.target[i] - self.value[i]) >= e or math.abs(self.velocity[i]) >= e then
			return false
		end
	end
	return true
end

function Spring.vector(value: { number }, omega: number): Vector
	local vel = table.create(#value, 0)
	return {
		value = table.clone(value),
		velocity = vel,
		target = table.clone(value),
		omega = omega,
		update = vecUpdate,
		snap = vecSnap,
		settled = vecSettled,
	}
end

return Spring
