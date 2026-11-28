--!strict
--[[
	DecorTools — client controller for wall drawing, lights, finishes and the
	pipe kit. No panels here: the UI agent builds them and calls this API.

	Drawing
	  DecorTools:enterCanvas(wallIndex) -> (ok, reason?)  start drawing on that wall of the own room
	  DecorTools:exit()                                   leaves drawing OR pipe mode
	  DecorTools:setTool(t)   t = "brush" | "eraser" | "fill" | "stamp" | "line" | "rect"
	                              | "ellipse" | "spray" | "eyedropper"
	  DecorTools:setBrush(size 1..3, shape "round"|"square"?)
	  DecorTools:setShapeFilled(bool)                     rect / ellipse outline or filled
	  DecorTools:setSymmetry("none"|"horizontal"|"vertical"|"quad")
	  DecorTools:setColor(paletteIndex 1..16)   DecorTools:setMirror(bool) / :toggleMirror()  (= horizontal symmetry)
	  DecorTools:setStamp(stampId)              DecorTools:clearCanvas()
	  DecorTools:undoStroke() / :redoStroke() -> boolean   client-side stroke history (sent as CanvasBatch)
	  DecorTools:canUndoStroke() / :canRedoStroke()
	  DecorTools:setCanvasSize(32 | 64) -> (ok, reason?)  size of NEW canvases (64 needs perk mural_canvas)
	  DecorTools:setPaletteSet(id) -> (ok, reason?)       one of :paletteSets(); also re-colours the current canvas
	  DecorTools:paletteSets() -> { {id, name, colors} }  DecorTools:palette() -> { hex } (current set)
	  DecorTools:stamps() -> { {id, name, w, h} }
	  DecorTools:setPerks({ mural_canvas?, light_anim? })  UI hint; server decides (default optimistic)
	Lights & finishes (each returns the server OpResult; call from a coroutine/UI callback)
	  DecorTools:setLight(uid, {color, brightness, range})
	  DecorTools:setLightTemperature(uid, t 0..1)   keeps brightness/range
	  DecorTools:setLightFx(uid, anim, animSpeed?)  "none"|"flicker"|"pulse"|"chase"|"twinkle", 0.25..4
	  DecorTools:setWallFinish(wallIndex, finish)   DecorTools:setFloorFinish(finish)
	  DecorTools:setWallFinish2(wallIndex, patch, scope "one"|"all"?)   wave-2 fields (see Finishes)
	  DecorTools:setFloorFinish2(patch)                                 patterns + inlay border
	  DecorTools:setAmbient({timeOfDay, preset})    DecorTools:applyPreset(name)
	  DecorTools:pipeOp(PipeOpRequest)
	Windows & patterns (wave 3)
	  DecorTools:setWindowFinish(slot, finish) -> OpResult    finish = WindowFinish (style, glass, frameColor, ...)
	  DecorTools:windowSlots() -> { {slot, kind "wall"|"ceiling", wallIndex?, finish} }  own room, current finishes
	  DecorTools:windowStyles() -> { {id, name, ceilingOnly} }   DecorTools:glassTypes() -> { {id, label} }
	  DecorTools:windowTreatments() -> { string }
	  DecorTools:setSlotPattern(uid, slot, pattern | "none", color?, scale?) -> OpResult
	Pipe kit
	  DecorTools:enterPipes() -> (ok, reason?)      ghost segment follows the pointer, snaps to open ports
	  DecorTools:pipeSetKind(kind)                  straight | elbow | tee | cross | valve | end_cap | bracket | board
	  DecorTools:pipeRotate(axis "x"|"y"|"z")       DecorTools:pipeSetLength(n) / :pipeLength(delta)
	  DecorTools:pipeSetMode("place" | "remove")    tap places the ghost / removes the tapped segment
	  DecorTools:pipePlace() -> OpResult            place the current ghost (also on tap)
	  DecorTools:pipeFinish(finish?, color?, structureId?) -> OpResult  (default: last touched structure)
	  DecorTools:pipeState() -> { active, kind, rotation, length, mode, valid, snapped, reason, structureId }
	Swatches
	  DecorTools:pushRecentColor(hex) / :recentColors() / :palettes()
	State
	  DecorTools:setRoom(roomState)  (also fed by RoomAssigned)   DecorTools:setRoomModel(model)
	  DecorTools:getState() -> { active, mode, wallIndex, tool, color, mirror, symmetry, brushSize,
	                              brushShape, filled, stampId, paletteId, canvasSize }
	Signals: Changed(state), OpFailed(remote, reason), CanvasChanged(wallIndex), PipeChanged(pipeState)

	Strokes are applied locally at once with the same pure Decor/Ops code as
	the server (Ops.canvasBatch) and sent as CanvasBatch calls (≤ 32 ops,
	≤ decor.canvas.batch.maxPixels), flushed every FLUSH_SECONDS or at stroke
	end, sequentially. A rejected op triggers RequestResync.

	Decor LOD (wave 4): Render.setDetail("low"|"med"|"high") follows the graphics
	quality level, rechecked every 5 s; tours and photo mode pass opts.detail.

	Light animation: ONE RunService loop drives every Light tagged
	Render.ANIM_TAG (set by Decor/Render.lightFor), using the pure LightFx and
	server time so all clients agree. The step interval rises on low graphics
	quality (decor.lighting.fx.stepSeconds).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorShared = Shared:WaitForChild("Decor")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Canvas = require(DecorShared:WaitForChild("Canvas")) :: any
local Finishes = require(DecorShared:WaitForChild("Finishes")) :: any
local Lighting = require(DecorShared:WaitForChild("Lighting")) :: any
local LightFx = require(DecorShared:WaitForChild("LightFx")) :: any
local Ops = require(DecorShared:WaitForChild("Ops")) :: any
local PipeTool = require(DecorShared:WaitForChild("PipeTool")) :: any
local Pipes = require(DecorShared:WaitForChild("Pipes")) :: any
local Render = require(DecorShared:WaitForChild("Render")) :: any
local Strokes = require(DecorShared:WaitForChild("Strokes")) :: any
local Tools = require(DecorShared:WaitForChild("Tools")) :: any
local Walls = require(DecorShared:WaitForChild("Walls")) :: any
local Windows = require(DecorShared:WaitForChild("Windows")) :: any
local Net = require(script.Parent.Parent:WaitForChild("Net")) :: any

local FLUSH_SECONDS = 0.25 -- ≤ 4 CanvasBatch/s, under its 5/s refill
local RENDER_SECONDS = 0.1

local TOOLS: { [string]: boolean } = {
	brush = true,
	eraser = true,
	fill = true,
	stamp = true,
	line = true,
	rect = true,
	ellipse = true,
	spray = true,
	eyedropper = true,
}
local DRAG_TOOLS: { [string]: boolean } = { brush = true, eraser = true, spray = true }
local SHAPE_TOOLS: { [string]: boolean } = { line = true, rect = true, ellipse = true }

local DecorTools = {
	Priority = 70,
	Changed = Signal.new(),
	OpFailed = Signal.new(),
	CanvasChanged = Signal.new(),
	PipeChanged = Signal.new(),
}

local decor: any, limits: any
local windowsCfg: any
local stamps: { [string]: any } = {}
local room: any = nil
local roomModel: Instance? = nil
local recent: { string } = {}
local perks: { [string]: boolean } = { mural_canvas = true, light_anim = true }

local state = {
	active = false,
	mode = "none", -- "none" | "canvas" | "pipes"
	wallIndex = 0,
	tool = "brush",
	color = 1,
	mirror = false,
	symmetry = "none",
	brushSize = 1,
	brushShape = "round",
	filled = false,
	stampId = nil :: string?,
	paletteId = "classic",
	canvasSize = 32,
}

local history: any = nil
local pendingOps: { any } = {}
local lastFlush = 0
local sendQueue: { any } = {}
local sending = false
local InputCtl: any = nil -- Input controller (touch count + PointerCancel), from the registry
local function multiTouch(): boolean
	return InputCtl ~= nil and type(InputCtl.touchCount) == "function" and InputCtl:touchCount() >= 2
end
local gesture: any = nil -- { before = Grid?, last = {x,y}?, anchor = {x,y}?, prevTool = string? }
local sprayCount = 0
local prevTool: string? = nil
local pointer: Vector2? = nil -- last pointer position (InputObject space), for the pipe ghost
local dirty = false
local lastRender = 0
local canvasPart: BasePart? = nil
local connections: { RBXScriptConnection } = {}

local function emit()
	DecorTools.Changed:fire(table.clone(state))
end

local function ctx(): any
	return {
		decor = decor,
		limits = limits,
		stamps = stamps,
		catalog = Config.items(),
		geometry = if room then Walls.resolve(room, nil, Config.templates(), limits) else nil,
		perks = perks,
	}
end

local function resync()
	task.spawn(function()
		local r = Net.invoke("RequestResync", {})
		local fresh = if type(r) == "table" and r.ownerUserId
			then r
			elseif type(r) == "table" then r.room
			else nil
		if fresh then
			DecorTools:setRoom(fresh)
		end
	end)
end

local function pumpQueue()
	if sending then
		return
	end
	sending = true
	task.spawn(function()
		while #sendQueue > 0 do
			local job = table.remove(sendQueue, 1)
			local result = Net.invoke(job.remote, job.payload)
			if type(result) ~= "table" or not result.ok then
				local reason = if type(result) == "table" then result.reason else "network_error"
				DecorTools.OpFailed:fire(job.remote, reason)
				table.clear(sendQueue)
				if history then
					Strokes.forgetWall(history, job.payload.wallIndex or 0)
				end
				resync()
			end
		end
		sending = false
	end)
end

local function send(remote: string, payload: any)
	table.insert(sendQueue, { remote = remote, payload = payload })
	pumpQueue()
end

-- ------------------------------------------------------------ canvas helpers

local function currentCanvas(): any
	if room == nil then
		return nil
	end
	for _, c in room.canvases or {} do
		if c.wallIndex == state.wallIndex then
			return c
		end
	end
	return nil
end

local function canvasSize(): number
	local c = currentCanvas()
	if c then
		return Canvas.sizeOf(c, decor.canvas.sizes, limits.canvasSize)
	end
	return state.canvasSize
end

local function currentGrid(): any
	local c = currentCanvas()
	if c == nil then
		return nil
	end
	local n = canvasSize()
	return Canvas.decode(c.pixels, n, limits.canvasPaletteSize)
end

local function batchPayload(ops: { any }, sizeOverride: number?): any
	local c = currentCanvas()
	return {
		wallIndex = state.wallIndex,
		ops = ops,
		size = sizeOverride or canvasSize(),
		palette = if c
			then c.palette
			else (if state.paletteId ~= decor.canvas.defaultPalette then state.paletteId else nil),
	}
end

-- Applies ops to the local mirror (same code as the server). Returns ok.
local function applyLocal(ops: { any }, sizeOverride: number?): boolean
	if room == nil or #ops == 0 then
		return false
	end
	local ok, reason = Ops.canvasBatch(room, batchPayload(ops, sizeOverride), ctx())
	if not ok then
		DecorTools.OpFailed:fire("CanvasBatch", reason)
		return false
	end
	dirty = true
	return true
end

-- Splits ops into server-sized batches and queues them.
local function sendOps(ops: { any })
	local b = decor.canvas.batch
	local batch: { any } = {}
	local px = 0
	local function cost(op: any): number
		if op.op == "paint" then
			return #op.pixels
		elseif op.op == "runs" then
			local n = 0
			for _, r in op.runs do
				n += r[3]
			end
			return n
		end
		return canvasSize() * canvasSize() -- fill/stamp: assume worst case so a batch never overflows
	end
	for _, op in ops do
		local c = math.min(cost(op), b.maxPixels)
		if #batch > 0 and (#batch >= b.maxOps or px + c > b.maxPixels) then
			send("CanvasBatch", batchPayload(batch))
			batch, px = {}, 0
		end
		table.insert(batch, op)
		px += c
	end
	if #batch > 0 then
		send("CanvasBatch", batchPayload(batch))
	end
end

local function flush()
	lastFlush = os.clock()
	if #pendingOps == 0 or not state.active then
		return
	end
	local ops = pendingOps
	pendingOps = {}
	sendOps(ops)
end

-- pixels -> local apply + pending ops (chunks of maxPixelsPerOp)
local function commitPixels(pixels: { { number } })
	if #pixels == 0 then
		return
	end
	local per = decor.canvas.batch.maxPixelsPerOp
	local ops: { any } = {}
	for i = 1, #pixels, per do
		local chunk = table.move(pixels, i, math.min(#pixels, i + per - 1), 1, {})
		table.insert(ops, { op = "paint", pixels = chunk })
	end
	if applyLocal(ops) then
		for _, op in ops do
			table.insert(pendingOps, op)
		end
		if #pendingOps >= decor.canvas.batch.maxOps then
			flush()
		end
	end
end

local function commitOps(ops: { any })
	if applyLocal(ops) then
		for _, op in ops do
			table.insert(pendingOps, op)
		end
		flush()
	end
end

-- ------------------------------------------------------------ geometry / render

local function wallPanels(wallIndex: number): { BasePart }
	local out: { BasePart } = {}
	local root: Instance = roomModel or workspace
	local me = Players.LocalPlayer.UserId
	for _, d in root:GetDescendants() do
		if
			d:IsA("BasePart")
			and d:GetAttribute("DecorWallIndex") == wallIndex
			and d.Name ~= ("Canvas" .. wallIndex)
		then
			local owner = d:GetAttribute("DecorOwner")
			if owner == nil or owner == me then
				table.insert(out, d)
			end
		end
	end
	return out
end

-- Where the canvas for the active wall is (or would be created): origin, scale.
local function targetRect(): ({ number }?, number?)
	local c = currentCanvas()
	if c then
		return c.origin, c.scale
	end
	local geo = ctx().geometry
	if geo == nil then
		return nil, nil
	end
	for _, w in geo.walls do
		if w.index == state.wallIndex then
			return Walls.fitCanvas(
				w,
				limits.canvasScales,
				state.canvasSize,
				limits.gridUnitStuds,
				decor.canvas
			)
		end
	end
	return nil, nil
end

local function renderCanvas(previewPixels: { { number } }?)
	dirty = false
	lastRender = os.clock()
	local panels = wallPanels(state.wallIndex)
	if #panels == 0 then
		return
	end
	local c = currentCanvas()
	if previewPixels and #previewPixels > 0 and room then
		-- render a throw-away copy with the shape preview painted in
		local copy = table.clone(room)
		copy.canvases = table.clone(room.canvases or {})
		local okPrev =
			Ops.canvasBatch(copy, batchPayload({ { op = "paint", pixels = previewPixels } }), ctx())
		if okPrev then
			for _, pc in copy.canvases do
				if pc.wallIndex == state.wallIndex then
					c = pc
				end
			end
		end
	end
	if c then
		canvasPart = Render.canvas(c, panels[1], false)
	elseif canvasPart then
		canvasPart:Destroy()
		canvasPart = nil
	end
	DecorTools.CanvasChanged:fire(state.wallIndex)
end

local function pixelAt(screen: Vector2): { number }?
	local camera = workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local panels = wallPanels(state.wallIndex)
	if #panels == 0 then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = panels
	local ray = camera:ScreenPointToRay(screen.X, screen.Y)
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	if hit == nil then
		return nil
	end
	local origin, scale = targetRect()
	if origin == nil or scale == nil then
		return nil
	end
	local part = hit.Instance :: BasePart
	local localPos = part.CFrame:PointToObjectSpace(hit.Position)
	local along = ((part:GetAttribute("AlongStart") :: number?) or 0) + (part.Size.X / 2 - localPos.X)
	local up = ((part:GetAttribute("Bottom") :: number?) or 0) + (localPos.Y + part.Size.Y / 2)
	local gu = limits.gridUnitStuds
	local n = canvasSize()
	local x = math.floor((along - origin[1] * gu) / scale)
	local yFromBottom = math.floor((up - origin[2] * gu) / scale)
	local y = n - 1 - yFromBottom
	if x < 0 or y < 0 or x >= n or y >= n then
		return nil
	end
	return { x, y }
end

-- ------------------------------------------------------------ gestures

local function paintIndex(): number
	return if state.tool == "eraser" then 0 else state.color
end

local function changesFor(points: { { number } }, index: number): { { number } }
	local n = canvasSize()
	local pts = Tools.symmetry(Tools.clip(points, n), state.symmetry, n)
	local grid = currentGrid() or Canvas.new(n)
	return Tools.changes(grid, pts, index)
end

local function shapePoints(a: { number }, b: { number }): { { number } }
	local pts
	if state.tool == "line" then
		pts = Tools.line(a[1], a[2], b[1], b[2])
	elseif state.tool == "rect" then
		pts = Tools.rect(a[1], a[2], b[1], b[2], state.filled)
	else
		pts = Tools.ellipse(a[1], a[2], b[1], b[2], state.filled)
	end
	return Tools.stamp(
		pts,
		if state.filled and state.tool ~= "line" then 1 else state.brushSize,
		state.brushShape
	)
end

local function beginGesture()
	gesture = { before = currentGrid(), size = canvasSize() }
end

local function endGesture()
	flush()
	if gesture and history then
		local n = gesture.size
		local changes = Strokes.diff(gesture.before, currentGrid(), n)
		Strokes.push(history, state.wallIndex, n, changes)
		emit()
	end
	gesture = nil
end

local function dragTo(p: { number })
	local from = gesture.last or p
	gesture.last = p
	local pts: { { number } }
	if state.tool == "spray" then
		sprayCount += 1
		local radii = decor.canvas.tools.sprayRadius
		pts =
			Tools.spray(p[1], p[2], radii[state.brushSize] or 2, decor.canvas.tools.sprayDensity, sprayCount)
	else
		pts = Tools.stamp(Tools.line(from[1], from[2], p[1], p[2]), state.brushSize, state.brushShape)
	end
	commitPixels(changesFor(pts, paintIndex()))
end

local function tap(p: { number })
	flush() -- keep op order: earlier stroke pixels go first
	local n = canvasSize()
	local pts = Tools.symmetry({ p }, state.symmetry, n)
	if state.tool == "eyedropper" then
		local grid = currentGrid()
		local idx = grid and Tools.eyedropper(grid, p[1], p[2])
		if idx and idx > 0 then
			state.color = idx
		end
		state.tool = prevTool or "brush"
		emit()
		return
	end
	local ops: { any } = {}
	if state.tool == "fill" then
		for _, q in pts do
			table.insert(ops, { op = "fill", at = q, paletteIndex = state.color })
		end
	elseif state.tool == "stamp" and state.stampId then
		for _, q in pts do
			table.insert(ops, { op = "stamp", at = q, stampId = state.stampId })
		end
	end
	if #ops > 0 then
		beginGesture()
		commitOps(ops)
		endGesture()
	end
end

local function isPointer(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local function isMove(input: InputObject): boolean
	local t = input.UserInputType
	return t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch
end

local function onCanvasBegan(input: InputObject)
	local p = pixelAt(Vector2.new(input.Position.X, input.Position.Y))
	if p == nil then
		return
	end
	if DRAG_TOOLS[state.tool] then
		beginGesture()
		gesture.dragging = true
		dragTo(p)
	elseif SHAPE_TOOLS[state.tool] then
		beginGesture()
		gesture.dragging = true
		gesture.anchor = p
		gesture.last = p
		renderCanvas(changesFor(shapePoints(p, p), paintIndex()))
	else
		tap(p)
	end
end

local function onCanvasChanged(input: InputObject)
	if gesture == nil or not gesture.dragging or not isMove(input) then
		return
	end
	local p = pixelAt(Vector2.new(input.Position.X, input.Position.Y))
	if SHAPE_TOOLS[state.tool] then
		if p then
			gesture.last = p
			renderCanvas(changesFor(shapePoints(gesture.anchor, p), paintIndex()))
		end
	elseif p then
		dragTo(p)
	else
		gesture.last = nil -- left the canvas: don't bridge the gap
	end
end

local function onCanvasEnded(input: InputObject)
	if gesture == nil or not gesture.dragging or not isPointer(input) then
		return
	end
	if SHAPE_TOOLS[state.tool] and gesture.anchor and gesture.last then
		commitPixels(changesFor(shapePoints(gesture.anchor, gesture.last), paintIndex()))
	end
	endGesture()
	dirty = true
end

-- ------------------------------------------------------------ pipe tool

local pipe = {
	kind = "straight",
	rotation = { 0, 0, 0 },
	length = 2,
	mode = "place",
	placement = nil :: any,
	lastKey = "",
	structureId = nil :: number?,
	cursor = nil :: any,
}

local function pipeState(): any
	local p = pipe.placement
	return {
		active = state.mode == "pipes",
		kind = pipe.kind,
		rotation = table.clone(pipe.rotation),
		length = pipe.length,
		mode = pipe.mode,
		valid = p ~= nil and p.valid == true,
		snapped = p ~= nil and p.snapped == true,
		reason = p and p.reason,
		structureId = pipe.structureId,
	}
end

local function clearGhost()
	local root = roomModel
	local g = root and root:FindFirstChild("PipesGhost")
	if g then
		g:Destroy()
	end
	pipe.lastKey = ""
end

local function pipeBounds(): any
	local geo = ctx().geometry
	return if geo then Ops.pipeBounds(geo, limits) else nil
end

local function roomRoot(): CFrame
	local m = roomModel
	if m and m:IsA("Model") then
		return m:GetPivot()
	end
	return CFrame.identity
end

-- Pointer -> pipe cell. `inside` = the cell of the hit surface itself (remove),
-- else the free cell in front of it (place).
local function pipeCellAt(screen: Vector2, inside: boolean): any
	local camera = workspace.CurrentCamera
	local m = roomModel
	if camera == nil or m == nil then
		return nil
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { m }
	local ray = camera:ScreenPointToRay(screen.X, screen.Y)
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	if hit == nil then
		return nil -- ghost parts are CanQuery = false, so they are never hit
	end
	local u = limits.pipeGridUnitStuds
	local root = roomRoot()
	local lp = root:PointToObjectSpace(hit.Position)
	local ln = root:VectorToObjectSpace(hit.Normal)
	local push = if inside then -0.5 else 0.5
	local q = lp + ln * (u * push)
	return { x = math.floor(q.X / u), y = math.floor(q.Y / u), z = math.floor(q.Z / u) }
end

local function updateGhost()
	if state.mode ~= "pipes" or room == nil or pipe.mode ~= "place" then
		return
	end
	local screen = pointer
	if screen == nil then
		return
	end
	local cursor = pipeCellAt(screen, false)
	if cursor == nil then
		return
	end
	local bounds = pipeBounds()
	if bounds == nil then
		return
	end
	local ghost = PipeTool.ghost(pipe.kind, pipe.rotation, pipe.length)
	local placement =
		PipeTool.place(room.pipes or {}, ghost, cursor, bounds, decor.pipes, decor.pipes.tool.snapRadius)
	local s = placement.segment
	local key =
		`{s.kind}|{s.cell.x},{s.cell.y},{s.cell.z}|{table.concat(s.rotation, ",")}|{s.length or 0}|{placement.valid}`
	pipe.placement = placement
	if key == pipe.lastKey then
		return
	end
	pipe.lastKey = key
	local m = roomModel
	if m then
		local tool = decor.pipes.tool
		local folder = Render.pipes({
			id = "Ghost",
			segments = { { uid = 0, kind = s.kind, cell = s.cell, rotation = s.rotation, length = s.length } },
			finish = decor.pipes.defaultFinish,
			color = if placement.valid then tool.ghostColor else tool.badColor,
			anchored = true,
		}, m)
		for _, part in folder:GetDescendants() do
			if part:IsA("BasePart") then
				part.Transparency = tool.ghostTransparency
				part.CanQuery = false
				part.CanCollide = false
			end
		end
	end
	DecorTools.PipeChanged:fire(pipeState())
end

local function pipeInvoke(req: any): any
	local result = Net.invoke("PipeOp", req)
	if type(result) ~= "table" or not result.ok then
		DecorTools.OpFailed:fire("PipeOp", if type(result) == "table" then result.reason else "network_error")
	end
	pipe.lastKey = ""
	return result
end

local function onPipeBegan(input: InputObject)
	if pipe.mode == "remove" then
		local cell = pipeCellAt(Vector2.new(input.Position.X, input.Position.Y), true)
		local segUid, structureId = nil, nil
		if cell and room then
			segUid, structureId = PipeTool.segmentAt(room.pipes or {}, cell)
		end
		if segUid then
			pipe.structureId = structureId
			task.spawn(pipeInvoke, PipeTool.removeRequest(segUid))
		end
	else
		-- touch has no hover: aim the ghost at the tap, then place it
		pointer = Vector2.new(input.Position.X, input.Position.Y)
		pipe.lastKey = ""
		updateGhost()
		task.spawn(function()
			DecorTools:pipePlace()
		end)
	end
end

-- ------------------------------------------------------------ input binding

local function bindInput()
	table.insert(
		connections,
		UserInputService.InputBegan:Connect(function(input, processed)
			if processed or not state.active or not isPointer(input) then
				return
			end
			-- Two fingers belong to the camera (pinch/pan/twist), never to the brush.
			if multiTouch() then
				return
			end
			if state.mode == "canvas" then
				onCanvasBegan(input)
			elseif state.mode == "pipes" then
				onPipeBegan(input)
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputChanged:Connect(function(input)
			if isMove(input) then
				pointer = Vector2.new(input.Position.X, input.Position.Y)
			end
			if state.mode == "canvas" and not multiTouch() then
				onCanvasChanged(input)
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputEnded:Connect(function(input)
			if state.mode == "canvas" then
				onCanvasEnded(input)
			end
		end)
	)
	table.insert(
		connections,
		RunService.Heartbeat:Connect(function()
			local now = os.clock()
			if state.mode == "canvas" then
				if #pendingOps > 0 and now - lastFlush >= FLUSH_SECONDS then
					flush()
				end
				if dirty and now - lastRender >= RENDER_SECONDS and not (gesture and gesture.anchor) then
					renderCanvas()
				end
			elseif state.mode == "pipes" then
				updateGhost()
			end
		end)
	)
end

-- A one-finger stroke that turns into a two-finger camera gesture: shape
-- previews are dropped (nothing was sent yet); brush strokes already painted
-- are committed as one undo step so the player can undo them.
local function onPointerCancel()
	if gesture == nil or state.mode ~= "canvas" then
		return
	end
	if SHAPE_TOOLS[state.tool] then
		gesture = nil
		renderCanvas()
	else
		endGesture()
	end
end

local function unbindInput()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
end

local function activate(mode: string)
	if state.active and state.mode ~= mode then
		DecorTools:exit()
	end
	state.mode = mode
	if not state.active then
		state.active = true
		bindInput()
	end
end

-- ------------------------------------------------------------ light animation loop

local lightIndex: { [Instance]: number } = {}
local lightsDirty = true

local function qualityLevel(): number
	local ok, level = pcall(function()
		local ugs = UserSettings():GetService("UserGameSettings")
		return (ugs.SavedQualityLevel :: any).Value
	end)
	if ok and type(level) == "number" and level > 0 then
		return level
	end
	return 10 -- "Automatic" (0) or unavailable: treat as high
end

-- Wave 4: decor LOD follows the same quality thresholds as the light step rate
-- (data/decor.json lighting.fx low/mediumQualityLevel). New renders pick it up.
local function detailFor(level: number): string
	local fx = decor.lighting.fx
	if level <= fx.lowQualityLevel then
		return "low"
	elseif level <= fx.mediumQualityLevel then
		return "med"
	end
	return "high"
end

local function rebuildLightIndex()
	lightsDirty = false
	table.clear(lightIndex)
	local byRoom: { [Instance]: { Instance } } = {}
	for _, l in CollectionService:GetTagged(Render.ANIM_TAG) do
		local r: Instance = l
		local cur: Instance? = l.Parent
		while cur do
			if cur:GetAttribute("TemplateId") ~= nil then
				r = cur
				break
			end
			cur = cur.Parent
		end
		byRoom[r] = byRoom[r] or {}
		table.insert(byRoom[r], l)
	end
	for _, list in byRoom do
		table.sort(list, function(a: Instance, b: Instance): boolean
			return ((a:GetAttribute("AnimSeed") :: number?) or 0)
				< ((b:GetAttribute("AnimSeed") :: number?) or 0)
		end)
		for i, l in list do
			lightIndex[l] = i - 1
		end
	end
end

local function startLightLoop()
	local fx = decor.lighting.fx
	CollectionService:GetInstanceAddedSignal(Render.ANIM_TAG):Connect(function()
		lightsDirty = true
	end)
	CollectionService:GetInstanceRemovedSignal(Render.ANIM_TAG):Connect(function(l: Instance)
		lightsDirty = true
		if l:IsA("Light") then
			local base = l:GetAttribute("BaseBrightness")
			if type(base) == "number" then
				l.Brightness = base
			end
		end
	end)
	local acc = 0
	local step = LightFx.stepSeconds(qualityLevel(), fx)
	Render.setDetail(detailFor(qualityLevel()))
	local sinceQuality = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		sinceQuality += dt
		if sinceQuality > 5 then
			sinceQuality = 0
			step = LightFx.stepSeconds(qualityLevel(), fx)
			Render.setDetail(detailFor(qualityLevel()))
		end
		if acc < step then
			return
		end
		acc = 0
		local tagged = CollectionService:GetTagged(Render.ANIM_TAG)
		if #tagged == 0 then
			return
		end
		if lightsDirty then
			rebuildLightIndex()
		end
		local t = workspace:GetServerTimeNow()
		for _, l in tagged do
			if l:IsA("Light") then
				local base = l:GetAttribute("BaseBrightness")
				if type(base) == "number" then
					local f = LightFx.factor(
						l:GetAttribute("Anim"),
						l:GetAttribute("AnimSpeed"),
						t,
						(l:GetAttribute("AnimSeed") :: number?) or 0,
						lightIndex[l] or 0,
						fx.minFactor
					)
					l.Brightness = base * f
				end
			end
		end
	end)
end

-- ------------------------------------------------------------ public API

function DecorTools:Init(registry: any)
	InputCtl = registry and registry.Input
	if InputCtl and InputCtl.PointerCancel then
		InputCtl.PointerCancel:connect(onPointerCancel)
	end
	decor = Config.get("decor")
	limits = Config.get("limits")
	windowsCfg = Config.get("windows")
	Lighting.configure(decor, limits)
	stamps = Canvas.loadStamps(Config.stamps(), decor.canvas.stampMaxSize, limits.canvasPaletteSize)
	history = Strokes.new(decor.canvas.tools.historyDepth)
	state.paletteId = decor.canvas.defaultPalette
	state.canvasSize = limits.canvasSize
end

function DecorTools:Start()
	Net.on("RoomAssigned", function(r: any)
		DecorTools:setRoom(r)
	end)
	startLightLoop()
end

function DecorTools:setRoom(r: any)
	if room and r and room.ownerUserId ~= r.ownerUserId and history then
		Strokes.clear(history)
	end
	room = r
	if state.active then
		dirty = true
		pipe.lastKey = ""
	end
end

function DecorTools:setRoomModel(model: Instance?)
	roomModel = model
end

function DecorTools:setPerks(map: { [string]: boolean })
	for k, v in map do
		perks[k] = v == true
	end
end

function DecorTools:getState(): any
	return table.clone(state)
end

function DecorTools:enterCanvas(wallIndex: number): (boolean, string?)
	if room == nil then
		return false, "no_room"
	end
	if state.mode == "pipes" then
		DecorTools:exit()
	end
	flush()
	local prev = state.wallIndex
	state.wallIndex = wallIndex
	local origin = targetRect()
	if origin == nil then
		state.wallIndex = prev
		return false, "no_wall_space"
	end
	local c = currentCanvas()
	if c == nil and #(room.canvases or {}) >= limits.maxCanvasesPerRoom then
		state.wallIndex = prev
		return false, "canvas_cap"
	end
	if c then
		state.paletteId = c.palette or decor.canvas.defaultPalette
	end
	activate("canvas")
	renderCanvas()
	emit()
	return true, nil
end

function DecorTools:exit()
	if not state.active then
		return
	end
	if state.mode == "canvas" then
		if gesture then
			endGesture()
		end
		flush()
	elseif state.mode == "pipes" then
		clearGhost()
		pipe.placement = nil
	end
	state.active = false
	state.mode = "none"
	unbindInput()
	emit()
	DecorTools.PipeChanged:fire(pipeState())
end

function DecorTools:setTool(tool: string)
	if TOOLS[tool] then
		if gesture then
			endGesture()
		end
		if tool == "eyedropper" and state.tool ~= "eyedropper" then
			prevTool = state.tool -- returned to after one pick
		end
		state.tool = tool
		emit()
	end
end

function DecorTools:setBrush(size: number, shape: string?)
	if type(size) == "number" then
		state.brushSize = math.clamp(math.floor(size), 1, 3)
	end
	if shape == "round" or shape == "square" then
		state.brushShape = shape
	end
	emit()
end

function DecorTools:setShapeFilled(on: boolean)
	state.filled = on == true
	emit()
end

function DecorTools:setSymmetry(mode: string)
	if table.find(Tools.SYMMETRY, mode) then
		flush()
		state.symmetry = mode
		state.mirror = mode == "horizontal" or mode == "quad"
		emit()
	end
end

function DecorTools:setColor(i: number)
	if type(i) == "number" and i % 1 == 0 and i >= 1 and i <= limits.canvasPaletteSize then
		state.color = i
		emit()
	end
end

function DecorTools:setMirror(on: boolean)
	DecorTools:setSymmetry(if on then "horizontal" else "none")
end

function DecorTools:toggleMirror()
	DecorTools:setMirror(not state.mirror)
end

function DecorTools:setStamp(id: string?)
	if id == nil or stamps[id] then
		state.stampId = id
		if id then
			state.tool = "stamp"
		end
		emit()
	end
end

function DecorTools:clearCanvas()
	if not state.active or state.mode ~= "canvas" or currentCanvas() == nil then
		return
	end
	flush()
	beginGesture()
	commitOps({ { op = "clear" } })
	endGesture()
end

local function replay(which: string): boolean
	if history == nil or not state.active or state.mode ~= "canvas" then
		return false
	end
	local stroke = if which == "before" then Strokes.undo(history) else Strokes.redo(history)
	if stroke == nil then
		return false
	end
	flush()
	local prevWall = state.wallIndex
	state.wallIndex = stroke.wallIndex
	for _, ops in Strokes.batches(stroke, which, decor.canvas.batch) do
		if applyLocal(ops, stroke.size) then
			send("CanvasBatch", batchPayload(ops, stroke.size))
		end
	end
	state.wallIndex = prevWall
	dirty = true
	emit()
	return true
end

function DecorTools:undoStroke(): boolean
	return replay("before")
end

function DecorTools:redoStroke(): boolean
	return replay("after")
end

function DecorTools:canUndoStroke(): boolean
	return history ~= nil and Strokes.canUndo(history)
end

function DecorTools:canRedoStroke(): boolean
	return history ~= nil and Strokes.canRedo(history)
end

function DecorTools:setCanvasSize(size: number): (boolean, string?)
	if not table.find(decor.canvas.sizes, size) then
		return false, "bad_size"
	end
	if size >= decor.canvas.muralSize and perks[decor.canvas.muralPerk] == false then
		return false, "perk_required"
	end
	local c = state.active and currentCanvas()
	if c and Canvas.sizeOf(c, decor.canvas.sizes, limits.canvasSize) ~= size then
		return false, "clear_first"
	end
	state.canvasSize = size
	emit()
	return true, nil
end

function DecorTools:setPaletteSet(id: string): (boolean, string?)
	if not Canvas.hasPaletteSet(decor.canvas, id) then
		return false, "bad_palette"
	end
	state.paletteId = id
	local c = state.active and state.mode == "canvas" and currentCanvas()
	if c and c.palette ~= id and room then
		local payload = { wallIndex = state.wallIndex, palette = id }
		local ok, reason = Ops.canvasSetPalette(room, payload, ctx())
		if not ok then
			return false, reason
		end
		dirty = true
		flush()
		send("CanvasSetPalette", payload)
	end
	emit()
	return true, nil
end

function DecorTools:paletteSets(): { any }
	local out = {}
	for _, s in decor.canvas.paletteSets do
		table.insert(out, { id = s.id, name = s.name, colors = table.clone(s.colors) })
	end
	return out
end

function DecorTools:stamps(): { any }
	local out = {}
	for id, s in stamps do
		table.insert(out, { id = id, name = (Config.stamps()[id] or {}).name or id, w = s.w, h = s.h })
	end
	table.sort(out, function(a: any, b: any): boolean
		return a.id < b.id
	end)
	return out
end

function DecorTools:palette(): { string }
	local c = state.active and currentCanvas()
	local colors = Canvas.paletteSet(decor.canvas, if c then c.palette else state.paletteId)
	return table.clone(colors)
end

-- Lights & finishes: thin invokes. Callers update their own mirror via setRoom/resync.
function DecorTools:setLight(uid: number, settings: any): any
	local s = Lighting.clampSettings(settings, limits)
	return Net.invoke("SetLight", { uid = uid, color = s.color, brightness = s.brightness, range = s.range })
end

function DecorTools:setLightTemperature(uid: number, t: number): any
	local item = room and room.items[uid]
	local def = item and Config.items()[item.itemId]
	local cur = (item and Lighting.settingsFor(item, def))
		or { color = "#FFFFFF", brightness = limits.lightBrightness[2] / 2, range = limits.lightRange[2] / 2 }
	return DecorTools:setLight(uid, {
		color = Lighting.temperatureToHex(t, decor.lighting.temperatureStops),
		brightness = cur.brightness,
		range = cur.range,
	})
end

function DecorTools:setLightFx(uid: number, anim: string, animSpeed: number?): any
	local okAnim, speed, reason = LightFx.validate({ anim = anim, animSpeed = animSpeed }, decor.lighting.fx)
	if okAnim == nil then
		return { ok = false, reason = reason }
	end
	return Net.invoke(
		"SetLightFx",
		{ uid = uid, anim = anim, animSpeed = if anim == "none" then nil else speed }
	)
end

function DecorTools:setWallFinish(wallIndex: number, finish: any): any
	return Net.invoke("SetWallFinish", { wallIndex = wallIndex, finish = finish })
end

function DecorTools:setWallFinish2(wallIndex: number, patch: any, scope: string?): any
	return Net.invoke("SetWallFinish2", { wallIndex = wallIndex, finish = patch, scope = scope })
end

function DecorTools:setFloorFinish(finish: any): any
	return Net.invoke("SetFloorFinish", { finish = finish })
end

function DecorTools:setFloorFinish2(patch: any): any
	return Net.invoke("SetFloorFinish2", { finish = patch })
end

function DecorTools:setAmbient(settings: any): any
	local result = Net.invoke("SetAmbient", { timeOfDay = settings.timeOfDay, preset = settings.preset })
	if type(result) == "table" and result.ok then
		Render.ambient(settings) -- Lighting is client-local: show own room's ambient
	end
	return result
end

function DecorTools:applyPreset(name: string): any
	local preset = decor.lighting.presets[name]
	if preset == nil then
		return { ok = false, reason = "bad_preset" }
	end
	local tod = preset.timeOfDay or (room and room.ambient and room.ambient.timeOfDay) or 14
	return DecorTools:setAmbient({ timeOfDay = tod, preset = name })
end

function DecorTools:pipeOp(req: any): any
	return Net.invoke("PipeOp", req)
end

-- ------------------------------------------------------------ windows & slot patterns

function DecorTools:setWindowFinish(slot: number, finish: any): any
	local info = nil
	for _, s in Windows.slots(ctx().geometry) do
		if s.slot == slot then
			info = s
		end
	end
	if info == nil then
		return { ok = false, reason = "no_slot" }
	end
	local clean, reason = Windows.validate(finish, windowsCfg, info.kind == "ceiling")
	if clean == nil then
		return { ok = false, reason = reason }
	end
	return Net.invoke("SetWindowFinish", { slot = slot, finish = clean })
end

function DecorTools:windowSlots(): { any }
	local out = {}
	if room == nil then
		return out
	end
	for _, s in Windows.slots(ctx().geometry) do
		table.insert(out, {
			slot = s.slot,
			kind = s.kind,
			wallIndex = s.wallIndex,
			finish = Windows.finishFor(room, s, windowsCfg),
		})
	end
	return out
end

function DecorTools:windowStyles(): { any }
	local out = {}
	for _, s in windowsCfg.styles do
		table.insert(out, { id = s.id, name = s.name, ceilingOnly = s.ceilingOnly == true })
	end
	return out
end

function DecorTools:glassTypes(): { any }
	local looks = (Config.get("materials") :: any).glass or {}
	local out = {}
	for _, id in windowsCfg.glassTypes do
		table.insert(out, { id = id, label = (looks[id] and looks[id].label) or id })
	end
	return out
end

function DecorTools:windowTreatments(): { string }
	return table.clone(windowsCfg.treatments)
end

function DecorTools:setSlotPattern(
	uid: number,
	slot: string,
	pattern: string,
	color: string?,
	scale: number?
): any
	return Net.invoke("SetSlotPattern", {
		uid = uid,
		slot = slot,
		pattern = pattern,
		color = if pattern == "none" then nil else color,
		scale = if pattern == "none" then nil else scale,
	})
end

-- ------------------------------------------------------------ pipe kit API

function DecorTools:enterPipes(): (boolean, string?)
	if room == nil then
		return false, "no_room"
	end
	if pipeBounds() == nil then
		return false, "no_room_bounds"
	end
	activate("pipes")
	pipe.lastKey = ""
	emit()
	DecorTools.PipeChanged:fire(pipeState())
	return true, nil
end

function DecorTools:pipeSetKind(kind: string)
	if Pipes.KINDS[kind] then
		pipe.kind = kind
		if kind == "straight" or kind == "board" then
			pipe.length = math.clamp(pipe.length or 2, 1, decor.pipes.maxLength)
		end
		pipe.lastKey = ""
		DecorTools.PipeChanged:fire(pipeState())
	end
end

function DecorTools:pipeRotate(axis: string?)
	local a = if axis == "x" or axis == "z" then axis else "y"
	pipe.rotation = PipeTool.rotate(pipe.rotation, a)
	pipe.lastKey = ""
	DecorTools.PipeChanged:fire(pipeState())
end

function DecorTools:pipeSetLength(n: number)
	pipe.length = math.clamp(math.floor(n), 1, decor.pipes.maxLength)
	pipe.lastKey = ""
	DecorTools.PipeChanged:fire(pipeState())
end

function DecorTools:pipeLength(delta: number)
	DecorTools:pipeSetLength((pipe.length or 1) + delta)
end

function DecorTools:pipeSetMode(mode: string)
	if mode == "place" or mode == "remove" then
		pipe.mode = mode
		if mode == "remove" then
			clearGhost()
		end
		DecorTools.PipeChanged:fire(pipeState())
	end
end

function DecorTools:pipePlace(): any
	local p = pipe.placement
	if state.mode ~= "pipes" or p == nil then
		return { ok = false, reason = "no_ghost" }
	end
	if not p.valid then
		return { ok = false, reason = p.reason or "invalid" }
	end
	local result = pipeInvoke(PipeTool.addRequest(p))
	if type(result) == "table" and result.ok then
		pipe.structureId = p.structureId
	end
	return result
end

function DecorTools:pipeFinish(finish: any?, color: string?, structureId: number?): any
	local id = structureId or pipe.structureId
	if id == nil and room and room.pipes and room.pipes[1] then
		id = room.pipes[#room.pipes].id
	end
	if id == nil then
		return { ok = false, reason = "no_structure" }
	end
	return pipeInvoke(PipeTool.finishRequest(id, finish, color))
end

function DecorTools:pipeState(): any
	return pipeState()
end

-- ------------------------------------------------------------ swatches

function DecorTools:pushRecentColor(hex: string): { string }
	recent = Finishes.pushRecent(recent, hex, decor.finishes.recentCap)
	return table.clone(recent)
end

function DecorTools:recentColors(): { string }
	return table.clone(recent)
end

function DecorTools:palettes(): { any }
	return Finishes.palettes(decor.finishes)
end

return DecorTools
