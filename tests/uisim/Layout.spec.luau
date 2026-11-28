--!strict
-- Hand-computed layout cases for the UI simulator's engine (tools/uisim/Layout.luau).
local roblox = require("@lune/roblox")
local ClientStub = require("../../tools/uisim/ClientStub")
local Layout = require("../../tools/uisim/Layout")
local Text = require("../../tools/uisim/Text")

local UDim2, UDim, Vector2, Enum = roblox.UDim2, roblox.UDim, roblox.Vector2, roblox.Enum

local cs = ClientStub.new({ device = "laptop" })
local New = cs.w._shared.Instance.new
local DEV = { w = 800, h = 600, safe = { l = 0, t = 0, r = 0, b = 0 }, topbar = 58 }

local function make(class: string, props: { [string]: any }?, parent: any?): any
	local i = New(class)
	for k, v in props or {} do
		i[k] = v
	end
	if parent then
		i.Parent = parent
	end
	return i
end

local function screen(props: { [string]: any }?): any
	cs.playerGui:ClearAllChildren()
	local p = { ScreenInsets = Enum.ScreenInsets.None }
	for k, v in props or {} do
		p[k] = v
	end
	return make("ScreenGui", p, cs.playerGui)
end

local function frame(parent: any, size: any, pos: any?, extra: { [string]: any }?): any
	local p = { Size = size, Position = pos or UDim2.new() }
	for k, v in extra or {} do
		p[k] = v
	end
	return make("Frame", p, parent)
end

local function run(dev: any?): any
	return Layout.run(cs.w, dev or DEV)
end

local function rect(L: any, inst: any): { number }
	local n = L.byInst[inst]
	assert(n and n.x, "no layout node")
	return { n.x, n.y, n.w, n.h }
end

local function near(a: { number }, b: { number }): boolean
	for i = 1, #b do
		if math.abs(a[i] - b[i]) > 0.01 then
			print("expected", table.concat(b, ","), "got", table.concat(a, ","))
			return false
		end
	end
	return true
end

