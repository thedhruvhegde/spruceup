--!strict
--[[
	ui/Icon — the one icon style (monoline, art/ui/icons/).

	data/ui.json "icons" is the registry: { [id]: { assetId, glyph, badge } }.
	  assetId > 0  -> ImageLabel with the uploaded white monoline PNG, tinted
	                  through ImageColor3 (theme colour, follows re-theming)
	  assetId == 0 -> the text fallback `glyph`: a simple Unicode shape (never
	                  letters, never emoji). `badge` icons draw their shape in
	                  a neutral circle so they read as an icon.
	Strings that are not registry ids render as plain text (box-drawing
	glyphs for pipes, digits...).

	Icon.has(id) -> boolean
	Icon.new(idOrText, { size?: px (default 24), color?: theme name (default
	  "ink"), parent?, layoutOrder?, position?, anchor?, zIndex?, name? }) -> GuiObject
	Icon.set(holder, idOrText)   swap the icon inside a holder made by Icon.new
]]
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any

local Icon = {}

local function registry(): { [string]: any }
	return Theme.tokens.icons or {}
end

function Icon.has(id: string?): boolean
	return type(id) == "string" and registry()[id] ~= nil
end

local function fill(holder: Frame, idOrText: string, size: number, color: string)
	for _, ch in holder:GetChildren() do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
	local entry = registry()[idOrText]
	if entry and type(entry.assetId) == "number" and entry.assetId > 0 then
		local img = Util.create("ImageLabel", {
			Name = "Image",
			BackgroundTransparency = 1,
			Image = "rbxassetid://" .. tostring(entry.assetId),
			ScaleType = Enum.ScaleType.Fit,
			Size = UDim2.fromScale(1, 1),
			ZIndex = holder.ZIndex,
			Parent = holder,
		})
		Theme.paint(img, "ImageColor3", color)
		return
	end
	local text = if entry then entry.glyph else idOrText
	local badge = entry and entry.badge
	local label = Util.create("TextLabel", {
		Name = "Glyph",
		BackgroundTransparency = if badge then 0 else 1,
		Text = text or "",
		TextScaled = true,
		Size = if badge then UDim2.fromScale(0.92, 0.92) else UDim2.fromScale(1, 1),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		ZIndex = holder.ZIndex,
		Parent = holder,
	})
	Theme.text(label, if badge then "label" else "title", color)
	label.TextScaled = true
	Util.create("UITextSizeConstraint", {
		MaxTextSize = math.max(10, math.floor(size * (if badge then 0.62 else 0.8))),
		MinTextSize = 8,
		Parent = label,
	})
	if badge then
		-- a neutral circle: the shape inside carries the meaning
		Theme.paint(label, "BackgroundColor3", "surfaceAlt")
		Util.corner(math.floor(size / 2)).Parent = label
		local st = Util.stroke(Theme.color("stroke"), 1)
		Theme.paint(st, "Color", "stroke")
		st.Parent = label
	end
end

function Icon.new(idOrText: string, opts: any?): Frame
	local o = opts or {}
	local size = o.size or 24
	local holder = Util.create("Frame", {
		Name = o.name or ("Icon_" .. idOrText),
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(size, size),
		Position = o.position or UDim2.new(),
		AnchorPoint = o.anchor or Vector2.zero,
		LayoutOrder = o.layoutOrder or 0,
		ZIndex = o.zIndex or 1,
	})
	holder:SetAttribute("IconColor", o.color or "ink")
	holder:SetAttribute("IconSize", size)
	fill(holder, idOrText, size, o.color or "ink")
	if o.parent then
		holder.Parent = o.parent
	end
	return holder
end

function Icon.set(holder: Frame, idOrText: string)
	local size = holder:GetAttribute("IconSize")
	local color = holder:GetAttribute("IconColor")
	fill(
		holder,
		idOrText,
		if type(size) == "number" then size else 24,
		if type(color) == "string" then color else "ink"
	)
end

return Icon
