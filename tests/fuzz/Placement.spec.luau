--!strict
--[[
	Fuzz: Placement / Commands / History on the real catalog and templates.
	Properties
	  P1  no op sequence (place, move, remove, duplicate, setSlot, tweak, undo,
	      redo) ever leaves an overlapping or out-of-bounds item:
	      Validate.checkRoom accepts the room after every step
	  P2  itemCount / lightCount always equal a fresh recount and stay <= caps
	  P3  a rejected op leaves the room unchanged
	  P4  undo-all restores the starting room exactly (when ops <= undo depth)
	  P5  the room always round-trips through Room/Codec
]]
local Gen = require("./Gen")
local Config = require("../../src/shared/Config")
local Catalog = require("../../src/shared/Catalog")
local Validate = require("../../src/shared/Placement/Validate")
local Commands = require("../../src/shared/Room/Commands")
local History = require("../../src/shared/Room/History")
local State = require("../../src/shared/Room/State")
local Codec = require("../../src/shared/Room/Codec")
local Geometry = require("../../src/shared/Room/Geometry")

type Rng = Gen.Rng

local catalog = Catalog.new(Config.items())
local limits = Config.get("limits")
local templates = Config.templates()
local templateIds = {}
for id in templates do
	table.insert(templateIds, id)
end
table.sort(templateIds)

local floorItems, wallItems, all = {}, {}, {}
for _, def in catalog:all() do
	table.insert(all, def.id)
	if table.find(def.surfaces, "floor") then
		table.insert(floorItems, def.id)
	end
	if table.find(def.surfaces, "wall") then
		table.insert(wallItems, def.id)
	end
end
table.sort(floorItems)
table.sort(wallItems)
table.sort(all)

local function depsFor(template: any): any
	return {
		catalog = catalog,
		template = template,
		limits = limits,
		now = function()
			return 0
		end,
	}
end

local function randomCell(r: Rng, b: any): any
	return {
		x = r.int(math.floor(b.minX) - 2, math.floor(b.maxX) + 2),
		y = if r.chance(0.9) then 0 else r.int(0, 12),
		z = r.int(math.floor(b.minZ) - 2, math.floor(b.maxZ) + 2),
	}
end

