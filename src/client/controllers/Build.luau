--!strict
--[[
	Build controller — ghost preview, placement, selection (single and multi) and the
	optimistic local mirror of the owner's room. Validity comes from the SAME pure
	Placement.Validate / Room.Commands / Room.Group code the server runs; the server stays
	authoritative and every predicted op rolls back (resync) when the server disagrees.

	API for the UI agent:
	  Build:selectItem(itemId)          start placing from the palette (ghost follows pointer / stick)
	  Build:cancel()                    drop the ghost / clear the selection
	  Build:rotate(dir?)                rotate the ghost, the selected item or the group (+1 cw, -1 ccw)
	  Build:confirm()                   place / move at the ghost (gamepad A, or UI button)
	  Build:undo() / Build:redo()
	  Build:select(uid?)                select one placed item (tap does this too)
	  Build:moveSelected() / Build:duplicateSelected() / Build:deleteSelected()   (groups too)
	  Build:recolorSelected(slot, color?, material?) -> OpResult (groups: colour only)
	  Build:rotateView(dir: 1 | -1)     quarter-turn the view (ViewCamera)
	  Build:setOrbitCamera(on)          builder camera on/off (ViewCamera; on by default while building)
	  Build:getRoom() -> RoomState?     local mirror (read only)
	  Build:getCounts() -> (items, lights, itemCap, lightCap)
	  Build:canUndo() / Build:canRedo()   Build:isActive() -> boolean
	  wave 2:
	  Build:getSelection() -> { Uid }   Build:selectMany(uids)   Build:clearSelection()
	  Build:addToSelection(uid) / :toggleSelection(uid) / :selectAll()
	  Build:copy() -> boolean           Build:paste(cell?, rotation?) -> boolean (selects the copies)
	  Build:setSnap(bool) / :isSnap()   Build:setFineMode(bool) / :isFineMode()
	  Build:nudge(dx, dz)               grid step (fine mode: eighth-grid SetFineTransform.fine)
	  Build:setAngle(deg)               SetFineTransform.angle (15° snap unless snap is off)
	  Build:setScale(s)                 SetFineTransform.scale 0.75..1.25
	  Build:setAddMode(bool)            taps add to the selection (gamepad Start / UI toggle)
	  Build:hasPerk(name) -> boolean    best-effort client view (the server decides)
	  Build:getItemFocus(uid) -> (Vector3?, radius)   room-local centre (ViewCamera:focus)
	  wave 3 (placement comfort):
	  Build:setGridSize(0.5 | 1 | 2) / :getGridSize() / :getGridSizes()   ghost + drag grid (studs)
	  Build:replaceSelected(itemId) -> OpResult       ReplaceItem per selected root ("unavailable" until
	                                                  the remote exists)
	  Build:copyStyle(fromUid, toUids?) -> OpResult   CopyStyle (default targets: the selection)
	  Build:setEyedropper(bool) / :isEyedropper()     next tapped item lends its style to the selection
	  Build:beginDragFromInventory(itemId, screenPos) -> boolean   ghost follows the pointer; release
	                                                  over the room places once, over the UI cancels
	  Build:endDragFromInventory(screenPos?, overUi?) -> boolean   optional explicit end (UI-driven)
	  Build:isDraggingFromInventory() -> boolean
	  Smart snapping (Shared/Input/Snap, while snap is on): wall-hug with auto face-out (until the
	  player rotates), align-to-neighbour guide lines (edges / centres), centre on rugs, drag-over
	  mount points (target highlighted), distance readouts in studs. Selected items show move
	  handles: four arrows (drag = axis move, tap = one grid step) and a rotate ring (drag = turn,
	  tap = clockwise quarter turn).
	Signals:
	  Build.SelectionChanged(sel)       sel = nil | { kind = "placing", itemId } | { kind = "moving", uid, itemId }
	                                    | { kind = "item", uid, itemId, uids = {uid} }
	                                    | { kind = "group", uid (primary), itemId, uids, count }
	  Build.CountsChanged(items, lights)
	  Build.GhostChanged(valid: boolean, reason: string?)
	  Build.Rejected(reason: string)    server (or local prediction) refused an op; mirror resynced
	  Build.RadialRequested(uid?)       controller Y hook for the UI's radial menu
	  Build.RoomChanged(room)           mirror replaced or mutated
	  Build.ModeChanged(state)          { snap, fine, addMode, gridStuds, eyedropper }

	Touch: tap selects, long-press adds to the selection, a drag on an item moves it (or the whole
	selection), a drag on empty floor orbits (top view: lasso), pinch zooms, twist rotates the
	selection (or the camera), two-finger pan pans, double-tap focuses. While DecorTools is in
	canvas mode one finger paints and only two-finger gestures reach the camera.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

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
local InputShared = Shared:WaitForChild("Input")
local Gestures = require(InputShared:WaitForChild("Gestures")) :: any
local SelectionSet = require(InputShared:WaitForChild("Selection")) :: any
local GroupOps = require(InputShared:WaitForChild("GroupOps")) :: any
local Snap = require(InputShared:WaitForChild("Snap")) :: any
local Restyle = require(InputShared:WaitForChild("Restyle")) :: any
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
-- Prefer the Rooms agent's authoritative group code (same as the server); fall back to ours.
local Group: any = GroupOps
do
	local ok, G = pcall(function()
		local m = RoomShared:WaitForChild("Group", 5)
		return if m then (require :: any)(m) else nil
	end)
	if ok and type(G) == "table" and type(G.selectionOp) == "function" then
		Group = G
	end
end
local HapticService = game:GetService("HapticService")
local RemotesFolder = ReplicatedStorage:WaitForChild("Remotes")

local Build = { Priority = 30 }
Build.SelectionChanged = Signal.new()
Build.CountsChanged = Signal.new()
Build.GhostChanged = Signal.new()
Build.Rejected = Signal.new()
Build.RadialRequested = Signal.new()
Build.RoomChanged = Signal.new()
Build.ModeChanged = Signal.new()

local BUILD_PHASES = { Build = true, Practice = true, Freeplay = true }
local VALID_COLOR = Color3.fromRGB(64, 196, 120)
local INVALID_COLOR = Color3.fromRGB(230, 80, 70)

local Input: any = nil
local DecorTools: any = nil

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
local ViewCam: any = nil
local orbitOn = false

-- wave 2 state
local inputCfg: any = {}
local buildCfg: any = {}
local sel: any = SelectionSet.new(50)
local snapOn = true
local fineMode = false
local addMode = false
local clipboard: any = nil
local clipSource: any = nil -- { x, z } min corner the clipboard was copied from
local level: number? = nil
local highlightPool: { Highlight } = {}
local groupBox: SelectionBox? = nil
local groupBoxPart: Part? = nil
local rotateHandle: Part? = nil
local groupDrag: any = nil -- { uids, startCell, delta, pivots, valid }
local rotDrag: any = nil -- { acc, free, lastMove, startAngle, centre2d, source }
local SEL_COLOR = Color3.fromRGB(255, 214, 102)

-- wave 3 state
local gridStuds = 0.5
local userRotated = false
local lastSnap: any = nil
local guidePool: { Part } = {}
local readoutPool: { BillboardGui } = {}
local snapAnchor: Part? = nil
local mountHL: Highlight? = nil
local eyedropper = false
local invDrag: any = nil
local arrowHandles: { Part } = {}
local ringAnchor: Part? = nil
local ringRadius: number? = nil
local ringCentreLocal: Vector3? = nil
local hideHandles: () -> () = function() end
local clearSnapVisuals: () -> () = function() end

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

local refreshSelectionVisual: () -> () = function() end
local destroyGhost: () -> () = function() end

local function roomChanged()
	decorCall("setRoom", room)
	if ViewCam then
		pcall(ViewCam.setRoom, ViewCam, geometry(), plotOrigin, limits().gridUnitStuds)
		pcall(ViewCam.markDirty, ViewCam)
	end
	refreshSelectionVisual()
	Build.RoomChanged:fire(room)
end

local registryRef: any = nil
-- Room detail follows the client quality tier (World), unless something like
-- photo mode temporarily forces "high".
local TIER_DETAIL = { low = "low", medium = "med", high = "high" }
local detailOverride: string? = nil
local function roomDetail(): string
	if detailOverride then
		return detailOverride
	end
	local W = registryRef and registryRef.World
	local okT, t = pcall(function()
		return W and W:getTier()
	end)
	return TIER_DETAIL[if okT and type(t) == "string" then t else "medium"] or "med"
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
		{ origin = plotOrigin, includeCanvases = true, name = "MyRoom", detail = roomDetail() }
	)
	if ok then
		localModel = m
	else
		warn("[Build] render failed: " .. tostring(m))
	end
	decorCall("setRoomModel", localModel)
	if ViewCam then
		pcall(ViewCam.setRoomModel, ViewCam, localModel)
	end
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
	elseif mode == "moving" and selectedUid and room and room.items[selectedUid] then
		Build.SelectionChanged:fire({
			kind = "moving",
			uid = selectedUid,
			itemId = room.items[selectedUid].itemId,
			uids = { selectedUid },
		})
	elseif mode == "item" and selectedUid and room and room.items[selectedUid] then
		local list = sel:list()
		if #list > 1 then
			Build.SelectionChanged:fire({
				kind = "group",
				uid = selectedUid,
				itemId = room.items[selectedUid].itemId,
				uids = list,
				count = #list,
			})
		else
			Build.SelectionChanged:fire({
				kind = "item",
				uid = selectedUid,
				itemId = room.items[selectedUid].itemId,
				uids = { selectedUid },
			})
		end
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

-- Public: force a room detail level ("low"|"med"|"high"), or nil to follow
-- the quality tier again. Used by photo mode (always "high").
function Build:setRoomDetail(detailLevel: string?)
	detailOverride = detailLevel
	if localModel and room then
		local ok = pcall(Renderer.setModelDetail, localModel, room, roomDetail())
		if not ok then
			renderAll()
		end
	end
end

-- Public: the client model of one of your placed items (for Effects/World).
function Build:getItemModel(uid: number): Model?
	return itemModel(uid)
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

-- ------------------------------------------------------------ selection visuals

local function maxHighlights(): number
	return math.clamp(buildCfg.maxHighlights or 12, 1, 30)
end

local function poolHighlight(i: number): Highlight
	local hl = highlightPool[i]
	if hl == nil or hl.Parent == nil then
		local h = Instance.new("Highlight")
		h.Name = "Sel" .. i
		h.FillTransparency = 1
		h.OutlineTransparency = 0
		h.OutlineColor = SEL_COLOR
		h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		h.Enabled = false
		h.Parent = getLocalFolder()
		highlightPool[i] = h
		hl = h
	end
	return hl
end

local function hideGroupBox()
	if groupBox then
		groupBox.Visible = false
	end
	hideHandles()
end

local function clearSelectionHighlight()
	for _, hl in highlightPool do
		hl.Enabled = false
		hl.Adornee = nil
	end
	hideGroupBox()
end

-- Union of item bounding boxes in room-local space.
local function selectionBoxLocal(uids: { number }): (CFrame?, Vector3?)
	local o = origin()
	if o == nil then
		return nil, nil
	end
	local mn, mx =
		Vector3.new(math.huge, math.huge, math.huge), Vector3.new(-math.huge, -math.huge, -math.huge)
	local any = false
	for _, uid in uids do
		local im = itemModel(uid)
		if im then
			local cf, size = im:GetBoundingBox()
			local half = size / 2
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local p = (o :: CFrame):PointToObjectSpace(
							cf * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)
						)
						mn = mn:Min(p)
						mx = mx:Max(p)
						any = true
					end
				end
			end
		end
	end
	if not any then
		return nil, nil
	end
	return CFrame.new((mn + mx) / 2), mx - mn
