--!strict
--[[
	ui/Theme — design tokens from data/ui.json turned into Roblox values, plus
	live re-theming for the accessibility settings.

	Theme.tokens                    raw data/ui.json table
	Theme.color(name) -> Color3     colourblind-aware for good/warn/bad/info
	Theme.hex(name) -> "#RRGGBB"
	Theme.rgb(hex) -> Color3
	Theme.font(role) -> Font        one family (Nunito), weight per role
	Theme.textSize(role) -> number  data sizes x user scale x viewport factor
	Theme.text(obj, role, colorName?)  apply font/size/colour and keep it updated
	Theme.paint(obj, prop, colorName)  bind a colour property so colourblind mode can repaint
	Theme.apply(settings)           called by the Settings controller
	Theme.Changed                   Shared/Signal, fired after re-theming
	Theme.reducedMotion() -> boolean
	Theme.selectionRing() -> GuiObject  shared gamepad focus ring
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local SharedUI = Shared:WaitForChild("UI")
local TextScale = require(SharedUI:WaitForChild("TextScale")) :: any
local Color = require(SharedUI:WaitForChild("Color")) :: any
local Settings = require(SharedUI:WaitForChild("Settings")) :: any

local Theme = {}

Theme.tokens = Config.get("ui") :: any
Theme.Changed = Signal.new()

local settings = Settings.defaults()
local viewport = Vector2.new(360, 640)

local STATUS = { good = true, warn = true, bad = true, info = true }

function Theme.hex(name: string): string
	local t = Theme.tokens
	if settings.colorblind and STATUS[name] and t.colorBlindColors[name] then
		return t.colorBlindColors[name]
	end
	return t.colors[name] or "#FF00FF"
end

function Theme.rgb(hex: string): Color3
	local r, g, b = Color.toRGB(hex)
	return Color3.fromRGB(r, g, b)
end

function Theme.color(name: string): Color3
	return Theme.rgb(Theme.hex(name))
end

function Theme.glyph(name: string): string
	return Theme.tokens.glyphs[name] or ""
end

-- Fonts -------------------------------------------------------------------
local fontCache: { [string]: Font } = {}
function Theme.font(role: string): Font
	local cached = fontCache[role]
	if cached then
		return cached
	end
	local f = Theme.tokens.font
	local weightName = f.weights[role] or f.weights.body or "Medium"
	local weight = (Enum.FontWeight :: any)[weightName] or Enum.FontWeight.Medium
	local ok, font = pcall(Font.fromName, f.family, weight)
	if not ok or font == nil then
		local enumFont = (Enum.Font :: any)[f.fallbackEnum] or Enum.Font.Gotham
		font = Font.fromEnum(enumFont)
	end
	fontCache[role] = font
	return font
end

-- Role used for a font weight: sizes and weights share role names where possible.
local ROLE_WEIGHT = {
	caption = "body",
	body = "body",
	label = "label",
	title = "heading",
	heading = "heading",
	display = "display",
}

function Theme.textSize(role: string): number
	return TextScale.size(Theme.tokens.text, role, settings.textScale, viewport.X, viewport.Y)
end

-- Bound objects (weak keys so destroyed GUI is collected) ------------------
local textBound: { [Instance]: { role: string, color: string? } } = setmetatable({}, { __mode = "k" }) :: any
local paintBound: { [Instance]: { [string]: string } } = setmetatable({}, { __mode = "k" }) :: any

function Theme.text(obj: any, role: string, colorName: string?): any
	obj.FontFace = Theme.font(ROLE_WEIGHT[role] or "body")
	obj.TextSize = Theme.textSize(role)
	-- No overlap by construction: single-line text that can grow ends in an
	-- ellipsis instead of spilling into its neighbours (wrapped text grows
	-- with AutomaticSize instead). TextBoxes keep their own behaviour.
	if
		not obj:IsA("TextBox")
		and not obj.TextWrapped
		and obj.TextTruncate == Enum.TextTruncate.None
		and not obj.TextScaled
	then
		obj.TextTruncate = Enum.TextTruncate.AtEnd
	end
	if colorName then
		obj.TextColor3 = Theme.color(colorName)
	end
	textBound[obj] = { role = role, color = colorName }
	return obj
end

function Theme.paint(obj: any, prop: string, colorName: string): any
	obj[prop] = Theme.color(colorName)
	local m = paintBound[obj]
	if not m then
		m = {}
		paintBound[obj] = m
	end
	m[prop] = colorName
	return obj
end

local function refresh()
	for obj, b in textBound do
		if obj.Parent ~= nil then
			(obj :: any).TextSize = Theme.textSize(b.role)
			if b.color then
				(obj :: any).TextColor3 = Theme.color(b.color)
			end
		end
	end
	for obj, props in paintBound do
		if obj.Parent ~= nil then
			for prop, name in props do
				(obj :: any)[prop] = Theme.color(name)
			end
		end
	end
	Theme.Changed:fire(settings)
end

function Theme.apply(s: any)
	settings = Settings.sanitize(s)
	refresh()
end

function Theme.settings(): any
	return settings
end

function Theme.reducedMotion(): boolean
	return settings.reducedMotion
end

function Theme.setViewport(size: Vector2)
	if size.X > 0 and size.Y > 0 and size ~= viewport then
		viewport = size
		refresh()
	end
end

function Theme.radius(name: string): number
	return Theme.tokens.radius[name] or 12
end

function Theme.space(name: string): number
	return Theme.tokens.spacing[name] or 8
end

function Theme.tap(): number
	return Theme.tokens.tapTarget
end

-- One shared focus ring for gamepad selection (GuiObject.SelectionImageObject).
local ring: Frame? = nil
function Theme.selectionRing(): Frame
	if ring then
		return ring
	end
	local f = Instance.new("Frame")
	f.Name = "FocusRing"
	f.BackgroundTransparency = 1
	f.Size = UDim2.new(1, 8, 1, 8)
	f.Position = UDim2.fromOffset(-4, -4)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, Theme.radius("medium") + 4)
	c.Parent = f
	local s = Instance.new("UIStroke")
	s.Color = Theme.color("focus")
	s.Thickness = Theme.tokens.stroke.focus
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = f
	ring = f
	return f
end

return Theme
