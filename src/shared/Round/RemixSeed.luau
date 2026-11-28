--!strict
--[[
	Round/RemixSeed — the shared starting room of a "remix" round (pure).

	RemixSeed.generate(args) -> RoomState
	  args = {
	    theme: ThemeDef, catalog: { get, all }, template: TemplateDef,
	    templateId: string, size: string, limits: Placement limits,
	    rng: Rng, count: number?, tries: number?,
	  }
	Ranks free items by how well their themeTags match the theme (required
	tags count double, bonus tags once, off-theme tags subtract), takes the top
	candidates spread over distinct categories, and drops each at random floor
	cells until Placement/Validate accepts it (through Room/Commands.place, the
	exact path a player's PlaceItem takes). Items that find no valid spot in
	`tries` attempts are skipped, so the result is always a valid room
	(possibly with fewer than `count` items). ownerUserId is 0: the Room
	service assigns the real owner when it installs a copy for each builder.
]]

local Rng = require("./Rng")
local Types = require("../Types")
local State = require("../Room/State")
local Commands = require("../Room/Commands")
local Geometry = require("../Room/Geometry")

type ItemDef = Types.ItemDef
type RoomState = Types.RoomState

export type CatalogLike = {
	get: (self: any, id: string) -> ItemDef?,
	all: (self: any) -> { ItemDef },
}

export type Args = {
	theme: Types.ThemeDef,
	catalog: CatalogLike,
	template: Types.TemplateDef,
	templateId: string,
	size: string,
	limits: any,
	rng: Rng.Rng,
	count: number?,
	tries: number?,
}

local RemixSeed = {}

function RemixSeed.relevance(def: ItemDef, theme: Types.ThemeDef): number
	local tags: { [string]: number } = def.themeTags or {}
	local score = 0
	local function w(tag: string): number
		local v = tags[tag]
		return if type(v) == "number" then v else 0
	end
	for tag, wt in (theme.requiredTags or {}) :: { [string]: number } do
		score += 2 * wt * w(tag)
	end
	for tag, wt in (theme.bonusTags or {}) :: { [string]: number } do
		score += wt * w(tag)
	end
	for tag, wt in (theme.offThemeTags or {}) :: { [string]: number } do
		score -= math.abs(wt) * w(tag)
	end
	return score
end

local function eligible(def: ItemDef): boolean
	return (def.unlock :: any).type == "free"
		and table.find(def.surfaces :: { string }, "floor") ~= nil
		and def.category ~= "structure"
		and def.variantOf == nil
end

local function rotationsOf(def: ItemDef): { number }
	local out = {}
	for _, deg in def.rotations or { 0 } do
		local q = math.floor(deg / 90 + 0.5) % 4
		if not table.find(out, q) then
			table.insert(out, q)
		end
	end
	if #out == 0 then
		out = { 0 }
	end
	return out
end

function RemixSeed.candidates(args: Args): { ItemDef }
	type Scored = { def: ItemDef, score: number }
	local scored: { Scored } = {}
	for _, def in args.catalog:all() do
		if eligible(def) then
			local s = RemixSeed.relevance(def, args.theme)
			if s >= 0 then -- relevant items rank first; neutral ones fill in
				table.insert(scored, { def = def, score = s })
			end
		end
	end
	table.sort(scored, function(a: Scored, b: Scored): boolean
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.def.id < b.def.id
	end)
	-- round-robin over categories so the seed is varied, best-first within each
	local byCat: { [string]: { ItemDef } } = {}
	local cats: { string } = {}
	for _, e in scored do
		local c = e.def.category
		if byCat[c] == nil then
			byCat[c] = {}
			table.insert(cats, c)
		end
		table.insert(byCat[c], e.def)
	end
	local out: { ItemDef } = {}
	local idx = 1
	local added = true
	while added do
		added = false
		for _, c in cats do
			local d = byCat[c][idx]
			if d ~= nil then
				table.insert(out, d)
				added = true
			end
		end
		idx += 1
	end
	return out
end

function RemixSeed.generate(args: Args): RoomState
	local room = State.new(0, args.templateId, args.size, args.template)
	room.name = "Remix"
	local geo = Geometry.cached(args.template, args.size, room.tweaks, args.limits)
	if geo == nil then
		return room
	end
	local b = (geo :: Geometry.Geometry).bounds
	local want = args.count or 8
	local tries = args.tries or 40
	local pool = RemixSeed.candidates(args)
	-- take from the top third (at least `want`) in a seeded random order
	local top = math.min(#pool, math.max(want * 2, math.ceil(#pool / 3)))
	local shortlist: { ItemDef } = {}
	for i = 1, top do
		shortlist[i] = pool[i]
	end
	-- keep category spread: shuffle within the shortlist but put one per category first
	Rng.shuffle(shortlist, args.rng)
	local seenCat: { [string]: boolean } = {}
	local firsts, rest = {}, {}
	for _, d in shortlist do
		if seenCat[d.category] then
			table.insert(rest, d)
		else
			seenCat[d.category] = true
			table.insert(firsts, d)
		end
	end
	for _, d in rest do
		table.insert(firsts, d)
	end
	local deps: Commands.Deps = { catalog = args.catalog, template = args.template, limits = args.limits }
	local placed = 0
	for _, def in firsts do
		if placed >= want then
			break
		end
		local rots = rotationsOf(def)
		for _ = 1, tries do
			local req: Types.PlaceItemRequest = {
				itemId = def.id,
				surface = "floor",
				cell = {
					x = args.rng(math.floor(b.minX), math.max(math.floor(b.minX), math.floor(b.maxX) - 1)),
					y = 0,
					z = args.rng(math.floor(b.minZ), math.max(math.floor(b.minZ), math.floor(b.maxZ) - 1)),
				},
				rotation = rots[args.rng(1, #rots)],
			}
			local ok = Commands.place(req, deps).apply(room)
			if ok then
				placed += 1
				break
			end
		end
	end
	return room
end

return RemixSeed
