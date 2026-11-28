--!strict
-- Remote definitions owned by the Build domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
local Guard = require("../../Guard")
local _ = Guard

local defs: { [string]: any } = {
	RoomSync = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ rev: number, encoded: string, reason: string? } (own room, Room/Codec)",
		notes = "Authoritative copy of the owner's room after undo/redo, tweaks, decor ops or a rejected "
			.. "optimistic op. Item ops the client predicted are not echoed. Never sent to other players "
			.. "(canvases stay private until Results).",
	},
}

return defs