end

local ARROWS = {
	{ kind = "arrow_px", dir = Vector3.new(1, 0, 0), glyph = "▶" },
	{ kind = "arrow_nx", dir = Vector3.new(-1, 0, 0), glyph = "◀" },
	{ kind = "arrow_pz", dir = Vector3.new(0, 0, 1), glyph = "▼" },
	{ kind = "arrow_nz", dir = Vector3.new(0, 0, -1), glyph = "▲" },
}

local function handlePart(name: string, glyph: string): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(1.1, 1.1, 1.1)
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = SEL_COLOR
	local bb = Instance.new("BillboardGui")
	bb.Name = "Icon"
	bb.AlwaysOnTop = true
	bb.Size = UDim2.fromOffset(44, 44) -- a thumb-sized target
	bb.Adornee = p
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = glyph
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.4
	label.Parent = bb
	bb.Parent = p
	return p
end

hideHandles = function()
	if rotateHandle then
		rotateHandle.Parent = nil
	end
	for _, a in arrowHandles do
		a.Parent = nil
	end
	if ringAnchor then
		ringAnchor.Parent = nil
	end
end

-- Move handles: four arrows (axis drag / tap = one grid step) and a rotate ring with a grip.
local function placeHandle(uids: { number })
	local o = origin()
	local cf, size = selectionBoxLocal(uids)
	if o == nil or cf == nil or size == nil or not Build:isActive() then
		hideHandles()
		return
	end
	local folder = getLocalFolder()
	local c = (cf :: CFrame).Position
	local sz = size :: Vector3
	local radius = math.max(sz.X, sz.Z) / 2 + 1.6
	ringRadius = radius
	ringCentreLocal = Vector3.new(c.X, 0.15, c.Z)
	-- ring
	if ringAnchor == nil then
		local a = Instance.new("Part")
		a.Name = "RotateRing"
		a.Anchored = true
		a.CanCollide = false
		a.CanQuery = false
		a.CanTouch = false
		a.Transparency = 1
		a.Size = Vector3.new(0.2, 0.2, 0.2)
		local ring = Instance.new("CylinderHandleAdornment")
		ring.Name = "Ring"
		ring.AlwaysOnTop = true
		ring.ZIndex = 1
		ring.Color3 = SEL_COLOR
		ring.Transparency = 0.25
		ring.Adornee = a
		ring.CFrame = CFrame.Angles(math.rad(90), 0, 0) -- axis vertical
		ring.Parent = a
		ringAnchor = a
	end
	local anchor = ringAnchor :: Part
	anchor.CFrame = (o :: CFrame) * CFrame.new(ringCentreLocal :: Vector3)
	local ringAd = anchor:FindFirstChild("Ring") :: CylinderHandleAdornment?
	if ringAd then
		ringAd.Radius = radius
		ringAd.InnerRadius = radius - 0.22
		ringAd.Height = 0.06
	end
	anchor.Parent = folder
	-- grip on the ring
	if rotateHandle == nil then
		rotateHandle = handlePart("RotateHandle", "⟳")
	end
	local grip = rotateHandle :: Part
	grip.CFrame = (o :: CFrame) * CFrame.new(c.X + radius * 0.7071, 0.7, c.Z - radius * 0.7071)
	grip.Parent = folder
	-- arrows just outside the selection box
	for i, a in ARROWS do
		local part = arrowHandles[i]
		if part == nil then
			part = handlePart("Move_" .. a.kind, a.glyph)
			arrowHandles[i] = part
		end
		local off = Vector3.new(a.dir.X * (sz.X / 2 + 1), 0.7, a.dir.Z * (sz.Z / 2 + 1))
		part.CFrame = (o :: CFrame) * CFrame.new(c.X + off.X, off.Y, c.Z + off.Z)
		part.Parent = folder
	end
end

-- Which handle (if any) a screen point grabs: "ring" | "arrow_px" | ... | nil.
local function handleAt(screen: Vector2): string?
	local cam = Workspace.CurrentCamera
	local o = origin()
	if cam == nil or o == nil or mode ~= "item" then
		return nil
	end
	local function near(pos: Vector3, px: number): boolean
		local sp, onScreen = cam:WorldToScreenPoint(pos)
		return onScreen and (Vector2.new(sp.X, sp.Y) - screen).Magnitude <= px
	end
	for i, a in ARROWS do
		local part = arrowHandles[i]
		if part and part.Parent and near(part.Position, 26) then
			return a.kind
		end
	end
	if rotateHandle and rotateHandle.Parent and near(rotateHandle.Position, 30) then
		return "ring"
	end
	-- anywhere along the ring line (sampled; perspective makes it an ellipse on screen)
	if ringAnchor and ringAnchor.Parent and ringCentreLocal and ringRadius then
		for k = 0, 23 do
			local t = k / 24 * 2 * math.pi
			local lp = (ringCentreLocal :: Vector3)
				+ Vector3.new(math.cos(t), 0, math.sin(t)) * (ringRadius :: number)
			if near((o :: CFrame) * lp, 18) then
				return "ring"
			end
		end
	end
	return nil
end

local function onHandle(screen: Vector2): boolean
	return handleAt(screen) ~= nil
end

local function arrowAxis(kind: string): Vector3?
	for _, a in ARROWS do
		if a.kind == kind then
			return a.dir
		end
	end
	return nil
end

