--!strict
local Config = require("../../../src/shared/Config")
local Quality = require("../../../src/shared/Visuals/Quality")
local Fx = require("../../../src/shared/Visuals/Fx")

local function cfg(): any
	Config.setSource(nil)
	return Config.get("visuals")
end

return function(T)
	T.describe("Visuals.Quality", function()
		T.it("maps saved quality levels and auto hints", function()
			local c = cfg()
			T.expect(Quality.select({ savedQuality = 1 }, c)).toBe("low")
			T.expect(Quality.select({ savedQuality = 3 }, c)).toBe("low")
			T.expect(Quality.select({ savedQuality = 5 }, c)).toBe("medium")
			T.expect(Quality.select({ savedQuality = 10 }, c)).toBe("high")
			T.expect(Quality.select({ savedQuality = 0, isTouch = true }, c)).toBe("medium")
			T.expect(Quality.select({ savedQuality = 0 }, c)).toBe("high")
			T.expect(Quality.select({ savedQuality = 10, override = "low" }, c)).toBe("low")
			T.expect(Quality.select({ override = "ultra" }, c)).toBe("high")
		end)
		T.it("steps down on low fps, up on high fps, with cooldown and ceiling", function()
			local c = cfg()
			local s = { tier = "high", lastChange = -100, ceiling = "high" }
			local t, ch = Quality.step(s, 20, 0, c)
			T.expect(t).toBe("medium")
			T.expect(ch).toBe(true)
			t, ch = Quality.step(s, 15, 5, c) -- inside cooldown
			T.expect(t).toBe("medium")
			T.expect(ch).toBe(false)
			t = Quality.step(s, 15, 30, c)
			T.expect(t).toBe("low")
			t = Quality.step(s, 10, 60, c)
			T.expect(t).toBe("low")
			t = Quality.step(s, 40, 90, c) -- in the hysteresis band
			T.expect(t).toBe("low")
			t = Quality.step(s, 60, 120, c)
			T.expect(t).toBe("medium")
			s.ceiling = "medium"
			t, ch = Quality.step(s, 60, 200, c)
			T.expect(t).toBe("medium")
			T.expect(ch).toBe(false)
		end)
		T.it("clamp and tierCfg", function()
			local c = cfg()
			T.expect(Quality.clamp("high", "medium")).toBe("medium")
			T.expect(Quality.clamp("low", "high")).toBe("low")
			T.expect(Quality.tierCfg(c, "bogus").particleScale).toBe(c.tiers.low.particleScale)
			T.expect(c.tiers.low.particleScale < c.tiers.high.particleScale).toBe(true)
			T.expect(c.tiers.low.maxActiveEffects < c.tiers.high.maxActiveEffects).toBe(true)
		end)
	end)

	T.describe("Visuals.Fx", function()
		T.it("every effect named in the brief exists and plans on every tier", function()
			local c = cfg()
			for _, name in
				{
					"place_pop",
					"remove_poof",
					"recolor_sparkle",
					"confetti",
					"fireworks",
					"spotlight_sweep",
					"vote_burst",
					"level_up",
				}
			do
				T.expect(c.effects[name] ~= nil).toBe(true)
				for _, tier in { "medium", "high" } do
					local p = Fx.plan(c, name, tier, false)
					assert(p ~= nil, name .. " " .. tier)
					assert(p.motion == true, name)
					assert(p.lifetimeMax > 0, name .. " lifetime")
				end
			end
		end)
		T.it("scales particle counts by tier and never to zero", function()
			local c = cfg()
			local hi = Fx.plan(c, "confetti", "high", false)
			local lo = Fx.plan(c, "confetti", "low", false)
			assert(hi and lo, "QualityFx:84")
			T.expect(lo.count < hi.count).toBe(true)
			T.expect(lo.count >= 1).toBe(true)
			local pop = Fx.plan(c, "place_pop", "low", false)
			assert(pop, "QualityFx:88")
			T.expect(pop.count >= 1).toBe(true)
		end)
		T.it("reduced motion skips or stills effects", function()
			local c = cfg()
			T.expect(Fx.plan(c, "place_pop", "high", true)).toBe(nil)
			T.expect(Fx.plan(c, "fireworks", "high", true)).toBe(nil)
			local still = Fx.plan(c, "confetti", "high", true)
			local full = Fx.plan(c, "confetti", "high", false)
			assert(still and full, "QualityFx:97")
			T.expect(still.motion).toBe(false)
			T.expect(still.count < full.count).toBe(true)
			T.expect(still.speed[2] < full.speed[2]).toBe(true)
			T.expect(still.bursts).toBe(1)
		end)
		T.it("low tier skips fireworks; vote burst grows with stars", function()
			local c = cfg()
			T.expect(Fx.plan(c, "fireworks", "low", false)).toBe(nil)
			local one = Fx.plan(c, "vote_burst", "high", false, { stars = 1 })
			local five = Fx.plan(c, "vote_burst", "high", false, { stars = 5 })
			assert(one and five, "QualityFx:108")
			T.expect(five.count > one.count).toBe(true)
			T.expect(Fx.plan(c, "nope", "high", false)).toBe(nil)
		end)
	end)
end
