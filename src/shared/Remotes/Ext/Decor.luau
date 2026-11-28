--!strict
-- Remote definitions owned by the Decor domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
--
-- Wave 2. Enum lists below mirror data/decor.json (tests/unit/decor keep them
-- in sync); the server re-validates everything in Shared/Decor/Ops.
local Guard = require("../../Guard")

local BUILD_PHASES = { "Build", "Practice", "Freeplay" }

local MAX_CANVAS = 64 -- largest canvas size (decor.canvas.sizes)
local coord = Guard.int(0, MAX_CANVAS - 1)
local paletteIndex = Guard.int(0, 16)
local wallIndex = Guard.int(1, 16)
local uid = Guard.int(1, 1_000_000)

local WALL_PATTERNS = {
	"plain",
	"stripes",
	"damask",
	"geometric",
	"floral",
	"checker",
	"herringbone",
	"plaid",
	"polka",
	"chevron",
	"scallop",
	"terrazzo",
	"brick_print",
	"wood_panel",
}
local FLOOR_PATTERNS = {
	"none",
	"checker",
	"plaid",
	"polka",
	"chevron",
	"terrazzo",
	"brick_print",
	"wood_panel",
	"herringbone",
	"scallop",
}
local FLOOR_STYLES = { "planks", "herringbone", "tiles", "carpet", "concrete", "stone" }
local WINDOW_STYLES = {
	"classic",
	"grid",
	"arched",
	"round",
	"bay",
	"french",
	"stained",
	"shuttered",
	"slim_modern",
	"gothic",
	"skylight",
}
local GLASS_TYPES = { "clear", "frosted", "tinted", "stained", "rippled", "mirror", "smoked", "rainbow" }
local WINDOW_TREATMENTS = { "none", "curtains", "blinds", "shutters", "valance" }
local LIGHT_ANIMS = { "none", "flicker", "pulse", "chase", "twinkle" }

local materialChoice = Guard.struct({
	material = Guard.enum({
		"wood",
		"metal",
		"glass",
		"fabric",
		"stone",
		"brick",
		"plaster",
		"tile",
		"marble",
		"leather",
		"plastic",
		"neon",
	}),
	wood = Guard.optional(Guard.enum({ "oak", "walnut", "pine", "ebony", "birch", "painted" })),
})

local canvasOp = Guard.struct({
	op = Guard.enum({ "paint", "runs", "fill", "stamp", "clear" }),
	pixels = Guard.optional(Guard.array(Guard.tuple({ coord, coord, paletteIndex }), 256)),
	runs = Guard.optional(
		Guard.array(Guard.tuple({ coord, coord, Guard.int(1, MAX_CANVAS), paletteIndex }), 128)
	),
	at = Guard.optional(Guard.tuple({ coord, coord })),
	paletteIndex = Guard.optional(paletteIndex),
	stampId = Guard.optional(Guard.id),
})

