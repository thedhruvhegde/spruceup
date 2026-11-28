--!nocheck
--[[
	ui_data — computes everything the screen mockups show with the game's real
	pure modules, so the numbers, strings and layout boxes are the game's own.

	  ~/.cargo/bin/lune run tools/snapshots/mockups/ui_data.luau
	  (needs tools/snapshots/out/*.json from build_rooms.luau)

	A SIMULATED round: the cozy cabin built by build_rooms.luau is "you"; seven
	other cozy-cabin rooms are seeded with Round/RemixSeed (the remix starting
	rooms) at different sizes; 8 builders cast simulated star votes (seeded
	noise around each room's quality), which then go through the REAL
	Scoring/PeerScore, Scoring/Final and Scoring/FairJudge. The votes are
	invented; everything downstream of them is the game's code.

	Writes tools/snapshots/mockups/ui_data.json and ui_data.js (window.UI_DATA).
]]
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local SRC = "../../../src/shared/"
local Config = require(SRC .. "Config")
local Catalog = require(SRC .. "Catalog")
local State = require(SRC .. "Room/State")
local Geometry = require(SRC .. "Room/Geometry")
local RemixSeed = require(SRC .. "Round/RemixSeed")
local Rng = require(SRC .. "Round/Rng")
local ThemeMatch = require(SRC .. "Scoring/ThemeMatch")
local Craft = require(SRC .. "Scoring/Craft")
local PeerScore = require(SRC .. "Scoring/PeerScore")
local Final = require(SRC .. "Scoring/Final")
local FairJudge = require(SRC .. "Scoring/FairJudge")
local Lighting = require(SRC .. "Decor/Lighting")
local Layout = require(SRC .. "UI/Layout")
local Toolbar = require(SRC .. "UI/Toolbar")
local TextScale = require(SRC .. "UI/TextScale")
local ThemeExplain = require(SRC .. "UI/ThemeExplain")
local Podium = require(SRC .. "UI/Podium")
local Format = require(SRC .. "UI/Format")
local Standings = require(SRC .. "UI/Standings")
local Stars = require(SRC .. "UI/Stars")
local Variants = require(SRC .. "UI/Variants")
local Timer = require(SRC .. "UI/Timer")
local PaletteModel = require(SRC .. "UI/PaletteModel")
local StampSearch = require(SRC .. "UI/StampSearch")

local ui = Config.get("ui")
local limits = Config.get("limits")
local decor = Config.get("decor")
local scoring = Config.get("scoring")
local catalog = Catalog.new(Config.items())
local themes = Config.themes()
local templates = Config.templates()
Lighting.configure(decor, limits)

local OUTDIR = "tools/snapshots/out/"
local glyphs = { good = ui.glyphs.good, bad = ui.glyphs.bad }

local function readRoom(id)
	return serde.decode("json", fs.readFile(OUTDIR .. id .. ".json"))
end

-- JSON turned the uid-keyed items map into an array; key it by uid again
local function roomFromJson(r)
	local room = r.room
	local items = {}
	for _, it in room.items do
		items[it.uid] = it
	end
	room.items = items
	return room
end

-- ------------------------------------------------------------ layout boxes

local function screens(w, h)
	local bp = Layout.breakpoint(ui.layout, ui.tapTarget, w, h)
	local top = ui.layout.hudTopHeight + 60
	local scr = { w = w, h = h, dock = bp.paletteDock, paletteSize = bp.paletteSize, top = top }
	local cam = Toolbar.cameraBar(ui.toolbar, scr, #ui.cameraModes, false)
	local camCollapsed = Toolbar.cameraBar(ui.toolbar, scr, #ui.cameraModes, true)
	local tb = ui.toolbar
	local gutter = tb.button + tb.margin
	local selH = ui.tapTarget + 28 + 16
	local sel = Toolbar.aboveDock(tb, scr, selH, gutter, if bp.paletteDock == "bottom" then gutter else 0)
	local sizes = {}
	for role in ui.text.sizes do
		sizes[role] = TextScale.size(ui.text, role, 1, w, h)
	end
	return {
		w = w,
		h = h,
		breakpoint = bp,
		cameraBar = cam,
		cameraBarCollapsed = camCollapsed,
		selectionBar = sel,
		textSizes = sizes,
	}
end

-- ------------------------------------------------------------ simulated round

local themeId = "cozy_cabin"
local theme = themes[themeId]
local template = templates["square_small"]
local cabinJson = readRoom("cozy_cabin")
local you = roomFromJson(cabinJson)
you.ownerUserId = 1

local NAMES = { "You", "MapleMoss", "PixelPine", "Sunny_Bun", "CocoaCraft", "Lumi", "TinyTimber", "Fernweh" }
local ROOM_NAMES = {
	"Fireside Snug",
	"Maple Hideaway",
	"Pine & Plaid",
	"Honey Hut",
	"Cocoa Corner",
	"Lantern Loft",
	"Tiny Timber Den",
	"Fern Cabin",
}
local rooms = { [1] = you }
for i = 2, 8 do
	local rng = Rng.seeded(100 + i * 7)
	local r = RemixSeed.generate({
		theme = theme,
		catalog = catalog,
		template = template,
		templateId = "square_small",
		size = "M",
		limits = limits,
		rng = rng,
		count = 4 + i * 3,
		tries = 60,
	})
	r.ownerUserId = i
	rooms[i] = r
end
local quality = {}
local tmBy, craftBy = {}, {}
for uid, r in rooms do
	local mood = Lighting.estimateMood(r, catalog)
	tmBy[uid] = ThemeMatch.compute(r, theme, catalog, scoring, mood)
	craftBy[uid] = Craft.compute(r, catalog, template, scoring)
	quality[uid] = (tmBy[uid].total + craftBy[uid].total) / 2
end

-- simulated votes: every builder rates every other room once, after 4-14 s
local votes = {}
local vr = Rng.seeded(4242)
for voter = 1, 8 do
	for owner = 1, 8 do
		if voter ~= owner then
			local base = 1 + quality[owner] / 25 -- 1..5
			local noise = (vr(0, 100) - 50) / 50 * (if voter == 1 then 0.6 else 1.0)
			local stars = math.clamp(math.floor(base + noise + 0.5), 1, 5)
			table.insert(votes, {
				roundId = "sim",
				voterUserId = voter,
				ownerUserId = owner,
				stars = stars,
				weight = 1,
				dwellSeconds = 4 + vr(0, 10),
				receivedAt = voter * 100 + owner,
			})
		end
	end
end
local owners = { 1, 2, 3, 4, 5, 6, 7, 8 }
local peer, _trust, _flags, extra = PeerScore.compute(votes, owners, {}, scoring, { roundId = "sim" })
local entries = {}
for _, uid in owners do
	local ps = peer[uid] or { score = 50, count = 0 }
	table.insert(entries, {
		ownerUserId = uid,
		roomName = ROOM_NAMES[uid],
		rank = 0,
		finalScore = 0,
		peerScore = ps.score,
		voteCount = ps.count,
		themeMatch = tmBy[uid],
		craft = craftBy[uid],
		submittedAt = uid,
	})
end
local ranked = Final.rank(entries, scoring)
local arranged = {}
for _, p in Podium.arrange(ranked, ui.results.podiumOrder) do
	table.insert(
		arranged,
		{ place = p.place, ownerUserId = p.entry.ownerUserId, roomName = p.entry.roomName }
	)
end
local summaries = {}
for i, e in Podium.ranked(ranked) do
	if i <= 3 then
		table.insert(summaries, `{Format.ordinal(i)}: {ThemeExplain.summary(e.themeMatch, glyphs)}`)
	end
end
local mine = Podium.find(ranked, 1)
local stats = extra.voterStats[1]
local mult = FairJudge.compute(stats, scoring)
local results = {
	heading = "And the winners are…",
	podium = arranged,
	summaries = summaries,
	placed = `You placed {Format.ordinal(mine.rank)} of {#ranked}`,
	themeSummary = ThemeExplain.summary(mine.themeMatch, glyphs),
	notes = table.concat(mine.themeMatch.notes, " · "),
	craft = ThemeExplain.craftChecklist(mine.craft),
	fairJudge = `Fair Judge  {Format.multiplier(mult)}`,
	fairJudgeFill = Podium.multiplierFill(mult, scoring.fairJudge.maxMultiplier),
	judgeTip = "Tip: " .. Podium.judgeTip(ui.judgeTips, mult),
	judgeExplain = FairJudge.explain(stats, scoring),
	rewards = "+" .. tostring(25 + mine.rank) .. " coins   +40 XP", -- Economy not simulated
	entries = (function()
		local out = {}
		for _, e in ranked do
			table.insert(out, {
				rank = e.rank,
				name = NAMES[e.ownerUserId],
				roomName = e.roomName,
				final = e.finalScore,
				peer = e.peerScore,
				themeMatch = e.themeMatch.total,
				craft = e.craft.total,
				items = (function()
					local n = 0
					for _ in rooms[e.ownerUserId].items do
						n += 1
					end
					return n
				end)(),
			})
		end
		return out
	end)(),
}

-- HUD "How is my room doing?" preview for the cabin
local b = cabinJson.scores.themeMatch
local previewRows = {}
for _, r in ThemeExplain.rows(b) do
	table.insert(previewRows, {
		label = r.label,
		glyph = r.glyph,
		pips = string.rep("●", r.pips) .. string.rep("○", 4 - r.pips),
		level = ThemeExplain.LEVEL_WORDS[r.level],
	})
end
local tagParts = {}
for _, t in ThemeExplain.tagRows(b.tagHits, glyphs) do
	table.insert(tagParts, t.text)
end
local preview =
	{ rows = previewRows, tags = table.concat(tagParts, "   "), tip = "Tip: " .. ThemeExplain.nextTip(b) }

-- tournament standings after round 2 of 3 (round points = 10 - rank, simulated round 1)
local r1 = { 6, 9, 4, 7, 8, 3, 5, 2 }
local function standingsAfter(roundPts)
	local rows = {}
	for uid = 1, 8 do
		local pts = roundPts[uid]
		table.insert(rows, { userId = uid, name = NAMES[uid], rounds = pts })
	end
	return Standings.ranked(Standings.normalize({ rows = rows }))
end
local after1, after2pts = {}, {}
for uid = 1, 8 do
	after1[uid] = { r1[uid] }
end
for _, e in ranked do
	after2pts[e.ownerUserId] = { r1[e.ownerUserId], 10 - e.rank }
end
local prev = standingsAfter(after1)
local now = standingsAfter(after2pts)
local moves = Standings.movement(prev, now)
local standingRows = {}
for _, r in now do
	table.insert(standingRows, {
		rank = if r.tied then `={r.rank}` else Format.ordinal(r.rank),
		name = if r.userId == 1 then "You" else r.name,
		me = r.userId == 1,
		pts = `{Standings.arrow(moves[r.userId])}   {r.total} pts`,
		delta = moves[r.userId] or 0,
	})
end
local standings = {
	title = `🏁 Standings · {Variants.seriesLabel(2, 3)}`,
	rows = standingRows,
	action = "Next round",
}

-- briefing + twist + vote
local twists = Config.get("twists").twists
local twist
for _, t in twists do
	if t.id == "candle_glow" then
		twist = t
	end
end
local variantTwist = Variants.info(ui.variants, "twist")
local briefTheme = themes.wizard_study
local vote = {}
for _, id in { "cozy_cabin", "wizard_study", "starship_cabin" } do
	table.insert(vote, { title = themes[id].title, blurb = themes[id].blurb })
end
local variantChoices = {}
for _, v in { "classic", "twist", "speed", "remix" } do
	local info = Variants.info(ui.variants, v)
	table.insert(variantChoices, { icon = info.icon, label = info.label })
end
local roundCfg = Config.get("round")

-- palette cards for the cabin theme (PaletteModel decides the order)
local items = {}
for id, def in Config.items() do
	items[id] = def
end
local seatingList = PaletteModel.list(items, { tab = "seating", text = "", favorites = {}, recents = {} })
local cards = {}
for i, def in seatingList do
	if i > 12 then
		break
	end
	table.insert(cards, { id = def.id, name = def.name, locked = def.unlock.type ~= "free" })
end

-- timer: 1:12 left of a 240 s build
local tl = 72
local data = {
	generatedBy = "tools/snapshots/mockups/ui_data.luau",
	ui = ui,
	landscape = screens(844, 390),
	portrait = screens(390, 844),
	hud = {
		timer = Format.clock(tl),
		urgency = Timer.urgency(ui.timer, tl),
		litFraction = tl / 240,
		litDots = Timer.litDots(tl / 240, ui.timer.ringDots),
		items = Format.count(cabinJson.itemCount, limits.itemCap),
		lights = Format.count(cabinJson.lightCount, limits.lightCap),
		itemsLevel = Format.capLevel(cabinJson.itemCount, limits.itemCap),
		lightsLevel = Format.capLevel(cabinJson.lightCount, limits.lightCap),
		phase = "Build!",
		prompt = theme.title,
		preview = preview,
	},
	paletteCards = cards,
	results = results,
	standings = standings,
	twist = {
		kicker = "TWIST!",
		text = twist.text,
		note = "Follow it for a Theme Match bonus!",
		button = "Let's go!",
		strip = `🃏 {Format.truncate(twist.text, 34)}`,
	},
	briefing = {
		kicker = "Your prompt",
		variant = `{variantTwist.icon} {variantTwist.label}`,
		variantTone = variantTwist.tone,
		title = briefTheme.title,
		blurb = briefTheme.blurb,
		rules = (function()
			local lines = {}
			for _, l in Variants.rules(variantTwist, 240) do
				table.insert(lines, `{ui.glyphs.good}  {l}`)
			end
			return lines
		end)(),
	},
	vote = {
		heading = "Pick the next theme",
		choices = vote,
		variantHeading = "…and how to play",
		variants = variantChoices,
	},
	tour = {
		name = "Fireside Snug",
		meta = `{theme.title}  ·  Room 3 of 8`,
		mood = "✨ " .. Format.prettyId("cozy"),
		starCaption = `{Stars.label(4)} {ui.glyphs.good}`,
		stars = 4,
	},
	scores = (function()
		local out = {}
		for _, id in
			{
				"cozy_cabin",
				"wizard_study",
				"starship_cabin",
				"sweetheart_bakery",
				"greenhouse_conservatory",
				"rooftop_terrace",
				"halloween_attic",
				"beach_hut",
			}
		do
			local r = readRoom(id)
			out[id] = {
				theme = r.themeTitle,
				template = r.templateName,
				items = r.itemCount,
				lights = r.lightCount,
				themeMatch = r.scores.themeMatch.total,
				craft = r.scores.craft.total,
				summary = ThemeExplain.summary(r.scores.themeMatch, glyphs),
				notes = table.concat(r.scores.themeMatch.notes, " · "),
			}
		end
		return out
	end)(),
	stampsCount = (function()
		local n = 0
		for _ in Config.stamps() do
			n += 1
		end
		return n
	end)(),
	buildSeconds = roundCfg and roundCfg.buildSeconds,
	canvasPalette = (function()
		local Canvas = require(SRC .. "Decor/Canvas")
		return (Canvas.paletteSet(decor.canvas, "forest_walk"))
	end)(),
}
local json = serde.encode("json", data, true)
fs.writeFile("tools/snapshots/mockups/ui_data.json", json)
fs.writeFile("tools/snapshots/mockups/ui_data.js", "window.UI_DATA = " .. json .. ";\n")
print(
	"ui_data: you placed",
	mine.rank,
	"TM",
	mine.themeMatch.total,
	"craft",
	mine.craft.total,
	"FairJudge",
	mult
)
print(results.themeSummary)
print(results.notes)
for _, e in results.entries do
	print(
		e.rank,
		e.name,
		e.roomName,
		string.format(
			"final %.1f peer %.1f tm %.1f craft %d items %d",
			e.final,
			e.peer,
			e.themeMatch,
			e.craft,
			e.items
		)
	)
end