local function showSelection(tint: Color3?, fill: number?)
	local uids = sel:list()
	local n = math.min(#uids, maxHighlights())
	for i = 1, #highlightPool do
		if i > n then
			highlightPool[i].Enabled = false
			highlightPool[i].Adornee = nil
		end
	end
	for i = 1, n do
		local hl = poolHighlight(i)
		hl.Adornee = itemModel(uids[i])
		hl.OutlineColor = tint or SEL_COLOR
		hl.FillColor = tint or SEL_COLOR
		hl.FillTransparency = fill or 1
		hl.Enabled = hl.Adornee ~= nil
	end
	-- beyond the highlight cap: one box around the whole group (two instances total)
	if #uids > n then
		local cf, size = selectionBoxLocal(uids)
		local o = origin()
		if cf and size and o then
			if groupBoxPart == nil then
				local p = Instance.new("Part")
				p.Name = "GroupBounds"
				p.Anchored = true
				p.CanCollide = false
				p.CanQuery = false
				p.CanTouch = false
				p.Transparency = 1
				groupBoxPart = p
				local sb = Instance.new("SelectionBox")
				sb.LineThickness = 0.08
				sb.Adornee = p
				sb.Parent = p
				groupBox = sb
			end
			local gp = groupBoxPart :: Part
			gp.Size = (size :: Vector3) + Vector3.new(0.2, 0.2, 0.2)
			gp.CFrame = (o :: CFrame) * (cf :: CFrame)
			gp.Parent = getLocalFolder()
			local sb = groupBox :: SelectionBox
			sb.Color3 = tint or SEL_COLOR
			sb.Visible = true
		end
	elseif groupBox then
		groupBox.Visible = false
	end
	if #uids > 0 and mode == "item" then
		placeHandle(uids)
	else
		hideHandles()
	end
end

refreshSelectionVisual = function()
	if mode == "item" and sel:count() > 0 and groupDrag == nil and rotDrag == nil then
		showSelection()
	end
end

-- ------------------------------------------------------------ mirror sync

-- Replaces the mirror; re-renders incrementally when the room is the same
-- template, otherwise rebuilds the local model.
local function setRoom(newRoom: any, newRev: number?)
	local before = room
	room = newRoom
	rev = newRev or rev
	local pruned = sel:prune(room)
	if selectedUid and (room == nil or room.items[selectedUid] == nil) then
		if mode == "moving" then
			destroyGhost()
			mode = if sel:count() > 0 then "item" else nil
		end
		selectedUid = sel:first()
		if selectedUid == nil and mode == "item" then
			mode = nil
		end
		pruned = true
	end
	if pruned then
		if mode == nil then
			clearSelectionHighlight()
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

local function remoteExists(name: string): boolean
	return RemotesFolder:FindFirstChild(name) ~= nil
end

local function sameList(a: { number }?, b: any): boolean
	if a == nil or type(b) ~= "table" then
		return true -- nothing to compare
	end
	if #(a :: { number }) ~= #b then
		return false
	end
	for i, v in a :: { number } do
		if b[i] ~= v then
			return false
		end
	end
	return true
end

-- Runs `cmd` on the mirror, then sends the remote. For base remotes rejections come back as
-- RoomSync; for the wave-2 ops (`rollback` = true) a rejection or a uid mismatch also asks for
-- the authoritative room explicitly, so a wrong prediction never sticks.
local function optimistic(
	cmd: any,
	remote: string,
	payload: any,
	onLocal: ((number?) -> ())?,
	opts: any?
): (boolean, string?)
	if room == nil or locked then
		return false, "locked"
	end
	local o = opts or {}
	if not remoteExists(remote) then
		Build.Rejected:fire("unavailable")
		return false, "unavailable"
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
		local mismatch = false
		if type(res) == "table" and res.ok then
			if uid and res.uid and res.uid ~= uid then
				mismatch = true
			end
			if o.info and res.uids ~= nil and not sameList(o.info.uids, res.uids) then
				mismatch = true
			end
		end
		local rejected = type(res) ~= "table" or res.ok ~= true
		if mismatch or (o.rollback and rejected) then
			-- predicted state diverged: ask for the authoritative room
			local r = Net.invoke("RequestResync", {})
			if type(r) == "table" and r.ok then
				queuedSync = {
					rev = r.rev,
					encoded = r.encoded,
					reason = if mismatch then "uid_mismatch" else "rollback",
				}
			end
		end
		opDone(res)
		if mismatch and o.onServerUids and type(res) == "table" and type(res.uids) == "table" then
			o.onServerUids(res.uids)
		end
	end)
	return true, nil
end

-- ------------------------------------------------------------ ghost

destroyGhost = function()
	if ghost then
		ghost:Destroy()
		ghost = nil
	end
	ghostState = nil
	lastSnap = nil
	clearSnapVisuals()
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
-- ------------------------------------------------------------ wave 3: smart snapping

local function snapCfg(): any
	return inputCfg.snap or {}
end

local function isRugDef(def: any): boolean
	return def.category == "rugs" or (def.tags ~= nil and table.find(def.tags, "rug") ~= nil)
end

-- Floor / ceiling footprints of the other items on the same layer (grid units).
local function layerRects(surface: string, layerY: number, ignore: number?): ({ any }, { any })
	local others, rugs = {}, {}
	if room == nil then
		return others, rugs
	end
	local u = limits().gridUnitStuds
	for uid, it in room.items do
		if uid ~= ignore and it.surface == surface and (surface ~= "floor" or it.cell.y == layerY) then
			local def = catalog():get(it.itemId)
			if def then
				local w, d = Grid.footprint(def.footprint, it.rotation, u)
				local r = { x = it.cell.x, z = it.cell.z, w = w, d = d }
				if surface == "floor" and isRugDef(def) then
					table.insert(rugs, r)
				else
					table.insert(others, r)
				end
			end
		end
	end
	return others, rugs
end

-- Smart floor / ceiling spot for the ghost: grid size, wall hug + face-out, centre on rugs, align.
local function snapSpot(
	gx: number,
	gz: number,
	def: any,
	surface: string,
	layerY: number
): (number, number, number)
	local u = limits().gridUnitStuds
	local rot = ghostRotation
	local w, d = Grid.footprint(def.footprint, rot, u)
	local fw, fd = Grid.footprint(def.footprint, 0, u)
	local geo = geometry()
	local others, rugs = layerRects(surface, layerY, if mode == "moving" then selectedUid else nil)
	local rug = isRugDef(def)
	local res = Snap.solve({
		centre = { x = gx, z = gz },
		w = w,
		d = d,
		rotation = rot,
		footprint = { fw, fd },
		allowed = def.rotations,
		autoFace = snapCfg().autoFaceOut ~= false and not userRotated and surface == "floor" and not rug,
		walls = if surface == "floor" and geo then geo.walls else {},
		neighbours = if rug then rugs else others,
		surfaces = if rug or surface ~= "floor" then {} else rugs,
		enabled = snapOn,
		step = Snap.gridStep(gridStuds, u),
	}, snapCfg())
	lastSnap = res
	return res.cell.x, res.cell.z, res.rotation
end

-- Free, compatible mount points near the pointer (room-local studs), for drag-over-parent snapping.
local function nearMount(localPos: Vector3, def: any): (number?, string?)
	if room == nil or not snapOn then
		return nil, nil
	end
	local geo = geometry()
	if geo == nil then
		return nil, nil
	end
	local u = limits().gridUnitStuds
	local mounts = {}
	for uid, it in room.items do
		if uid ~= selectedUid then
			local pdef = catalog():get(it.itemId)
			if pdef and pdef.mountPoints and #pdef.mountPoints > 0 then
				local pcf = Renderer.itemLocalCFrame(room, uid, geo, Config.items(), u)
				if pcf then
					for _, mp in pdef.mountPoints do
						local ok = true
						if mp.accepts and #mp.accepts > 0 then
							ok = false
							for _, tag in def.tags or {} do
								if table.find(mp.accepts, tag) then
									ok = true
								end
							end
						end
						if ok then
							local free = true
							for _, other in room.items do
								if
									other.parentUid == uid
									and other.mountPoint == mp.name
									and other.uid ~= selectedUid
								then
									free = false
								end
							end
							local p = pcf * Vector3.new(mp.offset[1], mp.offset[2], mp.offset[3])
							table.insert(mounts, {
								parentUid = uid,
								name = mp.name,
								pos = { x = p.X, y = p.Y, z = p.Z },
								free = free,
							})
						end
					end
				end
			end
		end
	end
	local best = Snap.mountTarget({ x = localPos.X, y = localPos.Y, z = localPos.Z }, mounts, snapCfg())
	if best then
		return best.parentUid, best.name
	end
	return nil, nil
end

-- Guide lines, distance labels and the mount-target highlight (pooled, local only).
local function poolPart(i: number): Part
	local p = guidePool[i]
	if p == nil then
		local np = Instance.new("Part")
		np.Name = "SnapGuide" .. i
		np.Anchored = true
		np.CanCollide = false
		np.CanQuery = false
		np.CanTouch = false
		np.CastShadow = false
		np.Material = Enum.Material.Neon
		np.Color = Color3.fromRGB(120, 200, 255)
		np.Transparency = 0.2
		guidePool[i] = np
		p = np
	end
	return p
end

local function poolLabel(i: number): BillboardGui
	local b = readoutPool[i]
	if b == nil then
		local bb = Instance.new("BillboardGui")
		bb.Name = "SnapReadout" .. i
		bb.AlwaysOnTop = true
		bb.Size = UDim2.fromOffset(56, 22)
		local t = Instance.new("TextLabel")
		t.Name = "Text"
		t.Size = UDim2.fromScale(1, 1)
		t.BackgroundColor3 = Color3.fromRGB(30, 34, 48)
		t.BackgroundTransparency = 0.25
		t.TextColor3 = Color3.new(1, 1, 1)
		t.Font = Enum.Font.GothamBold
		t.TextScaled = true
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.4, 0)
		c.Parent = t
		t.Parent = bb
		readoutPool[i] = bb
		b = bb
	end
	return b
end

clearSnapVisuals = function()
	for _, p in guidePool do
		p.Parent = nil
	end
	for _, b in readoutPool do
		b.Parent = nil
	end
	if mountHL then
		mountHL.Enabled = false
		mountHL.Adornee = nil
	end
end

