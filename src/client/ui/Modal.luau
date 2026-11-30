--!strict
--[[
	ui/Modal — centred dialog over a scrim that always fits the safe area.

	Layout: a pinned title row (with ✕ when dismissible), a scrolling body,
	and a pinned action row. The dialog grows with its content up to the
	safe-area height minus a margin; beyond that the body scrolls, so the
	title and buttons never leave the screen (landscape phones, big text).

	Gamepad: selection moves into the dialog and returns to where it was on
	close; ButtonB closes when dismissible.

	Modal.open({ title, body?, build?(content: Frame, close: () -> ()), actions?:
		{ {text, style?, onActivated?, keepOpen?} }, dismissible?: boolean (default true),
		width?: number, onClose? })
	-> { close(), content, frame }
	Modal.confirm(title, body, confirmText, onConfirm)
	Sizing rule: Shared/UI/Layout.modalHeight (pure, tested).
]]
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")

local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Root = require(script.Parent:WaitForChild("Root")) :: any
local Button = require(script.Parent:WaitForChild("Button")) :: any
local Style = require(script.Parent:WaitForChild("Style")) :: any
local Layout = require(
	game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("Layout")
) :: any

local Modal = {}
local openCount = 0

local MARGIN = 12

function Modal.open(opts: any): any
	openCount += 1
	local id = openCount
	local dismissible = opts.dismissible ~= false
	local previous = GuiService.SelectedObject
	local layer = Root.layer("Modal")
	local pad = Theme.space("l")
	local tap = Theme.tap()

	Root.modalOpened()
	local scrim = Util.create("TextButton", {
		Name = "ModalScrim",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 1,
		Parent = layer,
	})
	Theme.paint(scrim, "BackgroundColor3", "scrim")
	Anim.tween(scrim, "fade", { BackgroundTransparency = 0.45 })

	local frame = Util.create("Frame", {
		Name = "Modal",
		Size = UDim2.new(1, -32, 0, 200),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BorderSizePixel = 0,
		Active = true, -- taps inside never "click" the scrim
		SelectionGroup = true,
		ZIndex = 2,
		Parent = scrim,
	})
	Theme.paint(frame, "BackgroundColor3", "surface")
	Style.corner(frame, "large")
	Style.stroke(frame, "stroke")
	Style.gradient(frame, "sheen")
	Util.create("UISizeConstraint", { MaxSize = Vector2.new(opts.width or 420, math.huge), Parent = frame })

	-- title row (pinned)
	local headerH = if opts.title or dismissible then tap else 0
	local header = Util.create("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -pad * 2, 0, headerH),
		Position = UDim2.fromOffset(pad, pad / 2),
		Parent = frame,
	})
	local title = Util.create("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Text = opts.title or "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, if dismissible then -(tap + 8) else 0, 1, 0),
		Parent = header,
	})
	Theme.text(title, "title", "ink")
	local closeBtn: TextButton? = nil
	if dismissible then
		closeBtn = Util.create("TextButton", {
			Name = "Close",
			Text = "✕",
			AutoButtonColor = false,
			Size = UDim2.fromOffset(tap, tap),
			Position = UDim2.fromScale(1, 0),
			AnchorPoint = Vector2.new(1, 0),
			SelectionImageObject = Theme.selectionRing(),
			Parent = header,
		})
		Theme.paint(closeBtn :: TextButton, "BackgroundColor3", "surfaceAlt")
		Theme.text(closeBtn, "title", "inkSoft")
		Util.corner(Theme.radius("pill")).Parent = closeBtn
		Anim.bindPress(closeBtn :: TextButton)
	end

	-- action row (pinned)
	local actions = opts.actions or {}
	local footerH = if #actions > 0 then tap + pad else pad / 2
	local footer = Util.create("Frame", {
		Name = "Actions",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -pad * 2, 0, tap),
		Position = UDim2.new(0, pad, 1, -(tap + pad / 2)),
		Visible = #actions > 0,
		Parent = frame,
	})
	Util.list(Enum.FillDirection.Horizontal, Theme.space("s"), Enum.HorizontalAlignment.Right).Parent = footer

	-- scrolling body
	local top = pad / 2 + headerH + (if headerH > 0 then 4 else 0)
	local scroller = Util.create("ScrollingFrame", {
		Name = "Body",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(pad, top),
		Size = UDim2.new(1, -pad * 2, 1, -(top + footerH)),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
		Parent = frame,
	})
	scroller.ScrollBarImageColor3 = Theme.color("stroke")
	local content = Util.create("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -6, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = scroller,
	})
	local list = Util.list(Enum.FillDirection.Vertical, Theme.space("m"))
	list.Parent = content
	Util.padding(2, 0, 8, 0).Parent = content

	local closed = false
	local handle: any = { content = content, frame = frame }
	function handle.close()
		if closed then
			return
		end
		closed = true
		Root.modalClosed()
		ContextActionService:UnbindAction("SpruceModalBack" .. id)
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(scrim) then
			GuiService.SelectedObject = if previous and previous.Parent then previous else nil
		end
		Anim.tween(scrim, "fade", { BackgroundTransparency = 1 })
		Anim.close(frame, function()
			scrim:Destroy()
		end)
		if opts.onClose then
			task.spawn(opts.onClose)
		end
	end
	if closeBtn then
		closeBtn.Activated:Connect(handle.close)
	end
	if dismissible then
		scrim.Activated:Connect(function()
			handle.close()
		end)
		ContextActionService:BindAction("SpruceModalBack" .. id, function(_, state)
			if state == Enum.UserInputState.Begin then
				handle.close()
				return Enum.ContextActionResult.Sink
			end
			return Enum.ContextActionResult.Pass
		end, false, Enum.KeyCode.ButtonB)
	end

	if opts.body then
		local body = Util.create("TextLabel", {
			BackgroundTransparency = 1,
			Text = opts.body,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 1,
			Parent = content,
		})
		Theme.text(body, "body", "ink")
	end
	if opts.build then
		local holder = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 2,
			Parent = content,
		})
		Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = holder
		opts.build(holder, handle.close)
	end
	for i, a in actions do
		Button.new({
			text = a.text,
			style = a.style or (if i == #actions then "primary" else "secondary"),
			layoutOrder = i,
			parent = footer,
			onActivated = function()
				if a.onActivated then
					a.onActivated()
				end
				if not a.keepOpen then
					handle.close()
				end
			end,
		})
	end

	-- grow with the content up to the safe area; beyond that the body scrolls
	local chrome = top + footerH
	local function resize()
		if closed then
			return
		end
		local safeH = layer.AbsoluteSize.Y
		if safeH <= 0 then
			local cam = workspace.CurrentCamera
			safeH = if cam then cam.ViewportSize.Y else 640
		end
		local h, scrolls = Layout.modalHeight(safeH, list.AbsoluteContentSize.Y + 10, chrome, MARGIN)
		frame.Size = UDim2.new(1, -32, 0, h)
		scroller.ScrollBarThickness = if scrolls then 4 else 0
	end
	list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(resize)
	layer:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()
	Anim.open(frame)

	task.defer(function()
		if not closed then
			resize()
			pcall(function()
				GuiService:Select(frame)
			end)
		end
	end)
	return handle
end

function Modal.confirm(title: string, body: string, confirmText: string, onConfirm: () -> ())
	return Modal.open({
		title = title,
		body = body,
		actions = {
			{ text = "Cancel" },
			{ text = confirmText, onActivated = onConfirm },
		},
	})
end

return Modal
