--!strict
--[[
	Spruce Up — shared contracts.

	Owned by the Architect. Every other agent consumes these types; changes go
	through a PR the Architect reviews and are logged in docs/decisions.md.

	Conventions
	  * Grid units: 1 unit = 0.5 stud (Config.GRID_UNIT). All positions sent over
	    the wire are INTEGER grid units, never studs or CFrames.
	  * Rotation is a quarter-turn index 0..3 (0 = facing Roblox -Z, i.e. CFrame.LookVector; see
	    docs/art/style-bible.md). Free-angle rotation is a post-slice unlock.
	  * Colors cross the wire as "#RRGGBB" strings (cheap to validate, serialize).
	  * Ids are snake_case strings that match a data/ file.
	  * Players are referenced by UserId (number) on the server only. Clients
	    see opaque RoomTokens during voting so authorship stays hidden.
]]

export type UserId = number
export type ItemId = string
export type ThemeId = string
export type TemplateId = string
export type HexColor = string -- "#RRGGBB"
export type Uid = number -- per-room placed-object id, server-assigned
export type RoomToken = string -- opaque, per-round, per-voter blinded room handle
export type RoundId = string

export type QuarterTurn = number -- 0 | 1 | 2 | 3

export type Cell = { x: number, y: number, z: number } -- integer grid units

-- ---------------------------------------------------------------- catalog

export type Surface = "floor" | "wall" | "ceiling" | "mount"

export type Category =
	"seating"
	| "beds"
	| "tables"
	| "storage"
	| "lighting"
	| "rugs"
	| "wall_decor"
	| "plants"
	| "textiles"
	| "kitchen_bath"
	| "props"
	| "structure"

export type Rarity = "common" | "uncommon" | "rare" | "epic" | "limited"

export type MaterialKey =
	"wood"
	| "metal"
	| "glass"
	| "fabric"
	| "stone"
	| "brick"
	| "plaster"
	| "tile"
	| "marble"
	| "leather"
	| "plastic"
	| "neon"

export type WoodType = "oak" | "walnut" | "pine" | "ebony" | "birch" | "painted"

export type MountPointDef = {
	name: string,
	-- position relative to item pivot, in studs, in the item's local frame
	offset: { number }, -- {x, y, z}
	accepts: { string }, -- item tags (e.g. "pillow", "book", "lamp_small")
	maxFootprint: { number }?, -- {w, d} in studs the child may occupy
}

export type UnlockRule =
	{ type: "free" }
	| { type: "coins", coins: number }
	| { type: "level", level: number }
	| { type: "gamepass", passKey: string }
	| { type: "product_pack", packKey: string }
	| { type: "event", eventId: string }
	| { type: "judge_tier", tier: number }

export type LightDef = {
	kind: "point" | "spot" | "surface",
	defaultColor: HexColor,
	defaultBrightness: number,
	defaultRange: number,
	castsShadows: boolean,
}

export type AssetRef = {
	-- rbxassetid once uploaded and approved; nil means "use procedural fallback"
	meshAssetId: number?,
	status: "procedural" | "pending" | "approved" | "rejected",
	fallback: string, -- procedural builder key in Catalog/Procedural
}

export type ItemDef = {
	id: ItemId,
	name: string,
	family: string, -- generator family, e.g. "sofa"
	category: Category,
	footprint: { number }, -- {w, d} studs, multiple of GRID_UNIT
	height: number, -- studs
	surfaces: { Surface },
	rotations: { number }, -- degrees subset of {0, 90, 180, 270}
	clearance: { number }?, -- {front, back, left, right} studs of required free space
	colorSlots: { string },
	defaultColors: { [string]: HexColor },
	materialOptions: { [string]: { MaterialKey } },
	mountPoints: { MountPointDef },
	tags: { string }, -- functional tags used by mount points & craft ("seat", "book", "lamp_small")
	themeTags: { [string]: number }, -- 0..1 weights used by Theme Match
	light: LightDef?,
	rarity: Rarity,
	unlock: UnlockRule,
	cost: { coins: number },
	variantOf: ItemId?, -- premium cosmetic variant: MUST share themeTags with base (validator-enforced)
	asset: AssetRef,
}