local function randomCmd(r: Rng, room: any, template: any, b: any): any
	local deps = depsFor(template)
	local uids = State.sortedUids(room)
	local roll = r.next()
	if roll < 0.4 or #uids == 0 then
		local wall = r.chance(0.2) and #wallItems > 0
		local req: any = {
			itemId = if wall then r.pick(wallItems) else r.pick(floorItems),
			surface = if wall then "wall" else "floor",
			cell = randomCell(r, b),
			rotation = r.int(0, 3),
		}
		if wall then
			req.wallIndex = r.int(1, #template.floorPolygon)
			req.cell = { x = r.int(0, 30), y = r.int(0, 12), z = 0 }
		end
		if r.chance(0.1) and #uids > 0 then
			req.surface = "mount"
			req.parentUid = r.pick(uids)
			req.mountPoint = "top"
		end
		return Commands.place(req, deps)
	elseif roll < 0.6 then
		return Commands.move(
			{ uid = r.pick(uids), surface = "floor", cell = randomCell(r, b), rotation = r.int(0, 3) },
			deps
		)
	elseif roll < 0.72 then
		return Commands.remove(r.pick(uids), deps)
	elseif roll < 0.84 then
		return Commands.duplicate(
			{ uid = r.pick(uids), cell = randomCell(r, b), rotation = r.int(0, 3) },
			deps
		)
	elseif roll < 0.92 then
		return Commands.setSlot(
			{ uid = r.pick(uids), slot = r.pick({ "body", "frame", "accent", "x" }), color = Gen.hex(r) },
			deps
		)
	else
		local tweaks: any = {}
		if r.chance(0.5) then
			tweaks.ceilingHeight = r.int(8, 60)
		end
		if r.chance(0.5) then
			tweaks.wallLengthDeltas = { [r.int(1, #template.floorPolygon)] = r.int(-40, 40) }
		end
		return Commands.tweak(tweaks, deps)
	end
end

local function checkInvariants(room: any, template: any): (boolean, string?)
	local ok, why, uid = Validate.checkRoom(room, catalog, template, limits)
	if not ok then
		return false, `checkRoom failed: {why} (uid {tostring(uid)})`
	end
	local items, lights = room.itemCount, room.lightCount
	local copy = State.clone(room)
	State.recount(copy, catalog)
	if copy.itemCount ~= items or copy.lightCount ~= lights then
		return false, `counts drifted: {items}/{lights} vs recount {copy.itemCount}/{copy.lightCount}`
	end
	if items > limits.itemCap or lights > limits.lightCap then
		return false, `caps exceeded: {items} items, {lights} lights`
	end
	for u, it in room.items do
		if it.parentUid and room.items[it.parentUid] == nil then
			return false, `orphaned mount {u}`
		end
	end
	return true, nil
end

local stats = { ops = 0, ok = 0 }

return function(T: any)
	T.describe("fuzz: Placement + Commands + History (real catalog)", function()
		T.it("P1-P3, P5: random op sequences never produce an overlap, OOB item or bad counts", function()
			local fail = Gen.forAll("placement", Gen.n(40), function(r, _)
				local tid = r.pick(templateIds)
				local template = templates[tid]
				local size = r.pick({ "S", "M", "L" })
				if template.sizes[size] == nil then
					size = "M"
				end
				local room = State.new(1, tid, size, template)
				local h = History.new(limits.undoDepth)
				for step = 1, 60 do
					local geo = Geometry.cached(template, room.size, room.tweaks, limits)
					if geo == nil then
						return false, `{tid}/{size}: no geometry at step {step}`
					end
					local before = State.clone(room)
					local roll = r.next()
					local ok
					if roll < 0.08 then
						ok = h:undo(room)
					elseif roll < 0.12 then
						ok = h:redo(room)
					else
						ok = h:execute(room, randomCmd(r, room, template, geo.bounds))
						stats.ops += 1
						if ok then
							stats.ok += 1
						end
						if not ok and not State.equal(before, room) then
							return false, `{tid}/{size}: rejected op mutated the room at step {step}`
						end
					end
					local good, why = checkInvariants(room, template)
					if not good then
						return false, `{tid}/{size} step {step}: {why}`
					end
				end
				local okRt, back = Codec.tryDecode(Codec.encode(room))
				if not okRt or not State.equal(back, room) then
					return false, `{tid}/{size}: codec round-trip changed the room`
				end
				return true
			end)
			if fail then
				print("    " .. fail)
			end
			print(`    [fuzz] placement: {stats.ok}/{stats.ops} random ops accepted`)
			T.expect(fail).toBe(nil)
			T.expect(stats.ok > stats.ops / 10).toBe(true)
		end)

		T.it("P4: undo-all restores the start (<= undo depth successful ops)", function()
			local fail = Gen.forAll("history", Gen.n(40), function(r, _)
				local tid = r.pick(templateIds)
				local template = templates[tid]
				local room = State.new(1, tid, "M", template)
				local h = History.new(limits.undoDepth)
				-- seed some furniture first, then snapshot
				for _ = 1, 15 do
					local geo = Geometry.cached(template, room.size, room.tweaks, limits)
					h:execute(room, randomCmd(r, room, template, geo.bounds))
				end
				h:clear()
				local start = State.clone(room)
				local done = 0
				local tries = 0
				while done < limits.undoDepth and tries < 200 do
					tries += 1
					local geo = Geometry.cached(template, room.size, room.tweaks, limits)
					if h:execute(room, randomCmd(r, room, template, geo.bounds)) then
						done += 1
					end
				end
				while h:canUndo() do
					h:undo(room)
				end
				if not State.equal(start, room) then
					return false, `{tid}: undo-all after {done} ops did not restore the start`
				end
				-- and redo-all lands on a valid room again
				while h:canRedo() do
					if not h:redo(room) then
						break
					end
				end
				return checkInvariants(room, template)
			end)
			if fail then
				print("    " .. fail)
			end
			T.expect(fail).toBe(nil)
		end)
	end)
end
