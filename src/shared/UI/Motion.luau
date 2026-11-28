--!strict
--[[
	UI/Motion — easing and reduced-motion rules (pure).
	cfg is data/ui.json "motion".
]]

export type MotionCfg = {
	fast: number,
	normal: number,
	slow: number,
	fade: number,
	reducedScale: number,
	reducedFade: number,
}

local Motion = {}

-- Tween duration for a named speed. Reduced motion collapses movement to
-- reducedScale (0 = instant) but keeps short opacity fades (not motion).
function Motion.duration(cfg: MotionCfg, speed: string, reduced: boolean): number
	local base: number = (cfg :: any)[speed] or cfg.normal
	if reduced then
		if speed == "fade" then
			return cfg.reducedFade
		end
		return base * cfg.reducedScale
	end
	return base
end

function Motion.easeInOutSine(t: number): number
	t = math.clamp(t, 0, 1)
	return -(math.cos(math.pi * t) - 1) / 2
end

function Motion.easeOutCubic(t: number): number
	t = math.clamp(t, 0, 1)
	return 1 - (1 - t) ^ 3
end

function Motion.lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function Motion.lerp3(a: { number }, b: { number }, t: number): { number }
	return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

return Motion
