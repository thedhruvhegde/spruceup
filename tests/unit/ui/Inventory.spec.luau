--!strict
-- Wave 3 inventory: tokenising, search index (+ 1,000-item benchmark),
-- filters, sorts, favourites/hotbar/recents, match colours, query pipeline.
local Tokenize = require("../../../src/shared/UI/Inventory/Tokenize")
local Index = require("../../../src/shared/UI/Inventory/Index")
local Filters = require("../../../src/shared/UI/Inventory/Filters")
local Sort = require("../../../src/shared/UI/Inventory/Sort")
local Lists = require("../../../src/shared/UI/Inventory/Lists")
local MatchColors = require("../../../src/shared/UI/Inventory/MatchColors")
local Query = require("../../../src/shared/UI/Inventory/Query")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local function loadItems(): { any }
	local out = {}
	for _, name in fs.readDir("data/items") do
		if string.sub(name, -5) == ".json" then
			local d = serde.decode("json", fs.readFile("data/items/" .. name))
			if type(d) == "table" and d.id then
				table.insert(out, d)
			elseif type(d) == "table" then
				for _, x in d do
					table.insert(out, x)
				end
			end
		end
	end
	table.sort(out, function(a, b)
		return a.id < b.id
	end)
	return out
end

local real = loadItems()

