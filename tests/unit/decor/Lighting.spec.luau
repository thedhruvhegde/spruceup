--!strict
local Lighting = require("../../../src/shared/Decor/Lighting")
local Color = require("../../../src/shared/Decor/Color")
local Config = require("../../../src/shared/Config")

local function catalog(items: { [string]: any })
	return {
		get = function(_self: any, id: string): any
			return items[id]
		end,
	}
end

local LAMP = {
	id = "lamp",
	light = {
		kind = "point",
		defaultColor = "#FFB25A",
		defaultBrightness = 1.2,
		defaultRange = 10,
		castsShadows = false,
	},
}
local SOFA = { id = "sofa" }

local function room(items: { any }, tod: number): any
	local map = {}
	for i, it in items do
		map[i] = { uid = i, itemId = it.itemId, light = it.light }
	end
	return { items = map, ambient = { timeOfDay = tod, preset = "custom" } }
end

return function(T)
	Config.setSource(nil)
	local decor = Config.get("decor")
	local limits = Config.get("limits")
	local stops = decor.lighting.temperatureStops
	local cat = catalog({ lamp = LAMP, sofa = SOFA })

	T.describe("Decor.Lighting", function()
		T.it("DEFAULT_MOOD mirrors data/decor.json + limits.json", function()
			local m = Lighting.moodCfg(decor, limits)
			for k, v in m do
				local d = (Lighting.DEFAULT_MOOD :: any)[k]
				if type(v) == "table" then
					T.expect(d[1]).toBe(v[1])
					T.expect(d[2]).toBe(v[2])
				else
					T.expect(d).toBe(v)
				end
			end
		end)

		T.it("temperature slider is monotonic warm -> cool", function()
			local prev = -math.huge
			for i = 0, 100 do
				local c = assert(Color.parse(Lighting.temperatureToHex(i / 100, stops)))
				local coolness = c.b - c.r
				assert(coolness >= prev, "not monotonic at " .. i)
				prev = coolness
			end
			T.expect(Lighting.temperatureToHex(-1, stops)).toBe("#FF8A2B")
			T.expect(Lighting.temperatureToHex(2, stops)).toBe("#BFD8FF")
			T.expect(Lighting.temperatureToHex(0 / 0, stops)).toBe(Lighting.temperatureToHex(0.5, stops))
			assert(
				Lighting.warmthOf(Lighting.temperatureToHex(0, stops))
					> Lighting.warmthOf(Lighting.temperatureToHex(1, stops)),
				"Lighting:66"
			)
			local t = Lighting.hexToTemperature(Lighting.temperatureToHex(0.3, stops), stops)
			assert(math.abs(t - 0.3) <= 0.02, "inverse off: " .. t)
		end)

		T.it("clamps settings and time", function()
			local s = Lighting.clampSettings({ color = "#ffaa00", brightness = 99, range = 0 }, limits)
			T.expect(s.color).toBe("#FFAA00")
			T.expect(s.brightness).toBe(5)
			T.expect(s.range).toBe(2)
			T.expect(
				Lighting.clampSettings({ color = "bad", brightness = 0 / 0, range = 5 }, limits).brightness
			)
				.toBe(0)
			T.expect(Lighting.clampTime(3, limits)).toBe(6)
			T.expect(Lighting.clampTime(23, limits)).toBe(22)
		end)

		T.it("estimateMood stays in [0,1] across a sweep", function()
			for tod = 0, 24, 0.5 do
				for n = 0, 12 do
					local items = {}
					for i = 1, n do
						items[i] = {
							itemId = "lamp",
							light = {
								color = if i % 2 == 0 then "#BFD8FF" else "#FF8A2B",
								brightness = 5,
								range = 30,
							},
						}
					end
					table.insert(items, { itemId = "sofa" })
					table.insert(items, { itemId = "unknown_item" })
					local m = Lighting.estimateMood(room(items, tod), cat)
					assert(m.brightness >= 0 and m.brightness <= 1, "brightness out of range")
					assert(m.warmth >= 0 and m.warmth <= 1, "warmth out of range")
				end
			end
		end)

		T.it("estimateMood responds sensibly", function()
			local dark = Lighting.estimateMood(room({}, 22), cat)
			T.expect(dark.brightness).toBe(0)
			T.expect(dark.warmth).toBe(0.5)
			local noon = Lighting.estimateMood(room({}, 12), cat)
			assert(math.abs(noon.brightness - 0.55) < 1e-9, "noon daylight = daylightWeight")
			local candles = Lighting.estimateMood(room({ { itemId = "lamp" }, { itemId = "lamp" } }, 21), cat)
			assert(
				candles.brightness > 0.1 and candles.brightness < 0.5,
				"two candles: " .. candles.brightness
			)
			assert(candles.warmth > 0.75, "candles are warm")
			local cool = Lighting.estimateMood(
				room({ { itemId = "lamp", light = { color = "#BFD8FF", brightness = 2, range = 10 } } }, 21),
				cat
			)
			assert(cool.warmth < 0.5, "cool light")
			-- more lights => brighter
			local more = Lighting.estimateMood(
				room({ { itemId = "lamp" }, { itemId = "lamp" }, { itemId = "lamp" } }, 21),
				cat
			)
			assert(more.brightness > candles.brightness, "Lighting:132")
			-- plain map catalog also accepted; explicit cfg wins
			local viaMap = Lighting.estimateMood(room({ { itemId = "lamp" } }, 21), { lamp = LAMP })
			assert(viaMap.brightness > 0, "Lighting:135")
			local cfg = table.clone(Lighting.moodCfg(decor, limits))
			cfg.lightScale = 1000
			local dim = Lighting.estimateMood(room({ { itemId = "lamp" } }, 21), cat, cfg)
			assert(dim.brightness < viaMap.brightness, "Lighting:139")
		end)

		T.it("presets retint every light deterministically", function()
			local r = room({ { itemId = "lamp" }, { itemId = "sofa" }, { itemId = "lamp" } }, 14)
			local neon = Lighting.presetLights(r, "neon", cat, decor, limits)
			T.expect(neon[1].color).toBe("#FF3FD1")
			T.expect(neon[3].color).toBe("#3FE0FF")
			T.expect(neon[2]).toBe(nil)
			local candle = Lighting.presetLights(r, "candlelit", cat, decor, limits)
			T.expect(candle[1].color).toBe("#FF8A2B")
			assert(candle[1].brightness < LAMP.light.defaultBrightness, "Lighting:150")
			T.expect(next(Lighting.presetLights(r, "custom", cat, decor, limits))).toBe(nil)
			for _, name in { "cozy", "bright", "moody", "neon", "candlelit" } do
				assert(decor.lighting.presets[name], "preset data " .. name)
			end
		end)
	end)
end
