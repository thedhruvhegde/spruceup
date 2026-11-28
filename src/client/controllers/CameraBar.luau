--!strict
--[[
	CameraBar — thumb-reachable camera mode bar for the build phases.

	Six modes from data/ui.json "cameraModes" (orbit, corner, top, walk,
	wall, showcase), each an icon button with a caption. Portrait: a column
	on the left edge just above the palette; landscape: a row along the
	bottom-left beside the side palette (Shared/UI/Toolbar.cameraBar).

	Collapsed state: one button showing the current mode's icon plus a
	chevron; tapping it opens the full bar, which collapses again after
	toolbar.autoCollapseSeconds of no use, when the selection toolbar opens,
	or when the palette expands on short screens.

	"wall" mode shows a small ‹ Wall n › picker (ViewCamera:faceWall(i)).
	"corner" mode: tapping Corner again hops to the next corner preset
	(ViewCamera:rotateStep(1)).

	Consumes (Interaction, all guarded): ViewCamera:setMode(mode, opts?) ->
	boolean, ViewCamera.ModeChanged(mode, previous), ViewCamera:faceWall(i),
	ViewCamera:getMode(), ViewCamera:rotateStep(dir), ViewCamera:isEnabled()
	(the bar shows only while Build has the builder camera on). Defers to Camera:isOwned() (tour / photo) by hiding itself.
	Keyboard Shift+1–6 (and V to cycle) belong to Interaction; the bar just mirrors ModeChanged.
	Gamepad: every button is Selectable; the bar is a SelectionGroup.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Root = require(UI:WaitForChild("Root")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local Anim = require(UI:WaitForChild("Anim")) :: any
local IconButton = require(UI:WaitForChild("IconButton")) :: any
local Toast = require(UI:WaitForChild("Toast")) :: any
local Style = require(UI:WaitForChild("Style")) :: any

local SharedUI = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI")
local Toolbar = require(SharedUI:WaitForChild("Toolbar")) :: any

local CameraBar = { Priority = 45 }

local registry: any = {}
local refs: any = {}
local state = {
	mode = "orbit",
	collapsed = true,
	lastUse = 0,
	wall = 1,
	suppressed = false, -- selection toolbar is open
}

local function viewCamera(): any
	return registry.ViewCamera
end

local function modes(): { any }
	return Theme.tokens.cameraModes or {}
end

local function modeDef(id: string): any
	for _, m in modes() do
		if m.id == id then
			return m
		end
	end
	return modes()[1]
end

local function cameraOwned(): boolean
	local ok, owned = Util.call(registry.Camera, "isOwned")
	return ok and owned == true
end

local function wallCount(): number
	local ok, room = Util.call(registry.Build, "getRoom")
	if ok and type(room) == "table" and type(room.walls) == "table" then
		local n = 0
		for _ in room.walls do
			n += 1
		end
		if n > 0 then
			return n
		end
	end
	return 4
end

-- Live palette size (snap points make it vary): height when docked at the
-- bottom, width when docked at the side.
local function paletteExtent(bp: any): number
	local okX, extent = Util.call(registry.Palette, "getExtent")
	if okX and type(extent) == "number" and extent > 0 then
		return extent
	end
	local okF, frame = Util.call(registry.Palette, "getFrame")
	if okF and frame and frame.Visible then
		local sz = frame.AbsoluteSize
		local v = if bp.paletteDock == "bottom" then sz.Y else sz.X
		if v > 0 then
			return v
		end
	end
	local okP, collapsed = pcall(function()
		local pal = registry.Palette
		return pal and pal.isCollapsed and pal:isCollapsed()
	end)
	return if okP and collapsed then bp.paletteCollapsedSize else bp.paletteSize
end

local function screen(): any
	local bp = Root.breakpoint()
	local cam = workspace.CurrentCamera
	local size = Root.safeSize()
	local palette = paletteExtent(bp)
	return {
		w = size.X,
		h = size.Y,
		dock = bp.paletteDock,
		paletteSize = palette,
		top = math.max(Theme.tokens.layout.hudTopHeight + 60, Root.hudBottom() + 8),
	}
end

-- The bar's corner slot must sit below the HUD rows (they wrap at big text).
local function hasRoom(): boolean
	local cfg = Theme.tokens.toolbar
	local rect = Toolbar.cameraBar(cfg, screen(), #modes(), true)
	return rect.y >= Root.hudBottom() + 4
end

local function visible(): boolean
	if not hasRoom() then
		return false
	end
	local okE, enabled = Util.call(viewCamera(), "isEnabled")
	return viewCamera() ~= nil
		and not (okE and enabled == false)
		and Store.isBuildPhase()
		and not Store.isSpectator()
		and not cameraOwned()
		and Root.hudVisible()
end

local function layout()
	if refs.root == nil then
		return
	end
	local cfg = Theme.tokens.toolbar
	local list = modes()
	local rect = Toolbar.cameraBar(cfg, screen(), #list, state.collapsed)
	local vertical = rect.direction == "vertical"
	refs.list.FillDirection = if vertical then Enum.FillDirection.Vertical else Enum.FillDirection.Horizontal
	pcall(function()
		(refs.list :: any).Wraps = rect.lines > 1
	end)
	refs.root.Position = UDim2.fromOffset(rect.x, rect.y)
	Anim.tween(refs.root, "fast", { Size = UDim2.fromOffset(rect.w, rect.h) })
	for id, b in refs.buttons do
		b.instance.Visible = not state.collapsed
		b.instance.Size = UDim2.fromOffset(rect.size, rect.size)
		b.button.Size = UDim2.fromOffset(rect.size, rect.size)
		b:setSelected(id == state.mode)
	end
	refs.toggle.instance.Visible = state.collapsed
	refs.toggle.instance.Size = UDim2.fromOffset(rect.size, rect.size)
	refs.toggle.button.Size = UDim2.fromOffset(rect.size, rect.size)
	local def = modeDef(state.mode)
	refs.toggle:setGlyph(if def then def.icon else "")
	refs.toggle:setBadge(if vertical then "▴" else "▸")
	-- wall picker sits beside the bar
	refs.wall.Visible = state.mode == "wall" and not state.collapsed
	if vertical then
		refs.wall.Position = UDim2.fromOffset(rect.x + rect.w + cfg.gap, rect.y + rect.h - Theme.tap())
	else
		refs.wall.Position = UDim2.fromOffset(rect.x, rect.y - Theme.tap() - cfg.gap)
	end
	refs.wallLabel.Text = `Wall {state.wall}`
end

local function refresh()
	if refs.root == nil then
		return
	end
	local v = visible()
	if v and not refs.root.Visible then
		Anim.open(refs.root)
	elseif not v and refs.root.Visible then
		refs.root.Visible = false
	end
	refs.wall.Visible = v and state.mode == "wall" and not state.collapsed
	if v then
		layout()
	end
end

function CameraBar:setCollapsed(c: boolean)
	if state.collapsed == c then
		return
	end
	state.collapsed = c
	state.lastUse = os.clock()
	layout()
end

function CameraBar:isCollapsed(): boolean
	return state.collapsed
end

-- SelectionBar calls this so the two bars never fight for the same corner.
function CameraBar:suppress(on: boolean)
	state.suppressed = on
	if on then
		self:setCollapsed(true)
	end
end

local function faceWall(i: number)
	local n = wallCount()
	state.wall = ((i - 1) % n) + 1
	refs.wallLabel.Text = `Wall {state.wall}`
	local ok = Util.call(viewCamera(), "faceWall", state.wall)
	if not ok then
		Util.call(viewCamera(), "setMode", "wall", { wall = state.wall })
	end
end

local function pick(id: string)
	state.lastUse = os.clock()
	local vc = viewCamera()
	if vc == nil then
		Toast.show(Theme.tokens.notices.not_implemented, "info", 2)
		return
	end
	if id == state.mode and id == "corner" then
		if not Util.call(vc, "rotateStep", 1) then
			Util.call(vc, "setMode", "corner")
		end
		return
	end
	local called, res = Util.call(vc, "setMode", id, if id == "wall" then { wall = state.wall } else nil)
	if not called or res == false then
		Toast.show(Theme.tokens.notices.unavailable, "warn", 2)
		return
	end
	if id == "wall" then
		faceWall(state.wall)
	end
	state.mode = id -- optimistic; ModeChanged confirms
	local def = modeDef(id)
	if def and def.hint and def.hint ~= "" then
		Toast.show(def.hint, "info", 2)
	end
	layout()
end

local function build()
	local root = Util.create("Frame", {
		Name = "CameraBar",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(48, 48),
		Visible = false,
		SelectionGroup = true,
		Parent = Root.layer("HUD"),
	})
	refs.root = root
	refs.list = Util.list(Enum.FillDirection.Vertical, Theme.tokens.toolbar.gap)
	refs.list.Parent = root
	refs.buttons = {}
	refs.toggle = IconButton.new({
		glyph = "camera",
		label = "Camera modes",
		layoutOrder = 0,
		parent = root,
		onActivated = function()
			CameraBar:setCollapsed(false)
		end,
	})
	for i, m in modes() do
		local b = IconButton.new({
			glyph = m.icon,
			label = `{m.label} camera ({m.key})`,
			layoutOrder = i,
			parent = root,
			onActivated = function()
				pick(m.id)
			end,
		})
		-- caption as a tiny badge so the meaning never rests on the icon alone
		b:setBadge(m.key)
		refs.buttons[m.id] = b
	end

	-- wall picker: ‹ Wall n ›
	local wall = Util.create("Frame", {
		Name = "WallPicker",
		Size = UDim2.fromOffset(0, Theme.tap()),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		SelectionGroup = true,
		Parent = Root.layer("HUD"),
	})
	Theme.paint(wall, "BackgroundColor3", "surface")
	Style.corner(wall, "pill")
	Style.stroke(wall, "stroke")
	Style.gradient(wall, "sheen")
	Util.list(
		Enum.FillDirection.Horizontal,
		4,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	).Parent =
		wall
	IconButton.new({
		glyph = "‹",
		label = "Previous wall",
		size = 44,
		layoutOrder = 1,
		parent = wall,
		onActivated = function()
			faceWall(state.wall - 1)
		end,
	})
	refs.wallLabel = Util.create("TextLabel", {
		BackgroundTransparency = 1,
		Text = "Wall 1",
		Size = UDim2.fromOffset(64, Theme.tap()),
		LayoutOrder = 2,
		Parent = wall,
	})
	Theme.text(refs.wallLabel, "label", "ink")
	IconButton.new({
		glyph = "›",
		label = "Next wall",
		size = 44,
		layoutOrder = 3,
		parent = wall,
		onActivated = function()
			faceWall(state.wall + 1)
		end,
	})
	refs.wall = wall
end

function CameraBar:Init(reg: any)
	registry = reg
end

function CameraBar:Start()
	build()
	Store.PhaseChanged:connect(refresh)
	Store.RoleChanged:connect(refresh)
	Root.BreakpointChanged:connect(refresh)
	task.defer(function()
		Util.connect(viewCamera(), "ModeChanged", function(mode: any)
			if type(mode) == "string" then
				state.mode = mode
				layout()
			end
		end)
		local ok, cur = Util.call(viewCamera(), "getMode")
		if ok and type(cur) == "string" then
			state.mode = cur
		end
		Util.connect(registry.Palette, "CollapsedChanged", refresh)
		Util.connect(registry.Palette, "LayoutChanged", refresh)
		local okF, frame = Util.call(registry.Palette, "getFrame")
		if okF and frame then
			frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
		end
		refresh()
	end)
	-- Camera ownership (tour/photo) and auto-collapse are polled cheaply.
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < 0.25 then
			return
		end
		acc = 0
		local want = visible()
		if want ~= refs.root.Visible then
			refresh()
		end
		local t = Theme.tokens.toolbar.autoCollapseSeconds or 5
		if not state.collapsed and os.clock() - state.lastUse > t and state.mode ~= "wall" then
			CameraBar:setCollapsed(true)
		end
	end)
end

return CameraBar
