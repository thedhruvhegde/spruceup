--!strict
-- Content (wave 2): catalog size and balance, themes, twist cards.
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")
local TwistEval = require("./TwistEval")

local CATEGORIES = {
	"seating",
	"beds",
	"tables",
	"storage",
	"lighting",
	"rugs",
	"wall_decor",
	"plants",
	"textiles",
	"kitchen_bath",
	"props",
	"structure",
}
local FAMILIES =
	{ "fantasy", "scifi", "cozy", "luxury", "spooky", "kids", "nature", "retro", "seasonal", "weird" }
local CHECK_TYPES = { tag = true, color_hue = true, category = true, count = true }

local function isId(s: any): boolean
	return type(s) == "string" and string.match(s, "^[a-z][a-z0-9_]*$") ~= nil
end

local function isPosInt(n: any): boolean
	return type(n) == "number" and n >= 1 and n == math.floor(n)
end

local function isFree(d: any): boolean
	return d.unlock.type == "free"
end

return function(T)
	local describe, it, expect = T.describe, T.it, T.expect
	local items = Config.items()
	local themes = Config.themes()
	local twistsFile = Config.get("twists")
	local catalog = Catalog.new(items)

	local twistById: { [string]: any } = {}
	for _, tw in twistsFile.twists do
		twistById[tw.id] = tw
	end

	-- vocabulary: every theme tag and functional tag used by some item
	local vocab: { [string]: boolean } = {}
	local families: { [string]: boolean } = {}
	for _, d in items do
		families[d.family] = true
		for t in d.themeTags do
			vocab[t] = true
		end
		for _, t in d.tags do
			vocab[t] = true
		end
	end

	describe("Content: catalog", function()
		it("has at least 460 items, 65%+ free or earnable", function()
			local n, earnable = 0, 0
			for _, d in items do
				n += 1
				if d.unlock.type == "free" or d.unlock.type == "coins" or d.unlock.type == "level" then
					earnable += 1
				end
			end
			assert(n >= 460, `only {n} items`)
			assert(earnable / n >= 0.65, `only {earnable}/{n} free or earnable`)
		end)

		it("fills every category (>= 25 items, >= 12 free)", function()
			for _, cat in CATEGORIES do
				local n, free = 0, 0
				for _, d in catalog:byCategory(cat) do
					n += 1
					if isFree(d) then
						free += 1
					end
				end
				assert(n >= 25, `{cat}: only {n} items`)
				assert(free >= 12, `{cat}: only {free} free items`)
			end
		end)

		it("premium items are exact cosmetic copies of an earnable base", function()
			for id, d in items do
				local paid = d.unlock.type == "gamepass" or d.unlock.type == "product_pack"
				if paid then
					assert(d.variantOf ~= nil, id .. " is premium but not a variant")
					local base = items[d.variantOf]
					assert(base ~= nil, id .. " variantOf missing")
					assert(
						d.category == base.category and d.height == base.height,
						id .. " differs from base"
					)
					for t, w in base.themeTags do
						assert(d.themeTags[t] == w, `{id}: themeTag {t} differs from base`)
					end
					for t in d.themeTags do
						assert(base.themeTags[t] ~= nil, `{id}: extra themeTag {t}`)
					end
					assert(
						#d.tags == #base.tags and #d.mountPoints == #base.mountPoints,
						id .. " differs from base"
					)
					assert(d.asset.fallback == base.asset.fallback, id .. " fallback differs")
				end
			end
		end)

		it("has good light coverage and mount points", function()
			local lights, mounts, freeLights = 0, 0, 0
			for _, d in items do
				if d.light then
					lights += 1
					if isFree(d) then
						freeLights += 1
					end
				end
				if #d.mountPoints > 0 then
					mounts += 1
				end
			end
			assert(lights >= 60 and freeLights >= 30, `lights {lights} (free {freeLights})`)
			assert(mounts >= 120, `only {mounts} items with mount points`)
		end)
	end)

	describe("Content: browse metadata (wave 3)", function()
		it("every item has subcategory, 1-3 styles, search terms and addedIn", function()
			for id, d in items do
				assert(isId(d.subcategory), id .. ": subcategory")
				assert(type(d.styles) == "table" and #d.styles >= 1 and #d.styles <= 3, id .. ": styles")
				assert(type(d.searchTerms) == "table" and #d.searchTerms <= 6, id .. ": searchTerms")
				assert(d.addedIn == 1 or d.addedIn == 2 or d.addedIn == 3, id .. ": addedIn")
			end
		end)

		it("has about 60 collections of 4-8 items", function()
			local sizes: { [string]: number } = {}
			for _, d in items do
				if d.collection then
					sizes[d.collection] = (sizes[d.collection] or 0) + 1
				end
			end
			local n = 0
			for name, k in sizes do
				n += 1
				assert(k >= 4 and k <= 8, `collection {name} has {k} items`)
			end
			assert(n >= 55, `only {n} collections`)
		end)

		it("has about 1,000 items", function()
			local n = 0
			for _ in items do
				n += 1
			end
			assert(n >= 950, `only {n} items`)
		end)
	end)

	describe("Content: themes", function()
		it("has at least 80 themes, 4+ in every family, all wave-1 ids kept", function()
			local n = 0
			local per: { [string]: number } = {}
			for _, t in themes do
				n += 1
				per[t.family] = (per[t.family] or 0) + 1
			end
			assert(n >= 80, `only {n} themes`)
			for _, f in FAMILIES do
				assert((per[f] or 0) >= 4, `family {f}: {per[f] or 0} themes`)
			end
			for _, id in
				{
					"cozy_cabin",
					"wizard_study",
					"underwater_bakery",
					"villains_break_room",
					"zen_garden_room",
				}
			do
				assert(themes[id] ~= nil, "missing wave-1 theme " .. id)
			end
		end)

		it("every theme lists 1-3 known twist cards", function()
			for id, t in themes do
				local tw = t.twists
				assert(type(tw) == "table" and #tw >= 1 and #tw <= 3, id .. ": needs 1-3 twists")
				for _, tid in tw do
					assert(twistById[tid] ~= nil, `{id}: unknown twist {tid}`)
				end
			end
		end)

		it("seasonal themes use a valid yearly recurring window", function()
			for id, t in themes do
				if t.family == "seasonal" then
					local r = t.availability and t.availability.recurring
					assert(r ~= nil, id .. ": seasonal theme without availability.recurring")
					assert(r.month >= 1 and r.month <= 12, id .. ": bad month")
					local mt = r.monthTo or r.month
					assert(mt >= 1 and mt <= 12, id .. ": bad monthTo")
					assert(
						r.dayFrom >= 1 and r.dayFrom <= 31 and r.dayTo >= 1 and r.dayTo <= 31,
						id .. ": bad day"
					)
					assert(
						t.availability.startsAt == nil and t.availability.endsAt == nil,
						id .. ": mixes one-off dates"
					)
				end
			end
		end)
	end)

	describe("Content: twist cards", function()
		it("has 40+ well-formed cards with unique ids", function()
			local n = 0
			local seen: { [string]: boolean } = {}
			for _, tw in twistsFile.twists do
				n += 1
				assert(isId(tw.id), "bad twist id " .. tostring(tw.id))
				assert(not seen[tw.id], "duplicate twist " .. tw.id)
				seen[tw.id] = true
				assert(
					type(tw.text) == "string" and #tw.text >= 10 and #tw.text <= 80,
					tw.id .. ": text length"
				)
				local c = tw.check
				assert(type(c) == "table" and CHECK_TYPES[c.type], tw.id .. ": bad check type")
				if c.type == "tag" then
					assert(vocab[c.tag], `{tw.id}: unknown tag {c.tag}`)
					assert(isPosInt(c.min), tw.id .. ": min")
				elseif c.type == "category" then
					assert(table.find(CATEGORIES, c.category), `{tw.id}: unknown category {c.category}`)
					assert(isPosInt(c.min), tw.id .. ": min")
				elseif c.type == "count" then
					assert(
						(c.itemId == nil) ~= (c.family == nil),
						tw.id .. ": count needs exactly one of itemId/family"
					)
					assert(c.itemId == nil or items[c.itemId] ~= nil, tw.id .. ": unknown itemId")
					assert(c.family == nil or families[c.family], tw.id .. ": unknown family")
					assert(isPosInt(c.min), tw.id .. ": min")
				else
					assert(
						c.hueFrom >= 0 and c.hueFrom < 360 and c.hueTo >= 0 and c.hueTo <= 360,
						tw.id .. ": hue"
					)
					assert(c.minArea > 0 and c.minArea <= 0.5, tw.id .. ": minArea in (0, 0.5]")
				end
			end
			assert(n >= 40, `only {n} twists`)
		end)

		it("every card can be met with free items", function()
			for _, tw in twistsFile.twists do
				local c = tw.check
				local room = { items = {} }
				local uid = 0
				local function place(id: string, colors: any?)
					uid += 1
					room.items[uid] = { uid = uid, itemId = id, colors = colors or {} }
				end
				if c.type == "color_hue" then
					-- a free sofa recoloured into the middle of the range meets the card
					local mid = if c.hueFrom <= c.hueTo
						then (c.hueFrom + c.hueTo) / 2
						else ((c.hueFrom + c.hueTo + 360) / 2) % 360
					local function hsvHex(h: number): string
						local s, v = 0.7, 0.8
						local k = function(n: number): number
							local kk = (n + h / 60) % 6
							return v - v * s * math.max(0, math.min(kk, 4 - kk, 1))
						end
						return string.format("#%02X%02X%02X", k(5) * 255, k(3) * 255, k(1) * 255)
					end
					local hex = hsvHex(mid)
					place("sofa_round_cozy", { frame = hex, cushion = hex, legs = hex })
				else
					local ids = {}
					for id, d in items do
						if isFree(d) and TwistEval.itemCounts(tw, d) then
							table.insert(ids, id)
						end
					end
					table.sort(ids)
					assert(#ids > 0, tw.id .. ": no free item counts")
					for i = 1, c.min do
						place(ids[(i - 1) % #ids + 1])
					end
				end
				local r = TwistEval.evaluate(tw, room, catalog)
				assert(r.ok, `{tw.id}: free room fails ({r.progress} < {r.target})`)
				-- and an empty room never passes
				expect(TwistEval.evaluate(tw, { items = {} }, catalog).ok).toBe(false)
			end
		end)

		it("evaluator handles hue wrap-around and tag weights", function()
			expect(TwistEval.inHue(350, 345, 15)).toBe(true)
			expect(TwistEval.inHue(10, 345, 15)).toBe(true)
			expect(TwistEval.inHue(100, 345, 15)).toBe(false)
			local h = TwistEval.hexToHsv("#FF0000")
			expect(h).toBe(0)
			local card = { id = "x", text = "x", check = { type = "tag", tag = "plant", min = 2 } }
			local room =
				{ items = { [1] = { itemId = "plant_pot_cozy" }, [2] = { itemId = "plant_pot_modern" } } }
			expect(TwistEval.evaluate(card, room, catalog).ok).toBe(true)
		end)
	end)
end
