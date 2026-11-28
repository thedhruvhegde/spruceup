--!strict
--[[
	Build controller — ghost preview, placement, selection and the optimistic
	local mirror of the owner's room. Validity comes from the SAME pure
	Placement.Validate the server runs; the server stays authoritative.

	API for the UI agent:
	  Build:selectItem(itemId)          start placing from the palette (ghost follows pointer / stick)
	  Build:cancel()                    drop the ghost / clear the selection
	  Build:rotate()                    rotate the ghost, or the selected item
	  Build:confirm()                   place / move at the ghost (gamepad A, or UI button)
	  Build:undo() / Build:redo()
	  Build:select(uid?)                select a placed item (tap does this too)
	  Build:moveSelected() / Build:duplicateSelected() / Build:deleteSelected()
	  Build:recolorSelected(slot, color?, material?) -> OpResult (yields)
	  Build:rotateView(dir: 1 | -1)     90-degree room view steps (orbit camera)
	  Build:setOrbitCamera(on)          builder camera (on by default while building)
	  Build:getRoom() -> RoomState?     local mirror (read only)
	  Build:getCounts() -> (items, lights, itemCap, lightCap)
	  Build:canUndo() / Build:canRedo()
	  Build:isActive() -> boolean
	Signals:
	  Build.SelectionChanged(sel)       sel = nil | { kind = "placing", itemId } | { kind = "moving", uid, itemId }
	                                    | { kind = "item", uid, itemId }
	  Build.CountsChanged(items, lights)
	  Build.GhostChanged(valid: boolean, reason: string?)
	  Build.Rejected(reason: string)    server refused an op (local mirror resynced)
	  Build.RadialRequested(uid?)       controller Y / long-press hook for the UI's radial menu
	  Build.RoomChanged(room)           mirror replaced or mutated
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local RoomShared = Shared:WaitForChild("Room")
local State = require(RoomShared:WaitForChild("State")) :: any
local History = require(RoomShared:WaitForChild("History")) :: any
local Commands = require(RoomShared:WaitForChild("Commands")) :: any
local Codec = require(RoomShared:WaitForChild("Codec")) :: any
local Geometry = require(RoomShared:WaitForChild("Geometry")) :: any
local Renderer = require(RoomShared:WaitForChild("Renderer")) :: any
local Placement = Shared:WaitForChild("Placement")
local Validate = require(Placement:WaitForChild("Validate")) :: any
local Grid = require(Placement:WaitForChild("Grid")) :: any
local Net = require(script.Parent.Parent:WaitForChild("Net")) :: any

local Build = { Priority = 30 }
Build.SelectionChanged = Signal.new()
Build.CountsChanged = Signal.new()
Build.GhostChanged = Signal.new()
Build.Rejected = Signal.new()
Build.RadialRequested = Signal.new()
Build.RoomChanged = Signal.new()

local BUILD_PHASES = { Build = true, Practice = true, Freeplay = true }
local VALID_COLOR = Color3.fromRGB(64, 196, 120)
local INVALID_COLOR = Color3.fromRGB(230, 80, 70)

local Input: any = nil
local DecorTools: any = nil
local CameraCtl: any = nil

local function decorCall(method: string, arg: any)
	if DecorTools and type(DecorTools[method]) == "function" then
		local ok, err = pcall(DecorTools[method], DecorTools, arg)
		if not ok then
			warn(`[Build] DecorTools:{method} failed: {err}`)
		end
	end
end

local room: any = nil -- local mirror
local rev = 0
local pending = 0
local queuedSync: any = nil
local history: any = History.new(30)
local phase = "Intermission"
local locked = false

local mode: string? = nil -- nil | "placing" | "moving" | "item"
local placingId: string? = nil
local selectedUid: number? = nil
local ghostRotation = 0
local ghost: Model? = nil
local ghostState: any = nil -- { placement, valid, reason }
local cursor: Vector3? = nil -- room-local studs, gamepad cursor
local localFolder: Folder? = nil
local selectionHighlight: Highlight? = nil

local orbitOn = false
local viewYaw = 0
local viewDistance = 30

local catalogCache: any = nil

-- ------------------------------------------------------------ helpers

local function limits(): any
	return Config.get("limits")
end

local function catalog(): any
	if catalogCache == nil then
		local ok, C = pcall(function()
			return (require :: any)(Shared:WaitForChild("Catalog", 5))
		end)
		if ok and type(C) == "table" and type(C.new) == "function" then
			local built, c = pcall(C.new, Config.items())
			if built then
				catalogCache = c
			end
		end
		if catalogCache == nil then
			local items = Config.items()
			catalogCache = {
				get = function(_: any, id: string): any
					return items[id]
				end,
			}
		end
	end
	return catalogCache
end

local function template(): any
	return room and Config.templates()[room.templateId]
end

local function geometry(): any
	local t = template()
	if t == nil then
		return nil
	end
	return Geometry.cached(t, room.size, room.tweaks, limits())
end

-- The owner's room is rendered LOCALLY (the server never replicates rooms,
-- so authorship can't leak into the blind tour). Plot origin comes from the server.
local localModel: Model? = nil
local plotOrigin: CFrame? = nil

local function roomModel(): Model?
	return if localModel and localModel.Parent then localModel else nil
end

local function origin(): CFrame?
	return plotOrigin
end

local function setOrigin(payload: any)
	local o = type(payload) == "table" and payload.origin
	if
		type(o) == "table"
		and type(o[1]) == "number"
		and type(o[2]) == "number"
		and type(o[3]) == "number"
	then
		local cf = CFrame.new(o[1], o[2], o[3])
		if plotOrigin == nil or (plotOrigin :: CFrame).Position ~= cf.Position then
			plotOrigin = cf
			if localModel then
				localModel:Destroy() -- plot moved: force a full re-render
				localModel = nil
				decorCall("setRoomModel", nil)
			end
		end
	end
end

local function roomChanged()
	decorCall("setRoom", room)
	Build.RoomChanged:fire(room)
end

local function renderAll()
	if localModel then
		localModel:Destroy()
		localModel = nil
	end
	if room == nil or plotOrigin == nil then
		return
	end
	local ok, m = pcall(
		Renderer.render,
		room,
		Workspace,
		{ origin = plotOrigin, includeCanvases = true, name = "MyRoom" }
	)
	if ok then
		localModel = m
	else
		warn("[Build] render failed: " .. tostring(m))
	end
	decorCall("setRoomModel", localModel)
end

-- Re-renders what changed between `before` (a clone) and the current mirror.
local function refreshVisual(before: any)
	local m = roomModel()
	if m == nil or before == nil then
		renderAll()
		return
	end
	local shellChanged = not (
		State.equal(before.tweaks, room.tweaks)
		and State.equal(before.walls, room.walls)
		and State.equal(before.floor, room.floor)
		and State.equal(before.pipes, room.pipes)
		and State.equal(before.canvases, room.canvases)
	)
	if shellChanged then
		pcall(Renderer.update, m, room, nil)
		return
	end
	for u, it in room.items do
		if not State.equal(before.items[u], it) then
			pcall(Renderer.update, m, room, u)
		end
	end
	for u in before.items do
		if room.items[u] == nil then
			pcall(Renderer.update, m, room, u)
		end
	end
end

local function deps(): any
	return {
		catalog = catalog(),
		template = template(),
		limits = limits(),
		now = function()
			return Workspace:GetServerTimeNow()
		end,
	}
end

local function getLocalFolder(): Folder
	if localFolder == nil or localFolder.Parent == nil then
		local f = Instance.new("Folder")
		f.Name = "BuildLocal"
		f.Parent = Workspace.CurrentCamera or Workspace
		localFolder = f
	end
	return localFolder :: Folder
end

local function fireCounts()
	if room then
		Build.CountsChanged:fire(room.itemCount, room.lightCount)
	end
end

local function fireSelection()
	if mode == "placing" then
		Build.SelectionChanged:fire({ kind = "placing", itemId = placingId })
	elseif (mode == "item" or mode == "moving") and selectedUid and room and room.items[selectedUid] then
		Build.SelectionChanged:fire({
			kind = mode,
			uid = selectedUid,
			itemId = room.items[selectedUid].itemId,
		})
	else
		Build.SelectionChanged:fire(nil)
	end
end

local function itemModel(uid: number): Model?
	local m = roomModel()
	local items = m and m:FindFirstChild("Items")
	local im = items and items:FindFirstChild(tostring(uid))
	return if im and im:IsA("Model") then im else nil
end

local function setLocalHidden(uid: number, hidden: boolean)
	local im = itemModel(uid)
	if im then
		for _, d in im:GetDescendants() do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = if hidden then 1 else 0
			end
		end
	end
end

-- ------------------------------------------------------------ mirror sync

-- Replaces the mirror; re-renders incrementally when the room is the same
-- template, otherwise rebuilds the local model.
local function setRoom(newRoom: any, newRev: number?)
	local before = room
	room = newRoom
	rev = newRev or rev
	if selectedUid and (room == nil or room.items[selectedUid] == nil) then
		selectedUid = nil
		if mode == "item" or mode == "moving" then
			mode = nil
		end
		fireSelection()
	end
	fireCounts()
	if
		room
		and before
		and before.templateId == room.templateId
		and before.size == room.size
		and roomModel()
	then
		refreshVisual(before)
	else
		renderAll()
	end
	roomChanged()
end

local function applySync(payload: any)
	if type(payload) ~= "table" or type(payload.encoded) ~= "string" then
		return
	end
	if pending > 0 then
		queuedSync = payload
		return
	end
	if type(payload.rev) == "number" and payload.rev < rev and payload.reason == nil then
		return
	end
	local ok, decoded = Codec.tryDecode(payload.encoded, limits())
	if ok then
		-- server history is authoritative; the local mirror restarts from it
		history:clear()
		setOrigin(payload)
		setRoom(decoded, payload.rev)
	end
end

local function opDone(res: any)
	pending = math.max(0, pending - 1)
	if type(res) == "table" and res.ok == false then
		Build.Rejected:fire(res.reason or "rejected")
	end
	if type(res) == "table" and type(res.rev) == "number" then
		rev = math.max(rev, res.rev)
	end
	if pending == 0 and queuedSync then
		local q = queuedSync
		queuedSync = nil
		applySync(q)
	end
end

-- Runs `cmd` on the mirror, then sends the remote. Rejections come back as RoomSync.
local function optimistic(
	cmd: any,
	remote: string,
	payload: any,
	onLocal: ((number?) -> ())?
): (boolean, string?)
	if room == nil or locked then
		return false, "locked"
	end
	local before = State.clone(room)
	local ok, reason, uid = history:execute(room, cmd)
	if not ok then
		Build.Rejected:fire(reason or "rejected")
		return false, reason
	end
	refreshVisual(before)
	if onLocal then
		onLocal(uid)
	end
	fireCounts()
	roomChanged()
	pending += 1
	task.spawn(function()
		local res = Net.invoke(remote, payload)
		if type(res) == "table" and res.ok and uid and res.uid and res.uid ~= uid then
			-- predicted uid diverged: ask for the authoritative room
			local r = Net.invoke("RequestResync", {})
			if type(r) == "table" and r.ok then
				queuedSync = { rev = r.rev, encoded = r.encoded, reason = "uid_mismatch" }
			end
		end
		opDone(res)
	end)
	return true, nil
end

-- ------------------------------------------------------------ ghost

local function destroyGhost()
	if ghost then
		ghost:Destroy()
		ghost = nil
	end
	ghostState = nil
end

local function makeGhost(def: any): Model
	destroyGhost()
	local m = Renderer.buildItemModel(def, nil)
	m.Name = "Ghost"
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			d.Transparency = math.max(d.Transparency, 0.45)
		end
	end
	local hl = Instance.new("Highlight")
	hl.Name = "GhostHighlight"
	hl.FillTransparency = 0.55
	hl.OutlineTransparency = 0
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.Adornee = m
	hl.Parent = m
	local bb = Instance.new("BillboardGui")
	bb.Name = "GhostIcon"
	bb.AlwaysOnTop = true
	bb.Size = UDim2.fromOffset(36, 36)
	bb.StudsOffsetWorldSpace = Vector3.new(0, def.height + 1, 0)
	bb.Adornee = m.PrimaryPart
	local label = Instance.new("TextLabel")
	label.Name = "Icon"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 0
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.new(1, 1, 1)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = label
	label.Parent = bb
	bb.Parent = m
	m.Parent = getLocalFolder()
	ghost = m
	return m
end

local function paintGhost(valid: boolean)
	if ghost == nil then
		return
	end
	local color = if valid then VALID_COLOR else INVALID_COLOR
	local hl = ghost:FindFirstChild("GhostHighlight") :: Highlight?
	if hl then
		hl.FillColor = color
		hl.OutlineColor = color
	end
	local bb = ghost:FindFirstChild("GhostIcon")
	local label = bb and bb:FindFirstChild("Icon") :: TextLabel?
	if label then
		label.Text = if valid then "✓" else "✕"
		label.BackgroundColor3 = color
	end
end

local function currentDef(): any
	if mode == "placing" and placingId then
		return catalog():get(placingId)
	elseif mode == "moving" and selectedUid and room and room.items[selectedUid] then
		return catalog():get(room.items[selectedUid].itemId)
	end
	return nil
end

local function has(list: { any }, v: any): boolean
	return table.find(list, v) ~= nil
end

-- Hit point (room-local studs) + normal + hit instance -> candidate placement.
local function placementFrom(localPos: Vector3, localNormal: Vector3?, hit: Instance?, def: any): any
	local geo = geometry()
	if geo == nil then
		return nil
	end
	local u = limits().gridUnitStuds
	local gx, gy, gz = localPos.X / u, localPos.Y / u, localPos.Z / u
	-- 1. mount onto an item under the pointer
	if hit and has(def.surfaces, "mount") then
		local m = roomModel()
		local items = m and m:FindFirstChild("Items")
		local node: Instance? = hit
		while node and node.Parent ~= items do
			node = node.Parent
		end
		local parentUid = node and tonumber(node.Name)
		local parent = parentUid and room.items[parentUid]
		local pdef = parent and catalog():get(parent.itemId)
		if pdef and #pdef.mountPoints > 0 then
			local pcf = Renderer.itemLocalCFrame(room, parentUid, geo, Config.items(), u)
			local best, bestD = nil, math.huge
			for _, mp in pdef.mountPoints do
				local p = pcf * Vector3.new(mp.offset[1], mp.offset[2], mp.offset[3])
				local d = (p - localPos).Magnitude
				local free = true
				for _, it in room.items do
					if it.parentUid == parentUid and it.mountPoint == mp.name and it.uid ~= selectedUid then
						free = false
					end
				end
				if free and d < bestD then
					best, bestD = mp, d
				end
			end
			if best then
				return {
					surface = "mount",
					cell = { x = 0, y = 0, z = 0 },
					rotation = ghostRotation,
					parentUid = parentUid,
					mountPoint = best.name,
				}
			end
		end
	end
	-- 2. wall (pointer on a wall face, or a wall-only item)
	local onWall = localNormal ~= nil and math.abs(localNormal.Y) < 0.3
	if
		has(def.surfaces, "wall")
		and (onWall or not (has(def.surfaces, "floor") or has(def.surfaces, "ceiling")))
	then
		local best, bestD, bestAlong = nil, math.huge, 0
		for _, w in geo.walls do
			local ax, az = gx - w.a.x, gz - w.a.z
			local along = math.clamp(ax * w.dir.x + az * w.dir.z, 0, w.length)
			local px, pz = w.a.x + w.dir.x * along, w.a.z + w.dir.z * along
			local d = (gx - px) ^ 2 + (gz - pz) ^ 2
			if d < bestD then
				best, bestD, bestAlong = w, d, along
			end
		end
		if best then
			local w = Grid.toGridCeil(def.footprint[1], u)
			local h = Grid.toGridCeil(def.height, u)
			local y = if onWall then gy - h / 2 else math.min(best.height, best.heightEnd) / 2 - h / 2
			return {
				surface = "wall",
				wallIndex = best.index,
				cell = {
					x = math.floor(bestAlong - w / 2 + 0.5),
					y = math.max(0, math.floor(y + 0.5)),
					z = 0,
				},
				rotation = 0,
			}
		end
	end
	local w, d = Grid.footprint(def.footprint, ghostRotation, u)
	local cx, cz = math.floor(gx - w / 2 + 0.5), math.floor(gz - d / 2 + 0.5)
	-- 3. ceiling (pointer on the ceiling, or a ceiling-only item)
	local onCeiling = localNormal ~= nil and localNormal.Y < -0.5
	if has(def.surfaces, "ceiling") and (onCeiling or not has(def.surfaces, "floor")) then
		return { surface = "ceiling", cell = { x = cx, y = 0, z = cz }, rotation = ghostRotation }
	end
	-- 4. floor, or the mezzanine when the pointer is on it
	if has(def.surfaces, "floor") then
		local level = 0
		local mz = geo.mezzanine
		if mz and gy >= mz.height - 1 and Geometry.cellInMezzanine(geo, math.floor(gx), math.floor(gz)) then
			level = mz.height
		end
		return { surface = "floor", cell = { x = cx, y = level, z = cz }, rotation = ghostRotation }
	end
	return nil
end

local function evaluate(p: any, def: any): (boolean, string?)
	local t = template()
	if p == nil or t == nil then
		return false, "no_spot"
	end
	if mode == "moving" and selectedUid then
		local req = table.clone(p)
		req.uid = selectedUid
		return Validate.move(room, req, catalog(), t, limits())
	end
	local req = table.clone(p)
	req.itemId = def.id
	return Validate.place(room, req, catalog(), t, limits())
end

local function updateGhostAt(localPos: Vector3, localNormal: Vector3?, hit: Instance?)
	local def = currentDef()
	local o = origin()
	if def == nil or o == nil or room == nil then
		return
	end
	if ghost == nil then
		makeGhost(def)
	end
	local p = placementFrom(localPos, localNormal, hit, def)
	local valid, reason = evaluate(p, def)
	ghostState = { placement = p, valid = valid, reason = reason }
	if p then
		local geo = geometry()
		local cf = Renderer.placementLocalCFrame(room, p, def, geo, Config.items(), limits().gridUnitStuds)
		if cf and ghost then
			ghost:PivotTo(o * cf)
		end
	end
	paintGhost(valid)
	Build.GhostChanged:fire(valid, reason)
end

local function raycast(screen: Vector2): (Vector3?, Vector3?, Instance?)
	local cam = Workspace.CurrentCamera
	local m = roomModel()
	local o = origin()
	if cam == nil or m == nil or o == nil then
		return nil, nil, nil
	end
	local ray = cam:ScreenPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { m }
	local res = Workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
	if res == nil then
		-- fall back to the floor plane
		local dirY = ray.Direction.Y
		if math.abs(dirY) < 1e-4 then
			return nil, nil, nil
		end
		local t = (o.Position.Y - ray.Origin.Y) / dirY
		if t < 0 then
			return nil, nil, nil
		end
		local wp = ray.Origin + ray.Direction * t
		return o:PointToObjectSpace(wp), Vector3.yAxis, nil
	end
	return o:PointToObjectSpace(res.Position), o:VectorToObjectSpace(res.Normal), res.Instance
end

-- ------------------------------------------------------------ actions

local function clearSelectionHighlight()
	if selectionHighlight then
		selectionHighlight:Destroy()
		selectionHighlight = nil
	end
end

function Build:isActive(): boolean
	return room ~= nil and not locked and BUILD_PHASES[phase] == true
end

function Build:getRoom(): any
	return room
end

function Build:getCounts(): (number, number, number, number)
	local lim = limits()
	if room == nil then
		return 0, 0, lim.itemCap, lim.lightCap
	end
	return room.itemCount, room.lightCount, lim.itemCap, lim.lightCap
end

function Build:canUndo(): boolean
	return history:canUndo()
end

function Build:canRedo(): boolean
	return history:canRedo()
end

function Build:cancel()
	if mode == "moving" and selectedUid then
		setLocalHidden(selectedUid, false)
	end
	destroyGhost()
	clearSelectionHighlight()
	mode, placingId, selectedUid, cursor = nil, nil, nil, nil
	fireSelection()
end

function Build:selectItem(itemId: string)
	if not Build:isActive() or catalog():get(itemId) == nil then
		return
	end
	Build:cancel()
	mode, placingId, ghostRotation = "placing", itemId, 0
	fireSelection()
	if Input and Input.lastDevice == "gamepad" then
		local geo = geometry()
		local u = limits().gridUnitStuds
		if geo then
			local b = geo.bounds
			cursor = Vector3.new((b.minX + b.maxX) / 2 * u, 0, (b.minZ + b.maxZ) / 2 * u)
			updateGhostAt(cursor :: Vector3, nil, nil)
		end
	end
end

function Build:select(uid: number?)
	clearSelectionHighlight()
	if uid == nil or room == nil or room.items[uid] == nil then
		Build:cancel()
		return
	end
	destroyGhost()
	mode, selectedUid, placingId = "item", uid, nil
	local im = itemModel(uid)
	if im then
		local hl = Instance.new("Highlight")
		hl.FillTransparency = 1
		hl.OutlineColor = Color3.fromRGB(255, 214, 102)
		hl.Adornee = im
		hl.Parent = getLocalFolder()
		selectionHighlight = hl
	end
	fireSelection()
end

local function placementOf(it: any): any
	return {
		surface = it.surface,
		cell = { x = it.cell.x, y = it.cell.y, z = it.cell.z },
		rotation = it.rotation,
		wallIndex = it.wallIndex,
		parentUid = it.parentUid,
		mountPoint = it.mountPoint,
	}
end

function Build:moveSelected()
	if selectedUid == nil or room == nil or room.items[selectedUid] == nil or not Build:isActive() then
		return
	end
	clearSelectionHighlight()
	local it = room.items[selectedUid]
	mode, ghostRotation = "moving", it.rotation
	setLocalHidden(selectedUid, true)
	local def = catalog():get(it.itemId)
	if def then
		makeGhost(def)
		local cf =
			Renderer.itemLocalCFrame(room, selectedUid, geometry(), Config.items(), limits().gridUnitStuds)
		local o = origin()
		if cf and o and ghost then
			ghost:PivotTo(o * cf)
		end
		ghostState = { placement = placementOf(it), valid = true }
		paintGhost(true)
		cursor = if cf then cf.Position else nil
	end
	fireSelection()
end

function Build:confirm(): boolean
	if not Build:isActive() or ghostState == nil or not ghostState.valid or ghostState.placement == nil then
		return false
	end
	local p = ghostState.placement
	if mode == "placing" and placingId then
		local req = table.clone(p)
		req.itemId = placingId
		local ok = optimistic(Commands.place(req, deps()), "PlaceItem", req)
		if ok then
			-- keep placing the same item (fast furnishing); re-evaluate at the same spot
			ghostState.valid = false
			paintGhost(false)
		end
		return ok
	elseif mode == "moving" and selectedUid then
		local uid = selectedUid
		local req = table.clone(p)
		req.uid = uid
		local ok = optimistic(Commands.move(req, deps()), "MoveItem", req)
		setLocalHidden(uid, false)
		destroyGhost()
		Build:select(uid)
		return ok
	end
	return false
end

function Build:rotate()
	if mode == "placing" or mode == "moving" then
		local def = currentDef()
		if def == nil then
			return
		end
		for _ = 1, 4 do
			ghostRotation = (ghostRotation + 1) % 4
			if has(def.rotations, ghostRotation * 90) then
				break
			end
		end
		if ghost and ghostState and ghostState.placement then
			local p = ghostState.placement
			if p.surface ~= "wall" then
				p.rotation = ghostRotation
			end
			local valid, reason = evaluate(p, def)
			ghostState.valid, ghostState.reason = valid, reason
			local cf = Renderer.placementLocalCFrame(
				room,
				p,
				def,
				geometry(),
				Config.items(),
				limits().gridUnitStuds
			)
			local o = origin()
			if cf and o then
				ghost:PivotTo(o * cf)
			end
			paintGhost(valid)
			Build.GhostChanged:fire(valid, reason)
		end
	elseif mode == "item" and selectedUid and room and room.items[selectedUid] then
		local it = room.items[selectedUid]
		local def = catalog():get(it.itemId)
		if def == nil or it.surface == "wall" then
			return
		end
		local r = it.rotation
		for _ = 1, 4 do
			r = (r + 1) % 4
			if has(def.rotations, r * 90) then
				break
			end
		end
		local req = placementOf(it)
		req.rotation = r
		req.uid = selectedUid
		optimistic(Commands.move(req, deps()), "MoveItem", req)
	end
end

function Build:duplicateSelected(): boolean
	if selectedUid == nil or room == nil or room.items[selectedUid] == nil then
		return false
	end
	local it = room.items[selectedUid]
	local def = catalog():get(it.itemId)
	if def == nil then
		return false
	end
	-- try a few offsets next to the original (floor/ceiling), or along the wall
	local u = limits().gridUnitStuds
	local w, d = Grid.footprint(def.footprint, it.rotation, u)
	local offsets = { { w, 0 }, { -w, 0 }, { 0, d }, { 0, -d }, { w, d }, { -w, -d } }
	if it.surface == "mount" then
		offsets = { { 0, 0 } }
	end
	for _, off in offsets do
		local cell = {
			x = it.cell.x + off[1],
			y = it.cell.y,
			z = it.cell.z + (if it.surface == "wall" then 0 else off[2]),
		}
		local req = { uid = selectedUid, cell = cell, rotation = it.rotation }
		local cmd = Commands.duplicate(req, deps())
		local probe = State.clone(room)
		if cmd.apply(probe) then
			return (optimistic(Commands.duplicate(req, deps()), "DuplicateItem", req))
		end
	end
	Build.Rejected:fire("no_space")
	return false
end

function Build:deleteSelected(): boolean
	if selectedUid == nil or room == nil or room.items[selectedUid] == nil then
		return false
	end
	local uid = selectedUid
	local ok = optimistic(Commands.remove(uid, deps()), "RemoveItem", { uid = uid })
	if ok then
		Build:cancel()
	end
	return ok
end

function Build:recolorSelected(slot: string, color: string?, material: any?): any
	if selectedUid == nil then
		return { ok = false, reason = "no_selection" }
	end
	local req = { uid = selectedUid, slot = slot, color = color, material = material }
	local ok, reason = optimistic(Commands.setSlot(req, deps()), "SetItemSlot", req)
	return { ok = ok, reason = reason }
end

function Build:undo()
	if not Build:isActive() then
		return
	end
	if history:canUndo() then
		local before = State.clone(room)
		history:undo(room)
		refreshVisual(before)
		fireCounts()
		roomChanged()
	end
	pending += 1
	task.spawn(function()
		opDone(Net.invoke("Undo", {}))
	end)
end

function Build:redo()
	if not Build:isActive() then
		return
	end
	if history:canRedo() then
		local before = State.clone(room)
		history:redo(room)
		refreshVisual(before)
		fireCounts()
		roomChanged()
	end
	pending += 1
	task.spawn(function()
		opDone(Net.invoke("Redo", {}))
	end)
end

-- ------------------------------------------------------------ camera

local function roomCentre(): Vector3?
	local geo = geometry()
	local o = origin()
	if geo == nil or o == nil then
		return nil
	end
	local u = limits().gridUnitStuds
	local b = geo.bounds
	viewDistance = math.clamp(math.max(b.maxX - b.minX, b.maxZ - b.minZ) * u * 1.4, 14, 90)
	return o * Vector3.new((b.minX + b.maxX) / 2 * u, 0, (b.minZ + b.maxZ) / 2 * u)
end

local function applyCamera(instant: boolean?)
	local cam = Workspace.CurrentCamera
	local centre = roomCentre()
	if cam == nil or centre == nil or not orbitOn then
		return
	end
	-- Camera ownership is arbitrated by the Camera controller: while the tour,
	-- highlight reel or photo mode holds it, the build orbit stays out of the way.
	if CameraCtl and CameraCtl:isOwned() then
		return
	end
	cam.CameraType = Enum.CameraType.Scriptable
	local yaw = viewYaw * math.pi / 2 + math.pi / 4
	local offset = Vector3.new(math.sin(yaw), 0.9, math.cos(yaw)) * viewDistance
	local target = CFrame.lookAt(centre + offset, centre)
	if instant then
		cam.CFrame = target
	else
		TweenService:Create(
			cam,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ CFrame = target }
		):Play()
	end
end

function Build:setOrbitCamera(on: boolean)
	orbitOn = on
	local cam = Workspace.CurrentCamera
	if on then
		applyCamera(true)
	elseif cam and not (CameraCtl and CameraCtl:isOwned()) then
		cam.CameraType = Enum.CameraType.Custom
	end
end

function Build:rotateView(dir: number)
	viewYaw = (viewYaw + (if dir < 0 then -1 else 1)) % 4
	if not orbitOn then
		Build:setOrbitCamera(true)
	else
		applyCamera(false)
	end
end

-- Gamepad nudge: screen-relative stick steps -> room grid steps for the current view.
local function nudge(dx: number, dy: number)
	if mode ~= "placing" and mode ~= "moving" then
		return
	end
	local cam = Workspace.CurrentCamera
	local o = origin()
	if cam == nil or o == nil then
		return
	end
	local right = o:VectorToObjectSpace(cam.CFrame.RightVector)
	local fwd = o:VectorToObjectSpace(cam.CFrame.LookVector)
	local function snap(v: Vector3): Vector3
		if math.abs(v.X) >= math.abs(v.Z) then
			return Vector3.new(math.sign(v.X), 0, 0)
		end
		return Vector3.new(0, 0, math.sign(v.Z))
	end
	local u = limits().gridUnitStuds
	local step = snap(right) * dx + snap(fwd) * dy
	cursor = (cursor or Vector3.zero) + step * u
	updateGhostAt(cursor :: Vector3, nil, nil)
end

-- ------------------------------------------------------------ lifecycle

local function onPhase(info: any)
	local ph = if type(info) == "table" then info.phase else info
	if type(ph) ~= "string" then
		return
	end
	phase = ph
	if not BUILD_PHASES[phase] then
		locked = true
		Build:cancel()
		if phase == "Intermission" and localModel then
			localModel:Destroy()
			localModel = nil
			room = nil
			fireCounts()
			decorCall("setRoomModel", nil)
			roomChanged()
		end
		if orbitOn then
			Build:setOrbitCamera(false)
		end
	else
		locked = false
	end
end

function Build:Init(registry: any)
	Input = registry.Input
	DecorTools = registry.DecorTools
	CameraCtl = registry.Camera
end

function Build:Start()
	Net.on("RoomAssigned", function(payload: any)
		local decoded = nil
		if type(payload) == "table" and type(payload.encoded) == "string" then
			local ok, r = Codec.tryDecode(payload.encoded, limits())
			decoded = if ok then r else nil
		end
		if decoded == nil and type(payload) == "table" then
			decoded = payload
			decoded.encoded = nil
		end
		history:clear()
		pending, queuedSync = 0, nil
		Build:cancel()
		locked = false
		setOrigin(payload)
		room = nil -- new assignment: full render
		setRoom(decoded, if type(payload) == "table" then payload.rev else 0)
		task.delay(0.5, function()
			if Build:isActive() then
				Build:setOrbitCamera(true)
			end
		end)
	end)
	Net.on("RoomSync", applySync)
	Net.on("PhaseChanged", onPhase)

	if Input then
		Input.PointerMoved:connect(function(screen: Vector2, _dragging: boolean)
			if mode == "placing" or mode == "moving" then
				local p, n, hit = raycast(screen)
				if p then
					cursor = p
					updateGhostAt(p, n, hit)
				end
			end
		end)
		Input.PointerUp:connect(function(screen: Vector2, wasDrag: boolean)
			if mode == "placing" or mode == "moving" then
				local p, n, hit = raycast(screen)
				if p then
					updateGhostAt(p, n, hit)
				end
				-- drag-to-place (touch) and click-to-place (mouse); confirm() ignores invalid spots
				local _ = wasDrag
				Build:confirm()
			end
		end)
		Input.Tap:connect(function(screen: Vector2)
			if mode == "placing" or mode == "moving" or not Build:isActive() then
				return
			end
			local _, _, hit = raycast(screen)
			local m = roomModel()
			local items = m and m:FindFirstChild("Items")
			local node: Instance? = hit
			while node and node.Parent ~= items do
				node = node.Parent
			end
			local uid = node and tonumber(node.Name)
			Build:select(uid)
		end)
		Input.Nudge:connect(nudge)
		Input.Zoom:connect(function(delta: number)
			if orbitOn then
				viewDistance = math.clamp(viewDistance - delta * 2, 10, 120)
				applyCamera(true)
			end
		end)
		Input.Action:connect(function(name: string)
			if name == "confirm" then
				if mode == "item" then
					Build:moveSelected()
				else
					Build:confirm()
				end
			elseif name == "cancel" then
				Build:cancel()
			elseif name == "rotate" then
				Build:rotate()
			elseif name == "radial" then
				Build.RadialRequested:fire(selectedUid)
			elseif name == "undo" then
				Build:undo()
			elseif name == "redo" then
				Build:redo()
			elseif name == "delete" then
				Build:deleteSelected()
			elseif name == "view_left" then
				Build:rotateView(-1)
			elseif name == "view_right" then
				Build:rotateView(1)
			end
		end)
	end

	-- initial state if the room was assigned before this controller started
	task.spawn(function()
		local r = Net.invoke("RequestResync", {})
		if room == nil and type(r) == "table" and r.ok and type(r.encoded) == "string" then
			local ok, decoded = Codec.tryDecode(r.encoded, limits())
			if ok then
				locked = r.locked == true
				setOrigin(r)
				setRoom(decoded, r.rev)
			end
		end
	end)
end

return Build