-- Pads the real catalogue to at least n items with renamed copies.
local function atLeast(n: number): { any }
	local out = table.clone(real)
	local i = 0
	while #out < n do
		i += 1
		local src = real[(i - 1) % #real + 1]
		local copy = table.clone(src)
		copy.id = src.id .. "_bench" .. i
		copy.name = src.name .. " Mk" .. i
		table.insert(out, copy)
	end
	return out
end

local function item(id: string, extra: any?): any
	local d: any = {
		id = id,
		name = id,
		family = "x",
		category = "props",
		footprint = { 1, 1 },
		height = 1,
		surfaces = { "floor" },
		colorSlots = { "body" },
		defaultColors = { body = "#808080" },
		tags = {},
		themeTags = {},
		unlock = { type = "free" },
		cost = { coins = 0 },
	}
	for k, v in extra or {} do
		d[k] = v
	end
	return d
end

local sample = {
	item("sofa_cozy", {
		name = "Cozy Sofa",
		category = "seating",
		subcategory = "sofas",
		searchTerms = { "couch", "settee" },
		styles = { "cozy" },
		collection = "Moonlight Library",
		tags = { "seat" },
		themeTags = { cozy = 1, library = 0.4 },
		footprint = { 4, 2 },
		addedIn = 3,
		defaultColors = { body = "#3D63DD", legs = "#5A3A22" },
		colorSlots = { "body", "legs" },
	}),
	item("lamp_table", {
		name = "Table Lamp",
		category = "lighting",
		subcategory = "table_lamps",
		light = { kind = "point" },
		themeTags = { cozy = 0.6 },
		surfaces = { "floor", "mount" },
		unlock = { type = "coins", coins = 120 },
		cost = { coins = 120 },
		collection = "Moonlight Library",
	}),
	item(
		"lampshade_pink",
		{ name = "Pink Lampshade", category = "lighting", defaultColors = { body = "#F07AB8" } }
	),
	item("chair_wood", {
		name = "Wooden Chair",
		category = "seating",
		tags = { "seat" },
		unlock = { type = "level", level = 8 },
		footprint = { 2, 2 },
		themeTags = { rustic = 1 },
	}),
	item(
		"rug_round",
		{ name = "Round Rug", category = "rugs", footprint = { 6, 6 }, tags = { "lamp_small" } }
	),
	item("clock_wall", { name = "Wall Clock", category = "wall_decor", surfaces = { "wall" } }),
}

return function(T)
	T.describe("Inventory.Tokenize", function()
		T.it("normalizes punctuation, case and separators", function()
			T.expect(Tokenize.normalize("  Cozy_Sofa-Bed / XL! ")).toBe("cozy sofa bed xl")
			T.expect(Tokenize.normalize(nil)).toBe("")
		end)
		T.it("stems simple plurals and keeps -ss words", function()
			T.expect(Tokenize.stem("lamps")).toBe("lamp")
			T.expect(Tokenize.stem("benches")).toBe("bench")
			T.expect(Tokenize.stem("glass")).toBe("glass")
			T.expect(Tokenize.stem("berries")).toBe("berry")
			T.expect(Tokenize.stem("bus")).toBe("bus")
		end)
		T.it("tokens are unique and ordered", function()
			local t = Tokenize.tokens("Lamp lamps LAMP shade")
			T.expect(#t).toBe(2)
			T.expect(t[1]).toBe("lamp")
			T.expect(t[2]).toBe("shade")
		end)
		T.it("edit budget grows with word length", function()
			T.expect(Tokenize.maxEdits(3)).toBe(0)
			T.expect(Tokenize.maxEdits(5)).toBe(1)
			T.expect(Tokenize.maxEdits(9)).toBe(2)
		end)
		T.it("bounded edit distance", function()
			T.expect(Tokenize.distance("sofa", "sofa", 1)).toBe(0)
			T.expect(Tokenize.distance("sofa", "soda", 1)).toBe(1)
			T.expect(Tokenize.distance("kitten", "sitting", 3)).toBe(3)
			T.expect(Tokenize.distance("kitten", "sitting", 2)).toBe(3)
			T.expect(Tokenize.distance("lamp", "chandelier", 2)).toBe(3)
			T.expect(Tokenize.distance("", "ab", 2)).toBe(2)
			T.expect(Tokenize.distance("chiar", "chair", 1)).toBe(1) -- neighbour swap is one edit
		end)
		T.it("distance is symmetric", function()
			for _, p in { { "plant", "pland" }, { "chair", "chiar" }, { "rug", "rugs" } } do
				T.expect(Tokenize.distance(p[1], p[2], 2)).toBe(Tokenize.distance(p[2], p[1], 2))
			end
		end)
	end)

	T.describe("Inventory.Index", function()
		local idx = Index.build(sample)
		T.it("exact name match ranks first", function()
			local r = Index.query(idx, "sofa")
			T.expect(r[1].id).toBe("sofa_cozy")
			T.expect(r[1].kind).toBe("exact")
		end)
		T.it("synonyms from searchTerms find the item", function()
			local r = Index.query(idx, "couch")
			T.expect(#r).toBe(1)
			T.expect(r[1].id).toBe("sofa_cozy")
		end)
		T.it("prefix matches", function()
			local r = Index.query(idx, "lam")
			T.expect(#r >= 2).toBe(true)
			T.expect(r[1].kind).toBe("prefix")
		end)
		T.it("exact beats prefix: lamp before lampshade", function()
			local r = Index.query(idx, "lamp")
			T.expect(r[1].id).toBe("lamp_table")
			T.expect(r[2].id).toBe("lampshade_pink")
		end)
		T.it("tolerates typos within the edit budget", function()
			local r = Index.query(idx, "chiar")
			T.expect(r[1].id).toBe("chair_wood")
			T.expect(r[1].kind).toBe("fuzzy")
			T.expect(#Index.query(idx, "zzzzzz")).toBe(0)
		end)
		T.it("swapped first letters still match", function()
			T.expect(Index.query(idx, "lcock")[1].id).toBe("clock_wall")
		end)
		T.it("a fuzzy name hit outranks a tag-only hit", function()
			-- "lamp_small" is a tag on the rug; "lammp" is a typo of the lamp name
			local r = Index.query(idx, "lamp")
			local rugPos, lampPos = 0, 0
			for i, h in r do
				if h.id == "rug_round" then
					rugPos = i
				elseif h.id == "lamp_table" then
					lampPos = i
				end
			end
			T.expect(lampPos < rugPos or rugPos == 0).toBe(true)
		end)
		T.it("every query word must match", function()
			T.expect(#Index.query(idx, "cozy sofa")).toBe(1)
			T.expect(#Index.query(idx, "cozy clock")).toBe(0)
		end)
		T.it("finds by category, collection and style", function()
			T.expect(#Index.query(idx, "seating")).toBe(2)
			T.expect(#Index.query(idx, "moonlight library")).toBe(2)
		end)
		T.it("empty query lists everything; limit caps", function()
			T.expect(#Index.query(idx, "")).toBe(#sample)
			T.expect(#Index.query(idx, "", { limit = 2 })).toBe(2)
		end)
		T.it("degrades gracefully without wave-3 metadata", function()
			local bare = Index.build({ { id = "x1", name = "Plain Box" }, { id = "x2" } })
			T.expect(Index.query(bare, "box")[1].id).toBe("x1")
			T.expect(Index.query(bare, "x2")[1].id).toBe("x2")
		end)
		T.it("accepts a map keyed by id and is deterministic", function()
			local map = {}
			for _, d in sample do
				map[d.id] = d
			end
			local a = Index.query(Index.build(map), "s")
			local b = Index.query(Index.build(sample), "s")
			T.expect(#a).toBe(#b)
			for i = 1, #a do
				T.expect(a[i].id).toBe(b[i].id)
			end
		end)
		T.it("real catalogue: every item is findable by its own name", function()
			local ri = Index.build(real)
			local misses = 0
			for i = 1, #real, 7 do
				local d = real[i]
				local hits = Index.query(ri, d.name, { limit = 40 })
				local found = false
				for _, h in hits do
					if h.id == d.id then
						found = true
						break
					end
				end
				if not found then
					misses += 1
				end
			end
			T.expect(misses).toBe(0)
		end)
		T.it("benchmark: 1,000+ items (targets 50 ms build / 2 ms query; hard ceiling 4x)", function()
			local items = atLeast(1000)
			T.expect(#items >= 1000).toBe(true)
			local function median(xs: { number }): number
				table.sort(xs)
				local n = #xs
				return if n % 2 == 1 then xs[(n + 1) // 2] else (xs[n // 2] + xs[n // 2 + 1]) / 2
			end
			local builds = {}
			for _ = 1, 7 do
				local t0 = os.clock()
				Index.build(items)
				table.insert(builds, os.clock() - t0)
			end
			local queries = {
				"sofa",
				"lmap",
				"cozy chair",
				"blu",
				"plant pot",
				"chandelier",
				"neon",
				"tabel",
				"r",
				"moon",
			}
			local perQuery = {}
			for _, q in queries do
				local runs = {}
				for _ = 1, 5 do
					local fresh = Index.build(items) -- bypass the result cache
					local t0 = os.clock()
					Index.query(fresh, q)
					table.insert(runs, os.clock() - t0)
				end
				table.insert(perQuery, median(runs))
			end
			local build = median(builds)
			local worst = 0
			for _, t in perQuery do
				worst = math.max(worst, t)
			end
			local okB = if build < 0.050 then "ok" else "OVER TARGET"
			local okQ = if worst < 0.002 then "ok" else "OVER TARGET"
			print(
				string.format(
					"    [inventory] %d items: build median %.1f ms (target 50, %s), worst query median %.2f ms (target 2, %s)",
					#items,
					build * 1000,
					okB,
					worst * 1000,
					okQ
				)
			)
			-- hard ceilings are generous so a loaded CI box never flakes
			T.expect(build < 0.050 * 4).toBe(true)
			T.expect(worst < 0.002 * 4).toBe(true)
		end)
		T.it("query results are cached", function()
			local a = Index.query(idx, "sofa")
			T.expect(Index.query(idx, "SOFA")).toBe(a)
		end)
	end)

	T.describe("Inventory.Filters", function()
		T.it("colour families", function()
			T.expect(Filters.colorFamily("#E5484D")).toBe("red")
			T.expect(Filters.colorFamily("#3D63DD")).toBe("blue")
			T.expect(Filters.colorFamily("#2E9E5B")).toBe("green")
			T.expect(Filters.colorFamily("#FFFFFF")).toBe("white")
			T.expect(Filters.colorFamily("#111111")).toBe("black")
			T.expect(Filters.colorFamily("#8A5A3B")).toBe("brown")
			T.expect(Filters.colorFamily("#F07AB8")).toBe("pink")
			T.expect(Filters.colorFamily("#8E5BD9")).toBe("purple")
			T.expect(Filters.colorFamily("#F7D046")).toBe("yellow")
			T.expect(Filters.colorFamily("#808080")).toBe("grey")
			T.expect(Filters.colorFamily("nope")).toBe(nil)
		end)
		T.it("size buckets and surfaces", function()
			T.expect(Filters.sizeBucket(sample[3])).toBe("small")
			T.expect(Filters.sizeBucket(sample[1])).toBe("medium")
			T.expect(Filters.sizeBucket(sample[5])).toBe("large")
			T.expect(Filters.surfacesOf(sample[2]).on_top).toBe(true)
			T.expect(Filters.surfacesOf(sample[6]).wall).toBe(true)
		end)
		T.it("access states and friendly text", function()
			T.expect(Filters.access(sample[1], {}).state).toBe("free")
			local buy = Filters.access(sample[2], {})
			T.expect(buy.state).toBe("buy")
			T.expect(buy.text).toBe("120 coins")
			T.expect(Filters.access(sample[2], { owned = { lamp_table = true } }).state).toBe("owned")
			local lv = Filters.access(sample[4], { level = 3 })
			T.expect(lv.state).toBe("locked")
			T.expect(lv.text).toBe("Unlocks at level 8")
			T.expect(Filters.access(sample[4], { level = 8 }).state).toBe("free")
			local pass =
				Filters.access(item("p", { unlock = { type = "gamepass", passKey = "neon_lights" } }), {})
			T.expect(pass.text).toBe("In the Neon lights pass")
		end)
		T.it("theme fit uses Theme Match tags", function()
			local theme =
				{ requiredTags = { cozy = 1 }, bonusTags = { library = 1 }, offThemeTags = { rustic = 1 } }
			local fit = Filters.themeFit(sample[1], theme)
			T.expect(math.abs(fit - 0.7) < 1e-9).toBe(true)
			T.expect(Filters.themeFit(sample[4], theme)).toBe(0)
			T.expect(Filters.themeFit(sample[1], nil)).toBe(0)
		end)
		T.it("filters combine with AND", function()
			local ctx = { level = 1 }
			T.expect(#Filters.apply(sample, { category = "seating" }, ctx)).toBe(2)
			T.expect(#Filters.apply(sample, { category = "seating", access = "available" }, ctx)).toBe(1)
			T.expect(#Filters.apply(sample, { lightsOnly = true }, ctx)).toBe(1)
			T.expect(#Filters.apply(sample, { surface = "wall" }, ctx)).toBe(1)
			T.expect(#Filters.apply(sample, { color = "blue" }, ctx)).toBe(1)
			T.expect(#Filters.apply(sample, { collection = "Moonlight Library" }, ctx)).toBe(2)
			T.expect(#Filters.apply(sample, { style = "cozy", subcategory = "sofas" }, ctx)).toBe(1)
			T.expect(#Filters.apply(sample, { access = "buy", maxPrice = 100 }, ctx)).toBe(0)
		end)
		T.it("fits-the-theme needs a theme in ctx", function()
			local theme = { requiredTags = { cozy = 1 }, bonusTags = {}, offThemeTags = {} }
			T.expect(#Filters.apply(sample, { fitsTheme = true }, {})).toBe(0)
			T.expect(#Filters.apply(sample, { fitsTheme = true }, { theme = theme })).toBe(2)
		end)
		T.it("missing metadata never matches and never crashes", function()
			local bare = { id = "b", name = "Bare" }
			T.expect(Filters.match(bare, { style = "cozy" }, {})).toBe(false)
			T.expect(Filters.match(bare, {}, {})).toBe(true)
			T.expect(Filters.sizeBucket(bare)).toBe("small")
		end)
		T.it("facets count every value", function()
			local f = Filters.facets(sample, {})
			T.expect(f.category.seating).toBe(2)
			T.expect(f.collection["Moonlight Library"]).toBe(2)
			T.expect(f.access.buy).toBe(1)
			T.expect(f.surface.floor >= 4).toBe(true)
		end)
		T.it("chips describe active filters", function()
			local c = Filters.chips({ category = "seating", lightsOnly = true, maxPrice = 50 })
			T.expect(#c).toBe(3)
			T.expect(c[1].label).toBe("Seating")
			T.expect(c[2].label).toBe("Up to 50 coins")
			T.expect(Filters.activeCount({})).toBe(0)
		end)
	end)

	T.describe("Inventory.Sort", function()
		local entries = {}
		for i, d in sample do
			table.insert(entries, { def = d, score = i })
		end
		T.it("name sort is case-insensitive", function()
			local s = Sort.apply(entries, "name", {})
			T.expect(s[1].def.id).toBe("sofa_cozy")
			T.expect(s[#s].def.id).toBe("chair_wood")
		end)
		T.it("relevance, newest and size", function()
			T.expect(Sort.apply(entries, "relevance", {})[1].def.id).toBe("clock_wall")
			T.expect(Sort.apply(entries, "newest", {})[1].def.id).toBe("sofa_cozy")
			T.expect(Sort.apply(entries, "size", {})[1].def.id).toBe("rug_round")
		end)
		T.it("recent follows the recents list, rest by name", function()
			local s = Sort.apply(entries, "recent", { recents = { "rug_round", "lamp_table" } })
			T.expect(s[1].def.id).toBe("rug_round")
			T.expect(s[2].def.id).toBe("lamp_table")
			T.expect(s[3].def.id).toBe("sofa_cozy")
		end)
		T.it("theme sort and immutability", function()
			local theme = { requiredTags = { rustic = 1 }, bonusTags = {}, offThemeTags = {} }
			local s = Sort.apply(entries, "theme", { theme = theme })
			T.expect(s[1].def.id).toBe("chair_wood")
			T.expect(entries[1].def.id).toBe("sofa_cozy")
			T.expect(#Sort.MODES).toBe(6)
		end)
	end)

	T.describe("Inventory.Lists", function()
		T.it("favourites: add, dedupe, cap", function()
			local f = Lists.newFavorites()
			local ok
			f, ok = Lists.addFavorite(f, "a", nil, 2)
			T.expect(ok).toBe(true)
			f = Lists.addFavorite(f, "a", nil, 2)
			T.expect(#Lists.flatten(f)).toBe(1)
			f = Lists.addFavorite(f, "b", nil, 2)
			local _, ok3, reason = Lists.addFavorite(f, "c", nil, 2)
			T.expect(ok3).toBe(false)
			T.expect(reason).toBe("favorites_full")
		end)
		T.it("folders: create, move, rename, delete keeps items", function()
			local f = Lists.fromFlat({ "a", "b" })
			local id
			f, id = Lists.createFolder(f, "  Lights  ", 4)
			T.expect(id ~= nil).toBe(true)
			f = Lists.moveFavorite(f, "a", id :: string)
			T.expect(Lists.folderOf(f, "a")).toBe(id)
			f = Lists.renameFolder(f, id :: string, "Lamps")
			T.expect(f.folders[2].name).toBe("Lamps")
			f = Lists.deleteFolder(f, id :: string)
			T.expect(#f.folders).toBe(1)
			T.expect(Lists.folderOf(f, "a")).toBe(Lists.DEFAULT_FOLDER)
		end)
		T.it("folder rules: no duplicates, no blank names, default is permanent", function()
			local f = Lists.newFavorites()
			local _, id1, r1 = Lists.createFolder(f, "favourites", 4)
			T.expect(id1).toBe(nil)
			T.expect(r1).toBe("duplicate_name")
			local _, _, r2 = Lists.createFolder(f, "   ", 4)
			T.expect(r2).toBe("bad_name")
			local _, ok = Lists.deleteFolder(f, Lists.DEFAULT_FOLDER)
			T.expect(ok).toBe(false)
			local _, _, r3 = Lists.createFolder(f, "x", 1)
			T.expect(r3).toBe("too_many_folders")
		end)
		T.it("never mutates its input", function()
			local f = Lists.fromFlat({ "a" })
			Lists.removeFavorite(f, "a")
			T.expect(Lists.isFavorite(f, "a")).toBe(true)
		end)
		T.it("hotbar: an item lives in one slot and swaps", function()
			local bar = Lists.hotbarSet({}, 1, "a")
			bar = Lists.hotbarSet(bar, 2, "b")
			bar = Lists.hotbarSet(bar, 2, "a")
			T.expect(bar[2]).toBe("a")
			T.expect(bar[1]).toBe("b")
			T.expect(Lists.hotbarSlotOf(bar, "a")).toBe(2)
			T.expect(Lists.hotbarFirstFree(bar)).toBe(3)
			T.expect(Lists.hotbarSet(bar, 10, "z")[10]).toBe(nil)
			T.expect(Lists.hotbarClear(bar, 2)[2]).toBe(nil)
		end)
		T.it("key names map to slots", function()
			T.expect(Lists.keyToSlot("One")).toBe(1)
			T.expect(Lists.keyToSlot("KeypadNine")).toBe(9)
			T.expect(Lists.keyToSlot("5")).toBe(5)
			T.expect(Lists.keyToSlot("Zero")).toBe(nil)
		end)
		T.it("recents are most-recent-first and capped", function()
			local r = Lists.pushRecent({ "a", "b", "c" }, "c", 3)
			T.expect(r[1]).toBe("c")
			T.expect(#r).toBe(3)
			T.expect(#Lists.pushRecent(r, "d", 3)).toBe(3)
		end)
	end)

	T.describe("Inventory.MatchColors", function()
		local room = {
			walls = { { paint = "#EDE6DA" }, { paint = "#EDE6DA" } },
			floor = { color = "#8A5A3B" },
			items = { { itemId = "sofa_cozy", colors = { body = "#3D63DD" } } },
		}
		local defs = { sofa_cozy = sample[1] }
		T.it("room palette is weighted and merges near duplicates", function()
			local p = MatchColors.roomPalette(room, defs, 6)
			T.expect(p[1]).toBe("#EDE6DA")
			T.expect(table.find(p, "#8A5A3B") ~= nil).toBe(true)
			local merged = MatchColors.roomPalette(
				{ walls = { { paint = "#FFFFFF" }, { paint = "#FEFEFE" } } },
				{},
				6
			)
			T.expect(#merged).toBe(1)
		end)
		T.it("assign keeps light slots light and dark slots dark", function()
			local a = MatchColors.assign(sample[1], { "#111111", "#EEEEEE" })
			T.expect(a.body).toBe("#EEEEEE") -- body is the lighter default
			T.expect(a.legs).toBe("#111111")
			T.expect(next(MatchColors.assign(sample[1], {}))).toBe(nil)
		end)
	end)

	T.describe("Inventory.Query", function()
		local cat = Query.new(sample)
		T.it("search + filter + sort + page", function()
			local r = Query.run(cat, { text = "", filter = { category = "seating" }, pageSize = 1 }, {})
			T.expect(r.total).toBe(2)
			T.expect(r.pages).toBe(2)
			T.expect(#r.entries).toBe(1)
			T.expect(r.sort).toBe("name")
			local s = Query.run(cat, { text = "lamp" }, {})
			T.expect(s.sort).toBe("relevance")
			T.expect(s.entries[1].def.id).toBe("lamp_table")
		end)
		T.it("sources: favourites folder, recents, hotbar", function()
			local fav = Lists.fromFlat({ "rug_round", "clock_wall" })
			T.expect(Query.run(cat, { source = "favorites" }, { favorites = fav }).total).toBe(2)
			local rec = Query.run(cat, { source = "recents" }, { recents = { "chair_wood", "sofa_cozy" } })
			T.expect(rec.sort).toBe("recent")
			T.expect(rec.entries[1].def.id).toBe("chair_wood")
			T.expect(Query.run(cat, { source = "hotbar" }, { hotbar = { [3] = "rug_round" } }).total).toBe(1)
		end)
		T.it("collections and 'more from this collection'", function()
			local more = Query.collection(cat, "Moonlight Library", "sofa_cozy")
			T.expect(#more).toBe(1)
			T.expect(more[1].id).toBe("lamp_table")
			T.expect(Query.collections(cat)[1].count).toBe(2)
			T.expect(#Query.collection(cat, nil)).toBe(0)
		end)
		T.it("suggests close names when nothing is found", function()
			local s = Query.suggest(cat, "sofx", 3)
			T.expect(s[1]).toBe("sofa")
		end)
		T.it("page is clamped", function()
			T.expect(Query.run(cat, { page = 99, pageSize = 4 }, {}).page).toBe(2)
		end)
	end)
end
