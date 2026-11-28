--!strict
local Pairs = require("../../../src/shared/Round/Pairs")
local Party = require("../../../src/shared/Round/Party")
local Series = require("../../../src/shared/Round/Series")
local HostSettings = require("../../../src/shared/Round/HostSettings")
local ThemePicker = require("../../../src/shared/Round/ThemePicker")
local Schedule = require("../../../src/shared/Round/Schedule")
local Roster = require("../../../src/shared/Round/Roster")
local RemixSeed = require("../../../src/shared/Round/RemixSeed")
local Variants = require("../../../src/shared/Round/Variants")
local Rng = require("../../../src/shared/Round/Rng")
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")
local Validate = require("../../../src/shared/Placement/Validate")

local function result(order: { number }, mode: string?): any
	local entries = {}
	for i, id in order do
		entries[i] = { ownerUserId = id, rank = i }
	end
	return { mode = mode or "Competitive", entries = entries }
end

local function themeWith(availability: any): any
	return { id = "t", availability = availability }
end

return function(T: any)
	T.describe("Round wave-2 pieces", function()
		T.it("Pairs: friends pair first, the rest randomly, odd one solo", function()
			local friends = { ["2:5"] = true }
			local function areFriends(a: number, b: number): boolean
				return friends[math.min(a, b) .. ":" .. math.max(a, b)] == true
			end
			for seed = 1, 30 do
				local pairs, solos = Pairs.make({ 1, 2, 3, 4, 5 }, areFriends, Rng.seeded(seed))
				T.expect(#pairs).toBe(2)
				T.expect(#solos).toBe(1)
				local idx = Pairs.index(pairs)
				T.expect(idx[5]).toBe(2) -- 2 joined first, so leads
				T.expect(idx[2]).toBe(2)
			end
			local p0, s0 = Pairs.make({}, nil, Rng.seeded(1))
			T.expect(#p0 + #s0).toBe(0)
		end)

		T.it("Pairs: every builder appears exactly once", function()
			for n = 1, 12 do
				local ids = {}
				for i = 1, n do
					ids[i] = i * 10
				end
				local pairs, solos = Pairs.make(ids, nil, Rng.seeded(n))
				local seen: { [number]: number } = {}
				for _, p in pairs do
					T.expect(#p).toBe(2)
					for _, id in p do
						seen[id] = (seen[id] or 0) + 1
					end
				end
				for _, id in solos do
					seen[id] = (seen[id] or 0) + 1
				end
				for _, id in ids do
					T.expect(seen[id]).toBe(1)
				end
				T.expect(#solos).toBe(n % 2)
			end
		end)

		T.it("Party: groups are connected components; removal splits them", function()
			local p = Party.new()
			Party.link(p, 1, 2)
			Party.link(p, 2, 3)
			Party.link(p, 7, 7) -- ignored
			T.expect(table.concat(Party.group(p, 3), ",")).toBe("1,2,3")
			T.expect(Party.areFriends(p, 1, 3)).toBe(false)
			T.expect(Party.areFriends(p, 2, 1)).toBe(true)
			T.expect(#Party.group(p, 7)).toBe(1)
			Party.remove(p, 2)
			T.expect(table.concat(Party.group(p, 1), ",")).toBe("1")
			T.expect(table.concat(
				Party.group(p, 3, function(id: number): boolean
					return id ~= 3
				end),
				","
			)).toBe("")
		end)

		T.it("Roster.lockIn keeps a party on the same side of the builder cap", function()
			local r = Roster.new()
			for id = 1, 5 do
				Roster.join(r, id)
			end
			-- cap 4; party {4,5} cannot fit after 1,2,3 -> both spectate
			local groups: { [number]: { number } } = { [4] = { 4, 5 }, [5] = { 4, 5 } }
			local b, s = Roster.lockIn(r, 4, function(id: number): { number }
				return groups[id] or { id }
			end)
			T.expect(table.concat(b, ",")).toBe("1,2,3")
			T.expect(table.concat(s, ",")).toBe("4,5")
			-- party {1,5}: 5 is pulled forward with 1
			local r2 = Roster.new()
			for id = 1, 5 do
				Roster.join(r2, id)
			end
			local b2 = Roster.lockIn(r2, 3, function(id: number): { number }
				return if id == 1 or id == 5 then { 1, 5 } else { id }
			end)
			T.expect(table.concat(b2, ",")).toBe("1,5,2")
			T.expect(Roster.promote(r2, 4)).toBe(true)
			T.expect(Roster.role(r2, 4)).toBe("builder")
			T.expect(Roster.promote(r2, 99)).toBe(false)
		end)

		T.it("Series: points by rank, duo members credited, sorted standings", function()
			local s = Series.new("s1", 3)
			local opts = {
				pointsByRank = { 10, 8, 6 },
				participationPoints = 1,
				membersOf = function(owner: number): { number }
					return if owner == 1 then { 1, 9 } else { owner }
				end,
			}
			Series.attempt(s)
			Series.record(s, result({ 1, 2, 3 }), opts)
			T.expect(Series.done(s)).toBe(false)
			Series.record(s, result({ 2, 3, 1 }), opts)
			Series.record(s, result({ 2, 1, 3 }), opts)
			T.expect(Series.done(s)).toBe(true)
			local st = Series.standings(s)
			T.expect(st[1].userId).toBe(2) -- 8+10+10 +3
			T.expect(st[1].points).toBe(31)
			T.expect(st[1].wins).toBe(2)
			T.expect(st[2].points).toBe(st[3].points) -- 1 and 9 share the duo room
			T.expect(st[2].userId).toBe(1)
			local pay = Series.payload(s, true)
			T.expect(#(pay.podium :: any)).toBe(3)
			T.expect(pay.round).toBe(3)
		end)

		T.it("Series: practice rounds count as played but score nothing; attempts cap", function()
			local s = Series.new("s2", 3, 4)
			Series.record(s, result({ 1, 2 }, "Practice"), { pointsByRank = { 5 } })
			T.expect(#Series.standings(s)).toBe(0)
			T.expect(s.played).toBe(1)
			for _ = 1, 4 do
				Series.attempt(s)
			end
			T.expect(Series.done(s)).toBe(true)
		end)

		T.it("HostSettings: validates and merges; auto / 0 / clear remove overrides", function()
			local opts = {
				buildRange = { 60, 600 },
				themes = {
					cozy = { id = "cozy" },
					xmas = { id = "xmas", availability = { endsAt = "2000-01-01" } },
				},
				today = "2026-11-28",
				isAvailable = ThemePicker.isAvailable,
				isVariant = Variants.isVariant,
			}
			local ok, _, s =
				HostSettings.apply(nil, { buildSeconds = 300, variant = "speed", themeId = "cozy" }, opts)
			T.expect(ok).toBe(true)
			T.expect(s.buildSeconds).toBe(300)
			local ok2, why2, s2 = HostSettings.apply(s, { buildSeconds = 30 }, opts)
			T.expect(ok2).toBe(false)
			T.expect(why2).toBe("bad_build_time")
			T.expect(s2.buildSeconds).toBe(300) -- unchanged on failure
			T.expect(select(2, HostSettings.apply(s, { variant = "chaos" }, opts))).toBe("bad_variant")
			T.expect(select(2, HostSettings.apply(s, { themeId = "nope" }, opts))).toBe("unknown_theme")
			T.expect(select(2, HostSettings.apply(s, { themeId = "xmas" }, opts))).toBe("theme_unavailable")
			local _, _, s3 = HostSettings.apply(s, { variant = "auto", buildSeconds = 0 }, opts)
			T.expect(s3.variant).toBe(nil)
			T.expect(s3.buildSeconds).toBe(nil)
			T.expect(s3.themeId).toBe("cozy")
			local _, _, s4 = HostSettings.apply(s, { clear = true }, opts)
			T.expect(next(s4)).toBe(nil)
		end)

		T.it("recurring availability: a yearly UTC window, inclusive", function()
			local halloween = themeWith({ recurring = { month = 10, dayFrom = 15, dayTo = 31 } })
			T.expect(ThemePicker.isAvailable(halloween, "2026-10-15")).toBe(true)
			T.expect(ThemePicker.isAvailable(halloween, "2031-10-31")).toBe(true)
			T.expect(ThemePicker.isAvailable(halloween, "2026-10-14")).toBe(false)
			T.expect(ThemePicker.isAvailable(halloween, "2026-11-01")).toBe(false)
			local spring = themeWith({ recurring = { month = 3, dayFrom = 20, monthTo = 4, dayTo = 10 } })
			T.expect(ThemePicker.isAvailable(spring, "2026-04-05")).toBe(true)
			T.expect(ThemePicker.isAvailable(spring, "2026-03-19")).toBe(false)
		end)

		T.it("recurring availability wraps over New Year and combines with a one-off window", function()
			local winter = themeWith({ recurring = { month = 12, dayFrom = 20, monthTo = 1, dayTo = 6 } })
			T.expect(ThemePicker.isAvailable(winter, "2026-12-25")).toBe(true)
			T.expect(ThemePicker.isAvailable(winter, "2027-01-06")).toBe(true)
			T.expect(ThemePicker.isAvailable(winter, "2027-01-07")).toBe(false)
			T.expect(ThemePicker.isAvailable(winter, "2026-06-01")).toBe(false)
			local bounded =
				themeWith({ startsAt = "2027-01-01", recurring = { month = 12, dayFrom = 1, dayTo = 31 } })
			T.expect(ThemePicker.isAvailable(bounded, "2026-12-10")).toBe(false)
			T.expect(ThemePicker.isAvailable(bounded, "2027-12-10")).toBe(true)
			-- picker honours it
			local themes = {
				w = { id = "w", difficulty = 1, template = "a", availability = winter.availability },
				x = { id = "x", difficulty = 2, template = "b" },
			}
			local june =
				ThemePicker.pick(themes :: any, { today = "2026-06-01", count = 2, rng = Rng.seeded(1) })
			T.expect(#june).toBe(1)
			local dec =
				ThemePicker.pick(themes :: any, { today = "2026-12-24", count = 2, rng = Rng.seeded(1) })
			T.expect(#dec).toBe(2)
		end)

		T.it("Schedule.late squeezes every room before the vote closes; fresh tokens", function()
			local used: { [string]: boolean } = {}
			local main = Schedule.build(
				{ 1, 2 },
				{ 1, 2, 3 },
				0,
				12,
				Rng.seeded(1),
				{ finalWindow = 10, used = used }
			)
			local slots = Schedule.late(99, { 1, 2, 3 }, 30, 46, {
				perRoom = 12,
				minPerRoom = 5,
				rng = Rng.seeded(2),
				used = used,
			})
			T.expect(#slots).toBe(3)
			for _, s in slots do
				assert(s.endsAt <= 46, "fits")
				assert(s.endsAt - s.startsAt >= 5, "min dwell")
				T.expect(s.isOwn).toBe(false)
				for _, v in main do
					for _, m in v do
						assert(m.token ~= s.token, "token reused")
					end
				end
			end
			T.expect(
				#Schedule.late(99, { 1, 2, 3 }, 36, 46, { perRoom = 12, minPerRoom = 5, rng = Rng.seeded(3) })
			)
				.toBe(2)
			T.expect(
				#Schedule.late(99, { 1, 2, 3 }, 44, 46, { perRoom = 12, minPerRoom = 5, rng = Rng.seeded(3) })
			)
				.toBe(0)
		end)

		T.it("Schedule ownerOf flags a duo pair's room as own for both members", function()
			local sch = Schedule.build(
				{ 1, 2, 3 },
				{ 1, 3 },
				0,
				12,
				Rng.seeded(4),
				{ ownerOf = { [1] = 1, [2] = 1 } }
			)
			for _, v in { 1, 2 } do
				for _, s in sch[v] do
					T.expect(s.isOwn).toBe(s.ownerUserId == 1)
				end
			end
			for _, s in sch[3] do
				T.expect(s.isOwn).toBe(s.ownerUserId == 3)
			end
		end)

		T.it("RemixSeed builds a valid, theme-relevant, deterministic room", function()
			local catalog = Catalog.new(Config.items())
			local templates = Config.templates()
			local limits = Config.get("limits")
			local checked = 0
			for id, theme in Config.themes() do
				local tpl = templates[theme.template]
				if tpl and checked < 6 then
					checked += 1
					local args = {
						theme = theme,
						catalog = catalog,
						template = tpl,
						templateId = theme.template,
						size = "M",
						limits = limits,
						rng = Rng.seeded(#id),
						count = 8,
					}
					local room = RemixSeed.generate(args)
					assert(room.itemCount >= 3, id .. " seed too small: " .. room.itemCount)
					local ok, why = Validate.checkRoom(room, catalog, tpl, limits)
					assert(ok, id .. " invalid seed: " .. tostring(why))
					local again = RemixSeed.generate({
						theme = theme,
						catalog = catalog,
						template = tpl,
						templateId = theme.template,
						size = "M",
						limits = limits,
						rng = Rng.seeded(#id),
						count = 8,
					})
					T.expect(again.itemCount).toBe(room.itemCount)
					for _, it in room.items do
						local def = catalog:get(it.itemId) :: any
						T.expect(def.unlock.type).toBe("free")
					end
				end
			end
			assert(checked > 0, "no themes checked")
		end)
	end)
end
