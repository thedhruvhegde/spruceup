--!strict
--[[
	Visuals/RoomDiff — what changed between two views of a room, so the
	client can play place / remove / recolour / move effects without any hook
	inside the Build controller (pure).

	  RoomDiff.snapshot(room) -> Snapshot      { [uid]: { look, pose, color } }
	  RoomDiff.diff(prev, next, maxBatch?) -> Diff
	      Diff = { placed: {uid}, removed: {uid}, recolored: {uid},
	               moved: {uid}, bulk: boolean, colors: {[uid]: hex?} }
	      `bulk` = true when the room was (re)loaded or replaced wholesale
	      (no previous snapshot, a different owner/template, or more than
	      maxBatch placements/removals at once): callers skip effects then.
	      `colors[uid]` is the new colour of the first slot that changed.
	      Lists are sorted by uid.
]]

export type Entry = { look: string, pose: string, colors: { [string]: string } }
export type Snapshot = { key: string, items: { [number]: Entry } }
export type Diff = {
	placed: { number },
	removed: { number },
	recolored: { number },
	moved: { number },
	bulk: boolean,
	colors: { [number]: string },
}

local RoomDiff = {}

local function sortedKeys(t: { [string]: any }): { string }
	local ks = {}
	for k in t do
		table.insert(ks, k)
	end
	table.sort(ks)
	return ks
end

local function lookOf(item: any): (string, { [string]: string })
	local parts = { tostring(item.itemId) }
	local colors: { [string]: string } = {}
	if type(item.colors) == "table" then
		for _, slot in sortedKeys(item.colors) do
			local c = tostring(item.colors[slot])
			colors[slot] = c
			table.insert(parts, slot .. "=" .. c)
		end
	end
	if type(item.materials) == "table" then
		for _, slot in sortedKeys(item.materials) do
			local m = item.materials[slot]
			local s = if type(m) == "table"
				then tostring(m.base) .. "/" .. tostring(m.variant)
				else tostring(m)
			table.insert(parts, slot .. ":" .. s)
		end
	end
	return table.concat(parts, ";"), colors
end

local function poseOf(item: any): string
	local c = item.cell or {}
	local f = item.fine or {}
	return table.concat({
		tostring(item.surface),
		tostring(c.x),
		tostring(c.y),
		tostring(c.z),
		tostring(item.rotation),
		tostring(item.wallIndex),
		tostring(item.parentUid),
		tostring(item.angle),
		tostring(f[1]),
		tostring(f[2]),
		tostring(item.scale),
	}, ",")
end

function RoomDiff.snapshot(room: any): Snapshot
	local items: { [number]: Entry } = {}
	if type(room) == "table" and type(room.items) == "table" then
		for uid, item in room.items do
			local n = tonumber(uid)
			if n and type(item) == "table" then
				local look, colors = lookOf(item)
				items[n] = { look = look, pose = poseOf(item), colors = colors }
			end
		end
	end
	local key = if type(room) == "table"
		then tostring(room.ownerUserId) .. "/" .. tostring(room.templateId) .. "/" .. tostring(room.size)
		else ""
	return { key = key, items = items }
end

function RoomDiff.diff(prev: Snapshot?, nextSnap: Snapshot, maxBatch: number?): Diff
	local out: Diff = { placed = {}, removed = {}, recolored = {}, moved = {}, bulk = false, colors = {} }
	if prev == nil or prev.key ~= nextSnap.key then
		out.bulk = true
		return out
	end
	for uid, e in nextSnap.items do
		local p = prev.items[uid]
		if p == nil then
			table.insert(out.placed, uid)
		else
			if p.look ~= e.look then
				table.insert(out.recolored, uid)
				for _, slot in sortedKeys(e.colors) do
					if p.colors[slot] ~= e.colors[slot] then
						out.colors[uid] = e.colors[slot]
						break
					end
				end
			end
			if p.pose ~= e.pose then
				table.insert(out.moved, uid)
			end
		end
	end
	for uid in prev.items do
		if nextSnap.items[uid] == nil then
			table.insert(out.removed, uid)
		end
	end
	table.sort(out.placed)
	table.sort(out.removed)
	table.sort(out.recolored)
	table.sort(out.moved)
	local cap = maxBatch or 8
	if #out.placed > cap or #out.removed > cap then
		out.bulk = true
	end
	return out
end

return RoomDiff