local function drawSnapVisuals(p: any)
	clearSnapVisuals()
	local o = origin()
	if o == nil or p == nil then
		return
	end
	local u = limits().gridUnitStuds
	local folder = getLocalFolder()
	if p.surface == "mount" and p.parentUid then
		if mountHL == nil or mountHL.Parent == nil then
			local h = Instance.new("Highlight")
			h.Name = "MountTarget"
			h.FillTransparency = 0.75
			h.FillColor = Color3.fromRGB(120, 200, 255)
			h.OutlineColor = Color3.fromRGB(120, 200, 255)
			h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			h.Parent = folder
			mountHL = h
		end
		local hl = mountHL :: Highlight
		hl.Adornee = itemModel(p.parentUid)
		hl.Enabled = hl.Adornee ~= nil
		return
	end
	local s = lastSnap
	if s == nil or (p.surface ~= "floor" and p.surface ~= "ceiling") or not snapOn then
		return
	end
	local y = if p.surface == "floor" then p.cell.y * u + 0.06 else 0.06
	local maxG = snapCfg().maxGuides or 4
	for i, g in s.guides do
		if i > maxG then
			break
		end
		local part = poolPart(i)
		local len = math.max((g.to - g.from) * u, 0.2)
		local mid = (g.from + g.to) / 2 * u
		if g.axis == "x" then
			part.Size = Vector3.new(0.08, 0.04, len)
			part.CFrame = (o :: CFrame) * CFrame.new(g.value * u, y, mid)
		else
			part.Size = Vector3.new(len, 0.04, 0.08)
			part.CFrame = (o :: CFrame) * CFrame.new(mid, y, g.value * u)
		end
		part.Parent = folder
	end
	local maxR = snapCfg().maxReadouts or 4
	local n = 0
	for _, r in s.readouts do
		if n >= maxR then
			break
		end
		if r.dist > 0 then
			n += 1
			local bb = poolLabel(n)
			local mx, mz = (r.from.x + r.to.x) / 2 * u, (r.from.z + r.to.z) / 2 * u
			if snapAnchor == nil then
				local a = Instance.new("Part")
				a.Name = "SnapAnchor"
				a.Anchored = true
				a.CanCollide = false
				a.CanQuery = false
				a.CanTouch = false
				a.Transparency = 1
				a.Size = Vector3.new(0.1, 0.1, 0.1)
				snapAnchor = a
			end
			local anchor = snapAnchor :: Part
			anchor.CFrame = CFrame.new((o :: CFrame).Position)
			anchor.Parent = folder
			bb.Adornee = anchor
			bb.StudsOffsetWorldSpace = (o :: CFrame):VectorToWorldSpace(Vector3.new(mx, y + 0.3, mz))
			local label = bb:FindFirstChild("Text") :: TextLabel
			label.Text = string.format("%.1f", r.dist * u)
			bb.Parent = folder
		end
	end
end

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
	-- 1b. drag over a parent: the nearest free compatible mount point within reach
	if has(def.surfaces, "mount") then
		local puid, point = nearMount(localPos, def)
		if puid and point then
			return {
				surface = "mount",
				cell = { x = 0, y = 0, z = 0 },
				rotation = ghostRotation,
				parentUid = puid,
				mountPoint = point,
			}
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
	local _ = w + d
	-- 3. ceiling (pointer on the ceiling, or a ceiling-only item)
	local onCeiling = localNormal ~= nil and localNormal.Y < -0.5
	if has(def.surfaces, "ceiling") and (onCeiling or not has(def.surfaces, "floor")) then
		local sx, sz, srot = snapSpot(gx, gz, def, "ceiling", 0)
		return { surface = "ceiling", cell = { x = sx, y = 0, z = sz }, rotation = srot }
	end
	-- 4. floor, or the mezzanine when the pointer is on it
	if has(def.surfaces, "floor") then
		local floorY = 0
		local mz = geo.mezzanine
		if mz and gy >= mz.height - 1 and Geometry.cellInMezzanine(geo, math.floor(gx), math.floor(gz)) then
			floorY = mz.height
		end
		local sx, sz, srot = snapSpot(gx, gz, def, "floor", floorY)
		return { surface = "floor", cell = { x = sx, y = floorY, z = sz }, rotation = srot }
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
	drawSnapVisuals(p)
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
	for _, drag in { groupDrag, rotDrag } do
		if drag and drag.pivots then
			for uid, cf in drag.pivots do
				local im = itemModel(uid)
				if im then
					im:PivotTo(cf)
				end
			end
		end
	end
	groupDrag, rotDrag = nil, nil
	if invDrag then
		for _, c in invDrag.conns do
			c:Disconnect()
		end
		invDrag = nil
	end
	sel:clear()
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
	userRotated = false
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
	if mode == "moving" and selectedUid and selectedUid ~= uid then
		setLocalHidden(selectedUid, false)
	end
	destroyGhost()
	sel:set({ uid })
	mode, selectedUid, placingId = "item", uid, nil
	showSelection()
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

local function moveSelectedOne()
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

local function rotateOnce(step: number)
	if mode == "placing" or mode == "moving" then
		userRotated = true -- the player chose a facing: wall-hug stops auto-facing
		local def = currentDef()
		if def == nil then
			return
		end
		for _ = 1, 4 do
			ghostRotation = (ghostRotation + step) % 4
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
			r = (r + step) % 4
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

local function duplicateSelectedOne(): boolean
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

local function deleteSelectedOne(): boolean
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

local function recolorSelectedOne(slot: string, color: string?, material: any?): any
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

-- ------------------------------------------------------------ camera (ViewCamera)

local function syncViewCamera()
	if ViewCam then
		pcall(ViewCam.setRoom, ViewCam, geometry(), origin(), limits().gridUnitStuds)
		pcall(ViewCam.setRoomModel, ViewCam, roomModel())
	end
end

function Build:setOrbitCamera(on: boolean)
	orbitOn = on
	if ViewCam then
		syncViewCamera()
		ViewCam:setEnabled(on)
	end
end

function Build:rotateView(dir: number)
	if not orbitOn then
		Build:setOrbitCamera(true)
	end
	if ViewCam then
		ViewCam:rotateStep(if dir < 0 then -1 else 1)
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

-- ------------------------------------------------------------ wave 2: multi-select & group ops

local function gridU(): number
	return limits().gridUnitStuds
end

local function capture(uids: { number }): any
	if type(Group.capture) == "function" then
		local clip = Group.capture(room, uids, catalog(), gridU())
		return clip
	end
	return GroupOps.makeClipboard(room, uids, catalog(), gridU())
end

local function fineCommand(req: any): any
	if type(Commands.fineTransform) == "function" then
		return Commands.fineTransform(req, deps())
	end
	return GroupOps.fineTransform(req, deps(), buildCfg)
end

function Build:hasPerk(name: string): boolean
	if level == nil then
		return true -- unknown: let the server decide
	end
	local ok, eco = pcall(Config.get, "economy")
	local perk = ok and type(eco) == "table" and eco.perks and eco.perks[name]
	if type(perk) ~= "table" or type(perk.level) ~= "number" then
		return true
	end
	return (level :: number) >= perk.level
end

local function haptic(kind: string)
	local h = inputCfg.haptics
	if type(h) ~= "table" or h.enabled == false then
		return
	end
	local strength = if type(h[kind]) == "number" then h[kind] else 0.3
	local duration = if type(h.duration) == "number" then h.duration else 0.06
	pcall(function()
		if Input and Input.lastDevice == "gamepad" then
			local pad = Enum.UserInputType.Gamepad1
			if
				HapticService:IsVibrationSupported(pad)
				and HapticService:IsMotorSupported(pad, Enum.VibrationMotor.Small)
			then
				HapticService:SetMotor(pad, Enum.VibrationMotor.Small, strength)
				task.delay(duration, function()
					pcall(HapticService.SetMotor, HapticService, pad, Enum.VibrationMotor.Small, 0)
				end)
			end
		else
			-- phones: HapticEffect where the engine supports it (errors are swallowed by the pcall)
			local eff = (Instance.new :: any)("HapticEffect")
			eff.Type = if kind == "reject"
				then (Enum :: any).HapticEffectType.UINotification
				else (Enum :: any).HapticEffectType.UIClick
			eff.Parent = getLocalFolder()
			eff:Play()
			task.delay(0.5, function()
				eff:Destroy()
			end)
		end
	end)
end

Build.Rejected:connect(function()
	haptic("reject")
end)

local function fireModes()
	Build.ModeChanged:fire({
		snap = snapOn,
		fine = fineMode,
		addMode = addMode,
		gridStuds = gridStuds,
		eyedropper = eyedropper,
	})
end

function Build:getSelection(): { number }
	if mode == "moving" and selectedUid then
		return { selectedUid }
	end
	return if mode == "item" then sel:list() else {}
end

function Build:selectMany(uids: { number })
	if room == nil or type(uids) ~= "table" then
		return
	end
	local keep: { number } = {}
	for _, u in uids do
		if type(u) == "number" and room.items[u] then
			table.insert(keep, u)
		end
	end
	if #keep == 0 then
		Build:cancel()
		return
	end
	if mode == "moving" and selectedUid then
		setLocalHidden(selectedUid, false)
	end
	destroyGhost()
	sel:set(keep)
	mode, placingId = "item", nil
	selectedUid = sel:first()
	showSelection()
	fireSelection()
end

function Build:clearSelection()
	if mode == "item" or mode == "moving" then
		Build:cancel()
	end
end

function Build:addToSelection(uid: number): boolean
	if room == nil or room.items[uid] == nil then
		return false
	end
	if mode ~= "item" then
		Build:select(uid)
		return true
	end
	local added = sel:add(uid)
	if not added then
		Build.Rejected:fire("selection_full")
		return false
	end
	selectedUid = sel:first()
	showSelection()
	fireSelection()
	return true
end

function Build:toggleSelection(uid: number)
	if room == nil or room.items[uid] == nil then
		return
	end
	if mode ~= "item" then
		Build:select(uid)
		return
	end
	sel:toggle(uid)
	if sel:count() == 0 then
		Build:cancel()
		return
	end
	selectedUid = sel:first()
	showSelection()
	fireSelection()
end

function Build:selectAll()
	if room == nil or not Build:isActive() then
		return
	end
	local all: { number } = {}
	for _, u in State.sortedUids(room) do
		if room.items[u].surface ~= "mount" then
			table.insert(all, u)
		end
	end
	Build:selectMany(all)
end

function Build:setAddMode(on: boolean)
	addMode = on == true
	fireModes()
end

function Build:setSnap(on: boolean)
	snapOn = on == true
	fireModes()
	haptic("snap")
end

function Build:isSnap(): boolean
	return snapOn
