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

	ctx = { decor = data/decor.json, limits = data/limits.json,
	        stamps = { [id]: Canvas.Stamp }, catalog = Catalog | {[id]: ItemDef},
	        geometry = Walls.Geometry? }

	Canvas rules: one canvas per wall (keyed by wallIndex), created by the first
	paint/fill/stamp and auto-placed clear of doors/windows (largest scale that
	fits); at most limits.maxCanvasesPerRoom; a canvas that becomes empty is
	removed; a moderation-hidden canvas can only be cleared.
]]

local Canvas = require("./Canvas")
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
	item.light =
		Lighting.clampSettings({ color = p.color, brightness = p.brightness, range = p.range }, ctx.limits)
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
			item.light = s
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

-- --------------------------------------------------------------- canvas

function Ops.canvas(room: any, p: any, ctx: Ctx): (boolean, string?, Undo?)
	local decor, limits = ctx.decor, ctx.limits
	local wall = findWall(ctx.geometry, p.wallIndex)
	if wall == nil then
		return false, "no_wall", nil
	end
	local canvases: { any } = room.canvases or {}
	local slot: number? = nil
	for i, c in canvases do
		if c.wallIndex == p.wallIndex then
			slot = i
			break
		end
	end
	local existing = if slot then canvases[slot] else nil
	local size, gu, pal = limits.canvasSize, limits.gridUnitStuds, limits.canvasPaletteSize
	local grid: Canvas.Grid
	local origin: { number }?, scale: number?
	if existing then
		if existing.hidden and p.op ~= "clear" then
			return false, "canvas_hidden", nil
		end
		grid = Canvas.decode(existing.pixels, size, pal) or Canvas.new(size) -- corrupt: start fresh
		origin, scale = existing.origin, existing.scale
		local rect = Walls.canvasRect(existing.origin, existing.scale, size, gu)
		if not Walls.rectFits(wall, rect, decor.canvas.minUpGrid) then
			-- the wall changed under it (layout tweak): re-place it
			origin, scale = Walls.fitCanvas(wall, limits.canvasScales, size, gu, decor.canvas)
		end
	else
		if p.op == "clear" then
			return false, "no_canvas", nil
		end
		if #canvases >= limits.maxCanvasesPerRoom then
			return false, "canvas_cap", nil
		end
		origin, scale = Walls.fitCanvas(wall, limits.canvasScales, size, gu, decor.canvas)
		grid = Canvas.new(size)
	end
	if origin == nil or scale == nil then
		return false, "no_wall_space", nil
	end

	local opts: Canvas.PaintOpts =
		{ mirror = p.mirror == true, maxPixels = decor.canvas.maxPixelsPerOp, paletteSize = pal }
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

	local out = table.clone(canvases)
	if Canvas.isEmpty(grid) then
		if slot then
			table.remove(out, slot)
		end
	else
		local o = origin :: { number }
		local entry = {
			wallIndex = p.wallIndex,
			origin = { o[1], o[2] },
			scale = scale,
			pixels = Canvas.encode(grid),
			hidden = if existing then existing.hidden == true else false,
		}
		if slot then
			out[slot] = entry
		else
			table.insert(out, entry)
		end
	end
	local old = room.canvases
	room.canvases = out
	return true, nil, function(r: any)
		r.canvases = old
	end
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
