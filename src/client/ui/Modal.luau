--!strict
--[[
	ui/Modal — centred dialog over a scrim. Gamepad selection moves into the
	dialog and returns to where it was on close; ButtonB closes when
	dismissible.

	Modal.open({ title, body?, build?(content: Frame, close: () -> ()), actions?:
		{ {text, style?, onActivated?, keepOpen?} }, dismissible?: boolean (default true),
		width?: number, onClose? })
	-> { close(), content, panel }
]]
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")

local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local Util = require(script.Parent:WaitForChild("Util")) :: any
local Anim = require(script.Parent:WaitForChild("Anim")) :: any
local Root = require(script.Parent:WaitForChild("Root")) :: any
local Panel = require(script.Parent:WaitForChild("Panel")) :: any
local Button = require(script.Parent:WaitForChild("Button")) :: any

local Modal = {}
local openCount = 0

function Modal.open(opts: any): any
	openCount += 1
	local id = openCount
	local dismissible = opts.dismissible ~= false
	local previous = GuiService.SelectedObject

	local scrim = Util.create("TextButton", {
		Name = "ModalScrim",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 1,
		Parent = Root.layer("Modal"),
	})
	Theme.paint(scrim, "BackgroundColor3", "scrim")
	Anim.tween(scrim, "fade", { BackgroundTransparency = 0.45 })

	local panel = Panel.new({
		name = "Modal",
		title = opts.title,
		closable = dismissible,
		size = UDim2.new(1, -32, 0, 0),
		autoY = true,
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		parent = scrim,
	})
	Util.create(
		"UISizeConstraint",
		{ MaxSize = Vector2.new(opts.width or 420, math.huge), Parent = panel.instance }
	)
	-- Active panels sink taps, so tapping inside the dialog never "clicks" the scrim behind it.
	panel.instance.Active = true
	panel.instance.ZIndex = 2
	Anim.open(panel.instance)

	local closed = false
	local handle: any = { panel = panel, content = panel.content }
	function handle.close()
		if closed then
			return
		end
		closed = true
		ContextActionService:UnbindAction("SpruceModalBack" .. id)
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(scrim) then
			GuiService.SelectedObject = if previous and previous.Parent then previous else nil
		end
		scrim:Destroy()
		if opts.onClose then
			task.spawn(opts.onClose)
		end
	end

	-- close button inside Panel just hides it; route to handle.close
	local closeBtn = panel.instance:FindFirstChild("Close", true)
	if closeBtn and closeBtn:IsA("TextButton") then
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
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 1,
			Parent = panel.content,
		})
		Theme.text(body, "body", "ink")
	end
	if opts.build then
		local holder = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = 2,
			Parent = panel.content,
		})
		Util.list(Enum.FillDirection.Vertical, Theme.space("s")).Parent = holder
		opts.build(holder, handle.close)
	end
	if opts.actions and #opts.actions > 0 then
		local row = Util.create("Frame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, Theme.tap()),
			LayoutOrder = 3,
			Parent = panel.content,
		})
		Util.list(Enum.FillDirection.Horizontal, Theme.space("s"), Enum.HorizontalAlignment.Right).Parent =
			row
		for i, a in opts.actions do
			Button.new({
				text = a.text,
				style = a.style or (if i == #opts.actions then "primary" else "secondary"),
				layoutOrder = i,
				parent = row,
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
	end

	task.defer(function()
		if not closed then
			panel:focus()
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
