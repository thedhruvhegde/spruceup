--!strict
--[[
	ui/Util — tiny instance-building helpers shared by the component kit.

	Util.create(className, props, children?) -> Instance
	  props are assigned in order; `Parent` is always assigned last so the
	  instance is fully configured before it replicates into the PlayerGui.
	Util.corner(radiusPx), Util.stroke(color, thickness), Util.padding(px...),
	Util.list(direction, gapPx, hAlign?, vAlign?), Util.maid()
	Util.tryRequire(instance?) -> module? (pcall; logs once)
]]

local Util = {}

function Util.create(className: string, props: { [string]: any }?, children: { Instance }?): any
	local inst: any = Instance.new(className)
	local parent = nil
	if props then
		for k, v in props do
			if k == "Parent" then
				parent = v
			else
				inst[k] = v
			end
		end
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Util.corner(radius: number): UICorner
	return Util.create("UICorner", { CornerRadius = UDim.new(0, radius) })
end

function Util.stroke(color: Color3, thickness: number, transparency: number?): UIStroke
	return Util.create("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		-- Border: outline the frame, not the text inside a TextButton/TextLabel.
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

function Util.padding(top: number, right: number?, bottom: number?, left: number?): UIPadding
	local r = right or top
	return Util.create("UIPadding", {
		PaddingTop = UDim.new(0, top),
		PaddingRight = UDim.new(0, r),
		PaddingBottom = UDim.new(0, bottom or top),
		PaddingLeft = UDim.new(0, left or r),
	})
end

function Util.list(
	direction: Enum.FillDirection,
	gap: number,
	hAlign: Enum.HorizontalAlignment?,
	vAlign: Enum.VerticalAlignment?
): UIListLayout
	return Util.create("UIListLayout", {
		FillDirection = direction,
		Padding = UDim.new(0, gap),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = hAlign or Enum.HorizontalAlignment.Left,
		VerticalAlignment = vAlign or Enum.VerticalAlignment.Top,
	})
end

function Util.minSize(w: number, h: number): UISizeConstraint
	return Util.create("UISizeConstraint", { MinSize = Vector2.new(w, h) })
end

-- Disposable bag: maid:give(conn | instance | fn); maid:clean()
export type Maid = { give: (Maid, any) -> any, clean: (Maid) -> () }
function Util.maid(): Maid
	local items: { any } = {}
	local m = {}
	function m.give(_: any, x: any): any
		table.insert(items, x)
		return x
	end
	function m.clean(_: any)
		local list = items
		items = {}
		for i = #list, 1, -1 do
			local x = list[i]
			local t = typeof(x)
			if t == "RBXScriptConnection" then
				x:Disconnect()
			elseif t == "Instance" then
				x:Destroy()
			elseif t == "function" then
				pcall(x)
			elseif type(x) == "table" then
				if type(x.disconnect) == "function" then
					x.disconnect()
				elseif type(x.destroy) == "function" then
					x:destroy()
				elseif type(x.Destroy) == "function" then
					x:Destroy()
				end
			end
		end
	end
	return m :: any
end

local warned: { [string]: boolean } = {}
function Util.tryRequire(inst: Instance?): any
	if inst == nil or not inst:IsA("ModuleScript") then
		return nil
	end
	local ok, mod = pcall(require, inst :: ModuleScript)
	if ok then
		return mod
	end
	local key = inst:GetFullName()
	if not warned[key] then
		warned[key] = true
		warn(`[UI] could not load {key}: {mod}`)
	end
	return nil
end

-- Finds a module by path segments under `root`; tolerates folder-with-init layouts
-- (Rojo turns Foo/init.luau into a ModuleScript named Foo).
function Util.findModule(root: Instance, ...: string): Instance?
	local cur: Instance? = root
	for _, name in { ... } do
		if cur == nil then
			return nil
		end
		cur = cur:FindFirstChild(name)
	end
	return cur
end

-- Calls obj[method](obj, ...) when it exists; returns (called, result).
function Util.call(obj: any, method: string, ...: any): (boolean, any)
	if type(obj) == "table" and type(obj[method]) == "function" then
		local ok, res = pcall(obj[method], obj, ...)
		if not ok then
			warn(`[UI] {method} failed: {res}`)
			return false, nil
		end
		return true, res
	end
	return false, nil
end

-- Connects to obj[signalName] whether it's a Shared/Signal (:connect) or an RBXScriptSignal (:Connect).
function Util.connect(obj: any, signalName: string, fn: (...any) -> ()): any
	if type(obj) ~= "table" then
		return nil
	end
	local sig = obj[signalName]
	if sig == nil then
		return nil
	end
	if typeof(sig) == "RBXScriptSignal" then
		return sig:Connect(fn)
	end
	if type(sig) == "table" and type(sig.connect) == "function" then
		return sig:connect(fn)
	end
	if type(sig) == "table" and type(sig.Connect) == "function" then
		return sig:Connect(fn)
	end
	return nil
end

return Util