-- ---------------------------------------------------------------- themes

export type ThemeDef = {
	id: ThemeId,
	title: string,
	blurb: string,
	family: string, -- fantasy | scifi | cozy | luxury | spooky | kids | nature | retro | seasonal | weird
	requiredTags: { [string]: number },
	bonusTags: { [string]: number },
	offThemeTags: { [string]: number }, -- negative weights
	palette: { hueRanges: { { number } }, saturation: { number } },
	mood: { brightness: { number }, warmth: { number } },
	difficulty: number, -- 1..5
	template: TemplateId,
	moodBoard: { string }?, -- item ids shown on the briefing card
	availability: {
		startsAt: string?, -- ISO date, one-off window
		endsAt: string?,
		recurring: { month: number, dayFrom: number, dayTo: number, monthTo: number? }?, -- yearly window (UTC)
	}?,
	twists: { string }?, -- optional twist-card ids suggested for this theme (data/twists.json)
}

-- ---------------------------------------------------------------- room templates

export type WallSlotKind = "door" | "window"

export type WallSlot = {
	kind: WallSlotKind,
	wallIndex: number,
	offset: number, -- grid units along the wall from its start vertex
	width: number, -- grid units
	height: number, -- grid units
	sill: number?, -- grid units from floor (windows)
}

export type CeilingType = "flat" | "slanted" | "vaulted" | "dome"

export type TweakLimits = {
	wallLengthDelta: { number }, -- {min, max} grid units
	ceilingHeight: { number }, -- {min, max} grid units
	maxWindows: number,
	doorMovable: boolean,
}

export type TemplateDef = {
	id: TemplateId,
	name: string,
	sizes: { [string]: number }, -- "S"|"M"|"L" -> uniform scale factor of the base polygon
	floorPolygon: { { number } }, -- base polygon vertices in grid units, CCW
	wallHeight: number, -- grid units
	ceiling: CeilingType,
	slots: { WallSlot },
	mezzanine: { polygon: { { number } }, height: number, stairs: { any }? }?,
	slant: { any }?, -- attic slanted-ceiling description (see src/shared/Room/Geometry.luau)
	tweakLimits: TweakLimits,
}

export type LayoutTweaks = {
	wallLengthDeltas: { [number]: number }?, -- wallIndex -> delta grid units
	ceilingHeight: number?,
	doorOffset: number?,
	windows: { WallSlot }?, -- replaces template windows if present
}

-- ---------------------------------------------------------------- room state

export type MaterialChoice = {
	material: MaterialKey,
	wood: WoodType?, -- only when material == "wood"
}

export type LightSettings = {
	color: HexColor,
	brightness: number, -- clamped by Config.LIGHT_BRIGHTNESS
	range: number, -- clamped by Config.LIGHT_RANGE
	anim: ("none" | "flicker" | "pulse" | "chase" | "twinkle")?, -- wave 2; nil = none
	animSpeed: number?, -- 0.25..4
}

export type PlacedItem = {
	uid: Uid,
	itemId: ItemId,
	surface: Surface,
	cell: Cell, -- floor/ceiling: x,z on grid, y = layer; wall: x = along wall, y = height
	rotation: QuarterTurn,
	wallIndex: number?, -- for surface == "wall"
	parentUid: Uid?, -- for surface == "mount"
	mountPoint: string?, -- for surface == "mount"
	colors: { [string]: HexColor }, -- slot -> color (missing = item default)
	materials: { [string]: MaterialChoice },
	light: LightSettings?,
	placedAt: number, -- server os.clock() offset in round, for tie-break & anomaly checks
	-- Wave 2 (progression perk "free_rotate"): free yaw in whole degrees and a
	-- sub-grid nudge in eighth-grid units (1/16 stud). Both nil on grid-locked items.
	angle: number?, -- 0..359, overrides rotation*90 when present
	fine: { number }?, -- {dx, dz} each -3..3 eighth-grid units
	scale: number?, -- 0.75..1.25 cosmetic scale perk "resize"; footprint scales with it
}