end

function Build:setFineMode(on: boolean)
	fineMode = on == true
	fireModes()
end

function Build:isFineMode(): boolean
	return fineMode
end

local function isGroup(): boolean
	return mode == "item" and sel:count() > 1
end

-- One SelectionOp, predicted with the same group code the server runs.
local function groupOp(req: any, onLocalUids: (({ number }) -> ())?): boolean
	if room == nil or not Build:isActive() then
		return false
	end
	if not Build:hasPerk("multi_select") then
		Build.Rejected:fire("perk_multi_select")
		return false
	end
	local cmd, info = Group.selectionOp(req, deps())
	local ok = optimistic(cmd, "SelectionOp", req, function()
		if onLocalUids then
			onLocalUids(table.clone(info.uids))
		end
	end, {
		rollback = true,
		info = if req.op == "duplicate" then info else nil,
		onServerUids = if onLocalUids
			then function(uids: { number })
				onLocalUids(uids)
			end
			else nil,
	})
	if ok then
		haptic("place")
	end
	return ok
end

local function groupMove(delta: { x: number, y: number, z: number }): boolean
	local uids = sel:list()
	return groupOp({ op = "move", uids = uids, delta = delta }, function()
		showSelection()
	end)
end

function Build:copy(): boolean
	if room == nil or mode ~= "item" or sel:count() == 0 then
		return false
	end
	local uids = sel:list()
	local clip = capture(uids)
	if clip == nil then
		Build.Rejected:fire("bad_surface")
		return false
	end
	clipboard = clip
	local b = if type(Group.bounds) == "function" then Group.bounds(room, uids, catalog(), gridU()) else nil
	clipSource = if b then { x = b.minX, z = b.minZ, y = 0 } else nil
	if remoteExists("SelectionOp") then
		task.spawn(function()
			local res = Net.invoke("SelectionOp", { op = "copy", uids = uids })
			if type(res) == "table" and res.ok == false then
				Build.Rejected:fire(res.reason or "rejected")
			end
		end)
	end
	haptic("select")
	return true
end

-- Paste: at `cell` (min corner) or next to where the clipboard was copied from.
function Build:paste(cell: any?, rotation: number?): boolean
	if room == nil or clipboard == nil or not Build:isActive() then
		return false
	end
	local rot = (rotation or 0) % 4
	local candidates: { any } = {}
	if type(cell) == "table" then
		table.insert(candidates, { x = cell.x, y = cell.y or 0, z = cell.z })
	else
		local base = clipSource or { x = 0, y = 0, z = 0 }
		local off = buildCfg.pasteOffsetGrid or 2
		local w, d = clipboard.w or 0, clipboard.d or 0
		for _, o in { { off, off }, { w, 0 }, { 0, d }, { -w, 0 }, { 0, -d }, { w, d }, { -off, -off } } do
			table.insert(candidates, { x = base.x + o[1], y = 0, z = base.z + o[2] })
		end
	end
	for _, c in candidates do
		local req = { cell = c, rotation = rot }
		local probe = State.clone(room)
		local cmd = Group.paste(clipboard, req, deps())
		if cmd.apply(probe) then
			local cmd2, info = Group.paste(clipboard, req, deps())
			local function selectNew(uids: { number })
				task.defer(function()
					Build:selectMany(uids)
				end)
			end
			local ok = optimistic(cmd2, "Paste", req, function()
				selectNew(table.clone(info.uids))
			end, { rollback = true, info = info, onServerUids = selectNew })
			if ok then
				haptic("place")
			end
			return ok
		end
	end
	Build.Rejected:fire("no_space")
	return false
end

local function groupDuplicate(): boolean
	local uids = sel:list()
	local d = Group.duplicateDelta(room, uids, catalog(), gridU())
	local tries = { d, { x = -d.x, y = 0, z = 0 }, { x = 0, y = 0, z = d.x }, { x = 0, y = 0, z = -d.x } }
	for _, delta in tries do
		local req = { op = "duplicate", uids = uids, delta = delta }
		local probe = State.clone(room)
		local cmd = Group.selectionOp(req, deps())
		if cmd.apply(probe) then
			return groupOp(req, function(newUids: { number })
				task.defer(function()
					Build:selectMany(newUids)
				end)
			end)
		end
	end
	Build.Rejected:fire("no_space")
	return false
end

-- SetFineTransform for one item, predicted and rolled back like every other op.
local function fineOp(req: any): boolean
	if room == nil or not Build:isActive() then
		return false
	end
	if (req.angle ~= nil or req.fine ~= nil) and not Build:hasPerk("free_rotate") then
		Build.Rejected:fire("perk_free_rotate")
		return false
	end
	if req.scale ~= nil and not Build:hasPerk("resize") then
		Build.Rejected:fire("perk_resize")
		return false
	end
	local ok = optimistic(fineCommand(req), "SetFineTransform", req, function()
		showSelection()
	end, { rollback = true })
	return ok
end

local function single(): any
	if mode == "item" and sel:count() == 1 and selectedUid and room and room.items[selectedUid] then
		return room.items[selectedUid]
	end
	return nil
end

-- `free` (internal): keep the exact degree even with snap on (held-still twist / handle).
function Build:setAngle(deg: number, free: boolean?): boolean
	local it = single()
	if it == nil or type(deg) ~= "number" or deg ~= deg then
		return false
	end
	local a = GroupOps.snapAngle(deg, if snapOn and not free then (buildCfg.rotateSnapDeg or 15) else 0)
	return fineOp({ uid = it.uid, angle = a })
end

function Build:setScale(s: number): boolean
	local it = single()
	if it == nil or type(s) ~= "number" or s ~= s then
		return false
	end
	local mn, mx = buildCfg.scaleMin or 0.75, buildCfg.scaleMax or 1.25
	local v = math.clamp(s, mn, mx)
	if snapOn then
		local st = buildCfg.scaleStep or 0.05
		v = math.clamp(math.floor(v / st + 0.5) * st, mn, mx)
	end
	v = math.floor(v * 100 + 0.5) / 100
	return fineOp({ uid = it.uid, scale = v })
end

local function moveOne(uid: number, dx: number, dy: number, dz: number): boolean
	local it = room and room.items[uid]
	if it == nil or it.surface == "mount" then
		return false
	end
	local req = placementOf(it)
	req.uid = uid
	req.cell = {
		x = it.cell.x + dx,
		y = it.cell.y + dy,
		z = if it.surface == "wall" then it.cell.z else it.cell.z + dz,
	}
	return (optimistic(Commands.move(req, deps()), "MoveItem", req, function()
		showSelection()
	end))
end

-- Nudge the selection: fine mode (one item) = eighth-grid SetFineTransform.fine, else grid steps.
function Build:nudge(dx: number, dz: number): boolean
	if mode == "placing" or mode == "moving" then
		return false
	end
	if mode ~= "item" or sel:count() == 0 or (dx == 0 and dz == 0) then
		return false
	end
	local it = single()
	if fineMode and it then
		local f = it.fine or { 0, 0 }
		local mn, mx = buildCfg.fineMin or -3, buildCfg.fineMax or 3
		local nx, nz = (f[1] or 0) + dx, (f[2] or 0) + dz
		if nx < mn or nx > mx or nz < mn or nz > mx then
			-- past the fine range: step one grid cell and recentre the fine offset
			local gx = if nx > mx then 1 elseif nx < mn then -1 else 0
			local gz = if nz > mx then 1 elseif nz < mn then -1 else 0
			local ok = moveOne(it.uid, gx, 0, gz)
			if ok and (f[1] ~= 0 or f[2] ~= 0) then
				fineOp({ uid = it.uid, fine = { dx = 0, dz = 0 } })
			end
			return ok
		end
		return fineOp({ uid = it.uid, fine = { dx = nx, dz = nz } })
	end
	if isGroup() then
		return groupMove({ x = dx, y = 0, z = dz })
	end
	return moveOne(selectedUid :: number, dx, 0, dz)
end

function Build:getItemFocus(uid: number): (Vector3?, number)
	if room == nil or room.items[uid] == nil then
		return nil, 1
	end
	local geo = geometry()
	if geo == nil then
		return nil, 1
	end
	local cf = Renderer.itemLocalCFrame(room, uid, geo, Config.items(), gridU())
	local def = catalog():get(room.items[uid].itemId)
	local r = if def then math.max(def.footprint[1], def.footprint[2], def.height) / 2 else 1
	if cf == nil then
		return nil, r
	end
	return cf.Position + Vector3.new(0, if def then def.height / 2 else 0, 0), r
end

-- ------------------------------------------------------------ wave 2: drag / lasso / twist

local function floorPoint(screen: Vector2): Vector3?
	local cam = Workspace.CurrentCamera
	local o = origin()
	if cam == nil or o == nil then
		return nil
	end
	local ray = cam:ScreenPointToRay(screen.X, screen.Y)
	local lo = (o :: CFrame):PointToObjectSpace(ray.Origin)
	local ld = (o :: CFrame):VectorToObjectSpace(ray.Direction)
	if math.abs(ld.Y) < 1e-4 then
		return nil
	end
	local t = -lo.Y / ld.Y
	if t < 0 then
		return nil
	end
	return lo + ld * t
end

local function uidAt(screen: Vector2): number?
	local _, _, hit = raycast(screen)
	local m = roomModel()
	local items = m and m:FindFirstChild("Items")
	local node: Instance? = hit
	while node and node.Parent ~= items do
		node = node.Parent
	end
	local uid = node and tonumber(node.Name)
	return if uid and room and room.items[uid] then uid else nil
