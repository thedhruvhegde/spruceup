--!strict
--[[
	Decor/Ops — pure, room-level decor commands used by the Decor service
	inside Room:apply closures. Each op reads the CURRENT room state (so redo
	works), mutates it on success, and returns an undo closure.

	  Ops.setLight(room, p, ctx)       -> (ok, reason?, undo?, uid?)
	  Ops.setWallFinish(room, p, ctx)  -> (ok, reason?, undo?)
	  Ops.setFloorFinish(room, p, ctx) -> (ok, reason?, undo?)
	  Ops.setAmbient(room, p, ctx)     -> (ok, reason?, undo?)
	  Ops.canvas(room, p, ctx)         -> (ok, reason?, undo?)
	  Ops.pipe(room, p, ctx)           -> (ok, reason?, undo?, uid?)
	  Ops.pipeBounds(geometry, limits) -> Pipes.Bounds
	Wave 2
	  Ops.canvasBatch(room, p, ctx)      -> (ok, reason?, undo?)   CanvasBatch (atomic, budgeted)
	  Ops.canvasSetPalette(room, p, ctx) -> (ok, reason?, undo?)   CanvasSetPalette
	  Ops.setLightFx(room, p, ctx)       -> (ok, reason?, undo?, uid?)  SetLightFx (perk light_anim)
	  Ops.setWallFinish2(room, p, ctx)   -> (ok, reason?, undo?)   SetWallFinish2 (patch + scope)
	  Ops.setFloorFinish2(room, p, ctx)  -> (ok, reason?, undo?)   SetFloorFinish2 (patch)
	  Ops.muralCount(room, ctx) -> number
	Wave 3
	  Ops.setWindowFinish(room, p, ctx)  -> (ok, reason?, undo?)   SetWindowFinish { slot, finish }
	  Ops.setSlotPattern(room, p, ctx)   -> (ok, reason?, undo?, uid?)  SetSlotPattern
	  Ops.patternIds(patternsData) -> { [id]: true }   accepts { patterns = {...} }, a list or an id map

	ctx = { decor = data/decor.json, limits = data/limits.json,
	        stamps = { [id]: Canvas.Stamp }, catalog = Catalog | {[id]: ItemDef},
	        geometry = Walls.Geometry?, perks = { [perk]: boolean }? }
	`perks` is filled by the service (Economy:hasPerk); missing = no perks.
	Canvas sizes: decor.canvas.sizes (32 | 64); 64 ("mural") needs perk
	decor.canvas.muralPerk and at most decor.canvas.maxMuralsPerRoom exist.

	Canvas rules: one canvas per wall (keyed by wallIndex), created by the first
	paint/fill/stamp and auto-placed clear of doors/windows (largest scale that
	fits); at most limits.maxCanvasesPerRoom; a canvas that becomes empty is
	removed; a moderation-hidden canvas can only be cleared.
]]

local Canvas = require("./Canvas")
local Color = require("./Color")
local Windows = require("./Windows")
local LightFx = require("./LightFx")
local Finishes = require("./Finishes")
local Lighting = require("./Lighting")
local Pipes = require("./Pipes")
local Walls = require("./Walls")

export type Ctx = {
	decor: any,
	limits: any,
	stamps: { [string]: Canvas.Stamp },
	catalog: any,
	geometry: Walls.Geometry?,
	perks: { [string]: boolean }?,
	windows: any?, -- data/windows.json (wave 3)
	patterns: { [string]: boolean }?, -- valid SlotPattern ids (Ops.patternIds of data/patterns.json)
}
export type Undo = (room: any) -> ()

local Ops = {}

local function catalogGet(catalog: any, id: string): any
	if catalog == nil then
		return nil
	end
	if type(catalog.get) == "function" then
		return catalog:get(id)
	end
	return catalog[id]
end

local function findWall(geo: Walls.Geometry?, wallIndex: number): Walls.WallSpan?
	if geo == nil then
		return nil
	end
	for _, w in geo.walls do
		if w.index == wallIndex then
			return w
		end
	end
	return nil
end

-- --------------------------------------------------------------- lights / finishes

