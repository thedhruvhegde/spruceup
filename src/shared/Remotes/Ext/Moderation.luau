--!strict
-- Remote definitions owned by the Moderation domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
-- (Report itself is a base remote in Definitions.luau.)
local Guard = require("../../Guard")

local defs: { [string]: any } = {
	QuickEmote = {
		kind = "Event",
		direction = "ClientToServer",
		payload = "{ emote }",
		phases = { "Briefing", "Build", "Lockout", "Practice", "Freeplay" },
		rate = { capacity = 3, refillPerSecond = 0.5 },
		schema = Guard.struct({
			emote = Guard.enum({ "wave", "cheer", "heart", "thumbs_up", "think", "sparkle" }),
		}),
		notes = "The only social channel while chat is off during Build (brief §16). Rebroadcast as EmoteShown.",
	},
	AdminHide = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ target, token?, galleryRoomId?, unhide? } -> OpResult",
		rate = { capacity = 5, refillPerSecond = 0.5 },
		schema = Guard.struct({
			token = Guard.optional(Guard.token),
			galleryRoomId = Guard.optional(Guard.string(40, "^[A-Za-z0-9_-]+$")),
			target = Guard.enum({ "room", "canvas", "room_name" }),
			unhide = Guard.optional(Guard.boolean()),
		}),
		notes = "Server rejects unless player.UserId is in data/moderation.json adminUserIds (default empty).",
	},
	ContentHidden = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ target, token?, galleryRoomId?, scope: 'personal' | 'server' }",
		notes = "Client hides the matching tour slot / gallery card immediately.",
	},
	ChatPolicy = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ enabled: boolean }",
		notes = "UI sets TextChatService.ChatInputBarConfiguration.Enabled (and ChatWindowConfiguration) from this. Server also blocks delivery.",
	},
	EmoteShown = {
		kind = "Event",
		direction = "ServerToClient",
		payload = "{ userId, emote }",
	},
}

return defs
