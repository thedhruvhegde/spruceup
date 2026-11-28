--!strict
local Twists = require("../../../src/shared/Round/Twists")
local Rng = require("../../../src/shared/Round/Rng")
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")

local function def(id: string, o: { [string]: any }): any
	local d: any = {
		id = id,
		family = o.family or id,
		category = o.category or "props",
		footprint = o.footprint or { 2, 2 },
		height = o.height or 1,
		tags = o.tags or {},
		themeTags = o.themeTags or {},
		colorSlots = o.colorSlots or { "main" },
		defaultColors = o.defaultColors or { main = "#808080" },
	}
	return d
end

local DEFS: { [string]: any } = {
	fern = def("fern", { category = "plants", tags = { "plant" }, defaultColors = { main = "#2E8B57" } }),
	chair = def("chair", { category = "seating", tags = { "seat" }, themeTags = { cozy = 0.5 } }),
	lamp = def("lamp", { category = "lighting", family = "lamp_floor", tags = { "light" } }),
	rug = def("rug", { category = "rugs", footprint = { 4, 4 }, colorSlots = { "a", "b" } }),
}
local catalog = {
	get = function(_: any, id: string): any
		return DEFS[id]
	end,
}

local function room(items: { { any } }, walls: { string }?, floor: string?): any
	local r: any = { items = {}, walls = {}, floor = { color = floor or "#C49A6C" } }
	for i, it in items do
		r.items[i] = { uid = i, itemId = it[1], colors = it[2] or {} }
	end
	for i, w in walls or {} do
		r.walls[i] = { paint = w }
	end
	return r
end

local function card(check: any): any
	return { id = "c", text = "t", check = check }
end

