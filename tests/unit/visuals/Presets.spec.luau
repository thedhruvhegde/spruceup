--!strict
local Config = require("../../../src/shared/Config")
local Presets = require("../../../src/shared/Visuals/Presets")
local Grade = require("../../../src/shared/Visuals/Grade")

local function cfg(): any
	Config.setSource(nil)
	return Config.get("visuals")
end

return function(T)
	T.describe("Visuals.Presets data", function()
		T.it("data/visuals.json validates", function()
			local errs = Presets.validate(cfg())
			if #errs > 0 then
				error(table.concat(errs, "\n"))
			end
		end)
		T.it("every theme family in data/themes maps to a real preset", function()
			local c = cfg()
			for id, theme in Config.themes() do
				local pid = Presets.presetIdFor(c, theme)
				T.expect(c.presets[pid] ~= nil).toBe(true)
				if c.familyMap[theme.family] == nil and c.themeOverrides[id] == nil then
					error("theme " .. id .. " family " .. tostring(theme.family) .. " has no preset mapping")
				end
			end
		end)
		T.it("validate catches bad data", function()
			local bad = Presets.merge(cfg(), {})
			bad.presets.broken = { ambient = "red", bogus = 1, bloom = 3 }
			bad.familyMap.kids = "nope"
			local errs = Presets.validate(bad)
			T.expect(#errs >= 4).toBe(true)
		end)
	end)

	T.describe("Visuals.Presets mapping", function()
		T.it("explicit override > keyword > family > fallback", function()
			local c = cfg()
			local themes = Config.themes()
			T.expect(Presets.presetIdFor(c, "beach_shack", themes)).toBe("beach")
			T.expect(Presets.presetIdFor(c, themes.wizard_study)).toBe("arcane")
			T.expect(Presets.presetIdFor(c, themes.cozy_cabin)).toBe("cozy")
			T.expect(Presets.presetIdFor(c, themes.haunted_parlor)).toBe("spooky")
			T.expect(Presets.presetIdFor(c, themes.space_station_lounge)).toBe("scifi")
			T.expect(Presets.presetIdFor(c, themes.candy_playroom)).toBe("kids")
			-- keyword on a theme id that doesn't exist yet
			T.expect(Presets.presetIdFor(c, { id = "snowy_lodge", family = "cozy" })).toBe("winter")
			-- unknown family falls back
			T.expect(Presets.presetIdFor(c, { id = "mystery", family = "unheard_of" })).toBe("hub")
			T.expect(Presets.presetIdFor(c, nil)).toBe("hub")
		end)
		T.it("phaseFor maps every round phase", function()
			T.expect(Presets.phaseFor("Intermission")).toBe("intermission")
			T.expect(Presets.phaseFor("Briefing")).toBe("intermission")
			T.expect(Presets.phaseFor("Build")).toBe("build")
			T.expect(Presets.phaseFor("Freeplay")).toBe("build")
			T.expect(Presets.phaseFor("Practice")).toBe("build")
			T.expect(Presets.phaseFor("Lockout")).toBe("build")
			T.expect(Presets.phaseFor("Tour")).toBe("tour")
			T.expect(Presets.phaseFor("Results")).toBe("podium")
			T.expect(Presets.phaseFor(nil)).toBe("hub")
		end)
	end)

	T.describe("Visuals.Presets blending", function()
		T.it("blend endpoints equal the inputs, midpoint is between", function()
			local c = cfg()
			local a = Presets.merge(c.defaults, c.presets.hub)
			local b = Presets.merge(c.defaults, c.presets.spooky)
			local b0 = Presets.blend(a, b, 0)
			local b1 = Presets.blend(a, b, 1)
			T.expect(b0.atmosphere.density).toBe(a.atmosphere.density)
			T.expect(b1.atmosphere.density).toBe(b.atmosphere.density)
			T.expect(b1.atmosphere.color).toBe(b.atmosphere.color)
			local m = Presets.blend(a, b, 0.5)
			local lo = math.min(a.bloom.intensity, b.bloom.intensity)
			local hi = math.max(a.bloom.intensity, b.bloom.intensity)
			T.expect(m.bloom.intensity >= lo and m.bloom.intensity <= hi).toBe(true)
			T.expect(Grade.isHex(m.ambient)).toBe(true)
		end)
		T.it("blend wraps clockTime around midnight", function()
			local m = Presets.blend({ clockTime = 22 }, { clockTime = 2 }, 0.5)
			T.expect(math.abs(m.clockTime) < 1e-6).toBe(true)
		end)
		T.it("scale multiplies dotted paths and ignores missing ones", function()
			local p = Presets.scale({ bloom = { intensity = 0.5 }, brightness = 2 }, {
				["bloom.intensity"] = 2,
				brightness = 0.5,
				["nope.x"] = 3,
			})
			T.expect(p.bloom.intensity).toBe(1)
			T.expect(p.brightness).toBe(1)
		end)
	end)

	T.describe("Visuals.Presets resolve", function()
		T.it("hub phase ignores the theme; intermission previews it a little", function()
			local c = cfg()
			local themes = Config.themes()
			local hub = Presets.resolve(c, "haunted_parlor", "hub", { themes = themes })
			T.expect(hub.presetId).toBe("hub")
			T.expect(hub.preset.atmosphere.density).toBe(c.presets.hub.atmosphere.density)
			local inter = Presets.resolve(c, "haunted_parlor", "intermission", { themes = themes })
			local d = inter.preset.atmosphere.density
			T.expect(d > c.presets.hub.atmosphere.density and d < c.presets.spooky.atmosphere.density)
				.toBe(true)
		end)
		T.it("build skips room-owned lighting and disables depth of field", function()
			local c = cfg()
			local r = Presets.resolve(c, Config.themes().wizard_study, "build", { tier = "high" })
			T.expect(r.presetId).toBe("arcane")
			T.expect(r.skip.clockTime).toBe(true)
			T.expect(r.skip.ambient).toBe(true)
			T.expect(r.enabled.dof).toBe(false)
			T.expect(r.enabled.bloom).toBe(true)
			T.expect(r.preset.atmosphere.density < c.presets.arcane.atmosphere.density).toBe(true)
		end)
		T.it("tour enables a mild depth of field on high, not on medium/low", function()
			local c = cfg()
			local th = Config.themes().cozy_cabin
			T.expect(Presets.resolve(c, th, "tour", { tier = "high" }).enabled.dof).toBe(true)
			T.expect(Presets.resolve(c, th, "tour", { tier = "medium" }).enabled.dof).toBe(false)
			local low = Presets.resolve(c, th, "tour", { tier = "low" })
			T.expect(low.enabled.dof).toBe(false)
			T.expect(low.enabled.bloom).toBe(false)
			T.expect(low.enabled.sunRays).toBe(false)
			T.expect(low.enabled.atmosphere).toBe(true)
			T.expect(low.enabled.colorCorrection).toBe(true)
		end)
		T.it("mood nudges warm themes warmer than cool themes", function()
			local c = cfg()
			local warm =
				{ id = "x1", family = "cozy", mood = { brightness = { 0.4, 0.6 }, warmth = { 0.9, 1.0 } } }
			local cool =
				{ id = "x2", family = "cozy", mood = { brightness = { 0.4, 0.6 }, warmth = { 0.0, 0.1 } } }
			local w = Presets.resolve(c, warm, "build", {}).preset.colorCorrection.tint
			local k = Presets.resolve(c, cool, "build", {}).preset.colorCorrection.tint
			local wr, _, wb = Grade.toRGB(w)
			local kr, _, kb = Grade.toRGB(k)
			T.expect(wr - wb > kr - kb).toBe(true)
		end)
		T.it("accepts preset ids, literal presets and nil", function()
			local c = cfg()
			T.expect(Presets.resolve(c, "neon", "build", {}).presetId).toBe("neon")
			local lit = Presets.resolve(c, { bloom = { intensity = 0 } }, "build", {})
			T.expect(lit.presetId).toBe("custom")
			T.expect(lit.enabled.bloom).toBe(false)
			T.expect(lit.preset.clockTime).toBe(c.defaults.clockTime)
			T.expect(Presets.resolve(c, nil, "podium", {}).presetId).toBe("podium")
		end)
		T.it("every preset x phase x tier resolves to complete, sane values", function()
			local c = cfg()
			for id in c.presets do
				for _, ph in { "hub", "intermission", "build", "tour", "podium" } do
					for _, tier in { "low", "medium", "high" } do
						local r = Presets.resolve(c, id, ph, { tier = tier })
						local p = r.preset
						assert(p.clockTime >= 0 and p.clockTime < 24, id .. " clock")
						assert(p.atmosphere.density >= 0 and p.atmosphere.density <= 1, id .. " density")
						assert(p.bloom.intensity >= 0 and p.bloom.intensity <= 1.5, id .. " bloom")
						assert(p.colorCorrection.saturation >= -1 and p.colorCorrection.saturation <= 1, id)
						assert(Grade.isHex(p.colorCorrection.tint) and Grade.isHex(p.ambient), id .. " hex")
					end
				end
			end
		end)
	end)
end
