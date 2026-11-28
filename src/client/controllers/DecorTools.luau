--!strict
--[[
	DecorTools — client controller for wall drawing, lights and finishes.
	No panels here: the UI agent builds them and calls this API.

	Drawing
	  DecorTools:enterCanvas(wallIndex) -> (ok, reason?)  start drawing on that wall of the own room
	  DecorTools:exit()
	  DecorTools:setTool("brush" | "eraser" | "fill" | "stamp")
	  DecorTools:setColor(paletteIndex 1..16)   DecorTools:setMirror(bool) / :toggleMirror()
	  DecorTools:setStamp(stampId)              DecorTools:clearCanvas()
	  DecorTools:stamps() -> { {id, name, w, h} }   DecorTools:palette() -> { hex }
	Lights & finishes (each returns the server OpResult; call from a coroutine/UI callback)
	  DecorTools:setLight(uid, {color, brightness, range})
	  DecorTools:setLightTemperature(uid, t 0..1)   keeps brightness/range
	  DecorTools:setWallFinish(wallIndex, finish)   DecorTools:setFloorFinish(finish)
	  DecorTools:setAmbient({timeOfDay, preset})    DecorTools:applyPreset(name)
	  DecorTools:pipeOp(PipeOpRequest)
	Swatches
	  DecorTools:pushRecentColor(hex) / :recentColors() / :palettes()
	State
	  DecorTools:setRoom(roomState)  (also fed by RoomAssigned)   DecorTools:setRoomModel(model)
	  DecorTools:getState() -> { active, wallIndex, tool, color, mirror, stampId }
	Signals: Changed(state), OpFailed(remote, reason), CanvasChanged(wallIndex)

	Strokes are applied locally at once (same pure Decor/Ops code as the
	server) and sent as CanvasOps of ≤ 64 pixels, flushed every
	FLUSH_SECONDS or at stroke end, sequentially. A rejected op triggers
	RequestResync to restore the server's state.
]]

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
local Ops = require(DecorShared:WaitForChild("Ops")) :: any
local Render = require(DecorShared:WaitForChild("Render")) :: any
local Walls = require(DecorShared:WaitForChild("Walls")) :: any
local Net = require(script.Parent.Parent:WaitForChild("Net")) :: any

local FLUSH_SECONDS = 0.12 -- ≤ ~8 ops/s, under CanvasOp's 10/s refill
local RENDER_SECONDS = 0.1

local DecorTools = {
	Priority = 70,
	Changed = Signal.new(),
	OpFailed = Signal.new(),
	CanvasChanged = Signal.new(),
}

local decor: any, limits: any
local stamps: { [string]: any } = {}
local room: any = nil
local roomModel: Instance? = nil
local recent: { string } = {}

local state =
	{ active = false, wallIndex = 0, tool = "brush", color = 1, mirror = false, stampId = nil :: string? }

local pending: { { number } } = {}
local lastFlush = 0
local sendQueue: { any } = {}
local sending = false
local stroking = false
local lastPixel: { number }? = nil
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

local function flush()
	lastFlush = os.clock()
	if #pending == 0 or not state.active then
		return
	end
	local batch = pending
	pending = {}
	send(
		"CanvasOp",
		{ wallIndex = state.wallIndex, op = "paint", pixels = batch, mirror = state.mirror or nil }
	)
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
				limits.canvasSize,
				limits.gridUnitStuds,
				decor.canvas
			)
		end
	end
	return nil, nil
end

local function renderCanvas()
	dirty = false
	lastRender = os.clock()
	local panels = wallPanels(state.wallIndex)
	if #panels == 0 then
		return
	end
	local c = currentCanvas()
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
	local n = limits.canvasSize
	local x = math.floor((along - origin[1] * gu) / scale)
	local yFromBottom = math.floor((up - origin[2] * gu) / scale)
	local y = n - 1 - yFromBottom
	if x < 0 or y < 0 or x >= n or y >= n then
		return nil
	end
	return { x, y }
end

-- ------------------------------------------------------------ local application

local function applyLocal(payload: any): boolean
	if room == nil then
		return false
	end
	local ok, reason = Ops.canvas(room, payload, ctx())
	if not ok then
		DecorTools.OpFailed:fire("CanvasOp", reason)
		return false
	end
	dirty = true
	return true
end

local function strokeTo(p: { number })
	local index = if state.tool == "eraser" then 0 else state.color
	local pts: { { number } } = {}
	local from = lastPixel or p
	-- Bresenham from the previous pixel so fast drags leave no gaps
	local x0, y0, x1, y1 = from[1], from[2], p[1], p[2]
	local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
	local sx, sy = if x0 < x1 then 1 else -1, if y0 < y1 then 1 else -1
	local err = dx + dy
	while true do
		table.insert(pts, { x0, y0, index })
		if x0 == x1 and y0 == y1 then
			break
		end
		local e2 = 2 * err
		if e2 >= dy then
			err += dy
			x0 += sx
		end
		if e2 <= dx then
			err += dx
			y0 += sy
		end
	end
	lastPixel = p
	for _, px in pts do
		-- skip pixels that already have this value (cheap dedupe)
		local c = currentCanvas()
		local grid = c and Canvas.decode(c.pixels, limits.canvasSize, limits.canvasPaletteSize)
		if grid == nil or Canvas.get(grid, px[1], px[2]) ~= px[3] or state.mirror then
			if
				applyLocal({
					wallIndex = state.wallIndex,
					op = "paint",
					pixels = { px },
					mirror = state.mirror,
				})
			then
				table.insert(pending, px)
				if #pending >= decor.canvas.maxPixelsPerOp then
					flush()
				end
			end
		end
	end
