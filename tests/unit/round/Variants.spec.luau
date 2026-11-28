--!strict
local Variants = require("../../../src/shared/Round/Variants")
local Machine = require("../../../src/shared/Round/Machine")
local Rng = require("../../../src/shared/Round/Rng")
local Config = require("../../../src/shared/Config")

local function cfgWith(patch: { [string]: any }): any
	local base = table.clone(Config.get("round").variants)
	for k, v in patch do
		base[k] = v
	end
	return base
end

return function(T: any)
	T.describe("Round.Variants", function()
		local vcfg = Config.get("round").variants

		T.it("data/round.json defines every variant with a title and positive weight", function()
			for _, v in Variants.ALL do
				local d = Variants.def(vcfg, v)
				assert(type(d.title) == "string", v .. " title")
				assert((d.weight or 0) > 0, v .. " weight")
			end
			T.expect(Variants.isVariant("speed")).toBe(true)
			T.expect(Variants.isVariant("bogus")).toBe(false)
			T.expect(Variants.isVariant(nil)).toBe(false)
		end)

		T.it("minPlayers gates eligibility (duo needs 4, tournament 3)", function()
			local e2 = Variants.eligible(vcfg, 2)
			T.expect(table.find(e2, "duo")).toBe(nil)
			T.expect(table.find(e2, "tournament")).toBe(nil)
			assert(table.find(e2, "classic"), "classic always")
			local e8 = Variants.eligible(vcfg, 8)
			T.expect(#e8).toBe(#Variants.ALL)
		end)

		T.it("vote mode offers `offered` distinct choices with classic first", function()
			for seed = 1, 50 do
				local choices, pinned = Variants.choices(vcfg, { playerCount = 8, rng = Rng.seeded(seed) })
				T.expect(#choices).toBe(vcfg.offered)
				T.expect(choices[1]).toBe("classic")
				T.expect(pinned).toBe(false)
				local seen: { [string]: boolean } = {}
				for _, c in choices do
					assert(not seen[c], "duplicate choice")
					seen[c] = true
				end
			end
		end)

		T.it("weighted draw follows the weights", function()
			local c = cfgWith({ mode = "weighted" })
			local counts: { [string]: number } = {}
			local rng = Rng.seeded(9)
			for _ = 1, 4000 do
				local v = Variants.choices(c, { playerCount = 8, rng = rng })[1]
				counts[v] = (counts[v] or 0) + 1
			end
			-- classic weight 4 of a total of 12
			local share = (counts.classic or 0) / 4000
			assert(share > 0.28 and share < 0.39, "classic share " .. share)
			assert((counts.speed or 0) > (counts.duo or 0), "speed (2) beats duo (1)")
		end)

		T.it("a pin wins over the vote; an ineligible pin falls back", function()
			local c = cfgWith({ pinned = "duo" })
			local ch, pinned = Variants.choices(c, { playerCount = 8, rng = Rng.seeded(1) })
			T.expect(ch[1]).toBe("duo")
			T.expect(pinned).toBe(true)
			local ch2, pinned2 = Variants.choices(c, { playerCount = 2, rng = Rng.seeded(1) })
			T.expect(ch2[1] ~= "duo").toBe(true)
			T.expect(pinned2).toBe(false)
			local forced = Variants.choices(c, { playerCount = 8, rng = Rng.seeded(1), forced = "speed" })
			T.expect(forced[1]).toBe("speed")
		end)

		T.it("sequence mode walks the rotation by round number, skipping ineligible", function()
			local c = cfgWith({ mode = "sequence", sequence = { "speed", "duo", "remix" } })
			T.expect(Variants.choices(c, { playerCount = 8, rng = Rng.seeded(1), roundNumber = 1 })[1])
				.toBe("speed")
			T.expect(Variants.choices(c, { playerCount = 8, rng = Rng.seeded(1), roundNumber = 2 })[1])
				.toBe("duo")
			T.expect(Variants.choices(c, { playerCount = 2, rng = Rng.seeded(1), roundNumber = 2 })[1])
				.toBe("remix")
			T.expect(Variants.choices(c, { playerCount = 8, rng = Rng.seeded(1), roundNumber = 4 })[1])
				.toBe("speed")
		end)

		T.it("overrides come from data and the host build time wins", function()
			local o = Variants.overrides(vcfg, "speed") :: any
			T.expect(o.Build).toBe(90)
			T.expect(Variants.overrides(vcfg, "classic")).toBe(nil)
			local h = Variants.overrides(vcfg, "speed", 300) :: any
			T.expect(h.Build).toBe(300)
			T.expect(h.TourPerRoom).toBe(o.TourPerRoom)
			local payload = Variants.payload(vcfg, { "classic", "speed" }, 240)
			T.expect(payload[1].buildSeconds).toBe(240)
			T.expect(payload[2].buildSeconds).toBe(90)
		end)

		T.it("Machine applies overrides for the whole round and resets at Intermission", function()
			local mc = Config.get("round")
			local s = Machine.initial(mc, 0)
			s = Machine.next(
				s,
				{ now = 20, builderCount = 4, variant = "speed", overrides = { Build = 90 } },
				mc
			)
			T.expect(s.variant).toBe("speed")
			s = Machine.next(s, { now = 28, builderCount = 4 }, mc)
			T.expect(s.phase).toBe("Build")
			T.expect(s.endsAt - s.startedAt).toBe(90)
			s = Machine.next(s, { now = 28, abort = true }, mc)
			T.expect(s.phase).toBe("Intermission")
			T.expect(s.variant).toBe("classic")
			T.expect(s.overrides).toBe(nil)
			-- bad override values are ignored
			T.expect(Machine.duration("Build", mc, 0, { Build = -5 })).toBe(mc.phases.Build)
			T.expect(Machine.duration("Build", mc, 0, { Build = 0 / 0 })).toBe(mc.phases.Build)
		end)
	end)
end