end

local function restorePivots(drag: any)
	if drag and drag.pivots then
		for uid, cf in drag.pivots do
			local im = itemModel(uid)
			if im then
				im:PivotTo(cf)
			end
		end
	end
end

local function capturePivots(uids: { number }): { [number]: CFrame }
	local out: { [number]: CFrame } = {}
	for _, u in uids do
		local im = itemModel(u)
		if im then
			out[u] = im:GetPivot()
		end
		for _, d in State.descendants(room, u) do
			local dm = itemModel(d)
			if dm then
				out[d] = dm:GetPivot()
			end
		end
	end
	return out
end

local function beginGroupDrag(screen: Vector2, axis: Vector3?)
	local p = floorPoint(screen)
	if p == nil or room == nil then
		return
	end
	local u = gridU()
	local uids = sel:list()
	groupDrag = {
		uids = uids,
		start = Vector3.new(p.X / u, 0, p.Z / u),
		delta = Vector3.zero,
		pivots = capturePivots(Group.roots(room, uids)),
		valid = true,
		axis = axis,
	}
end

local function updateGroupDrag(screen: Vector2)
	local g = groupDrag
	local p = floorPoint(screen)
	local o = origin()
	if g == nil or p == nil or o == nil then
		return
	end
	local u = gridU()
	local step = Snap.gridStep(gridStuds, u)
	local raw = Vector3.new(p.X / u - g.start.X, 0, p.Z / u - g.start.Z)
	if g.axis then
		local a = g.axis :: Vector3
		raw = Vector3.new(math.abs(a.X), 0, math.abs(a.Z)) * raw -- arrow handles lock one axis
	end
	local d = Vector3.new(Snap.quantize(raw.X, step), 0, Snap.quantize(raw.Z, step))
	if d == g.delta then
		return
	end
	g.delta = d
	local probe = State.clone(room)
	local ok = (
		Group.selectionOp({ op = "move", uids = g.uids, delta = { x = d.X, y = 0, z = d.Z } }, deps())
	).apply(probe)
	g.valid = ok == true or d == Vector3.zero
	local shift = (o :: CFrame):VectorToWorldSpace(d * u)
	for uid, cf in g.pivots do
		local im = itemModel(uid)
		if im then
			im:PivotTo(cf + shift)
		end
	end
	showSelection(if g.valid then VALID_COLOR else INVALID_COLOR, 0.6)
	Build.GhostChanged:fire(g.valid, if g.valid then nil else "overlap")
	haptic("snap")
end

local function endGroupDrag(commit: boolean)
	local g = groupDrag
	groupDrag = nil
	if g == nil then
		return
	end
	restorePivots(g)
	showSelection()
	if commit and g.delta ~= Vector3.zero then
		if g.valid and #g.uids == 1 then
			moveOne(g.uids[1], g.delta.X, 0, g.delta.Z)
		elseif g.valid then
			groupMove({ x = g.delta.X, y = 0, z = g.delta.Z })
		else
			Build.Rejected:fire("overlap")
		end
	end
end

-- Rotation preview: spin the selected models about the group centre (local only).
local function selectionCentre(): Vector3?
	local cf = selectionBoxLocal(sel:list())
	local o = origin()
	if cf == nil or o == nil then
		return nil
	end
	return (o :: CFrame) * (cf :: CFrame).Position
end

local function previewRotation(angle: number)
	local r = rotDrag
	if r == nil or r.centre == nil then
		return
	end
	local rot = CFrame.new(r.centre) * CFrame.Angles(0, -angle, 0) * CFrame.new(-r.centre)
	for uid, cf in r.pivots do
		local im = itemModel(uid)
		if im then
			im:PivotTo(rot * cf)
		end
	end
end

local function beginRotate(source: string, screen: Vector2?)
	if mode ~= "item" or sel:count() == 0 or room == nil then
		return
	end
	local centre = selectionCentre()
	local cam = Workspace.CurrentCamera
	local c2: Vector2? = nil
	if centre and cam then
		local sp = cam:WorldToScreenPoint(centre)
		c2 = Vector2.new(sp.X, sp.Y)
	end
	rotDrag = {
		source = source,
		acc = 0,
		free = false,
		lastMove = os.clock(),
		lastAcc = 0,
		centre = centre,
		centre2d = c2,
		startAngle = if screen and c2 then math.atan2(screen.Y - c2.Y, screen.X - c2.X) else 0,
		pivots = capturePivots(Group.roots(room, sel:list())),
		steps = 0,
	}
end

-- Snapped preview angle: quarter turns normally; 15° (or free after holding still) with the
-- free_rotate perk on a single item in fine mode or with snap off.
local function rotationStepDeg(): number
	local r = rotDrag
	local it = single()
	local canFree = it ~= nil and (fineMode or not snapOn) and Build:hasPerk("free_rotate")
	if not canFree then
		return 90
	end
	if r and r.free then
		return 1
	end
	return buildCfg.rotateSnapDeg or 15
end

local function updateRotate(acc: number)
	local r = rotDrag
	if r == nil then
		return
	end
	local now = os.clock()
	if math.abs(acc - r.lastAcc) > math.rad(1.5) then
		r.lastMove = now
	elseif
		not r.free
		and now - r.lastMove >= (buildCfg.freeAngleHoldTime or 0.45)
		and rotationStepDeg() < 90
	then
		r.free = true -- held still: free angle from here on
		haptic("select")
	end
	r.lastAcc = acc
	r.acc = acc
	local step = math.rad(rotationStepDeg())
	local snapped = math.floor(acc / step + 0.5) * step
	if snapped ~= r.steps then
		r.steps = snapped
		haptic("snap")
	end
	previewRotation(snapped)
end

local function endRotate(commit: boolean)
	local r = rotDrag
	rotDrag = nil
	if r == nil then
		return
	end
	restorePivots(r)
	showSelection()
	if not commit then
		return
	end
	local stepDeg = rotationStepDeg()
	-- gestures report clockwise-on-screen as positive; rotation index / angle grow
	-- counter-clockwise seen from above (index + 1 turns -Z toward -X), hence the minus
	local deg = -math.deg(r.steps or 0)
	if stepDeg < 90 then
		local it = single()
		if it then
			local base = if it.angle ~= nil then it.angle else it.rotation * 90
			Build:setAngle(base + deg, r.free == true)
		end
		return
	end
	local k = math.floor(deg / 90 + 0.5) % 4
	if k ~= 0 then
		Build:rotate(if k == 3 then -1 else 1, if k == 2 then 2 else 1)
	end
end

local function lassoSelect(points: { any })
	if room == nil then
		return
	end
	if Gestures.lassoArea(points) < 400 then
		return -- a scribble, not a lasso
	end
	local cam = Workspace.CurrentCamera
	local o = origin()
	if cam == nil or o == nil then
		return
	end
	local inside: { number } = {}
	for _, uid in State.sortedUids(room) do
		local it = room.items[uid]
		if it.surface ~= "mount" then
			local p = Build:getItemFocus(uid)
			if p then
				local sp, onScreen = cam:WorldToScreenPoint((o :: CFrame) * p)
				if onScreen and Gestures.pointInLasso(points, { x = sp.X, y = sp.Y }) then
					table.insert(inside, uid)
				end
			end
		end
	end
	local additive = addMode or (Input ~= nil and Input:isShift())
	if additive and mode == "item" then
		for _, u in sel:list() do
			if table.find(inside, u) == nil then
				table.insert(inside, 1, u)
			end
		end
	end
	if #inside > 0 then
		Build:selectMany(inside)
		haptic("select")
	end
end

local function canvasActive(): boolean
	if DecorTools and type(DecorTools.getState) == "function" then
		local ok, st = pcall(DecorTools.getState, DecorTools)
		return ok and type(st) == "table" and st.active == true
	end
	return false
end

local function camGesture(g: any)
	if ViewCam and orbitOn then
		ViewCam:gesture(g)
	end
end