local defs: { [string]: any } = {
	CanvasBatch = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ wallIndex, ops: { CanvasBatchOp } (1..32), size: 32|64?, palette: PaletteSetId? } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 5 },
		schema = Guard.struct({
			wallIndex = wallIndex,
			ops = Guard.array(canvasOp, 32),
			size = Guard.optional(Guard.int(32, 64)),
			palette = Guard.optional(Guard.id),
		}),
		notes = "CanvasBatchOp = { op: paint|runs|fill|stamp|clear, pixels: {{x,y,i}}? (<=256), "
			.. "runs: {{x,y,len,i}}? (<=128), at: {x,y}?, paletteIndex?, stampId? }. Applied in order to "
			.. "a copy and committed atomically as ONE Room:apply undo step; rejected whole if any op fails "
			.. "or the pixels touched exceed decor.canvas.batch.maxPixels. size only matters when the batch "
			.. "creates the canvas; 64 needs perk mural_canvas and respects decor.canvas.maxMuralsPerRoom.",
	},
	CanvasSetPalette = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ wallIndex, palette: PaletteSetId } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 5, refillPerSecond = 2 },
		schema = Guard.struct({ wallIndex = wallIndex, palette = Guard.id }),
		notes = "Picks one of the 8 curated 16-colour sets (decor.canvas.paletteSets) for an existing canvas. Undoable.",
	},
	SetWallFinish2 = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ wallIndex, scope: 'one'|'all'?, finish: WallFinish2 patch } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({
			wallIndex = wallIndex,
			scope = Guard.optional(Guard.enum({ "one", "all" })),
			finish = Guard.struct({
				paint = Guard.optional(Guard.hexColor),
				pattern = Guard.optional(Guard.enum(WALL_PATTERNS)),
				patternColor = Guard.optional(Guard.hexColor),
				patternScale = Guard.optional(Guard.number(0.5, 2)),
				wainscoting = Guard.optional(Guard.boolean()),
				wainscotColor = Guard.optional(Guard.hexColor),
				baseboard = Guard.optional(Guard.boolean()),
				crownMolding = Guard.optional(Guard.boolean()),
				accent = Guard.optional(Guard.boolean()),
				treatment = Guard.optional(Guard.enum({ "solid", "split", "ombre" })),
				secondColor = Guard.optional(Guard.hexColor),
				splitHeight = Guard.optional(Guard.number(0, 1)),
				stencil = Guard.optional(Guard.string(64, "^[a-z0-9_]*$")),
				stencilSpacing = Guard.optional(Guard.int(0, 64)),
				stencilScale = Guard.optional(Guard.number(0.25, 4)),
			}),
		}),
		notes = "Patch merged onto the wall's current finish (Decor/Finishes.mergeWall + validateWall2). "
			.. "stencil = '' clears it. scope 'all' paints every wall (accent stays on wallIndex only). "
			.. "One accent wall per room. Supersedes SetWallFinish for the wave-2 fields.",
	},
	SetFloorFinish2 = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ finish: FloorFinish2 patch } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({
			finish = Guard.struct({
				style = Guard.optional(Guard.enum(FLOOR_STYLES)),
				color = Guard.optional(Guard.hexColor),
				material = Guard.optional(materialChoice),
				pattern = Guard.optional(Guard.enum(FLOOR_PATTERNS)),
				patternColor = Guard.optional(Guard.hexColor),
				patternScale = Guard.optional(Guard.number(0.5, 2)),
				border = Guard.optional(Guard.struct({
					enabled = Guard.boolean(),
					color = Guard.optional(Guard.hexColor),
					width = Guard.optional(Guard.number(0, 4)),
					inset = Guard.optional(Guard.number(0, 8)),
				})),
			}),
		}),
		notes = "Patch merged onto the current floor (Finishes.mergeFloor + validateFloor2). "
			.. "border.enabled = false removes the inlay. Material unlocks are checked like SetFloorFinish.",
	},
	-- ===== wave 3
	SetWindowFinish = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ slot: 1..16, finish: WindowFinish } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({
			slot = Guard.int(1, 16),
			finish = Guard.struct({
				style = Guard.enum(WINDOW_STYLES),
				glass = Guard.enum(GLASS_TYPES),
				frameColor = Guard.hexColor,
				tint = Guard.optional(Guard.hexColor),
				treatment = Guard.optional(Guard.enum(WINDOW_TREATMENTS)),
				treatmentColor = Guard.optional(Guard.hexColor),
			}),
		}),
		notes = "Writes room.windows[slot] through Room:apply (undoable). Slots are numbered by "
			.. "Decor/Windows.slots(geometry): wall windows in wall order then offset, then skylights. "
			.. "'skylight' style only (and only it) fits ceiling slots; skylights take no treatment.",
	},
	SetSlotPattern = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid, slot, pattern: PatternId | 'none', color: HexColor?, scale: 0.5..2? } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 20, refillPerSecond = 8 },
		schema = Guard.struct({
			uid = uid,
			slot = Guard.string(32, "^[a-z][a-z0-9_]*$"),
			pattern = Guard.id,
			color = Guard.optional(Guard.hexColor),
			scale = Guard.optional(Guard.number(0.5, 2)),
		}),
		notes = "Slot must be in ItemDef.colorSlots; pattern must be a data/patterns.json id (Art) "
			.. "or 'none' (removes it); color is required unless 'none'. Writes PlacedItem.patterns[slot]; undoable.",
	},
	SetLightFx = {
		kind = "Function",
		direction = "ClientToServer",
		payload = "{ uid, anim: 'none'|'flicker'|'pulse'|'chase'|'twinkle', animSpeed: 0.25..4? } -> OpResult",
		phases = BUILD_PHASES,
		rate = { capacity = 10, refillPerSecond = 4 },
		schema = Guard.struct({
			uid = uid,
			anim = Guard.enum(LIGHT_ANIMS),
			animSpeed = Guard.optional(Guard.number(0.25, 4)),
		}),
		notes = "Sets LightSettings.anim/animSpeed. Any anim but 'none' needs perk light_anim. "
			.. "Animation is rendered client-side only (DecorTools light loop).",
	},
}

return defs