export type PatternKey = "plain" | "stripes" | "damask" | "geometric" | "floral" | "checker"
export type FloorStyle = "planks" | "herringbone" | "tiles" | "carpet" | "concrete" | "stone"

export type WallFinish = {
	paint: HexColor,
	pattern: PatternKey,
	patternColor: HexColor,
	patternScale: number, -- 0.5..2
	wainscoting: boolean,
	wainscotColor: HexColor?,
	baseboard: boolean,
	crownMolding: boolean,
}

export type FloorFinish = {
	style: FloorStyle,
	color: HexColor,
	material: MaterialChoice,
}

export type AmbientSettings = {
	timeOfDay: number, -- hours, clamped by Config.AMBIENT_TIME
	preset: "cozy" | "bright" | "moody" | "neon" | "candlelit" | "custom",
}

-- 32x32 canvas, palette index per pixel (0 = transparent, 1..16 palette).
-- Wire/storage format is run-length encoded: { {index, runLength}, ... } row-major.
export type CanvasRLE = { { number } }

export type WallCanvas = {
	wallIndex: number,
	origin: { number }, -- {along, up} grid units of the canvas's bottom-left on the wall
	scale: number, -- studs per pixel (fixed set, Config.CANVAS_SCALES)
	pixels: CanvasRLE,
	hidden: boolean, -- set by moderation; hidden canvases are never sent to other clients
}

export type PipeSegmentKind =
	"straight"
	| "elbow"
	| "tee"
	| "cross"
	| "valve"
	| "end_cap"
	| "bracket"
	| "board"

export type PipeSegment = {
	uid: Uid,
	kind: PipeSegmentKind,
	cell: Cell, -- 3D pipe grid (Config.PIPE_GRID_UNIT)
	rotation: { number }, -- {rx, ry, rz} quarter turns
	length: number?, -- straight/board only, in pipe grid units
}

export type PipeStructure = {
	id: Uid,
	segments: { PipeSegment },
	finish: MaterialChoice,
	color: HexColor,
	anchored: boolean, -- server-computed: connected to wall/floor/ceiling anchor
}

export type RoomState = {
	schemaVersion: number,
	ownerUserId: UserId,
	templateId: TemplateId,
	size: string, -- "S" | "M" | "L"
	tweaks: LayoutTweaks,
	name: string, -- filtered before being shown to anyone else
	items: { [Uid]: PlacedItem },
	walls: { [number]: WallFinish },
	floor: FloorFinish,
	ambient: AmbientSettings,
	canvases: { WallCanvas },
	pipes: { PipeStructure },
	nextUid: Uid,
	itemCount: number,
	lightCount: number,
	submittedAt: number?, -- set at Lockout
}

-- ---------------------------------------------------------------- rounds

export type RoundPhase =
	"Intermission"
	| "Briefing"
	| "Build"
	| "Lockout"
	| "Tour"
	| "Results"
	| "Practice"
	| "Freeplay"

export type RoundMode = "Competitive" | "Practice" | "Freeplay"

-- Wave 2 competitive variants (a Competitive round carries one variant).
export type RoundVariant =
	"classic" -- 240 s, one prompt
	| "speed" -- 90 s sprint
	| "twist" -- a twist card is dealt mid-build ("add something purple!")
	| "duo" -- pairs co-build one room
	| "remix" -- everyone starts from the same pre-furnished room
	| "secret" -- each builder gets a hidden constraint revealed at the tour
	| "tournament" -- 3-round series, cumulative standings

export type PhaseInfo = {
	roundId: RoundId,
	phase: RoundPhase,
	mode: RoundMode,
	startedAt: number, -- workspace:GetServerTimeNow()
	endsAt: number,
}

export type ThemeChoice = { themeId: ThemeId, title: string, blurb: string }

export type BriefingPayload = {
	theme: ThemeDef,
	templateId: TemplateId,
	size: string,
	moodBoard: { ItemId },
}

-- Each voter receives their own randomized order (blind presentation).
export type TourSlot = {
	token: RoomToken,
	startsAt: number, -- server time this room appears for THIS voter
	endsAt: number,
	room: RoomSnapshot,
	isOwn: boolean, -- own room is shown but not votable
}