local function wrapPi(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local dragKind: string? = nil -- "camera" | "group" | "move" | "rotate" | "lasso" | "ghost" | nil

local function onGesture(g: any)
	if not Build:isActive() then
		return
	end
	local t = g.type
	local two = t == "pinch" or t == "pan" or t == "twist"
	if canvasActive() and not two then
		return -- one finger paints; DecorTools reads it directly
	end
	if t == "look" then
		camGesture(g)
		return
	end
	if t == "pinch" or t == "pan" then
		camGesture(g)
		return
	end
	if t == "twist" then
		if mode == "placing" or mode == "moving" then
			-- live quarter turns of the ghost
			if g.phase == "begin" then
				rotDrag = { ghostAcc = 0 }
			end
			local r = rotDrag
			if r and r.ghostAcc ~= nil then
				r.ghostAcc += g.angleDelta or 0
				if math.abs(r.ghostAcc) >= math.pi / 2 then
					Build:rotate(if r.ghostAcc > 0 then -1 else 1) -- clockwise twist = -1
					r.ghostAcc -= math.sign(r.ghostAcc) * math.pi / 2
				end
			end
			if g.phase == "end" or g.phase == "cancel" then
				rotDrag = nil
			end
		elseif mode == "item" and sel:count() > 0 and not canvasActive() then
			if g.phase == "begin" then
				beginRotate("twist", nil)
			end
			if rotDrag then
				updateRotate(g.angle or 0)
			end
			if g.phase == "end" then
				endRotate(true)
			elseif g.phase == "cancel" then
				endRotate(false)
			end
		else
			camGesture(g)
		end
		return
	end
	local pos = Vector2.new(g.pos.x, g.pos.y)
	if t == "doubletap" then
		local uid = uidAt(pos)
		if uid and ViewCam then
			ViewCam:focus(uid)
		end
		return
	end
	if t == "longpress" then
		if mode == "placing" or mode == "moving" then
			return
		end
		local uid = uidAt(pos)
		if uid then
			Build:addToSelection(uid)
			haptic("select")
		end
		return
	end
	if t == "drag" or t == "lasso" then
		if g.phase == "begin" then
			dragKind = nil
			if mode == "placing" or mode == "moving" then
				dragKind = "ghost" -- PointerMoved / PointerUp drive the ghost
			elseif t == "lasso" then
				dragKind = "lasso"
			else
				local start = Vector2.new(g.start.x, g.start.y)
				local hk = if mode == "item" then handleAt(start) else nil
				if hk == "ring" then
					dragKind = "rotate"
					beginRotate("handle", start)
				elseif hk then
					dragKind = "group" -- arrow handle: constrained move (one item or the group)
					beginGroupDrag(start, arrowAxis(hk))
					updateGroupDrag(pos)
				else
					local uid = uidAt(start)
					if uid then
						if not (mode == "item" and sel:has(uid)) then
							if g.fromLongPress or addMode then
								Build:addToSelection(uid)
							else
								Build:select(uid)
							end
						end
						if sel:count() > 1 then
							dragKind = "group"
							beginGroupDrag(start)
							updateGroupDrag(pos)
						else
							dragKind = "move"
							Build:moveSelected() -- ghost follows the finger; PointerUp confirms
						end
					else
						dragKind = "camera"
					end
				end
			end
		end
		if dragKind == "camera" then
			camGesture(g)
		elseif dragKind == "group" then
			if g.phase == "change" then
				updateGroupDrag(pos)
			elseif g.phase == "end" then
				updateGroupDrag(pos)
				endGroupDrag(true)
			elseif g.phase == "cancel" then
				endGroupDrag(false)
			end
		elseif dragKind == "rotate" then
			local r = rotDrag
			if r and r.centre2d then
				local a = math.atan2(pos.Y - r.centre2d.Y, pos.X - r.centre2d.X)
				local acc = r.acc + wrapPi(a - (r.lastScreenAngle or r.startAngle))
				r.lastScreenAngle = a
				updateRotate(acc)
			end
			if g.phase == "end" then
				endRotate(true)
			elseif g.phase == "cancel" then
				endRotate(false)
			end
		elseif dragKind == "lasso" and (g.phase == "end") and g.points then
			lassoSelect(g.points)
		end
		if g.phase == "cancel" then
			dragKind = nil
		end
		-- on "end" dragKind stays set until the next drag: PointerUp (fired right after) reads it
	end
end

-- ------------------------------------------------------------ wave 2: group-aware actions

function Build:rotate(dir: number?, times: number?)
	local d = if (dir or 1) < 0 then -1 else 1
	local step = if d < 0 then 3 else 1
	local n = math.max(1, math.floor(times or 1))
	if isGroup() then
		groupOp({ op = "rotate", uids = sel:list(), rotation = (step * n) % 4 }, function()
			showSelection()
		end)
		return
	end
	local it = single()
	if it and it.angle ~= nil and (fineMode or not snapOn) then
		-- a free-angle item turns by the snap angle
		Build:setAngle((it.angle :: number) + d * n * (buildCfg.rotateSnapDeg or 15))
		return
	end
	for _ = 1, n do
		rotateOnce(step)
	end
end

function Build:moveSelected()
	if isGroup() then
		return -- groups move by drag (touch / mouse) or nudge (keys / d-pad)
	end
	moveSelectedOne()
end

function Build:duplicateSelected(): boolean
	if isGroup() then
		return groupDuplicate()
	end
	return duplicateSelectedOne()
end

function Build:deleteSelected(): boolean
	if isGroup() then
		local ok = groupOp({ op = "remove", uids = sel:list() })
		if ok then
			Build:cancel()
		end
		return ok
	end
	return deleteSelectedOne()
end

function Build:recolorSelected(slot: string, color: string?, material: any?): any
	if isGroup() then
		if color == nil then
			return { ok = false, reason = "group_material" } -- SelectionOp recolors colour only
		end
		local ok = groupOp({ op = "recolor", uids = sel:list(), slot = slot, color = color })
		return { ok = ok, reason = if ok then nil else "rejected" }
	end
	return recolorSelectedOne(slot, color, material)
end

-- ------------------------------------------------------------ wave 2: input wiring

-- Screen-relative step -> room grid step for the current view (shared by keys, d-pad, stick).
local function screenStep(dx: number, dy: number): (number, number)
	local cam = Workspace.CurrentCamera
	local o = origin()
	if cam == nil or o == nil then
		return dx, -dy
	end
	local right = (o :: CFrame):VectorToObjectSpace(cam.CFrame.RightVector)
	local fwd = (o :: CFrame):VectorToObjectSpace(cam.CFrame.LookVector)
	if math.abs(fwd.X) + math.abs(fwd.Z) < 0.2 then
		fwd = (o :: CFrame):VectorToObjectSpace(cam.CFrame.UpVector) -- top view: screen up
	end
	local function snap(v: Vector3): Vector3
		if math.abs(v.X) >= math.abs(v.Z) then
			return Vector3.new(math.sign(v.X), 0, 0)
		end
		return Vector3.new(0, 0, math.sign(v.Z))
	end
	local s = snap(right) * dx + snap(fwd) * dy
	return s.X, s.Z
end

local function screenCentre(): Vector2
	local cam = Workspace.CurrentCamera
	local vs = if cam then cam.ViewportSize else Vector2.new(800, 600)
	return Vector2.new(vs.X / 2, vs.Y / 2)
end

local function onAction(name: string)
	if name == "confirm" then
		if mode == "item" or mode == nil then
			-- gamepad: pick what the screen centre points at
			local uid = if Input and Input.lastDevice == "gamepad" then uidAt(screenCentre()) else nil
			if uid and not (mode == "item" and sel:has(uid)) then
				if addMode then
					Build:addToSelection(uid)
				else
					Build:select(uid)
				end
				haptic("select")
			elseif mode == "item" then
				Build:moveSelected()
			end
		else
			if Build:confirm() then
				haptic("place")
			end
		end
	elseif name == "cancel" then
		Build:cancel()
	elseif name == "rotate" or name == "rotate_ccw" then
		if mode == nil and ViewCam then
			ViewCam:rotateStep(1)
		else
			Build:rotate(1)
		end
	elseif name == "rotate_cw" then
		if mode == nil and ViewCam then
			ViewCam:rotateStep(-1)
		else
			Build:rotate(-1)
		end
	elseif name == "radial" then
		Build.RadialRequested:fire(selectedUid)
	elseif name == "undo" then
		Build:undo()
	elseif name == "redo" then
		Build:redo()
	elseif name == "delete" then
		Build:deleteSelected()
	elseif name == "copy" then
		Build:copy()
	elseif name == "paste" then
		Build:paste()
	elseif name == "duplicate" then
		Build:duplicateSelected()
	elseif name == "snap_toggle" then
		Build:setSnap(not snapOn)
	elseif name == "fine_toggle" then
		Build:setFineMode(not fineMode)
	elseif name == "add_toggle" then
		Build:setAddMode(not addMode)
	elseif name == "select_all" then
		Build:selectAll()
	elseif name == "focus" then
		if selectedUid and ViewCam then
			ViewCam:focus(selectedUid)
		end
	elseif name == "camera_next" then
		if ViewCam then
			ViewCam:cycleMode(1)
		end
	elseif name == "view_left" then
		Build:rotateView(-1)
	elseif name == "view_right" then
		Build:rotateView(1)
	elseif string.sub(name, 1, 6) == "nudge_" then
		local dir = string.sub(name, 7)
		local dx = if dir == "left" then -1 elseif dir == "right" then 1 else 0
		local dy = if dir == "up" then 1 elseif dir == "down" then -1 else 0
		if mode == "placing" or mode == "moving" then
			nudge(dx, dy)
		else
			local gx, gz = screenStep(dx, dy)
			Build:nudge(gx, gz)
		end
	end
end

local function onTap(screen: Vector2)
	if mode == "placing" or mode == "moving" or not Build:isActive() or canvasActive() then
		return
	end
	-- arrow handle tap: one grid step (the chosen grid size) along that arrow
	local hk = if mode == "item" then handleAt(screen) else nil
	if hk and hk ~= "ring" then
		local a = arrowAxis(hk) :: Vector3
		local step = Snap.gridStep(gridStuds, gridU())
		Build:nudge(a.X * step, a.Z * step)
		return
	elseif hk == "ring" then
		Build:rotate(-1) -- tap the ring: a clockwise quarter turn
		return
	end
	local uid = uidAt(screen)
	if uid and eyedropper and mode == "item" then
		-- eyedropper: the tapped item lends its style to the selection
		Build:copyStyle(uid, sel:list())
		Build:setEyedropper(false)
		return
	end
	if uid and mode == "item" and (addMode or (Input and Input:isShift())) then
		Build:toggleSelection(uid)
	elseif uid then
		Build:select(uid)
		haptic("select")
	else
		Build:select(nil)
	end
end

local function applyViewMode(m: string)
	if Input == nil then
		return
	end
	Input:setOneFingerKind(if m == "top" then "lasso" else "drag")
end

local function wireInput()
	if Input == nil then
		return
	end
	Input:setContext(function(): boolean
		return Build:isActive()
	end)
	-- top view: a finger that starts on an item drags it even though lasso is the default
	Input:setKindResolver(function(p: Vector2): string?
		if mode == "placing" or mode == "moving" then
			return "drag"
		end
		if uidAt(p) or onHandle(p) then
			return "drag"
		end
		return nil
	end)
	Input.Gesture:connect(onGesture)
	Input.PointerMoved:connect(function(screen: Vector2, _dragging: boolean)
		if canvasActive() then
			return
		end
		if mode == "placing" or mode == "moving" then
			local p, n, hit = raycast(screen)
			if p then
				cursor = p
				updateGhostAt(p, n, hit)
			end
		end
	end)
	Input.PointerUp:connect(function(screen: Vector2, wasDrag: boolean)
		if canvasActive() then
			return
		end
		if mode == "placing" or mode == "moving" then
			local p, n, hit = raycast(screen)
			if p then
				updateGhostAt(p, n, hit)
			end
			-- drag-to-place (touch) and click-to-place (mouse); confirm() ignores invalid spots
			local _ = wasDrag
			if Build:confirm() then
				haptic("place")
			elseif mode == "moving" and dragKind == "move" and selectedUid then
				-- dropped on an invalid spot: back to the selection
				local uid = selectedUid
				setLocalHidden(uid, false)
				destroyGhost()
				Build:select(uid)
				Build.Rejected:fire(if ghostState then ghostState.reason or "invalid" else "invalid")
			end
		end
	end)
	Input.PointerCancel:connect(function()
		if mode == "moving" and selectedUid then
			local uid = selectedUid
			setLocalHidden(uid, false)
			destroyGhost()
			Build:select(uid)
		end
	end)
	Input.Tap:connect(onTap)
	Input.Nudge:connect(function(dx: number, dy: number)
		if mode == "placing" or mode == "moving" then
			nudge(dx, dy)
		elseif mode == "item" then
			local gx, gz = screenStep(dx, dy)
			Build:nudge(gx, gz)
		end
	end)
	Input.Zoom:connect(function(delta: number)
		if orbitOn and ViewCam then
			ViewCam:zoom(delta)
		end
	end)
	Input.Look:connect(function(dx: number, dy: number)
		if orbitOn and ViewCam then
			ViewCam:look(dx, dy)
		end
	end)
	Input.CameraMode:connect(function(i: number)
		if ViewCam and ViewCam.MODES[i] then
			if not orbitOn then
				Build:setOrbitCamera(true)
			end
			ViewCam:setMode(ViewCam.MODES[i])
		end
	end)
	Input.Action:connect(onAction)
	if ViewCam then
		ViewCam.ModeChanged:connect(function(m: string)
			applyViewMode(m)
		end)
	end
end

-- ------------------------------------------------------------ wave 3: placement comfort API

function Build:setGridSize(studs: number): boolean
	local sizes = snapCfg().gridSizesStuds or { 0.5, 1, 2 }
	if table.find(sizes, studs) == nil then
		return false
	end
	gridStuds = studs
	fireModes()
	return true
end

function Build:getGridSize(): number
	return gridStuds
end

function Build:getGridSizes(): { number }
	return table.clone(snapCfg().gridSizesStuds or { 0.5, 1, 2 })
end

local function restyleCommand(kind: string, req: any): any
	if kind == "replace" then
		local f = Commands.replaceItem or Commands.replace
		if type(f) == "function" then
			return f(req, deps())
		end
		return Restyle.replace(req, deps())
	end
	if type(Commands.copyStyle) == "function" then
		return Commands.copyStyle(req, deps())
	end
	return Restyle.copyStyle(req, deps())
end

-- "Replace with…": swaps every selected item for `itemId`, keeping transform, matching colours
-- and the mounted children that still fit (ReplaceItem per item; one undo step each).
function Build:replaceSelected(itemId: string): any
	if room == nil or mode ~= "item" or sel:count() == 0 or not Build:isActive() then
		return { ok = false, reason = "no_selection" }
	end
	if catalog():get(itemId) == nil then
		return { ok = false, reason = "unknown_item" }
	end
	local okAll, lastReason = true, nil
	for _, uid in Group.roots(room, sel:list()) do
		local req = { uid = uid, itemId = itemId }
		local ok, reason = optimistic(restyleCommand("replace", req), "ReplaceItem", req, function()
			showSelection()
		end, { rollback = true })
		if not ok then
			okAll, lastReason = false, reason
			if reason == "unavailable" then
				break
			end
		end
	end
	if okAll then
		haptic("place")
	end
	return { ok = okAll, reason = lastReason }
end

-- "Copy style": colours, materials and patterns from `fromUid` onto `toUids` (CopyStyle).
function Build:copyStyle(fromUid: number, toUids: { number }?): any
	if room == nil or room.items[fromUid] == nil or not Build:isActive() then
		return { ok = false, reason = "unknown_uid" }
	end
	local targets: { number } = {}
	for _, u in toUids or sel:list() do
		if u ~= fromUid and room.items[u] then
			table.insert(targets, u)
		end
	end
	if #targets == 0 then
		return { ok = false, reason = "no_targets" }
	end
	local req = { fromUid = fromUid, toUids = targets }
	local ok, reason = optimistic(restyleCommand("copy", req), "CopyStyle", req, function()
		showSelection()
	end, { rollback = true })
	if ok then
		haptic("place")
	end
	return { ok = ok, reason = reason }
end

-- Eyedropper: while on, the next tapped item lends its style to the current selection.
function Build:setEyedropper(on: boolean)
	eyedropper = on == true
	fireModes()
end

function Build:isEyedropper(): boolean
	return eyedropper
end

-- ------------------------------------------------------------ wave 3: drag from the inventory

local function guiBlocksAt(screen: Vector2): boolean
	local lp = Players.LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	if pg == nil then
		return false
	end
	local ok, list = pcall(function()
		return (pg :: PlayerGui):GetGuiObjectsAtPosition(screen.X, screen.Y)
	end)
	if not ok or type(list) ~= "table" then
		return false
	end
	for _, g in list do
		if
			g.Visible
			and (g:IsA("GuiButton") or g:IsA("TextBox") or g.Active or g.BackgroundTransparency < 0.9)
		then
			return true
		end
	end
	return false
end

local function stopInventoryDrag()
	if invDrag then
		for _, c in invDrag.conns do
			c:Disconnect()
		end
	end
	invDrag = nil
end

-- Starts placing `itemId` with the ghost under `screenPos` and follows the pointer until it is
-- released: over the room it places (once), over the UI it cancels. The UI may also end it
-- explicitly with Build:endDragFromInventory(screenPos, overUi?).
function Build:beginDragFromInventory(itemId: string, screenPos: Vector2): boolean
	stopInventoryDrag()
	Build:selectItem(itemId)
	if mode ~= "placing" then
		return false
	end
	local function follow(screen: Vector2)
		local p, n, hit = raycast(screen)
		if p then
			cursor = p
			updateGhostAt(p, n, hit)
		end
	end
	if typeof(screenPos) == "Vector2" then
		follow(screenPos)
	end
	local drag = { conns = {} :: { RBXScriptConnection }, itemId = itemId }
	invDrag = drag
	table.insert(
		drag.conns,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			local t = input.UserInputType
			if
				invDrag == drag and (t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch)
			then
				follow(Vector2.new(input.Position.X, input.Position.Y))
			end
		end)
	)
	table.insert(
		drag.conns,
		UserInputService.InputEnded:Connect(function(input: InputObject)
			local t = input.UserInputType
			if
				invDrag == drag and (t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch)
			then
				Build:endDragFromInventory(Vector2.new(input.Position.X, input.Position.Y))
			end
		end)
	)
	return true
