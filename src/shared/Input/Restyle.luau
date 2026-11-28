--!strict
--[[
	Input/Restyle — client PREDICTION for the wave-3 remotes ReplaceItem and CopyStyle (Rooms owns
	the authoritative commands). Build prefers Room/Commands.replaceItem / .copyStyle when they
	exist and falls back to these.

	  Restyle.replace({ uid, itemId }, deps) -> Command
	      swaps the item in place (same uid): keeps surface, cell, rotation, angle/fine/scale;
	      keeps colours / materials / patterns for slots the new item also has; mounted children
	      stay if their mount point still exists and they still fit, otherwise they are removed
	      (with their own children). Lights reset to the new item's defaults.
	  Restyle.copyStyle({ fromUid, toUids }, deps) -> Command
	      copies colours, materials (where allowed) and patterns slot by slot.
	  Restyle.styleFor(src, srcDef?, dstDef) -> (colors, materials, patterns, changed)

	deps = Room/Commands deps. Both commands are atomic and one undo step.
]]

local Types = require("../Types")
local History = require("../Room/History")
local State = require("../Room/State")
local Commands = require("../Room/Commands")
local Validate = require("../Placement/Validate")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem
type ItemDef = Types.ItemDef
type Command = History.Command<RoomState>

local Restyle = {}

local function hasValue(list: { any }?, v: any): boolean
	return list ~= nil and table.find(list :: { any }, v) ~= nil
end

local function spotReq(it: PlacedItem): any
	return {
		uid = it.uid,
		surface = it.surface,
		cell = { x = it.cell.x, y = it.cell.y, z = it.cell.z },
		rotation = it.rotation,
		wallIndex = it.wallIndex,
		parentUid = it.parentUid,
		mountPoint = it.mountPoint,
	}
end

function Restyle.styleFor(src: PlacedItem, dstDef: ItemDef, base: PlacedItem?): (any, any, any, boolean)
	local colors: { [string]: string } = if base then table.clone(base.colors) else {}
	local materials: { [string]: any } = if base then State.deepCopy(base.materials) else {}
	local patterns: { [string]: any }? = if base and base.patterns then State.deepCopy(base.patterns) else nil
	local changed = false
	for _, slot in dstDef.colorSlots do
		local c = src.colors[slot]
		if c ~= nil and colors[slot] ~= c then
			colors[slot] = c
			changed = true
		end
		local m = src.materials[slot]
		local opts = dstDef.materialOptions and dstDef.materialOptions[slot]
		if m ~= nil and hasValue(opts, m.material) and not State.equal(materials[slot], m) then
			materials[slot] = State.deepCopy(m)
			changed = true
		end
		local p = src.patterns and (src.patterns :: any)[slot]
		if p ~= nil then
			local pats = patterns or {}
			if not State.equal(pats[slot], p) then
				pats[slot] = State.deepCopy(p)
				changed = true
			end
			patterns = pats
		end
	end
	return colors, materials, patterns, changed
end

local function removeSubtree(room: RoomState, uid: number, deps: any)
	for _, d in State.descendants(room, uid) do
		local it = room.items[d]
		if it then
			local def = deps.catalog:get(it.itemId)
			room.items[d] = nil
			room.itemCount -= 1
			if def and def.light then
				room.lightCount -= 1
			end
		end
	end
end

function Restyle.replace(req: any, deps: Commands.Deps): Command
	return Commands.atomic("replace_item", function(room: RoomState, out: { number }): (boolean, string?)
		local it = type(req) == "table" and room.items[req.uid]
		if not it then
			return false, "unknown_uid"
		end
		local old = it :: PlacedItem
		local newDef = deps.catalog:get(req.itemId)
		local oldDef = deps.catalog:get(old.itemId)
		if newDef == nil then
			return false, "unknown_item"
		end
		local nd = newDef :: ItemDef
		if old.itemId == req.itemId then
			return false, "empty_op"
		end
		if deps.owns and not (deps.owns :: (string) -> boolean)(req.itemId) then
			return false, "not_owned"
		end
		local wasLight = oldDef ~= nil and (oldDef :: ItemDef).light ~= nil
		local isLight = nd.light ~= nil
		if isLight and not wasLight and room.lightCount >= deps.limits.lightCap then
			return false, "light_cap"
		end
		local colors, materials, patterns = Restyle.styleFor(old, nd, nil)
		old.itemId = req.itemId
		old.colors = colors
		old.materials = materials
		old.patterns = patterns
		if nd.light then
			local l = nd.light :: Types.LightDef
			old.light = { color = l.defaultColor, brightness = l.defaultBrightness, range = l.defaultRange }
		else
			old.light = nil
		end
		room.lightCount += (if isLight then 1 else 0) - (if wasLight then 1 else 0)
		local ok, why = Validate.move(room, spotReq(old), deps.catalog, deps.template, deps.limits, nil)
		if not ok then
			return false, why
		end
		table.insert(out, old.uid)
		-- children that no longer have a home go away (one undo step brings them back)
		for _, child in State.children(room, old.uid) do
			local keep = false
			for _, mp in nd.mountPoints do
				if mp.name == child.mountPoint then
					keep = true
				end
			end
			if keep then
				keep = (Validate.move(room, spotReq(child), deps.catalog, deps.template, deps.limits, nil))
			end
			if not keep then
				removeSubtree(room, child.uid, deps)
				local cdef = deps.catalog:get(child.itemId)
				room.items[child.uid] = nil
				room.itemCount -= 1
				if cdef and cdef.light then
					room.lightCount -= 1
				end
			end
		end
		return true, nil
	end)
end

function Restyle.copyStyle(req: any, deps: Commands.Deps): Command
	return Commands.atomic("copy_style", function(room: RoomState, out: { number }): (boolean, string?)
		if type(req) ~= "table" or type(req.toUids) ~= "table" or #req.toUids == 0 or #req.toUids > 50 then
			return false, "unknown_uid"
		end
		local src = room.items[req.fromUid]
		if src == nil then
			return false, "unknown_uid"
		end
		for _, u in req.toUids do
			local dst = room.items[u]
			if dst == nil then
				return false, "unknown_uid"
			end
			if u ~= req.fromUid then
				local def = deps.catalog:get(dst.itemId)
				if def then
					local colors, materials, patterns, changed = Restyle.styleFor(src, def, dst)
					if changed then
						dst.colors = colors
						dst.materials = materials
						dst.patterns = patterns
						table.insert(out, u)
					end
				end
			end
		end
		if #out == 0 then
			return false, "no_match"
		end
		return true, nil
	end)
end

return Restyle