-- Public, filtered, author-less projection of a RoomState for the tour.
export type RoomSnapshot = {
	name: string, -- filtered
	themeId: ThemeId,
	moodBadge: string,
	encoded: string, -- RoomCodec-encoded room (canvases of low-trust authors blurred flag included)
	blurCanvases: boolean,
	focus: { uid: Uid, reason: "top_tagged" | "most_colorful" }?,
}

export type VoteRecord = {
	roundId: RoundId,
	voterUserId: UserId,
	ownerUserId: UserId,
	stars: number, -- integer 1..5
	weight: number, -- eligibility weight (1.0 builder, 0.5 spectator)
	dwellSeconds: number, -- server-computed from the voter's tour schedule
	receivedAt: number,
}

export type ThemeMatchBreakdown = {
	total: number, -- 0..100
	tagCoverage: number, -- 0..50
	paletteFit: number, -- 0..20
	moodFit: number, -- 0..20
	offThemePenalty: number, -- -10..0
	tagHits: { [string]: number }, -- tag -> 0..3 "check marks"
	notes: { string }, -- human-readable explanations ("mood: too bright")
}

export type CraftBreakdown = {
	total: number, -- 0..100
	checks: { [string]: boolean }, -- floorTreated, wallsTreated, focalPoint, lighting, function, walkable, overlapFree, variety
	completeness: number, -- 0..1, used by the 40% leave rule
}

export type RoundEntry = {
	ownerUserId: UserId,
	roomName: string,
	rank: number,
	finalScore: number, -- 0..100
	peerScore: number, -- 0..100 after normalization, trim, shrinkage, trust
	voteCount: number,
	themeMatch: ThemeMatchBreakdown,
	craft: CraftBreakdown,
	submittedAt: number,
}

export type VoterReward = {
	userId: UserId,
	fairJudgeMultiplier: number, -- 1.0..Config cap (2.0)
	judgeXp: number,
	coins: number,
}

export type RoundResult = {
	roundId: RoundId,
	themeId: ThemeId,
	templateId: TemplateId,
	mode: RoundMode,
	entries: { RoundEntry }, -- sorted by rank
	voterRewards: { VoterReward },
	flaggedVoters: { UserId }, -- server-only; stripped before sending to clients
}

-- ---------------------------------------------------------------- remote payloads

export type OpResult = { ok: boolean, reason: string?, uid: Uid?, rev: number? }

export type PlaceItemRequest = {
	itemId: ItemId,
	surface: Surface,
	cell: Cell,
	rotation: QuarterTurn,
	wallIndex: number?,
	parentUid: Uid?,
	mountPoint: string?,
}

export type MoveItemRequest = {
	uid: Uid,
	surface: Surface,
	cell: Cell,
	rotation: QuarterTurn,
	wallIndex: number?,
	parentUid: Uid?,
	mountPoint: string?,
}

export type SetSlotRequest = {
	uid: Uid,
	slot: string,
	color: HexColor?,
	material: MaterialChoice?,
}

export type CanvasOpRequest = {
	wallIndex: number,
	op: "paint" | "fill" | "clear" | "stamp",
	pixels: { { number } }?, -- paint: up to Config.CANVAS_MAX_PIXELS_PER_OP of {x, y, paletteIndex}
	at: { number }?, -- fill/stamp origin {x, y}
	paletteIndex: number?,
	stampId: string?,
	mirror: boolean?,
}

export type PipeOpRequest = {
	op: "add" | "remove" | "set_finish",
	structureId: Uid?,
	segment: { kind: PipeSegmentKind, cell: Cell, rotation: { number }, length: number? }?,
	segmentUid: Uid?,
	finish: MaterialChoice?,
	color: HexColor?,
}

export type VoteRequest = { token: RoomToken, stars: number }
export type ReactRequest = { token: RoomToken, reaction: "heart" | "sparkle" | "laugh" | "wow" }
export type ReportRequest = {
	token: RoomToken?,
	galleryRoomId: string?,
	target: "room" | "canvas" | "room_name",
	reason: "inappropriate" | "offensive" | "spam" | "other",
}

return nil