return function(T: any)
	T.describe("Round.Twists", function()
		T.it("tag checks count functional tags and theme tags", function()
			local r = room({ { "chair" }, { "chair" }, { "fern" } })
			local ok, have, need = Twists.evaluate(card({ type = "tag", tag = "seat", min = 2 }), r, catalog)
			T.expect(ok).toBe(true)
			T.expect(have).toBe(2)
			T.expect(need).toBe(2)
			T.expect((Twists.evaluate(card({ type = "tag", tag = "cozy", min = 3 }), r, catalog))).toBe(false)
			T.expect((Twists.evaluate(card({ type = "tag", tag = "cozy", min = 2 }), r, catalog))).toBe(true)
		end)

		T.it("category checks, min defaults to 1", function()
			local r = room({ { "fern" }, { "lamp" } })
			T.expect((Twists.evaluate(card({ type = "category", category = "plants" }), r, catalog)))
				.toBe(true)
			T.expect((Twists.evaluate(card({ type = "category", category = "rugs" }), r, catalog)))
				.toBe(false)
		end)

		T.it("count checks by itemId, by family, or any item", function()
			local r = room({ { "lamp" }, { "lamp" }, { "fern" } })
			T.expect((Twists.evaluate(card({ type = "count", itemId = "lamp", min = 2 }), r, catalog)))
				.toBe(true)
			T.expect((Twists.evaluate(card({ type = "count", family = "lamp_floor", min = 3 }), r, catalog)))
				.toBe(false)
			T.expect((Twists.evaluate(card({ type = "count", min = 3 }), r, catalog))).toBe(true)
		end)

		T.it(
			"color_hue: fraction of ITEM colour area (w*d + 2(w+d)h per item), walls/floor excluded",
			function()
				local blue = "#2050E0"
				local check = { type = "color_hue", hueFrom = 190, hueTo = 250, minArea = 0.15 }
				-- rug 4x4 h1: 16 + 2*8*1 = 32, split over 2 slots => 16 per slot (b unset); fern 2x2 h1: 12 green
				local r = room({ { "rug", { a = blue } }, { "fern" } }, { blue, blue, blue, blue }, blue)
				local ok, share, target = Twists.evaluate(card(check), r, catalog)
				T.expect(ok).toBe(true)
				assert(math.abs(share - 16 / 28) < 1e-9, "share " .. share)
				T.expect(target).toBe(0.15)
				-- blue walls and floor alone never count
				local walls = room({ { "fern" } }, { blue, blue }, blue)
				T.expect((Twists.evaluate(card(check), walls, catalog))).toBe(false)
				-- greys / dark swatches below s 0.2 or v 0.15 never count
				local grey = room({ { "rug", { a = "#888899", b = "#05051A" } } })
				T.expect((Twists.evaluate(card(check), grey, catalog))).toBe(false)
				T.expect((Twists.evaluate(card(check), room({}), catalog))).toBe(false)
			end
		)

		T.it("hue bands wrap around 360 (reds)", function()
			local check = { type = "color_hue", hueFrom = 340, hueTo = 20, minArea = 0.5 }
			local red = room({ { "fern", { main = "#E02020" } } })
			T.expect((Twists.evaluate(card(check), red, catalog))).toBe(true)
			local green = room({ { "fern" } })
			T.expect((Twists.evaluate(card(check), green, catalog))).toBe(false)
			local h = Twists.hue("#00FF00")
			T.expect(h).toBe(120)
			T.expect((Twists.hue("#zzzzzz"))).toBe(nil)
		end)

		T.it("theme tags count only at weight >= 0.3", function()
			local weak = def("weak", { themeTags = { cozy = 0.29 } })
			local cat2 = {
				get = function(_: any, id: string): any
					return if id == "weak" then weak else DEFS[id]
				end,
			}
			local r = room({ { "weak" }, { "chair" } })
			local _, have = Twists.evaluate(card({ type = "tag", tag = "cozy", min = 1 }), r, cat2)
			T.expect(have).toBe(1)
		end)

		T.it("agrees with the Content reference evaluator on every data/twists.json card", function()
			local TwistEval = require("../content/TwistEval")
			local raw = Config.get("twists")
			local cards = Twists.normalize(raw)
			T.expect(#cards).toBe(#raw.twists)
			local cat = Catalog.new(Config.items())
			local all = cat:all()
			local rng = Rng.seeded(2026)
			local palette = {
				"#2050E0",
				"#E02020",
				"#20C060",
				"#F0D020",
				"#E070C0",
				"#808080",
				"#FFFFFF",
				"#101010",
				"#30C0B0",
				"#F08020",
				"#8040D0",
			}
			local metCount = 0
			for trial = 1, 300 do
				local items = {}
				for i = 1, rng(0, 25) do
					local d = all[rng(1, #all)]
					local colors = {}
					for _, slot in d.colorSlots do
						if rng(1, 3) == 1 then
							colors[slot] = palette[rng(1, #palette)]
						end
					end
					items[i] = { uid = i, itemId = d.id, colors = colors }
				end
				local r: any = { items = items, walls = {}, floor = { color = "#2050E0" } }
				for _, c in cards do
					local ok, progress, target = Twists.evaluate(c, r, cat)
					local ref = TwistEval.evaluate(c, r, cat)
					assert(ok == ref.ok, `trial {trial} {c.id}: ok {ok} vs {ref.ok}`)
					assert(
						math.abs(progress - ref.progress) < 1e-9,
						`{c.id}: progress {progress} vs {ref.progress}`
					)
					T.expect(target).toBe(ref.target)
					if ok then
						metCount += 1
					end
				end
			end
			assert(metCount > 0, "random rooms met some cards")
		end)

		T.it("missing room, card or unknown items never crash and never count", function()
			T.expect((Twists.evaluate(nil, room({}), catalog))).toBe(false)
			T.expect((Twists.evaluate(card({ type = "count" }), nil, catalog))).toBe(false)
			local r = room({ { "ghost" } })
			T.expect((Twists.evaluate(card({ type = "count", min = 1 }), r, catalog))).toBe(false)
		end)

		T.it("normalize accepts arrays and wrapped lists and drops malformed cards", function()
			local raw = {
				{ id = "a", text = "A", check = { type = "tag", tag = "seat" } },
				{ id = "a", text = "dup", check = { type = "tag", tag = "seat" } },
				{ id = "b", text = "B", check = { type = "nope" } },
				{ id = "c", text = "C", check = { type = "color_hue", hueFrom = 1 } },
				{ id = "d", text = "D", check = { type = "count", min = "x" } },
				{ text = "no id", check = { type = "count" } },
			}
			T.expect(#Twists.normalize(raw)).toBe(1)
			T.expect(#Twists.normalize({ cards = raw })).toBe(1)
			T.expect(#Twists.normalize({ twists = raw })).toBe(1)
			T.expect(#Twists.normalize(nil)).toBe(0)
			T.expect(#Twists.normalize("junk")).toBe(0)
		end)

		T.it("the built-in fallback list is valid, and data/twists.json too when present", function()
			local fb = Config.get("round").twist.fallback
			T.expect(#Twists.normalize(fb)).toBe(#fb)
			local ok, raw = pcall(Config.get, "twists")
			if ok and raw ~= nil then
				local list = if raw[1] ~= nil then raw else (raw.twists or raw.cards or {})
				T.expect(#Twists.normalize(raw)).toBe(#list) -- every card is evaluable
			end
		end)

		T.it("deal prefers the theme's suggested cards, honours excludes, public strips the check", function()
			local cards = Twists.normalize(Config.get("round").twist.fallback)
			for seed = 1, 20 do
				local c = Twists.deal(cards, Rng.seeded(seed), { prefer = { "fb_rug" } }) :: any
				T.expect(c.id).toBe("fb_rug")
			end
			local ex = { fb_rug = true }
			for seed = 1, 20 do
				local c = Twists.deal(cards, Rng.seeded(seed), { exclude = ex }) :: any
				assert(c.id ~= "fb_rug", "excluded")
			end
			T.expect(Twists.deal({}, Rng.seeded(1))).toBe(nil)
			local pub = Twists.public(cards[1]) :: any
			T.expect(pub.check).toBe(nil)
			T.expect(pub.text).toBe(cards[1].text)
		end)
	end)
end
