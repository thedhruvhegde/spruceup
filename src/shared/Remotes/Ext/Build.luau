--!strict
-- Remote definitions owned by the Build domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
local Guard = require("../../Guard")

local MAX_GRID = 400
local MAX_SELECTION = 50
local BUILD_PHASES = { "Build", "Practice", "Freeplay" }

local uid = Guard.int(1, 1_000_000)
local cell = Guard.struct({
	x = Guard.int(-MAX_GRID, MAX_GRID),
	y = Guard.int(0, MAX_GRID),
	z = Guard.int(-MAX_GRID, MAX_GRID),
})
local delta = Guard.struct({
	x = Guard.int(-MAX_GRID, MAX_GRID),
	y = Guard.int(-MAX_GRID, MAX_GRID),
	z = Guard.int(-MAX_GRID, MAX_GRID),
})
local slotName = Guard.string(32, "^[a-z][a-z0-9_]*$")

-- 1..max distinct uids
local function uidList(max: number): Guard.Check
	local arr = Guard.array(uid, max)
	return function(v: any, path: string): (boolean, string?)
		local ok, err = arr(v, path)
		if not ok then
			return false, err
		end
		if #v < 1 then
			return false, path .. ": empty"
		end
		local seen: { [number]: boolean } = {}
		for _, u in v do
			if seen[u] then
				return false, path .. ": duplicate uid"
			end
			seen[u] = true
		end
		return true, nil
	end
end

local defs: { [string]: any } = {
	RoomSync = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ rev: number, encoded: string, reason: string? } (own room, Room/Codec)",
		notes = "Authoritative copy of the owner's room after undo/redo, tweaks, decor ops or a rejected "
			.. "optimistic op. Item ops the client predicted are not echoed. Never sent to other players "
			.. "(canvases stay private until Results).",
	},
	SelectionOp = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ op: move|rotate|duplicate|remove|recolor|copy, uids: {Uid} (1..50), delta: {x,y,z}?, "
			.. "rotation: 0..3?, slot: string?, color: HexColor? } -> { ok, reason?, uids: {Uid}?, rev? }",
		phases = BUILD_PHASES,
		rate = { capacity = 8, refillPerSecond = 3 },
		schema = Guard.struct({
			op = Guard.enum({ "move", "rotate", "duplicate", "remove", "recolor", "copy" }),
			uids = uidList(MAX_SELECTION),
			delta = Guard.optional(delta),
			rotation = Guard.optional(Guard.int(0, 3)),
			slot = Guard.optional(slotName),
			color = Guard.optional(Guard.hexColor),
		}),
		notes = "Atomic (all items or none) and one undo step (Room/Group). More than one uid needs the "
			.. "multi_select perk. copy stores a per-player server clipboard (floor/ceiling roots + mounted "
			.. "children) and never changes the room. duplicate returns the new uids (roots first). "
			.. "The owner always gets a RoomSync afterwards.",
	},
	Paste = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ cell: Cell, rotation: 0..3 } -> { ok, reason?, uids: {Uid}?, rev? }",
		phases = BUILD_PHASES,
		rate = { capacity = 6, refillPerSecond = 2 },
		schema = Guard.struct({ cell = cell, rotation = Guard.int(0, 3) }),
		notes = "Pastes the clipboard with its rotated min corner at cell (cell.y = level of the lowest "
			.. "floor item), keeping relative layout, look, transforms and mounted children. A clipboard "
			.. "with more than one root needs multi_select. Validated like placing every item (caps, "
			.. "ownership). One undo step.",
	},
	SetFineTransform = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid, angle: 0..359 (int)?, fine: {dx, dz} (-3..3)?, scale: 0.75..1.25? } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 20, refillPerSecond = 10 },
		schema = Guard.struct({
			uid = uid,
			angle = Guard.optional(Guard.int(0, 359)),
			fine = Guard.optional(Guard.struct({ dx = Guard.int(-3, 3), dz = Guard.int(-3, 3) })),
			scale = Guard.optional(Guard.number(0.75, 1.25)),
		}),
		notes = "Absolute values. angle and fine need free_rotate, scale needs resize. fine is in 1/8 grid "
			.. "units (on walls dx is along the wall, dz is up). Collision uses a conservative "
			.. "rasterisation of the rotated/scaled footprint plus an exact SAT overlap test.",
	},
	ReplaceItem = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid, itemId } -> { ok, reason?, uids = {uid}, removed: {Uid}?, rev? }",
		phases = BUILD_PHASES,
		rate = { capacity = 8, refillPerSecond = 3 },
		schema = Guard.struct({ uid = uid, itemId = Guard.id }),
		notes = "Swaps the item in place (same uid), keeping its spot and transform; colours / materials / "
			.. "patterns carry over where slot names match; the light resets to the new item's defaults; "
			.. "mounted children that no longer fit are removed in the same undo step (listed in `removed`). "
			.. "Checks ownership and the light cap (Room/Commands.replaceItem).",
	},
	CopyStyle = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ fromUid, toUids: {Uid} (1..50) } -> { ok, reason?, uids: {Uid}?, rev? }",
		phases = BUILD_PHASES,
		rate = { capacity = 8, refillPerSecond = 3 },
		schema = Guard.struct({ fromUid = uid, toUids = uidList(MAX_SELECTION) }),
		notes = "Copies colours, materials and patterns slot by slot name; materials the target does not "
			.. "allow or the player has not unlocked are skipped. One atomic undo step; `uids` = targets "
			.. "that changed; no_match when nothing changed (Room/Commands.copyStyle).",
	},
}

return defs
