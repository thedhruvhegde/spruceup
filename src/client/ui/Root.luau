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

function Root.hudVisible(): boolean
	return hudVisible
end

return Root