function Ops.setLight(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?, number?)
	local item = room.items[p.uid]
	if item == nil then
		return false, "no_item", nil, nil
	end
	local def = catalogGet(ctx.catalog, item.itemId)
	if def == nil or def.light == nil then
		return false, "not_a_light", nil, nil
	end
	if (room.lightCount or 0) > ctx.limits.lightCap then
		return false, "light_cap", nil, nil
	end
	local old = item.light
	item.light = LightFx.carry(
		old,
		Lighting.clampSettings({ color = p.color, brightness = p.brightness, range = p.range }, ctx.limits)
	)
	local uid = p.uid
	return true,
		nil,
		function(r: any)
			local it = r.items[uid]
			if it then
				it.light = old
			end
		end,
		uid
end

function Ops.setWallFinish(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local finish, reason = Finishes.validateWall(p.finish)
	if not finish then
		return false, reason, nil
	end
	local wallIndex = p.wallIndex
	if findWall(ctx.geometry, wallIndex) == nil then
		return false, "no_wall", nil
	end
	room.walls = room.walls or {}
	local old = room.walls[wallIndex]
	room.walls[wallIndex] = finish
	return true, nil, function(r: any)
		r.walls[wallIndex] = old
	end
end

function Ops.setFloorFinish(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local finish, reason = Finishes.validateFloor(p.finish, ctx.decor.finishes)
	if not finish then
		return false, reason, nil
	end
	local old = room.floor
	room.floor = finish
	return true, nil, function(r: any)
		r.floor = old
	end
end

-- Setting a preset other than "custom" (and different from the current one)
-- retints every light per data/decor.json lighting.presets.
function Ops.setAmbient(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local ambient, reason = Finishes.validateAmbient(p, ctx.limits)
	if not ambient then
		return false, reason, nil
	end
	local oldAmbient = room.ambient
	local prevPreset = oldAmbient and oldAmbient.preset
	local oldLights: { [number]: any } = {}
	room.ambient = ambient
	if ambient.preset ~= "custom" and ambient.preset ~= prevPreset then
		for uid, s in Lighting.presetLights(room, ambient.preset, ctx.catalog, ctx.decor, ctx.limits) do
			local item = room.items[uid]
			oldLights[uid] = item.light or false
			item.light = LightFx.carry(item.light, s)
		end
	end
	return true,
		nil,
		function(r: any)
			r.ambient = oldAmbient
			for uid, l in oldLights do
				local item = r.items[uid]
				if item then
					item.light = if l == false then nil else l
				end
			end
		end
end

-- SetLightFx: p = { uid, anim, animSpeed? }. Any anim but "none" needs the
-- light_anim perk (ctx.perks). Keeps colour/brightness/range.
function Ops.setLightFx(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?, number?)
	local item = room.items[p.uid]
	if item == nil then
		return false, "no_item", nil, nil
	end
	local def = catalogGet(ctx.catalog, item.itemId)
	if def == nil or def.light == nil then
		return false, "not_a_light", nil, nil
	end
	local fxCfg = ctx.decor.lighting.fx
	local anim, speed, reason = LightFx.validate(p, fxCfg)
	if anim == nil then
		return false, reason, nil, nil
	end
	if anim ~= "none" and (ctx.perks or {})[fxCfg.perk or "light_anim"] ~= true then
		return false, "perk_required", nil, nil
	end
	local base = Lighting.settingsFor(item, def) :: Lighting.LightSettings
	local s: any = Lighting.clampSettings(base, ctx.limits)
	if anim ~= "none" then
		s.anim = anim
		s.animSpeed = speed
	end
	local old = item.light
	item.light = s
	local uid = p.uid
	return true,
		nil,
		function(r: any)
			local it = r.items[uid]
			if it then
				it.light = old
			end
		end,
		uid
end

-- SetWallFinish2: p = { wallIndex, finish = partial WallFinish2, scope = "one"|"all"? }.
-- The patch is merged onto the wall's current finish (or the default) and
-- validated by Finishes.validateWall2. "all" applies the merged finish to
-- every wall (accent is never copied). An accent wall clears the flag on the
-- others (at most finishes.wall2.maxAccentWalls = 1). One undo step.
function Ops.setWallFinish2(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local cfg = ctx.decor.finishes
	if findWall(ctx.geometry, p.wallIndex) == nil then
		return false, "no_wall", nil
	end
	local current = Finishes.wallFor(room, p.wallIndex, cfg)
	local finish, reason = Finishes.validateWall2(Finishes.mergeWall(current, p.finish, cfg), cfg, ctx.stamps)
	if not finish then
		return false, reason, nil
	end
	local old = room.walls or {}
	local walls = table.clone(old)
	if p.scope == "all" then
		local geo = ctx.geometry :: Walls.Geometry
		for _, w in geo.walls do
			local copy = table.clone(finish)
			copy.accent = nil
			if w.index == p.wallIndex then
				copy.accent = finish.accent
			end
			walls[w.index] = copy
		end
	else
		walls[p.wallIndex] = finish
	end
	if finish.accent then
		for k, f in walls do
			if k ~= p.wallIndex and f.accent then
				local copy = table.clone(f)
				copy.accent = nil
				walls[k] = copy
			end
		end
	end
	room.walls = walls
	return true, nil, function(r: any)
		r.walls = old
	end
end

-- SetFloorFinish2: p = { finish = partial FloorFinish2 } merged onto the current floor.
function Ops.setFloorFinish2(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local cfg = ctx.decor.finishes
	local current = room.floor or Finishes.defaultFloor(cfg)
	local finish, reason = Finishes.validateFloor2(Finishes.mergeFloor(current, p.finish, cfg), cfg)
	if not finish then
		return false, reason, nil
	end
	local old = room.floor
	room.floor = finish
	return true, nil, function(r: any)
		r.floor = old
	end
end

-- --------------------------------------------------------------- windows / slot patterns

-- SetWindowFinish: p = { slot, finish }. `slot` numbers windows as
-- Windows.slots(geometry) does; skylight slots only take the skylight style.
function Ops.setWindowFinish(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local cfg = ctx.windows
	if cfg == nil then
		return false, "no_windows_cfg", nil
	end
	local info: Windows.SlotInfo? = nil
	for _, s in Windows.slots(ctx.geometry) do
		if s.slot == p.slot then
			info = s
		end
	end
	if info == nil then
		return false, "no_slot", nil
	end
	local finish, reason = Windows.validate(p.finish, cfg, info.kind == "ceiling")
	if not finish then
		return false, reason, nil
	end
	local old = room.windows
	local windows = table.clone(old or {})
	windows[p.slot] = finish
	room.windows = windows
	return true, nil, function(r: any)
		r.windows = old
	end
end

function Ops.patternIds(data: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if type(data) ~= "table" then
		return out
	end
	local list = if type(data.patterns) == "table" then data.patterns else data
	for k, v in list do
		if type(v) == "table" and type(v.id) == "string" then
			out[v.id] = true
		elseif type(k) == "string" and type(v) == "table" and k ~= "version" then
			out[k] = true
		end
	end
	out["none"] = nil
	return out
end

-- SetSlotPattern: p = { uid, slot, pattern = id | "none", color?, scale? }.
-- The slot must be one of the ItemDef's colorSlots; the id one of ctx.patterns
-- (until data/patterns.json exists only "none" is accepted).
function Ops.setSlotPattern(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?, number?)
	local item = room.items[p.uid]
	if item == nil then
		return false, "no_item", nil, nil
	end
	local def = catalogGet(ctx.catalog, item.itemId)
	if def == nil or type(def.colorSlots) ~= "table" or not table.find(def.colorSlots, p.slot) then
		return false, "bad_slot", nil, nil
	end
	local entry: any = nil
	if p.pattern ~= "none" then
		if type(p.pattern) ~= "string" or not (ctx.patterns or {})[p.pattern] then
			return false, "bad_pattern", nil, nil
		end
		local color = Color.normalize(p.color)
		if not color then
			return false, "bad_color", nil, nil
		end
		local scale = if type(p.scale) == "number" and p.scale == p.scale then p.scale else 1
		entry = { id = p.pattern, color = color, scale = math.clamp(scale, 0.5, 2) }
	end
	local old = item.patterns
	local patterns = table.clone(old or {})
	patterns[p.slot] = entry
	item.patterns = if next(patterns) then patterns else nil
	local uid = p.uid
	return true,
		nil,
		function(r: any)
			local it = r.items[uid]
			if it then
				it.patterns = old
			end
		end,
		uid
end

-- --------------------------------------------------------------- canvas

type Open = {
	slot: number?,
	existing: any,
	grid: Canvas.Grid,
	size: number,
	origin: { number },
	scale: number,
	palette: string?,
}

local function canvasSizes(ctx: Ctx): { number }
	return ctx.decor.canvas.sizes or { ctx.limits.canvasSize }
end

local function isMural(c: any, ctx: Ctx): boolean
	local muralSize = ctx.decor.canvas.muralSize or 64
	return Canvas.sizeOf(c, canvasSizes(ctx), ctx.limits.canvasSize) >= muralSize
end

-- Finds (or plans) the canvas on p.wallIndex. `create` allows a new one;
-- `wantSize` (32 | 64, optional) picks the size of a NEW canvas and must
-- match an existing one.
local function openCanvas(
	room: any,
	wallIndex: any,
	ctx: Ctx,
	create: boolean,
	wantSize: any
): (Open?, string?)
	local decor, limits = ctx.decor, ctx.limits
	local wall = findWall(ctx.geometry, wallIndex)
	if wall == nil then
		return nil, "no_wall"
	end
	local sizes = canvasSizes(ctx)
	if wantSize ~= nil and not table.find(sizes, wantSize) then
		return nil, "bad_size"
	end
	local canvases: { any } = room.canvases or {}
	local slot: number? = nil
	for i, c in canvases do
		if c.wallIndex == wallIndex then
			slot = i
			break
		end
	end
	local existing = if slot then canvases[slot] else nil
	local gu, pal = limits.gridUnitStuds, limits.canvasPaletteSize
	local size: number
	local origin: { number }?, scale: number?
	local grid: Canvas.Grid
	if existing then
		size = Canvas.sizeOf(existing, sizes, limits.canvasSize)
		if wantSize ~= nil and wantSize ~= size then
			return nil, "size_mismatch"
		end
		grid = Canvas.decode(existing.pixels, size, pal) or Canvas.new(size) -- corrupt: start fresh
		origin, scale = existing.origin, existing.scale
		local rect = Walls.canvasRect(existing.origin, existing.scale, size, gu)
		if not Walls.rectFits(wall, rect, decor.canvas.minUpGrid) then
			-- the wall changed under it (layout tweak): re-place it
			origin, scale = Walls.fitCanvas(wall, limits.canvasScales, size, gu, decor.canvas)
		end
	else
		if not create then
			return nil, "no_canvas"
		end
		if #canvases >= limits.maxCanvasesPerRoom then
			return nil, "canvas_cap"
		end
		size = wantSize or limits.canvasSize
		if size >= (decor.canvas.muralSize or 64) then
			local perks = ctx.perks or {}
			if perks[decor.canvas.muralPerk or "mural_canvas"] ~= true then
				return nil, "perk_required"
			end
			local murals = 0
			for _, c in canvases do
				if isMural(c, ctx) then
					murals += 1
				end
			end
			if murals >= (decor.canvas.maxMuralsPerRoom or 0) then
				return nil, "mural_cap"
			end
		end
		origin, scale = Walls.fitCanvas(wall, limits.canvasScales, size, gu, decor.canvas)
		grid = Canvas.new(size)
	end
	if origin == nil or scale == nil then
		return nil, "no_wall_space"
	end
	return {
		slot = slot,
		existing = existing,
		grid = grid,
		size = size,
		origin = origin :: { number },
		scale = scale :: number,
		palette = if existing then existing.palette else nil,
	},
		nil
end

-- Writes the (possibly emptied) grid back as a new canvases list; returns undo.
local function commitCanvas(room: any, wallIndex: number, o: Open, ctx: Ctx): Undo
	local canvases: { any } = room.canvases or {}
	local out = table.clone(canvases)
	if Canvas.isEmpty(o.grid) then
		if o.slot then
			table.remove(out, o.slot)
		end
	else
		local entry: any = {
			wallIndex = wallIndex,
			origin = { o.origin[1], o.origin[2] },
			scale = o.scale,
			pixels = Canvas.encode(o.grid),
			hidden = if o.existing then o.existing.hidden == true else false,
		}
		if o.size ~= ctx.limits.canvasSize then
			entry.size = o.size
		end
		if o.palette ~= nil and o.palette ~= ctx.decor.canvas.defaultPalette then
			entry.palette = o.palette
		end
		if o.slot then
			out[o.slot] = entry
		else
			table.insert(out, entry)
		end
	end
	local old = room.canvases
	room.canvases = out
	return function(r: any)
		r.canvases = old
	end
end

function Ops.canvas(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local decor, limits = ctx.decor, ctx.limits
	local o, why = openCanvas(room, p.wallIndex, ctx, p.op ~= "clear", nil)
	if o == nil then
		return false, why, nil
	end
	if o.existing and o.existing.hidden and p.op ~= "clear" then
		return false, "canvas_hidden", nil
	end
	local grid = o.grid
	local opts: Canvas.PaintOpts = {
		mirror = p.mirror == true,
		maxPixels = decor.canvas.maxPixelsPerOp,
		paletteSize = limits.canvasPaletteSize,
	}
	local ok, reason
	if p.op == "paint" then
		ok, reason = Canvas.paint(grid, p.pixels, opts)
	elseif p.op == "fill" then
		if p.at == nil or p.paletteIndex == nil then
			return false, "bad_request", nil
		end
		ok, reason = Canvas.fill(grid, p.at[1], p.at[2], p.paletteIndex, opts)
	elseif p.op == "stamp" then
		local stamp = if p.stampId then ctx.stamps[p.stampId] else nil
		if stamp == nil then
			return false, "no_stamp", nil
		end
		if p.at == nil then
			return false, "bad_request", nil
		end
		ok, reason = Canvas.stamp(grid, stamp, p.at[1], p.at[2], opts)
	elseif p.op == "clear" then
		Canvas.clear(grid)
		ok = true
	else
		return false, "bad_request", nil
	end
	if not ok then
		return false, reason, nil
	end
	return true, nil, commitCanvas(room, p.wallIndex, o, ctx)
end

-- Applies one CanvasBatch sub-op to `grid`; returns (ok, reason?, pixelsSpent).
local function batchOp(grid: Canvas.Grid, op: any, ctx: Ctx): (boolean, string?, number)
	local b = ctx.decor.canvas.batch
	local pal = ctx.limits.canvasPaletteSize
	if type(op) ~= "table" then
		return false, "bad_request", 0
	end
	local kind = op.op
	if kind == "paint" then
		local ok, reason = Canvas.paint(grid, op.pixels, { maxPixels = b.maxPixelsPerOp, paletteSize = pal })
		return ok, reason, if ok then #op.pixels else 0
	elseif kind == "runs" then
		if type(op.runs) == "table" and #op.runs > b.maxRunsPerOp then
			return false, "too_many_runs", 0
		end
		local ok, reason, n = Canvas.applyRuns(grid, op.runs, { paletteSize = pal })
		return ok, reason, n or 0
	elseif kind == "fill" then
		if type(op.at) ~= "table" or op.paletteIndex == nil then
			return false, "bad_request", 0
		end
		local ok, reason, n = Canvas.fill(grid, op.at[1], op.at[2], op.paletteIndex, { paletteSize = pal })
		return ok, reason, n or 0
	elseif kind == "stamp" then
		local stamp = if type(op.stampId) == "string" then ctx.stamps[op.stampId] else nil
		if stamp == nil then
			return false, "no_stamp", 0
		end
		if type(op.at) ~= "table" then
			return false, "bad_request", 0
		end
		local ok, reason = Canvas.stamp(grid, stamp, op.at[1], op.at[2], { paletteSize = pal })
		return ok, reason, if ok then #stamp.cells else 0
	elseif kind == "clear" then
		Canvas.clear(grid)
		return true, nil, 0
	end
	return false, "bad_request", 0
end

-- CanvasBatch: p = { wallIndex, ops = { op }, size?: 32|64, palette?: setId }.
-- Every op is applied to a copy in order; any failure or exceeding
-- decor.canvas.batch (maxOps, maxPixels summed over ops) rejects the whole batch.
-- One call = one Room:apply = one undo step.
function Ops.canvasBatch(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local b = ctx.decor.canvas.batch
	local ops = p.ops
	if type(ops) ~= "table" or #ops == 0 then
		return false, "no_ops", nil
	end
	if #ops > b.maxOps then
		return false, "too_many_ops", nil
	end
	if p.palette ~= nil and not Canvas.hasPaletteSet(ctx.decor.canvas, p.palette) then
		return false, "bad_palette", nil
	end
	local onlyClear = true
	for _, op in ops do
		if type(op) ~= "table" or op.op ~= "clear" then
			onlyClear = false
		end
	end
	local o, why = openCanvas(room, p.wallIndex, ctx, not onlyClear, p.size)
	if o == nil then
		return false, why, nil
	end
	if o.existing and o.existing.hidden and not onlyClear then
		return false, "canvas_hidden", nil
	end
	local grid = Canvas.clone(o.grid)
	local spent = 0
	for _, op in ops do
		local ok, reason, n = batchOp(grid, op, ctx)
		if not ok then
			return false, reason, nil
		end
		spent += n
		if spent > b.maxPixels then
			return false, "batch_budget", nil
		end
	end
	o.grid = grid
	if p.palette ~= nil then
		o.palette = p.palette
	end
	return true, nil, commitCanvas(room, p.wallIndex, o, ctx)
end

-- CanvasSetPalette: p = { wallIndex, palette }. The canvas must exist.
function Ops.canvasSetPalette(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	if not Canvas.hasPaletteSet(ctx.decor.canvas, p.palette) then
		return false, "bad_palette", nil
	end
	local o, why = openCanvas(room, p.wallIndex, ctx, false, nil)
	if o == nil then
		return false, why, nil
	end
	if o.existing.hidden then
		return false, "canvas_hidden", nil
	end
	o.palette = p.palette
	return true, nil, commitCanvas(room, p.wallIndex, o, ctx)
end

-- Number of mural-size canvases in the room (data cap: decor.canvas.maxMuralsPerRoom).
function Ops.muralCount(room: any, ctx: Ctx): number
	local n = 0
	for _, c in room.canvases or {} do
		if isMural(c, ctx) then
			n += 1
		end
	end
	return n
end

-- --------------------------------------------------------------- pipes

function Ops.pipeBounds(geo: Walls.Geometry, limits: any): Pipes.Bounds
	local k = limits.gridUnitStuds / limits.pipeGridUnitStuds
	local poly: { { number } } = {}
	for _, v in geo.polygon do
		table.insert(poly, { v[1] * k, v[2] * k })
	end
	local h = geo.height
	for _, w in geo.walls do
		h = math.max(h, w.height)
	end
	return { polygon = poly, ceilingY = math.floor(h * k) }
end

function Ops.pipe(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?, number?)
	if ctx.geometry == nil then
		return false, "no_room_bounds", nil, nil
	end
	local bounds = Ops.pipeBounds(ctx.geometry :: Walls.Geometry, ctx.limits)
	local function alloc(): number
		local u = room.nextUid
		room.nextUid += 1
		return u
	end
	local pipes = room.pipes or {}
	local cfg = ctx.decor.pipes
	local ok, reason, out, uid
	if p.op == "add" then
		if p.segment == nil then
			return false, "bad_request", nil, nil
		end
		ok, reason, out, uid =
			Pipes.add(pipes, { structureId = p.structureId, segment = p.segment }, bounds, cfg, alloc)
	elseif p.op == "remove" then
		if p.segmentUid == nil then
			return false, "bad_request", nil, nil
		end
		ok, reason, out, uid = Pipes.remove(pipes, p.segmentUid, bounds, alloc)
	elseif p.op == "set_finish" then
		if p.structureId == nil then
			return false, "bad_request", nil, nil
		end
		ok, reason, out, uid = Pipes.setFinish(pipes, p.structureId, p.finish, p.color, bounds)
	else
		return false, "bad_request", nil, nil
	end
	if not ok then
		return false, reason, nil, nil
	end
	local old = room.pipes
	room.pipes = out
	return true, nil, function(r: any)
		r.pipes = old
	end, uid
end

return Ops
