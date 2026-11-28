--!strict
--[[
	UI/AngleDial — maths for the fine-mode angle dial, nudge pad and scale
	slider (pure). Dial angles are integer degrees 0..359, clockwise from 12
	o'clock on screen. World yaw (PlacedItem.angle, Build:setAngle,
	SetFineTransform.angle) is counter-clockwise from above; SelectionBar
	mirrors between them (world = (360 - dial) % 360).

	AngleDial.normalize(deg) -> 0..359 integer
	AngleDial.snap(deg, step) -> nearest multiple of step, normalized (360 -> 0)
	AngleDial.step(deg, dir, step) -> snap then move one step (wraps)
	AngleDial.fromPointer(dx, dy) -> degrees for a pointer offset from the dial
	  centre in screen space (y grows downward), or nil inside the dead zone
	AngleDial.knob(deg, radius) -> {x, y} in 0..1 scale space (centre 0.5, 0.5)
	AngleDial.ticks(step) -> { deg }
	AngleDial.label(deg) -> "45°"
	AngleDial.nudge(cur, dx, dz, range) -> (new {dx, dz}, changed)
	AngleDial.clampScale(s, min, max, step) -> snapped & clamped scale
	AngleDial.scaleStep(s, dir, min, max, step) -> next scale
	AngleDial.scaleLabel(s) -> "110%"
]]

local AngleDial = {}

local function round(x: number): number
	return math.floor(x + 0.5)
end

function AngleDial.normalize(deg: number): number
	if deg ~= deg then
		return 0
	end
	return round(deg) % 360
end

function AngleDial.snap(deg: number, step: number): number
	if step <= 0 then
		return AngleDial.normalize(deg)
	end
	return AngleDial.normalize(round(deg / step) * step)
end

function AngleDial.step(deg: number, dir: number, step: number): number
	local s = if step > 0 then step else 1
	return AngleDial.normalize(AngleDial.snap(deg, s) + (if dir >= 0 then s else -s))
end

function AngleDial.fromPointer(dx: number, dy: number, deadZone: number?): number?
	local dz = deadZone or 0
	if dx * dx + dy * dy <= dz * dz or (dx == 0 and dy == 0) then
		return nil
	end
	-- atan2(x, -y): 0 at 12 o'clock, 90 at 3 o'clock (screen y points down)
	local a = math.deg(math.atan2(dx, -dy))
	return AngleDial.normalize(a)
end

function AngleDial.knob(deg: number, radius: number): { number }
	local a = math.rad(deg)
	return { 0.5 + math.sin(a) * radius, 0.5 - math.cos(a) * radius }
end

function AngleDial.ticks(step: number): { number }
	local out = {}
	local s = if step > 0 then step else 15
	local d = 0
	while d < 360 do
		table.insert(out, d)
		d += s
	end
	return out
end

function AngleDial.label(deg: number): string
	return `{AngleDial.normalize(deg)}°`
end

function AngleDial.nudge(cur: { number }?, dx: number, dz: number, range: number): ({ number }, boolean)
	local x = if cur then cur[1] or 0 else 0
	local z = if cur then cur[2] or 0 else 0
	local nx = math.clamp(x + dx, -range, range)
	local nz = math.clamp(z + dz, -range, range)
	return { nx, nz }, nx ~= x or nz ~= z
end

function AngleDial.clampScale(s: number, min: number, max: number, step: number): number
	local v = if s ~= s then 1 else s
	if step > 0 then
		v = round(v / step) * step
	end
	v = math.clamp(v, min, max)
	-- kill float dust (0.15000000000000002) so labels and payloads stay clean
	return round(v * 1000) / 1000
end

function AngleDial.scaleStep(s: number, dir: number, min: number, max: number, step: number): number
	return AngleDial.clampScale(s + (if dir >= 0 then step else -step), min, max, step)
end

function AngleDial.scaleLabel(s: number): string
	return `{round(s * 100)}%`
end

return AngleDial