end

local function tap(p: { number })
	flush() -- keep op order: earlier stroke pixels go first
	if state.tool == "fill" then
		local payload = {
			wallIndex = state.wallIndex,
			op = "fill",
			at = p,
			paletteIndex = state.color,
			mirror = state.mirror,
		}
		if applyLocal(payload) then
			send("CanvasOp", payload)
		end
	elseif state.tool == "stamp" and state.stampId then
		local payload = {
			wallIndex = state.wallIndex,
			op = "stamp",
			at = p,
			stampId = state.stampId,
			mirror = state.mirror,
		}
		if applyLocal(payload) then
			send("CanvasOp", payload)
		end
	end
end

local function isPointer(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local function bindInput()
	table.insert(
		connections,
		UserInputService.InputBegan:Connect(function(input, processed)
			if processed or not state.active or not isPointer(input) then
				return
			end
			local p = pixelAt(Vector2.new(input.Position.X, input.Position.Y))
			if p == nil then
				return
			end
			if state.tool == "brush" or state.tool == "eraser" then
				stroking = true
				lastPixel = nil
				strokeTo(p)
			else
				tap(p)
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputChanged:Connect(function(input)
			if not stroking then
				return
			end
			local t = input.UserInputType
			if t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch then
				local p = pixelAt(Vector2.new(input.Position.X, input.Position.Y))
				if p then
					strokeTo(p)
				else
					lastPixel = nil -- left the canvas: don't bridge the gap
				end
			end
		end)
	)
	table.insert(
		connections,
		UserInputService.InputEnded:Connect(function(input)
			if stroking and isPointer(input) then
				stroking = false
				lastPixel = nil
				flush()
			end
		end)
	)
	table.insert(
		connections,
		RunService.Heartbeat:Connect(function()
			local now = os.clock()
			if #pending > 0 and now - lastFlush >= FLUSH_SECONDS then
				flush()
			end
			if dirty and now - lastRender >= RENDER_SECONDS then
				renderCanvas()
			end
		end)
	)
end

local function unbindInput()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
end

-- ------------------------------------------------------------ public API

function DecorTools:Init(_registry: any)
	decor = Config.get("decor")
	limits = Config.get("limits")
	Lighting.configure(decor, limits)
	stamps = Canvas.loadStamps(Config.stamps(), decor.canvas.stampMaxSize, limits.canvasPaletteSize)
end

function DecorTools:Start()
	Net.on("RoomAssigned", function(r: any)
		DecorTools:setRoom(r)
	end)
end

function DecorTools:setRoom(r: any)
	room = r
	if state.active then
		dirty = true
	end
end

function DecorTools:setRoomModel(model: Instance?)
	roomModel = model
end

function DecorTools:getState(): any
	return table.clone(state)
end

function DecorTools:enterCanvas(wallIndex: number): (boolean, string?)
	if room == nil then
		return false, "no_room"
	end
	local prev = state.wallIndex
	state.wallIndex = wallIndex
	local origin = targetRect()
	if origin == nil then
		state.wallIndex = prev
		return false, "no_wall_space"
	end
	local hasCanvas = currentCanvas() ~= nil
	if not hasCanvas and #(room.canvases or {}) >= limits.maxCanvasesPerRoom then
		state.wallIndex = prev
		return false, "canvas_cap"
	end
	if not state.active then
		state.active = true
		bindInput()
	end
	renderCanvas()
	emit()
	return true, nil
end

function DecorTools:exit()
	if not state.active then
		return
	end
	flush()
	stroking = false
	state.active = false
	unbindInput()
	emit()
end

function DecorTools:setTool(tool: string)
	if tool == "brush" or tool == "eraser" or tool == "fill" or tool == "stamp" then
		state.tool = tool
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
	flush() -- pending pixels were mirrored (or not) under the old setting
	state.mirror = on == true
	emit()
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
	if not state.active or currentCanvas() == nil then
		return
	end
	flush()
	local payload = { wallIndex = state.wallIndex, op = "clear" }
	if applyLocal(payload) then
		send("CanvasOp", payload)
	end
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
	return table.clone(decor.canvas.palette)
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

function DecorTools:setWallFinish(wallIndex: number, finish: any): any
	return Net.invoke("SetWallFinish", { wallIndex = wallIndex, finish = finish })
end

function DecorTools:setFloorFinish(finish: any): any
	return Net.invoke("SetFloorFinish", { finish = finish })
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
