--!strict
--[[
	Visuals/Fx — effect plans (pure). Turns a data/visuals.json `effects`
	entry into concrete numbers for the current quality tier and the
	player's reduced-motion setting; the Effects controller only executes.

	  Fx.plan(cfg, name, tier, reducedMotion, opts?) -> Plan?
	      nil = do not play (unknown effect, or reduced = "skip" under
	      reduced motion, or the tier lists it in `skipEffects`).
	      opts = { stars: number? }  (vote_burst adds perStar particles)

	Plan = a copy of the effect entry plus:
	  count     particles per burst, scaled by tier.particleScale (min 1 when > 0)
	  bursts    number of bursts (fireworks), scaled down on low tiers
	  speed     {min, max}; x reducedSpeedScale under "static" reduced motion
	  motion    false under "static" reduced motion (no spin, no scale pop,
	            no sweep: hold a still pose and fade)
	  lifetimeMax  seconds after which the pooled instances can be recycled
]]

local Fx = {}

local function range(v: any, d: { number }): { number }
	if type(v) == "table" and type(v[1]) == "number" and type(v[2]) == "number" then
		return { v[1], v[2] }
	elseif type(v) == "number" then
		return { v, v }
	end
	return { d[1], d[2] }
end

function Fx.plan(cfg: any, name: string, tier: string, reducedMotion: boolean, opts: any?): any?
	local def = cfg.effects and cfg.effects[name]
	if type(def) ~= "table" then
		return nil
	end
	local t = (cfg.tiers and cfg.tiers[tier]) or {}
	for _, s in t.skipEffects or {} do
		if s == name then
			return nil
		end
	end
	local reducedMode = def.reduced or "static"
	if reducedMotion and reducedMode == "skip" then
		return nil
	end
	local static = reducedMotion and reducedMode == "static"
	local plan: any = table.clone(def)
	local scale = t.particleScale or 1
	local count = def.count or 0
	if opts and type(opts.stars) == "number" and def.perStar then
		count += math.clamp(math.floor(opts.stars), 0, 5) * def.perStar
	end
	if static then
		count *= cfg.reducedCountScale or 0.4
	end
	plan.count = if count > 0 then math.max(1, math.floor(count * scale + 0.5)) else 0
	plan.bursts = math.max(1, math.floor((def.bursts or 1) * (if tier == "low" then 0.5 else 1) + 0.5))
	if static then
		plan.bursts = 1
	end
	local sp = range(def.speed, { 0, 0 })
	local k = if static then (cfg.reducedSpeedScale or 0.25) else 1
	plan.speed = { sp[1] * k, sp[2] * k }
	plan.size = range(def.size, { 0.5, 0.5 })
	plan.lifetime = range(def.lifetime, { 0.5, 0.5 })
	plan.motion = not static
	plan.lifetimeMax = plan.lifetime[2]
		+ (def.duration or 0)
		+ (def.interval or 0) * math.max(0, plan.bursts - 1)
		+ (def.riseSeconds or 0)
	return plan
end

return Fx
