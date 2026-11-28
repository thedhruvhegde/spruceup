--!strict
-- Property-style tests: random sequences of every room op (place, move,
-- remove, duplicate, set slot, fine transform, group ops, paste, tweak).
-- Invariants after every step:
--   * a rejected op leaves the room exactly as it was
--   * no op ever creates an overlap or an out-of-bounds item
--     (Validate.checkRoom + an independent pairwise SAT check)
--   * counts match the items
-- and at the end: undoing everything returns the initial state exactly,
-- redoing everything returns the final state exactly.
local F = require("../placement/Fixtures")
local Commands = require("../../../src/shared/Room/Commands")
local Group = require("../../../src/shared/Room/Group")
local History = require("../../../src/shared/Room/History")
local State = require("../../../src/shared/Room/State")
local Validate = require("../../../src/shared/Placement/Validate")
local Geometry = require("../../../src/shared/Room/Geometry")
local Grid = require("../../../src/shared/Placement/Grid")

local seed = 0
local function rand(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return (seed // 65536) % n
end
local function pick<V>(list: { V }): V
	return list[rand(#list) + 1]
end

local FLOOR = { "crate", "sofa", "tall", "rug", "lamp", "desk", "bench", "stand" }
local COLORS = { "#FF0000", "#00FF00", "#0000FF", "#123456" }

local function uidsOf(room: any): { number }
	return State.sortedUids(room)
end

-- Independent overlap check (does not reuse Validate's occupancy).
local function pairwiseOk(room: any, geo: any): (boolean, string?)
	local list = {}
	for _, uid in uidsOf(room) do
		local it = room.items[uid]
		local def = F.catalog:get(it.itemId)
		local rug = def.category == "rugs"
		if it.surface == "floor" or it.surface == "ceiling" then
			table.insert(list, { it = it, rug = rug, sh = Validate.shapeOf(it, def, F.limits) })
		end
	end
	for i = 1, #list do
		local a = list[i]
		-- inside its level / the room
		for _, k in (Grid.shapeCells(a.sh)) do
			local set = if a.it.surface == "floor" then Geometry.levelCells(geo, a.it.cell.y) else geo.cells
			if set == nil or not set[k] then
				return false, `uid {a.it.uid} out of bounds`
			end
		end
		for j = i + 1, #list do
			local b = list[j]
			local sameLayer = a.it.surface == b.it.surface
				and a.rug == b.rug
				and (a.it.surface == "ceiling" or a.it.cell.y == b.it.cell.y)
			if sameLayer and Grid.shapesOverlap(a.sh, b.sh) then
				return false, `uids {a.it.uid} and {b.it.uid} overlap`
			end
		end
	end
	return true, nil
end

local function counts(room: any): (number, number)
	local n, l = 0, 0
	for _, it in room.items do
		n += 1
		if F.catalog:get(it.itemId).light then
			l += 1
		end
	end
	return n, l
end

local function randomOp(room: any, d: any, clip: { any }): any?
	local uids = uidsOf(room)
	local geo = Geometry.cached(d.template, room.size, room.tweaks, F.limits)
	local b = geo.bounds
	local function cellOnLevel(): any
		local lvl = pick(geo.levels)
		return { x = b.minX + rand(b.maxX - b.minX), y = lvl.height, z = b.minZ + rand(b.maxZ - b.minZ) }
	end
	local roll = rand(100)
	if roll < 30 or #uids == 0 then
		local r = rand(10)
		if r < 7 then
			return Commands.place(
				{ itemId = pick(FLOOR), surface = "floor", cell = cellOnLevel(), rotation = rand(4) },
				d
			)
		elseif r < 8 then
			return Commands.place({
				itemId = "chandelier",
				surface = "ceiling",
				cell = { x = b.minX + rand(b.maxX - b.minX), y = 0, z = b.minZ + rand(b.maxZ - b.minZ) },
				rotation = 0,
			}, d)
		elseif r < 9 then
			return Commands.place({
				itemId = "frame",
				surface = "wall",
				wallIndex = rand(#geo.walls) + 1,
				cell = { x = rand(40), y = rand(24), z = 0 },
				rotation = 0,
			}, d)
		else
			local parent = if #uids > 0 then pick(uids) else 1
			return Commands.place({
				itemId = pick({ "book", "lamp", "pillow" }),
				surface = "mount",
				cell = { x = 0, y = 0, z = 0 },
				rotation = 0,
				parentUid = parent,
				mountPoint = pick({ "top", "top_right", "seat_left", "seat_right" }),
			}, d)
		end
	end
	local u = pick(uids)
	local it = room.items[u]
	if roll < 40 then
		local c = cellOnLevel()
		return Commands.move({
			uid = u,
			surface = it.surface,
			cell = if it.surface == "floor"
				then c
				else { x = it.cell.x + rand(5) - 2, y = it.cell.y, z = it.cell.z + rand(5) - 2 },
			rotation = if it.surface == "wall" then 0 else rand(4),
			wallIndex = it.wallIndex,
			parentUid = it.parentUid,
			mountPoint = it.mountPoint,
		}, d)
	elseif roll < 47 then
		return Commands.remove(u, d)
	elseif roll < 54 then
		return Commands.duplicate({ uid = u, cell = cellOnLevel(), rotation = rand(4) }, d)
	elseif roll < 60 then
		return Commands.setSlot(
			{ uid = u, slot = pick({ "body", "frame", "cushion" }), color = pick(COLORS) },
			d
		)
	elseif roll < 72 then
		local req: any = { uid = u }
		local k = rand(4)
		if k == 0 or k == 3 then
			req.angle = rand(360)
		end
		if k == 1 or k == 3 then
			req.fine = { dx = rand(7) - 3, dz = rand(7) - 3 }
		end
		if k == 2 or k == 3 then
			req.scale = 0.75 + rand(51) / 100
		end
		return Commands.fineTransform(req, d)
	elseif roll < 92 then
		local sel = {}
		local seen = {}
		for _ = 1, 1 + rand(4) do
			local x = pick(uids)
			if not seen[x] then
				seen[x] = true
				table.insert(sel, x)
			end
		end
		local opName = pick({ "move", "rotate", "duplicate", "remove", "recolor", "copy" })
		if opName == "copy" then
			clip[1] = Group.capture(room, sel, F.catalog, F.limits.gridUnitStuds)
			return nil
		end
		local cmd = Group.selectionOp({
			op = opName,
			uids = sel,
			delta = if rand(3) == 0 then nil else { x = rand(9) - 4, y = 0, z = rand(9) - 4 },
			rotation = rand(4),
			slot = "body",
			color = pick(COLORS),
		}, d)
		return cmd
	elseif roll < 94 then
		if clip[1] == nil then
			return nil
		end
		return (Group.paste(clip[1], { cell = cellOnLevel(), rotation = rand(4) }, d))
	elseif roll < 96 then
		return Commands.replaceItem({ uid = u, itemId = pick(FLOOR) }, d)
	elseif roll < 98 then
		return Commands.copyStyle({ fromUid = u, toUids = { pick(uids), pick(uids) } }, d)
	else
		local tl = d.template.tweakLimits
		return Commands.tweak(
			{ ceilingHeight = tl.ceilingHeight[1] + rand(tl.ceilingHeight[2] - tl.ceilingHeight[1] + 1) },
			d
		)
	end
end

return function(T)
	T.describe("Room property: random op sequences", function()
		for _, case in
			{
				{ "square_small", 101 },
				{ "split_level", 202 },
				{ "loft_mezzanine", 303 },
				{ "spaceship_cabin", 404 },
				{ "rooftop_terrace", 505 },
				{ "library_tower", 606 },
			}
		do
			local templateId, s = case[1] :: string, case[2] :: number
			T.it(`{templateId}: invariants hold, full undo/redo are exact (seed {s})`, function()
				seed = s
				local d = { catalog = F.catalog, template = F.templates[templateId], limits = F.limits }
				local room = F.room(templateId)
				local initial = State.clone(room)
				local h = History.new(1000)
				local clip: { any } = {}
				local applied, rejected = 0, 0
				for step = 1, 160 do
					local cmd = randomOp(room, d, clip)
					if cmd then
						local before = State.clone(room)
						local ok = h:execute(room, cmd)
						if ok then
							applied += 1
						else
							rejected += 1
							assert(
								State.equal(room, before),
								`step {step}: rejected {cmd.name} changed the room`
							)
						end
						local okRoom, why, bad = Validate.checkRoom(room, F.catalog, d.template, F.limits)
						assert(okRoom, `step {step} after {cmd.name}: {why} (uid {bad})`)
						local geo = Geometry.cached(d.template, room.size, room.tweaks, F.limits)
						local okPairs, whyPairs = pairwiseOk(room, geo)
						assert(okPairs, `step {step} after {cmd.name}: {whyPairs}`)
						local n, l = counts(room)
						assert(n == room.itemCount and l == room.lightCount, `step {step}: counts`)
						for _, it in room.items do
							if it.parentUid then
								assert(room.items[it.parentUid] ~= nil, `step {step}: orphan {it.uid}`)
							end
						end
					end
				end
				assert(applied >= 30, `only {applied} ops applied`)
				assert(rejected >= 5, `only {rejected} ops rejected`)
				local final = State.clone(room)
				while h:canUndo() do
					h:undo(room)
				end
				assert(State.equal(room, initial), "undo all != initial")
				while h:canRedo() do
					local ok, why = h:redo(room)
					assert(ok, `redo failed: {why}`)
				end
				assert(State.equal(room, final), "redo all != final")
				while h:canUndo() do
					h:undo(room)
				end
				assert(State.equal(room, initial), "second undo all != initial")
			end)
		end

		T.it("a 30-step bounded history still undoes the last 30 steps exactly", function()
			seed = 77
			local d = { catalog = F.catalog, template = F.templates.square_small, limits = F.limits }
			local room = F.room()
			local h = History.new(30)
			local snaps = {}
			local clip: { any } = {}
			local n = 0
			while n < 60 do
				local cmd = randomOp(room, d, clip)
				if cmd then
					local before = State.clone(room)
					if h:execute(room, cmd) then
						n += 1
						table.insert(snaps, before)
					end
				end
			end
			for i = 60, 31, -1 do
				h:undo(room)
				assert(State.equal(room, snaps[i]), `undo to step {i}`)
			end
			T.expect(h:canUndo()).toBe(false)
		end)
	end)
end