end

function Build:endDragFromInventory(screenPos: Vector2?, overUi: boolean?): boolean
	if invDrag == nil then
		return false
	end
	stopInventoryDrag()
	if mode ~= "placing" then
		return false
	end
	local blocked = overUi == true
		or (overUi == nil and screenPos ~= nil and guiBlocksAt(screenPos :: Vector2))
	if blocked then
		Build:cancel()
		return false
	end
	if screenPos then
		local p, n, hit = raycast(screenPos :: Vector2)
		if p then
			updateGhostAt(p, n, hit)
		end
	end
	local ok = Build:confirm()
	if ok then
		haptic("place")
	elseif ghostState then
		Build.Rejected:fire(ghostState.reason or "invalid")
	end
	Build:cancel() -- a drag places one item
	return ok
end

function Build:isDraggingFromInventory(): boolean
	return invDrag ~= nil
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
	registryRef = registry
	Input = registry.Input
	DecorTools = registry.DecorTools
	ViewCam = registry.ViewCamera
	local ok, data = pcall(Config.get, "input")
	inputCfg = if ok and type(data) == "table" then data else {}
	buildCfg = inputCfg.build or {}
	local sc = inputCfg.snap or {}
	gridStuds = if type(sc.defaultGridStuds) == "number" then sc.defaultGridStuds else 0.5
	sel = SelectionSet.new(buildCfg.maxSelection or 50)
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

	wireInput()
	-- level -> perks (best effort; the server enforces)
	Net.on("WalletChanged", function(w: any)
		if type(w) == "table" and type(w.level) == "number" then
			level = w.level
		end
	end)
	task.spawn(function()
		if RemotesFolder:FindFirstChild("GetProfileView") then
			local res = Net.invoke("GetProfileView", {})
			if
				type(res) == "table"
				and type(res.wallet) == "table"
				and type(res.wallet.level) == "number"
			then
				level = res.wallet.level
			end
		end
	end)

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
