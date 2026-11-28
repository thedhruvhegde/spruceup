--!strict
local Defs = require("../../../src/shared/Remotes/Definitions")
local ThemePicker = require("../../../src/shared/Round/ThemePicker")
local Rng = require("../../../src/shared/Round/Rng")
local Config = require("../../../src/shared/Config")

return function(T: any)
	T.describe("Round remotes and data", function()
		T.it("SetMode / GetRoundState are registered with schema, rate and phases", function()
			for _, name in { "SetMode", "GetRoundState" } do
				local d = Defs[name]
				assert(d ~= nil, name .. " missing")
				T.expect(d.direction).toBe("ClientToServer")
				assert(d.schema and d.rate and d.phases, name .. " incomplete")
				assert(table.find(d.phases, "Freeplay"), name .. " must work in Freeplay")
			end
			local s = Defs.SetMode.schema :: any
			T.expect((s({ mode = "Freeplay" }, "p"))).toBe(true)
			T.expect((s({ mode = "Competitive" }, "p"))).toBe(true)
			T.expect((s({ mode = "Practice" }, "p"))).toBe(false)
			T.expect((s({ mode = "Freeplay", coins = 5 }, "p"))).toBe(false)
			T.expect(((Defs.GetRoundState.schema :: any)(nil, "p"))).toBe(true)
		end)

		T.it("wave-2 remotes: VoteVariantChoice / HostSettings schemas, server events registered", function()
			for _, name in { "VoteVariantChoice", "HostSettings" } do
				local d = Defs[name]
				assert(d ~= nil and d.schema and d.rate and d.phases, name .. " incomplete")
				T.expect(d.direction).toBe("ClientToServer")
			end
			T.expect(table.concat(Defs.VoteVariantChoice.phases, ",")).toBe("Intermission")
			local v = Defs.VoteVariantChoice.schema :: any
			T.expect((v({ choice = 2 }, "p"))).toBe(true)
			T.expect((v({ choice = 0 }, "p"))).toBe(false)
			T.expect((v({ choice = 1.5 }, "p"))).toBe(false)
			local h = Defs.HostSettings.schema :: any
			T.expect((h({ buildSeconds = 300, variant = "duo", themeId = "cozy_cabin" }, "p"))).toBe(true)
			T.expect((h({ variant = "auto", clear = true }, "p"))).toBe(true)
			T.expect((h({}, "p"))).toBe(true)
			T.expect((h({ variant = "hack" }, "p"))).toBe(false)
			T.expect((h({ buildSeconds = 99999 }, "p"))).toBe(false)
			T.expect((h({ themeId = "../x" }, "p"))).toBe(false)
			T.expect((h({ score = 100 }, "p"))).toBe(false)
			for _, name in { "VariantChoices", "TwistDealt", "SeriesStandings" } do
				T.expect(Defs[name].direction).toBe("ServerToClient")
			end
		end)

		T.it("the real theme library offers 3 choices on any day of the year", function()
			local themes = Config.themes()
			local templates = Config.templates()
			local cfg = Config.get("round")
			for month = 1, 12 do
				local today = string.format("2026-%02d-15", month)
				local picks = ThemePicker.pick(themes, {
					today = today,
					count = cfg.themeChoicesOffered,
					rng = Rng.seeded(month),
				})
				T.expect(#picks).toBe(cfg.themeChoicesOffered)
				for _, p in picks do
					assert(templates[p.template] ~= nil, p.id .. " names unknown template " .. p.template)
					local size = ThemePicker.sizeFor(p.difficulty, cfg)
					assert(
						templates[p.template].sizes[size] ~= nil,
						"size " .. size .. " missing on " .. p.template
					)
				end
			end
		end)
	end)
end
