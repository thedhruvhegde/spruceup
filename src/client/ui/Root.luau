--!strict
--[[
	ui/Root — the ScreenGui layers every UI controller draws into, plus the
	current responsive breakpoint.

	Root.layer(name) -> ScreenGui   ("HUD" | "Panels" | "Overlay" | "Fade" | "Modal" | "Toast")
	Root.breakpoint() -> Breakpoint (Shared/UI/Layout)
	Root.BreakpointChanged          Shared/Signal(bp)
	Root.setHudVisible(bool)        hides HUD + Panels (photo mode, tour)

	Safe areas: every layer except Fade uses ScreenInsets = CoreUISafeInsets so
	nothing sits under the notch, home indicator or Roblox's top-bar buttons.
	Fade covers the full device (ScreenInsets.None) so fades have no gaps.
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Signal")) :: any
local Layout = require(Shared:WaitForChild("UI"):WaitForChild("Layout")) :: any
local Theme = require(script.Parent:WaitForChild("Theme")) :: any

local Root = {}
Root.BreakpointChanged = Signal.new()

local ORDER = { HUD = 10, Panels = 20, Overlay = 30, Fade = 40, Modal = 50, Toast = 60 }
local layers: { [string]: ScreenGui } = {}

local function playerGui(): PlayerGui
	return Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui
end

function Root.layer(name: string): ScreenGui
	local g = layers[name]
	if g then
		return g
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "SpruceUp_" .. name
	sg.ResetOnSpawn = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = ORDER[name] or 15
	-- ScreenInsets / SafeAreaCompatibility are newer properties: set defensively.
	pcall(function()
		if name == "Fade" then
			sg.ScreenInsets = Enum.ScreenInsets.None
		else
			sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
		end
	end)
	pcall(function()
		sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.FullscreenExtension
	end)
	sg.Parent = playerGui()
	layers[name] = sg
	return sg
end

local current: any = nil

local function compute(): any
	local cam = workspace.CurrentCamera
	local size = if cam then cam.ViewportSize else Vector2.new(360, 640)
	local t = Theme.tokens
	return Layout.breakpoint(t.layout, t.tapTarget, size.X, size.Y), size
end

function Root.breakpoint(): any
	if current == nil then
		current = compute()
	end
	return current
end

local function update()
	local bp, size = compute()
	Theme.setViewport(size)
	local changed = current == nil
		or bp.orientation ~= current.orientation
		or bp.paletteSize ~= current.paletteSize
		or bp.columns ~= current.columns
	current = bp
	if changed then
		Root.BreakpointChanged:fire(bp)
	end
end

local camConn: RBXScriptConnection? = nil
local function watchCamera()
	if camConn then
		camConn:Disconnect()
	end
	local cam = workspace.CurrentCamera
	if cam then
		camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(update)
	end
	update()
end
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
watchCamera()

local hudVisible = true
local hideReasons: { [string]: boolean } = {}
function Root.setHudVisible(visible: boolean, reason: string?)
	local key = reason or "default"
	hideReasons[key] = if visible then nil else true
	hudVisible = next(hideReasons) == nil
	for _, n in { "HUD", "Panels" } do
		Root.layer(n).Enabled = hudVisible
	end
end

-- Size of the safe area every inset layer draws into (notch, home bar and
-- Roblox's top-bar buttons excluded). Positions inside a layer must be
-- computed against THIS, never the raw camera viewport.
-- A transparent full-size Frame in the HUD layer measures the safe area:
-- GuiObject Absolute* values are reliable everywhere (ScreenGui ones are not
-- in every runtime).
local probe: Frame? = nil
local function safeProbe(): Frame
	if probe and probe.Parent then
		return probe
	end
	local f = Instance.new("Frame")
	f.Name = "SafeAreaProbe"
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Size = UDim2.fromScale(1, 1)
	f.Active = false
	f.Selectable = false
	f.ZIndex = 0
	f.Parent = Root.layer("HUD")
	probe = f
	return f
end

function Root.safeSize(): Vector2
	local s = safeProbe().AbsoluteSize
	if s.X > 0 and s.Y > 0 then
		return s
	end
	local cam = workspace.CurrentCamera
	return if cam then cam.ViewportSize else Vector2.new(360, 640)
end

-- Converts an AbsolutePosition y into safe-area coordinates.
function Root.toSafeY(absY: number): number
	return absY - safeProbe().AbsolutePosition.Y
end

-- Bottom edge (safe-area y) of the HUD top bar, so floating UI can stay below it.
function Root.hudBottom(): number
	local hud = layers["HUD"]
	local bar = hud and hud:FindFirstChild("TopBar")
	if bar and bar:IsA("GuiObject") and bar.Visible and hud.Enabled then
		local origin = safeProbe().AbsolutePosition
		return bar.AbsolutePosition.Y - origin.Y + bar.AbsoluteSize.Y
	end
	return 0
end

-- Open modal count: Toast queues while a dialog covers the screen.
Root.modalDepth = 0
Root.ModalsClosed = Signal.new()
Root.ModalOpened = Signal.new()
-- While a dialog is open the HUD, panels and overlays step back (the scrim
-- dims the scene anyway): nothing can show through or collide with it.
local overlayHidden = false
function Root.modalOpened()
	Root.modalDepth += 1
	if Root.modalDepth == 1 then
		Root.setHudVisible(false, "modal")
		local ov = layers["Overlay"]
		if ov then
			overlayHidden = ov.Enabled
			ov.Enabled = false
		end
	end
	Root.ModalOpened:fire()
end
function Root.modalClosed()
	Root.modalDepth = math.max(0, Root.modalDepth - 1)
	if Root.modalDepth == 0 then
		Root.setHudVisible(true, "modal")
		local ov = layers["Overlay"]
		if ov and overlayHidden then
			ov.Enabled = true
		end
		Root.ModalsClosed:fire()
	end
end

-- Bottom chrome (palette sheet + hotbar) the toast lane must stop above.
Root.bottomReserve = 0
Root.LaneChanged = Signal.new() -- the free band between HUD and bottom chrome moved
-- True while toasts need the hotbar's row (no other room): the hotbar hides.
Root.toastCovering = false
Root.ToastCoveringChanged = Signal.new()
function Root.setToastCovering(on: boolean)
	if on ~= Root.toastCovering then
		Root.toastCovering = on
		Root.ToastCoveringChanged:fire(on)
	end
end
function Root.setBottomReserve(px: number)
	local v = math.max(0, px)
	if v ~= Root.bottomReserve then
		Root.bottomReserve = v
		Root.LaneChanged:fire()
	end
end

function Root.hudVisible(): boolean
	return hudVisible
end

return Root