return function(T)
	T.describe("uisim Layout: UDim2, anchor, nesting", function()
		T.it("offset size and position", function()
			local g = screen()
			local f = frame(g, UDim2.fromOffset(100, 50), UDim2.fromOffset(10, 20))
			T.expect(near(rect(run(), f), { 10, 20, 100, 50 })).toBe(true)
		end)
		T.it("scale size against the screen", function()
			local g = screen()
			local f = frame(g, UDim2.fromScale(0.5, 0.25))
			T.expect(near(rect(run(), f), { 0, 0, 400, 150 })).toBe(true)
		end)
		T.it("scale plus offset", function()
			local g = screen()
			local f = frame(g, UDim2.new(0.5, -20, 1, -10))
			T.expect(near(rect(run(), f), { 0, 0, 380, 590 })).toBe(true)
		end)
		T.it("AnchorPoint 0.5 centres", function()
			local g = screen()
			local f = frame(
				g,
				UDim2.fromOffset(100, 50),
				UDim2.fromScale(0.5, 0.5),
				{ AnchorPoint = Vector2.new(0.5, 0.5) }
			)
			T.expect(near(rect(run(), f), { 350, 275, 100, 50 })).toBe(true)
		end)
		T.it("AnchorPoint 1,1 at the bottom-right corner", function()
			local g = screen()
			local f = frame(
				g,
				UDim2.fromOffset(100, 100),
				UDim2.fromScale(1, 1),
				{ AnchorPoint = Vector2.new(1, 1) }
			)
			T.expect(near(rect(run(), f), { 700, 500, 100, 100 })).toBe(true)
		end)
		T.it("children are relative to the parent", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(200, 200), UDim2.fromOffset(100, 100))
			local c = frame(p, UDim2.new(0.5, 0, 0, 20), UDim2.new(0.5, 0, 0, 10))
			T.expect(near(rect(run(), c), { 200, 110, 100, 20 })).toBe(true)
		end)
		T.it("Instance.new frames default to 100x100 like the engine", function()
			local g = screen()
			local f = make("Frame", {}, g)
			T.expect(near(rect(run(), f), { 0, 0, 100, 100 })).toBe(true)
		end)
	end)

	T.describe("uisim Layout: padding and constraints", function()
		T.it("UIPadding shrinks the content box", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(200, 100), UDim2.fromOffset(0, 0))
			make("UIPadding", {
				PaddingTop = UDim.new(0, 10),
				PaddingBottom = UDim.new(0, 10),
				PaddingLeft = UDim.new(0, 10),
				PaddingRight = UDim.new(0, 10),
			}, p)
			local c = frame(p, UDim2.fromScale(1, 1))
			T.expect(near(rect(run(), c), { 10, 10, 180, 80 })).toBe(true)
		end)
		T.it("UIPadding scale is relative to the element size", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(200, 100))
			make("UIPadding", { PaddingLeft = UDim.new(0.1, 0) }, p)
			local c = frame(p, UDim2.fromScale(1, 1))
			T.expect(near(rect(run(), c), { 20, 0, 180, 100 })).toBe(true)
		end)
		T.it("UISizeConstraint MaxSize clamps", function()
			local g = screen()
			local f = frame(g, UDim2.fromScale(1, 1))
			make("UISizeConstraint", { MaxSize = Vector2.new(300, 200) }, f)
			T.expect(near(rect(run(), f), { 0, 0, 300, 200 })).toBe(true)
		end)
		T.it("UISizeConstraint MinSize grows", function()
			local g = screen()
			local f = frame(g, UDim2.fromOffset(10, 10))
			make("UISizeConstraint", { MinSize = Vector2.new(44, 44) }, f)
			T.expect(near(rect(run(), f), { 0, 0, 44, 44 })).toBe(true)
		end)
		T.it("UIAspectRatioConstraint FitWithinMaxSize", function()
			local g = screen()
			local f = frame(g, UDim2.fromOffset(400, 100))
			make("UIAspectRatioConstraint", { AspectRatio = 2 }, f)
			T.expect(near(rect(run(), f), { 0, 0, 200, 100 })).toBe(true)
		end)
		T.it("UIAspectRatioConstraint ScaleWithParentSize, width dominant", function()
			local g = screen()
			local f = frame(g, UDim2.fromOffset(400, 100))
			make("UIAspectRatioConstraint", {
				AspectRatio = 2,
				AspectType = Enum.AspectType.ScaleWithParentSize,
				DominantAxis = Enum.DominantAxis.Width,
			}, f)
			T.expect(near(rect(run(), f), { 0, 0, 400, 200 })).toBe(true)
		end)
		T.it("UIScale scales the element and its children", function()
			local g = screen()
			local f = frame(g, UDim2.fromOffset(100, 50), UDim2.fromOffset(10, 10))
			make("UIScale", { Scale = 2 }, f)
			local c = frame(f, UDim2.fromScale(0.5, 1), UDim2.fromScale(0.5, 0))
			local L = run()
			T.expect(near(rect(L, f), { 10, 10, 200, 100 })).toBe(true)
			T.expect(near(rect(L, c), { 110, 10, 100, 100 })).toBe(true)
		end)
	end)

	T.describe("uisim Layout: UIListLayout", function()
		local function list(parent: any, props: { [string]: any }): any
			local p = { SortOrder = Enum.SortOrder.LayoutOrder }
			for k, v in props do
				p[k] = v
			end
			return make("UIListLayout", p, parent)
		end
		T.it("vertical stack with padding and AbsoluteContentSize", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(300, 300))
			local lay = list(p, { Padding = UDim.new(0, 5) })
			local a = frame(p, UDim2.fromOffset(50, 20), nil, { LayoutOrder = 1 })
			local b = frame(p, UDim2.fromOffset(60, 20), nil, { LayoutOrder = 2 })
			local c = frame(p, UDim2.fromOffset(50, 20), nil, { LayoutOrder = 3 })
			local L = run()
			T.expect(near(rect(L, a), { 0, 0, 50, 20 })).toBe(true)
			T.expect(near(rect(L, b), { 0, 25, 60, 20 })).toBe(true)
			T.expect(near(rect(L, c), { 0, 50, 50, 20 })).toBe(true)
			T.expect(near(L.byInst[lay].contentSize, { 60, 70 })).toBe(true)
		end)
		T.it("horizontal, centred both ways", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(300, 50))
			list(p, {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 10),
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				VerticalAlignment = Enum.VerticalAlignment.Center,
			})
			local a = frame(p, UDim2.fromOffset(100, 20), nil, { LayoutOrder = 1 })
			local b = frame(p, UDim2.fromOffset(100, 20), nil, { LayoutOrder = 2 })
			local L = run()
			T.expect(near(rect(L, a), { 45, 15, 100, 20 })).toBe(true)
			T.expect(near(rect(L, b), { 155, 15, 100, 20 })).toBe(true)
		end)
		T.it("right / bottom alignment", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(200, 100))
			list(p, {
				HorizontalAlignment = Enum.HorizontalAlignment.Right,
				VerticalAlignment = Enum.VerticalAlignment.Bottom,
			})
			local a = frame(p, UDim2.fromOffset(50, 20))
			T.expect(near(rect(run(), a), { 150, 80, 50, 20 })).toBe(true)
		end)
		T.it("LayoutOrder sorts, ties keep insertion order", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(100, 300))
			list(p, {})
			local a = frame(p, UDim2.fromOffset(10, 10), nil, { LayoutOrder = 3 })
			local b = frame(p, UDim2.fromOffset(10, 10), nil, { LayoutOrder = 1 })
			local c = frame(p, UDim2.fromOffset(10, 10), nil, { LayoutOrder = 1 })
			local L = run()
			T.expect(rect(L, b)[2]).toBe(0)
			T.expect(rect(L, c)[2]).toBe(10)
			T.expect(rect(L, a)[2]).toBe(20)
		end)
		T.it("SortOrder Name", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(100, 300))
			list(p, { SortOrder = Enum.SortOrder.Name })
			local z = frame(p, UDim2.fromOffset(10, 10), nil, { Name = "Zed" })
			local a = frame(p, UDim2.fromOffset(10, 10), nil, { Name = "Alpha" })
			local L = run()
			T.expect(rect(L, a)[2]).toBe(0)
			T.expect(rect(L, z)[2]).toBe(10)
		end)
		T.it("invisible children take no space", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(100, 300))
			list(p, {})
			frame(p, UDim2.fromOffset(10, 40), nil, { LayoutOrder = 1, Visible = false })
			local b = frame(p, UDim2.fromOffset(10, 10), nil, { LayoutOrder = 2 })
			T.expect(rect(run(), b)[2]).toBe(0)
		end)
		T.it("Padding scale is relative to the fill axis", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(100, 200))
			list(p, { Padding = UDim.new(0.1, 0) })
			frame(p, UDim2.fromOffset(10, 10), nil, { LayoutOrder = 1 })
			local b = frame(p, UDim2.fromOffset(10, 10), nil, { LayoutOrder = 2 })
			T.expect(math.abs(rect(run(), b)[2] - 30) < 0.01).toBe(true)
		end)
		T.it("Wraps onto a new line", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(250, 200))
			list(
				p,
				{ FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10), Wraps = true }
			)
			local items = {}
			for i = 1, 4 do
				items[i] = frame(p, UDim2.fromOffset(100, 20), nil, { LayoutOrder = i })
			end
			local L = run()
			T.expect(near(rect(L, items[2]), { 110, 0, 100, 20 })).toBe(true)
			T.expect(near(rect(L, items[3]), { 0, 30, 100, 20 })).toBe(true)
			T.expect(near(rect(L, items[4]), { 110, 30, 100, 20 })).toBe(true)
		end)
	end)

	T.describe("uisim Layout: UIGridLayout", function()
		T.it("cells fill rows and wrap", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(320, 200))
			local lay = make("UIGridLayout", {
				CellSize = UDim2.fromOffset(100, 50),
				CellPadding = UDim2.fromOffset(10, 10),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}, p)
			local items = {}
			for i = 1, 5 do
				items[i] = frame(p, UDim2.fromOffset(5, 5), nil, { LayoutOrder = i })
			end
			local L = run()
			T.expect(near(rect(L, items[3]), { 220, 0, 100, 50 })).toBe(true)
			T.expect(near(rect(L, items[5]), { 110, 60, 100, 50 })).toBe(true)
			T.expect(near(L.byInst[lay].contentSize, { 320, 110 })).toBe(true)
		end)
		T.it("FillDirectionMaxCells limits a row", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(320, 200))
			make("UIGridLayout", {
				CellSize = UDim2.fromOffset(100, 50),
				CellPadding = UDim2.fromOffset(10, 10),
				FillDirectionMaxCells = 2,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}, p)
			local items = {}
			for i = 1, 3 do
				items[i] = frame(p, UDim2.fromOffset(5, 5), nil, { LayoutOrder = i })
			end
			T.expect(near(rect(run(), items[3]), { 0, 60, 100, 50 })).toBe(true)
		end)
		T.it("scale cell size against the content box", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(400, 200))
			make(
				"UIGridLayout",
				{ CellSize = UDim2.new(0.5, -5, 0, 40), CellPadding = UDim2.fromOffset(10, 10) },
				p
			)
			local a = frame(p, UDim2.fromOffset(5, 5))
			local b = frame(p, UDim2.fromOffset(5, 5))
			local L = run()
			T.expect(near(rect(L, b), { 205, 0, 195, 40 })).toBe(true)
			T.expect(near(rect(L, a), { 0, 0, 195, 40 })).toBe(true)
		end)
	end)

	T.describe("uisim Layout: AutomaticSize and text", function()
		T.it("AutomaticSize Y fits a list", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(200, 0), nil, { AutomaticSize = Enum.AutomaticSize.Y })
			make("UIListLayout", { Padding = UDim.new(0, 5) }, p)
			for _ = 1, 3 do
				frame(p, UDim2.new(1, 0, 0, 20))
			end
			T.expect(near(rect(run(), p), { 0, 0, 200, 70 })).toBe(true)
		end)
		T.it("AutomaticSize includes UIPadding", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(200, 0), nil, { AutomaticSize = Enum.AutomaticSize.Y })
			make("UIPadding", { PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10) }, p)
			frame(p, UDim2.new(1, 0, 0, 30), UDim2.fromOffset(0, 5))
			T.expect(rect(run(), p)[4]).toBe(55)
		end)
		T.it("AutomaticSize X fits one line of text", function()
			local g = screen()
			local l = make("TextLabel", {
				Text = "Hello there",
				TextSize = 20,
				Size = UDim2.fromOffset(0, 30),
				AutomaticSize = Enum.AutomaticSize.X,
			}, g)
			local w = Text.width("Hello there", 20, Text.weightName(l.FontFace))
			T.expect(math.abs(rect(run(), l)[3] - w) < 0.01).toBe(true)
		end)
		T.it("TextWrapped + AutomaticSize Y grows by whole lines", function()
			local g = screen()
			local s = "one two three four five six seven eight nine ten"
			local l = make("TextLabel", {
				Text = s,
				TextSize = 16,
				TextWrapped = true,
				Size = UDim2.fromOffset(100, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
			}, g)
			local _, h, lines = Text.measure(s, 16, Text.weightName(l.FontFace), 100, 1)
			T.expect(#lines > 2).toBe(true)
			T.expect(rect(run(), l)[4]).toBe(h)
			T.expect(h).toBe(#lines * 16)
		end)
		T.it("text wider than its box is flagged as overflow", function()
			local g = screen()
			local l = make(
				"TextLabel",
				{ Text = "A rather long label", TextSize = 18, Size = UDim2.fromOffset(50, 20) },
				g
			)
			local n = run().byInst[l]
			T.expect(n.text.overflowX).toBe(true)
		end)
		T.it("TextTruncate makes truncation deliberate", function()
			local g = screen()
			local l = make("TextLabel", {
				Text = "A rather long label",
				TextSize = 18,
				Size = UDim2.fromOffset(50, 20),
				TextTruncate = Enum.TextTruncate.AtEnd,
			}, g)
			local n = run().byInst[l]
			T.expect(n.text.overflowX).toBe(false)
			T.expect(n.text.truncated).toBe(true)
			T.expect(n.text.w <= 50).toBe(true)
		end)
		T.it("TextScaled picks the largest size that fits the height", function()
			local g = screen()
			local l =
				make("TextLabel", { Text = "Hi", TextScaled = true, Size = UDim2.fromOffset(100, 20) }, g)
			T.expect(run().byInst[l].text.size).toBe(20)
		end)
		T.it("TextScaled picks the largest size that fits the width", function()
			local g = screen()
			local l = make(
				"TextLabel",
				{ Text = "WWWWWWWWWW", TextScaled = true, Size = UDim2.fromOffset(100, 80) },
				g
			)
			local size = run().byInst[l].text.size
			local wt = Text.weightName(l.FontFace)
			T.expect(Text.width("WWWWWWWWWW", size, wt) <= 100).toBe(true)
			T.expect(Text.width("WWWWWWWWWW", size + 1, wt) > 100).toBe(true)
		end)
		T.it("UITextSizeConstraint caps TextScaled", function()
			local g = screen()
			local l =
				make("TextLabel", { Text = "Hi", TextScaled = true, Size = UDim2.fromOffset(100, 60) }, g)
			make("UITextSizeConstraint", { MaxTextSize = 12 }, l)
			T.expect(run().byInst[l].text.size).toBe(12)
		end)
		T.it("text alignment positions the ink", function()
			local g = screen()
			local l = make("TextLabel", {
				Text = "Hi",
				TextSize = 20,
				Size = UDim2.fromOffset(200, 40),
				TextXAlignment = Enum.TextXAlignment.Right,
				TextYAlignment = Enum.TextYAlignment.Bottom,
			}, g)
			local t = run().byInst[l].text
			T.expect(math.abs(t.x + t.w - 200) < 0.01).toBe(true)
			T.expect(t.y).toBe(20)
		end)
		T.it("wrapping breaks at spaces and drops trailing space width", function()
			local w = math.max(Text.width("aa", 10, "Medium"), Text.width("bb", 10, "Medium"))
			local _, h, lines = Text.measure("aa bb", 10, "Medium", w + 1, 1)
			T.expect(#lines).toBe(2)
			T.expect(lines[1].text).toBe("aa ")
			T.expect(h).toBe(20)
		end)
		T.it("RichText tags are stripped", function()
			T.expect(Text.plain("<b>Bold</b> &amp; <font color='#fff'>x</font>", true)).toBe("Bold & x")
		end)
	end)

	T.describe("uisim Layout: scrolling, clipping, visibility, order", function()
		T.it("ScrollingFrame CanvasPosition shifts children and clips to the window", function()
			local g = screen()
			local s = make("ScrollingFrame", {
				Size = UDim2.fromOffset(200, 100),
				Position = UDim2.fromOffset(10, 10),
				CanvasSize = UDim2.fromOffset(200, 400),
				CanvasPosition = Vector2.new(0, 50),
			}, g)
			local c = frame(s, UDim2.fromOffset(50, 50))
			local L = run()
			T.expect(near(rect(L, c), { 10, -40, 50, 50 })).toBe(true)
			local clip = L.byInst[c].clip
			T.expect(clip.y0).toBe(10)
			T.expect(clip.y1).toBe(110)
			T.expect(clip.scrollY).toBe(true)
		end)
		T.it("AutomaticCanvasSize grows the canvas to the content", function()
			local g = screen()
			local s = make("ScrollingFrame", {
				Size = UDim2.fromOffset(200, 100),
				CanvasSize = UDim2.new(),
				AutomaticCanvasSize = Enum.AutomaticSize.Y,
			}, g)
			make("UIListLayout", {}, s)
			for _ = 1, 5 do
				frame(s, UDim2.new(1, 0, 0, 40))
			end
			T.expect(run().byInst[s].canvas.h).toBe(200)
		end)
		T.it("ClipsDescendants hides children outside", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(100, 100), nil, { ClipsDescendants = true })
			local c = frame(p, UDim2.fromOffset(20, 20), UDim2.fromOffset(150, 0))
			T.expect(Layout.visible(run().byInst[c])).toBe(false)
		end)
		T.it("Visible = false hides the subtree", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(100, 100), nil, { Visible = false })
			local c = frame(p, UDim2.fromOffset(20, 20))
			local L = run()
			T.expect(L.byInst[c]).toBe(nil)
			T.expect(L.byInst[p].hidden).toBe(true)
		end)
		T.it("Sibling ZIndex orders painting", function()
			local g = screen()
			local a = frame(g, UDim2.fromOffset(10, 10), nil, { ZIndex = 2 })
			local b = frame(g, UDim2.fromOffset(10, 10), nil, { ZIndex = 1 })
			local L = run()
			T.expect(L.byInst[b].paint < L.byInst[a].paint).toBe(true)
		end)
		T.it("Global ZIndexBehavior sorts across the tree", function()
			local g = screen({ ZIndexBehavior = Enum.ZIndexBehavior.Global })
			local p = frame(g, UDim2.fromOffset(10, 10), nil, { ZIndex = 5 })
			local child = frame(p, UDim2.fromOffset(10, 10), nil, { ZIndex = 1 })
			local other = frame(g, UDim2.fromOffset(10, 10), nil, { ZIndex = 3 })
			local L = run()
			T.expect(L.byInst[child].paint < L.byInst[other].paint).toBe(true)
			T.expect(L.byInst[other].paint < L.byInst[p].paint).toBe(true)
		end)
		T.it("ScreenInsets: CoreUISafeInsets adds the top bar below the notch", function()
			local g = screen({ ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets })
			local f = frame(g, UDim2.fromScale(1, 1))
			local dev = { w = 390, h = 844, safe = { l = 0, t = 47, r = 0, b = 34 }, topbar = 58 }
			T.expect(near(rect(run(dev), f), { 0, 105, 390, 844 - 105 - 34 })).toBe(true)
		end)
		T.it("ScreenInsets: DeviceSafeInsets and IgnoreGuiInset", function()
			local dev = { w = 844, h = 390, safe = { l = 47, t = 0, r = 47, b = 21 }, topbar = 58 }
			local g = screen({ ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets })
			local f = frame(g, UDim2.fromScale(1, 1))
			T.expect(near(rect(run(dev), f), { 47, 0, 750, 369 })).toBe(true)
			local g2 = screen({ ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets, IgnoreGuiInset = true })
			local f2 = frame(g2, UDim2.fromScale(1, 1))
			T.expect(near(rect(run(dev), f2), { 47, 0, 750, 369 })).toBe(true)
		end)
		T.it("disabled ScreenGuis lay out nothing and DisplayOrder sorts layers", function()
			cs.playerGui:ClearAllChildren()
			local hi =
				make("ScreenGui", { DisplayOrder = 10, ScreenInsets = Enum.ScreenInsets.None }, cs.playerGui)
			local lo =
				make("ScreenGui", { DisplayOrder = 1, ScreenInsets = Enum.ScreenInsets.None }, cs.playerGui)
			local off = make("ScreenGui", { Enabled = false }, cs.playerGui)
			local a = frame(hi, UDim2.fromOffset(5, 5))
			local b = frame(lo, UDim2.fromOffset(5, 5))
			local c = frame(off, UDim2.fromOffset(5, 5))
			local L = run()
			T.expect(L.byInst[b].paint < L.byInst[a].paint).toBe(true)
			T.expect(L.byInst[c]).toBe(nil)
		end)
		T.it("AbsoluteSize / AbsoluteContentSize are readable through the client stub", function()
			local g = screen()
			local p = frame(g, UDim2.fromOffset(120, 300))
			local lay = make("UIListLayout", { Padding = UDim.new(0, 4) }, p)
			frame(p, UDim2.fromOffset(30, 10))
			frame(p, UDim2.fromOffset(40, 10))
			cs.dirty = true
			T.expect(p.AbsoluteSize).toBe(Vector2.new(120, 300))
			T.expect(lay.AbsoluteContentSize).toBe(Vector2.new(40, 24))
		end)
	end)
end
