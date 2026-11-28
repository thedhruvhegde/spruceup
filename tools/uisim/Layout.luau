--!strict
--[[
	tools/uisim/Layout.luau — computes AbsolutePosition / AbsoluteSize for every GuiObject in a
	RobloxStub world (tests/stubs/Roblox.luau instances), following Roblox's GUI layout rules.

	  local Layout = require("./Layout")
	  local result = Layout.run(world, { w = 844, h = 390, safe = {l=47,t=0,r=47,b=21}, topbar = 58 })
	  result.nodes        -- every visible GuiObject, in paint order (back to front)
	  result.byInst[inst] -- node: { x, y, w, h, clip, text?, gui, depth, paint, ... }

	Modelled
	  * UDim2 Size and Position (scale against the parent's content box), AnchorPoint
	  * ScreenGui: Enabled, DisplayOrder, ZIndexBehavior (Sibling / Global), ScreenInsets
	    (None / DeviceSafeInsets / CoreUISafeInsets / TopbarSafeInsets) and IgnoreGuiInset
	    (IgnoreGuiInset drops the top-bar band but keeps device safe insets)
	  * AutomaticSize X / Y / XY from text bounds and children (UIPadding included)
	  * UIListLayout: FillDirection, Horizontal/VerticalAlignment, Padding (scale + offset),
	    SortOrder (LayoutOrder / Name, stable), Wraps
	  * UIGridLayout: CellSize, CellPadding, FillDirection, FillDirectionMaxCells, alignment,
	    SortOrder; AbsoluteCellSize / AbsoluteCellCount
	  * UIPadding, UIScale (scales about the AnchorPoint, descendants included),
	    UISizeConstraint, UIAspectRatioConstraint (FitWithinMaxSize / ScaleWithParentSize,
	    DominantAxis), UITextSizeConstraint
	  * TextScaled, TextWrapped, TextTruncate, TextX/YAlignment, LineHeight, RichText (tags
	    stripped); text bounds from tools/uisim/Text.luau font metrics
	  * ScrollingFrame: CanvasSize, AutomaticCanvasSize, CanvasPosition, ScrollBarThickness with
	    Vertical/HorizontalScrollBarInset, window clipping; ClipsDescendants; CanvasGroup clips
	  * Visible, paint order (ZIndex), AbsoluteContentSize, AbsoluteWindowSize,
	    AbsoluteCanvasSize, TextBounds, TextFits
	Approximated / not modelled
	  * Rotation (rects stay axis-aligned), UIFlexItem / Flex alignment, UIPageLayout,
	    UITableLayout, BillboardGui / SurfaceGui (3D), kerning, <font size> in RichText.
]]
local roblox = require("@lune/roblox")
local Text = require("./Text")
local Vector2 = roblox.Vector2

local Layout = {}

-- ------------------------------------------------------------------ property access

local protoCache: { [string]: any } = {}
local valueCache: { [string]: { [string]: any } } = {}
local NONE = {}
local function default(class: string, k: string): any
	local vc = valueCache[class]
	if vc == nil then
		vc = {}
		valueCache[class] = vc
	end
	local cached = vc[k]
	if cached ~= nil then
		return if cached == NONE then nil else cached
	end
	local p = protoCache[class]
	if p == nil then
		local ok, inst = pcall(roblox.Instance.new, class)
		p = if ok then inst else false
		protoCache[class] = p
	end
	local v = nil
	if p then
		local ok, r = pcall(function()
			return p[k]
		end)
		if ok then
			v = r
		end
	end
	vc[k] = if v == nil then NONE else v
	return v
end

local function P(inst: any, k: string): any
	local v = rawget(inst, "__props")[k]
	if v ~= nil then
		return v
	end
	return default(rawget(inst, "__class"), k)
end
Layout.prop = P

local function chainSet(inst: any): { [string]: boolean }
	local info = rawget(inst, "__info")
	return if info then info.chainSet else {}
end

local function isA(inst: any, cls: string): boolean
	return chainSet(inst)[cls] == true
end
Layout.isA = isA

local function children(inst: any): { any }
	return rawget(inst, "__children")
end

local function enumName(v: any): string
	if v == nil then
		return ""
	end
	local ok, n = pcall(function()
		return v.Name
	end)
	return if ok then n else tostring(v)
end

-- First child of a class (UIPadding, UIListLayout, ...). Roblox uses the first one it finds.
local function firstOf(inst: any, cls: string): any
	for _, c in children(inst) do
		if isA(c, cls) then
			return c
		end
	end
	return nil
end

local function layoutOf(inst: any): any
	for _, c in children(inst) do
		local cs = chainSet(c)
		if cs.UIGridStyleLayout then
			return c
		end
	end
	return nil
end

local function isGuiObject(inst: any): boolean
	return isA(inst, "GuiObject")
end

local function visibleSelf(inst: any): boolean
	return P(inst, "Visible") ~= false
end

local function padding(inst: any, w: number, h: number): (number, number, number, number)
	local p = firstOf(inst, "UIPadding")
	if p == nil then
		return 0, 0, 0, 0
	end
	local function ud(k: string, base: number): number
		local u = P(p, k)
		return u.Scale * base + u.Offset
	end
	return ud("PaddingLeft", w), ud("PaddingTop", h), ud("PaddingRight", w), ud("PaddingBottom", h)
end

local function isText(inst: any): boolean
	local cs = chainSet(inst)
	return cs.TextLabel == true or cs.TextButton == true or cs.TextBox == true
end
Layout.isText = isText

local function textString(inst: any): string
	local t = P(inst, "Text") or ""
	if isA(inst, "TextBox") and t == "" then
		t = P(inst, "PlaceholderText") or ""
	end
	return Text.plain(tostring(t), P(inst, "RichText") == true)
end

local function textSizeFor(inst: any, boxW: number, boxH: number, s: string, weight: string): number
	local c = firstOf(inst, "UITextSizeConstraint")
	local minS = if c then P(c, "MinTextSize") else nil
	local maxS = if c then P(c, "MaxTextSize") else nil
	if P(inst, "TextScaled") then
		return Text.scaled(
			s,
			boxW,
			boxH,
			weight,
			P(inst, "TextWrapped") == true,
			minS,
			maxS,
			P(inst, "LineHeight")
		)
	end
	local size = P(inst, "TextSize") or 14
	if minS then
		size = math.max(size, minS)
	end
	if maxS then
		size = math.min(size, maxS)
	end
	return size
end

-- ------------------------------------------------------------------ constraints

local function applyConstraints(inst: any, w: number, h: number, pw: number, ph: number): (number, number)
	for _, c in children(inst) do
		local cls = rawget(c, "__class")
		if cls == "UISizeConstraint" then
			local mn, mx = P(c, "MinSize"), P(c, "MaxSize")
			w = math.clamp(w, mn.X, math.max(mn.X, mx.X))
			h = math.clamp(h, mn.Y, math.max(mn.Y, mx.Y))
		end
	end
	for _, c in children(inst) do
		local cls = rawget(c, "__class")
		if cls == "UIAspectRatioConstraint" then
			local ratio = P(c, "AspectRatio")
			if ratio and ratio > 0 then
				local atype = enumName(P(c, "AspectType"))
				local axis = enumName(P(c, "DominantAxis"))
				if atype == "ScaleWithParentSize" then
					if axis == "Height" then
						w = h * ratio
					else
						h = w / ratio
					end
				else -- FitWithinMaxSize
					if w / math.max(h, 1e-6) > ratio then
						w = h * ratio
					else
						h = w / ratio
					end
				end
			end
		end
	end
	return w, h
end

-- ------------------------------------------------------------------ engine state

type Ctx = {
	memo: { [any]: { pw: number, ph: number, w: number, h: number } },
	byInst: { [any]: any },
	nodes: { any },
	order: number,
}

local measure: (ctx: Ctx, inst: any, pw: number, ph: number, cellW: number?, cellH: number?) -> (number, number)

local function sortedItems(inst: any, sortOrder: string): { any }
	local items = {}
	for i, c in children(inst) do
		if isGuiObject(c) and visibleSelf(c) then
			table.insert(items, { c = c, i = i })
		end
	end
	if sortOrder == "Name" then
		table.sort(items, function(a, b)
			local na, nb = P(a.c, "Name"), P(b.c, "Name")
			if na == nb then
				return a.i < b.i
			end
			return na < nb
		end)
	else
		table.sort(items, function(a, b)
			local la, lb = P(a.c, "LayoutOrder") or 0, P(b.c, "LayoutOrder") or 0
			if la == lb then
				return a.i < b.i
			end
			return la < lb
		end)
	end
	local out = {}
	for _, x in items do
		table.insert(out, x.c)
	end
	return out
end

-- Arrange children of a list layout inside a content box (cw, ch). Returns placements
-- { {c, x, y, w, h} } relative to the content origin and the AbsoluteContentSize.
local function arrangeList(ctx: Ctx, lay: any, owner: any, cw: number, ch: number): ({ any }, number, number)
	local vertical = enumName(P(lay, "FillDirection")) == "Vertical"
	local pad = P(lay, "Padding")
	local gap = pad.Scale * (if vertical then ch else cw) + pad.Offset
	local hAlign = enumName(P(lay, "HorizontalAlignment"))
	local vAlign = enumName(P(lay, "VerticalAlignment"))
	local wraps = P(lay, "Wraps") == true
	local items = sortedItems(owner, enumName(P(lay, "SortOrder")))
	local sized = {}
	for _, c in items do
		local w, h = measure(ctx, c, cw, ch)
		table.insert(sized, { c = c, w = w, h = h })
	end
	-- break into lines
	local lines = {}
	local cur = { items = {}, main = 0, cross = 0 }
	for _, s in sized do
		local m = if vertical then s.h else s.w
		local x = if vertical then s.w else s.h
		local limit = if vertical then ch else cw
		if wraps and #cur.items > 0 and cur.main + gap + m > limit + 0.01 then
			table.insert(lines, cur)
			cur = { items = {}, main = 0, cross = 0 }
		end
		if #cur.items > 0 then
			cur.main += gap
		end
		table.insert(cur.items, { s = s, at = cur.main })
		cur.main += m
		cur.cross = math.max(cur.cross, x)
	end
	if #cur.items > 0 then
		table.insert(lines, cur)
	end
	local out = {}
	local totalCross = 0
	local maxMain = 0
	for i, l in lines do
		totalCross += l.cross + (if i > 1 then gap else 0)
		maxMain = math.max(maxMain, l.main)
	end
	local function align(a: string, free: number): number
		if a == "Center" then
			return free / 2
		elseif a == "Right" or a == "Bottom" then
			return free
		end
		return 0
	end
	local crossAt = 0
	if wraps then
		crossAt = align(if vertical then hAlign else vAlign, (if vertical then cw else ch) - totalCross)
	end
	for _, l in lines do
		local mainStart = align(if vertical then vAlign else hAlign, (if vertical then ch else cw) - l.main)
		for _, it in l.items do
			local s = it.s
			local x, y
			if vertical then
				y = mainStart + it.at
				if wraps then
					x = crossAt
				else
					x = align(hAlign, cw - s.w)
				end
			else
				x = mainStart + it.at
				if wraps then
					y = crossAt
				else
					y = align(vAlign, ch - s.h)
				end
			end
			table.insert(out, { c = s.c, x = x, y = y, w = s.w, h = s.h })
		end
		crossAt += l.cross + gap
	end
	local acsW, acsH
	if vertical then
		acsW, acsH = if wraps then totalCross else (lines[1] and lines[1].cross or 0), maxMain
		if not wraps then
			acsW = 0
			for _, s in sized do
				acsW = math.max(acsW, s.w)
			end
		end
	else
		acsW, acsH = maxMain, if wraps then totalCross else 0
		if not wraps then
			for _, s in sized do
				acsH = math.max(acsH, s.h)
			end
		end
	end
	return out, acsW, acsH
end

local function arrangeGrid(
	ctx: Ctx,
	lay: any,
	owner: any,
	cw: number,
	ch: number
): ({ any }, number, number, number, number)
	local cs, cp = P(lay, "CellSize"), P(lay, "CellPadding")
	local cellW = cs.X.Scale * cw + cs.X.Offset
	local cellH = cs.Y.Scale * ch + cs.Y.Offset
	local padX = cp.X.Scale * cw + cp.X.Offset
	local padY = cp.Y.Scale * ch + cp.Y.Offset
	-- an aspect-ratio constraint parented to the layout constrains the cells
	local ar = firstOf(lay, "UIAspectRatioConstraint")
	if ar then
		local r = P(ar, "AspectRatio")
		if r and r > 0 then
			if cellW / math.max(cellH, 1e-6) > r then
				cellW = cellH * r
			else
				cellH = cellW / r
			end
		end
	end
	local sc = firstOf(lay, "UISizeConstraint")
	if sc then
		local mn, mx = P(sc, "MinSize"), P(sc, "MaxSize")
		cellW = math.clamp(cellW, mn.X, math.max(mn.X, mx.X))
		cellH = math.clamp(cellH, mn.Y, math.max(mn.Y, mx.Y))
	end
	local horizontal = enumName(P(lay, "FillDirection")) ~= "Vertical"
	local maxCells = P(lay, "FillDirectionMaxCells") or 0
	local items = sortedItems(owner, enumName(P(lay, "SortOrder")))
	local per
	if horizontal then
		per = math.max(1, math.floor((cw + padX + 0.01) / (cellW + padX)))
	else
		per = math.max(1, math.floor((ch + padY + 0.01) / (cellH + padY)))
	end
	if maxCells > 0 then
		per = math.min(per, maxCells)
	end
	local n = #items
	local lines = math.max(1, math.ceil(n / per))
	local hAlign = enumName(P(lay, "HorizontalAlignment"))
	local vAlign = enumName(P(lay, "VerticalAlignment"))
	local cols = if horizontal then math.min(per, n) else lines
	local rows = if horizontal then lines else math.min(per, n)
	local blockW = cols * cellW + math.max(0, cols - 1) * padX
	local blockH = rows * cellH + math.max(0, rows - 1) * padY
	local function align(a: string, free: number): number
		if a == "Center" then
			return free / 2
		elseif a == "Right" or a == "Bottom" then
			return free
		end
		return 0
	end
	local ox = align(hAlign, cw - blockW)
	local oy = align(vAlign, ch - blockH)
	local out = {}
	for i, c in items do
		local k = i - 1
		local col, row
		if horizontal then
			col, row = k % per, k // per
		else
			row, col = k % per, k // per
		end
		table.insert(out, {
			c = c,
			x = ox + col * (cellW + padX),
			y = oy + row * (cellH + padY),
			w = cellW,
			h = cellH,
			cell = true,
		})
	end
	return out, blockW, blockH, cellW, cellH
end

-- Text extent of a text object for a box of width boxW (inner width).
local function textExtent(inst: any, boxW: number, boxH: number, allowWrap: boolean): (number, number)
	local s = textString(inst)
	local weight = Text.weightName(P(inst, "FontFace"))
	if P(inst, "TextScaled") then
		return 0, 0 -- TextScaled text adapts to the box and never drives AutomaticSize
	end
	local size = textSizeFor(inst, boxW, boxH, s, weight)
	local wrapped = allowWrap and P(inst, "TextWrapped") == true
	local w, h = Text.measure(s, size, weight, if wrapped then boxW else nil, P(inst, "LineHeight"))
	return w, h
end

-- Content extent (children + text), padding included, for AutomaticSize / AutomaticCanvasSize.
-- Roblox sizes children against the pre-automatic size; scale components along an automatic
-- axis do not feed back into it (they count as 0 when the automatic size is measured).
local function contentExtent(
	ctx: Ctx,
	inst: any,
	w: number,
	h: number,
	autoX: boolean,
	autoY: boolean?
): (number, number)
	local pl, pt, pr, pb = padding(inst, w, h)
	local iw, ih = math.max(0, w - pl - pr), math.max(0, h - pt - pb)
	local ew, eh = 0, 0
	if isText(inst) then
		local tw, th = textExtent(inst, iw, ih, not autoX)
		ew, eh = tw, th
	end
	if autoX then
		iw = 0
	end
	if autoY then
		ih = 0
	end
	local lay = layoutOf(inst)
	if lay and rawget(lay, "__class") == "UIListLayout" then
		local _, aw, ah = arrangeList(ctx, lay, inst, iw, ih)
		ew, eh = math.max(ew, aw), math.max(eh, ah)
	elseif lay and rawget(lay, "__class") == "UIGridLayout" then
		local _, bw, bh = arrangeGrid(ctx, lay, inst, iw, ih)
		ew, eh = math.max(ew, bw), math.max(eh, bh)
	else
		for _, c in children(inst) do
			if isGuiObject(c) and visibleSelf(c) then
				local cw, ch = measure(ctx, c, iw, ih)
				local pos, ap = P(c, "Position"), P(c, "AnchorPoint")
				local x = pos.X.Scale * iw + pos.X.Offset - ap.X * cw
				local y = pos.Y.Scale * ih + pos.Y.Offset - ap.Y * ch
				ew = math.max(ew, x + cw)
				eh = math.max(eh, y + ch)
			end
		end
	end
	return ew + pl + pr, eh + pt + pb
end

local function uiScale(inst: any): number
	local s = 1
	for _, c in children(inst) do
		if rawget(c, "__class") == "UIScale" then
			s *= P(c, "Scale") or 1
		end
	end
	return s
end

-- Layout size of a GuiObject (the size its parent's layout sees; UIScale included).
measure = function(
	ctx: Ctx,
	inst: any,
	pw: number,
	ph: number,
	cellW: number?,
	cellH: number?
): (number, number)
	local m = ctx.memo[inst]
	if m and m.pw == pw and m.ph == ph and m.cw == cellW and m.chh == cellH then
		return m.w, m.h
	end
	local w, h
	if cellW then
		w, h = cellW, cellH :: number
	else
		local sz = P(inst, "Size")
		w = math.max(0, sz.X.Scale * pw + sz.X.Offset)
		h = math.max(0, sz.Y.Scale * ph + sz.Y.Offset)
		local auto = enumName(P(inst, "AutomaticSize"))
		if auto ~= "None" and auto ~= "" then
			local ax, ay = auto == "X" or auto == "XY", auto == "Y" or auto == "XY"
			local ew, eh = contentExtent(ctx, inst, w, h, ax, ay)
			if ax then
				w = math.max(w, ew)
			end
			if ay then
				-- re-measure height with the final width (wrapped text depends on it)
				if ax then
					local _, eh2 = contentExtent(ctx, inst, w, h, false, true)
					eh = eh2
				end
				h = math.max(h, eh)
			end
		end
		w, h = applyConstraints(inst, w, h, pw, ph)
	end
	local s = uiScale(inst)
	ctx.memo[inst] = { pw = pw, ph = ph, cw = cellW, chh = cellH, w = w * s, h = h * s, uw = w, uh = h }
	return w * s, h * s
end

-- ------------------------------------------------------------------ placement

local function intersect(a: any, b: any): any
	if a == nil then
		return b
	end
	if b == nil then
		return a
	end
	return {
		x0 = math.max(a.x0, b.x0),
		y0 = math.max(a.y0, b.y0),
		x1 = math.min(a.x1, b.x1),
		y1 = math.min(a.y1, b.y1),
	}
end

type T = { ox: number, oy: number, k: number }

local function placeText(node: any, inst: any, ax: number, ay: number, aw: number, ah: number, k: number)
	local pl, pt, pr, pb = padding(inst, aw / k, ah / k)
	local bx, by = ax + pl * k, ay + pt * k
	local bw, bh = math.max(0, aw - (pl + pr) * k), math.max(0, ah - (pt + pb) * k)
	local s = textString(inst)
	local weight = Text.weightName(P(inst, "FontFace"))
	local size = textSizeFor(inst, bw / k, bh / k, s, weight)
	local wrapped = P(inst, "TextWrapped") == true
	local tw, th, lines =
		Text.measure(s, size, weight, if wrapped then bw / k else nil, P(inst, "LineHeight"))
	tw, th = tw * k, th * k
	local truncate = enumName(P(inst, "TextTruncate"))
	local overflowX = tw > bw + 1
	local overflowY = th > bh + 1 and #lines > 0 and s ~= ""
	-- Roblox draws one line at minimum even when the box is shorter than TextSize; a
	-- single line that is only taller than its box by < 25% is not counted as overflow.
	if overflowY and #lines == 1 and th <= bh * 1.25 + 1 then
		overflowY = false
	end
	local truncated = false
	if truncate ~= "None" and truncate ~= "" and (overflowX or overflowY) then
		truncated = true
		tw = math.min(tw, bw)
		th = math.min(th, math.max(bh, size * k))
	end
	local xa = enumName(P(inst, "TextXAlignment"))
	local ya = enumName(P(inst, "TextYAlignment"))
	local tx = if xa == "Left" then bx elseif xa == "Right" then bx + bw - tw else bx + (bw - tw) / 2
	local ty = if ya == "Top" then by elseif ya == "Bottom" then by + bh - th else by + (bh - th) / 2
	node.text = {
		str = s,
		x = tx,
		y = ty,
		w = tw,
		h = th,
		size = size * k,
		weight = weight,
		lines = lines,
		box = { x = bx, y = by, w = bw, h = bh },
		overflowX = overflowX and not truncated,
		overflowY = overflowY and not truncated,
		truncated = truncated,
		scaled = P(inst, "TextScaled") == true,
		wrapped = wrapped,
	}
	node.textBounds = { tw / k, th / k }
	node.textFits = not (overflowX or overflowY)
end

local place: (
	ctx: Ctx,
	inst: any,
	x: number,
	y: number,
	w: number,
	h: number,
	t: T,
	clip: any,
	gui: any,
	depth: number,
	parentNode: any
) -> ()

local function placeChildren(
	ctx: Ctx,
	inst: any,
	node: any,
	x: number,
	y: number,
	uw: number,
	uh: number,
	t: T,
	clip: any,
	gui: any,
	depth: number
)
	-- x,y,uw,uh: this node's rect in space t (unscaled own size)
	local pl, pt, pr, pb = padding(inst, uw, uh)
	local cx, cy = x + pl, y + pt
	local cw, ch = math.max(0, uw - pl - pr), math.max(0, uh - pt - pb)
	local childClip = clip
	local abs = function(px: number, py: number): (number, number)
		return t.ox + px * t.k, t.oy + py * t.k
	end
	local isScroll = isA(inst, "ScrollingFrame")
	if isScroll then
		-- window: frame minus scroll bars that inset
		local thick = P(inst, "ScrollBarThickness") or 12
		local canvas = P(inst, "CanvasSize")
		local canW = canvas.X.Scale * uw + canvas.X.Offset
		local canH = canvas.Y.Scale * uh + canvas.Y.Offset
		local auto = enumName(P(inst, "AutomaticCanvasSize"))
		if auto ~= "None" and auto ~= "" then
			local ew, eh =
				contentExtent(ctx, inst, math.max(canW, uw), math.max(canH, uh), auto == "X" or auto == "XY")
			-- padding was counted against the canvas; children measured against the canvas box
			if auto == "X" or auto == "XY" then
				canW = math.max(canW, ew)
			end
			if auto == "Y" or auto == "XY" then
				canH = math.max(canH, eh)
			end
		end
		local dir = enumName(P(inst, "ScrollingDirection"))
		local winW, winH = uw, uh
		local vInset = enumName(P(inst, "VerticalScrollBarInset"))
		local hInset = enumName(P(inst, "HorizontalScrollBarInset"))
		local scrollY = canH > uh + 0.5 and dir ~= "X"
		local scrollX = canW > uw + 0.5 and dir ~= "Y"
		if vInset == "Always" or (vInset == "ScrollBar" and scrollY) then
			winW -= thick
		end
		if hInset == "Always" or (hInset == "ScrollBar" and scrollX) then
			winH -= thick
		end
		canW = math.max(canW, winW)
		canH = math.max(canH, winH)
		local cp = P(inst, "CanvasPosition") or Vector2.zero
		local maxX, maxY = math.max(0, canW - winW), math.max(0, canH - winH)
		local cpx, cpy = math.clamp(cp.X, 0, maxX), math.clamp(cp.Y, 0, maxY)
		node.canvas = {
			w = canW * t.k,
			h = canH * t.k,
			window = { winW * t.k, winH * t.k },
			pos = { cpx, cpy },
			scrollY = scrollY,
			scrollX = scrollX,
		}
		local wx0, wy0 = abs(x, y)
		local wx1, wy1 = abs(x + winW, y + winH)
		childClip = intersect(clip, { x0 = wx0, y0 = wy0, x1 = wx1, y1 = wy1 })
		childClip = table.clone(childClip)
		childClip.scrollY = dir ~= "X" and canH > winH + 0.5
		childClip.scrollX = dir ~= "Y" and canW > winW + 0.5
		childClip.by = "ScrollingFrame " .. tostring(P(inst, "Name"))
		local pl2, pt2, pr2, pb2 = padding(inst, canW, canH)
		cx, cy = x - cpx + pl2, y - cpy + pt2
		cw, ch = math.max(0, canW - pl2 - pr2), math.max(0, canH - pt2 - pb2)
	elseif P(inst, "ClipsDescendants") or isA(inst, "CanvasGroup") then
		local x0, y0 = abs(x, y)
		local x1, y1 = abs(x + uw, y + uh)
		childClip = table.clone(intersect(clip, { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }))
		childClip.scrollX, childClip.scrollY = false, false
		childClip.by = rawget(inst, "__class") .. " " .. tostring(P(inst, "Name"))
	end
	local lay = layoutOf(inst)
	local placed: { any } = {}
	if lay and rawget(lay, "__class") == "UIListLayout" then
		local list, aw, ah = arrangeList(ctx, lay, inst, cw, ch)
		placed = list
		ctx.byInst[lay] = { contentSize = { aw * t.k, ah * t.k } }
	elseif lay and rawget(lay, "__class") == "UIGridLayout" then
		local list, bw, bh, cellW, cellH = arrangeGrid(ctx, lay, inst, cw, ch)
		placed = list
		ctx.byInst[lay] = {
			contentSize = { bw * t.k, bh * t.k },
			cellSize = { cellW * t.k, cellH * t.k },
			cellCount = #list,
		}
	end
	local inLayout: { [any]: any } = {}
	for _, p in placed do
		inLayout[p.c] = p
	end
	-- children sorted for paint order: ZIndex (Sibling behaviour handled by caller order)
	local kids = {}
	for i, c in children(inst) do
		if isGuiObject(c) then
			table.insert(kids, { c = c, i = i, z = P(c, "ZIndex") or 1 })
		end
	end
	table.sort(kids, function(a, b)
		if a.z == b.z then
			return a.i < b.i
		end
		return a.z < b.z
	end)
	for _, kd in kids do
		local c = kd.c
		if visibleSelf(c) then
			local p = inLayout[c]
			local w, h, px, py
			if p then
				if p.cell then
					w, h = measure(ctx, c, cw, ch, p.w, p.h)
				else
					w, h = p.w, p.h
				end
				px, py = cx + p.x, cy + p.y
			elseif lay then
				-- visible but not arranged (should not happen)
				w, h = measure(ctx, c, cw, ch)
				px, py = cx, cy
			else
				w, h = measure(ctx, c, cw, ch)
				local pos, ap = P(c, "Position"), P(c, "AnchorPoint")
				px = cx + pos.X.Scale * cw + pos.X.Offset - ap.X * w
				py = cy + pos.Y.Scale * ch + pos.Y.Offset - ap.Y * h
			end
			place(ctx, c, px, py, w, h, t, childClip, gui, depth + 1, node)
			if p then
				ctx.byInst[c].listed = true
			end
		else
			ctx.byInst[c] = { hidden = true, inst = c }
		end
	end
end

place = function(
	ctx: Ctx,
	inst: any,
	x: number,
	y: number,
	w: number,
	h: number,
	t: T,
	clip: any,
	gui: any,
	depth: number,
	parentNode: any
)
	-- (x, y, w, h): layout rect in space t, UIScale already applied to w/h
	local s = uiScale(inst)
	local uw, uh = w / s, h / s
	local ax, ay = t.ox + x * t.k, t.oy + y * t.k
	local aw, ah = w * t.k, h * t.k
	ctx.order += 1
	local node = {
		inst = inst,
		class = rawget(inst, "__class"),
		name = P(inst, "Name"),
		x = ax,
		y = ay,
		w = aw,
		h = ah,
		clip = clip,
		gui = gui,
		depth = depth,
		paint = ctx.order,
		z = P(inst, "ZIndex") or 1,
		parent = parentNode,
		scale = t.k * s,
	}
	ctx.byInst[inst] = node
	table.insert(ctx.nodes, node)
	if isText(inst) then
		placeText(node, inst, ax, ay, aw, ah, t.k * s)
	end
	if s ~= 1 then
		-- children live in a scaled space whose origin is this node's top-left
		local nt = { ox = ax, oy = ay, k = t.k * s }
		placeChildren(ctx, inst, node, 0, 0, uw, uh, nt, clip, gui, depth)
	else
		placeChildren(ctx, inst, node, x, y, w, h, t, clip, gui, depth)
	end
end

-- ------------------------------------------------------------------ screen guis

export type Device = {
	w: number,
	h: number,
	safe: { l: number, t: number, r: number, b: number }?,
	topbar: number?,
}

function Layout.screenRect(sg: any, dev: Device): (number, number, number, number)
	local safe = dev.safe or { l = 0, t = 0, r = 0, b = 0 }
	local topbar = dev.topbar or 58
	local mode = enumName(P(sg, "ScreenInsets"))
	local ignore = P(sg, "IgnoreGuiInset") == true
	if mode == "None" then
		return 0, 0, dev.w, dev.h
	end
	local x0, y0, x1, y1 = safe.l, safe.t, dev.w - safe.r, dev.h - safe.b
	if mode == "CoreUISafeInsets" and not ignore then
		y0 += topbar
	elseif mode == "TopbarSafeInsets" then
		y1 = y0 + topbar
	end
	return x0, y0, x1 - x0, y1 - y0
end

function Layout.run(world: any, dev: Device): any
	local ctx: Ctx = { memo = {}, byInst = {}, nodes = {}, order = 0 }
	local players = world.services.Players
	local lp = rawget(players, "__props").LocalPlayer
	local pg = lp and lp:FindFirstChildOfClass("PlayerGui")
	local guis = {}
	if pg then
		for i, g in children(pg) do
			if rawget(g, "__class") == "ScreenGui" then
				table.insert(guis, { g = g, i = i, d = P(g, "DisplayOrder") or 0 })
			end
		end
	end
	table.sort(guis, function(a, b)
		if a.d == b.d then
			return a.i < b.i
		end
		return a.d < b.d
	end)
	local screens = {}
	for _, e in guis do
		local g = e.g
		local gx, gy, gw, gh = Layout.screenRect(g, dev)
		local gnode = {
			inst = g,
			class = "ScreenGui",
			name = P(g, "Name"),
			x = gx,
			y = gy,
			w = gw,
			h = gh,
			depth = 0,
			enabled = P(g, "Enabled") ~= false,
			display = e.d,
		}
		ctx.byInst[g] = gnode
		table.insert(screens, gnode)
		if gnode.enabled then
			local start = #ctx.nodes + 1
			local t = { ox = 0, oy = 0, k = 1 }
			gnode.screen = gnode
			placeChildren(ctx, g, gnode, gx, gy, gw, gh, t, nil, gnode, 0)
			-- Global ZIndexBehavior: re-sort this gui's nodes by ZIndex (stable)
			if enumName(P(g, "ZIndexBehavior")) == "Global" then
				local slice = {}
				for i = start, #ctx.nodes do
					table.insert(slice, ctx.nodes[i])
				end
				table.sort(slice, function(a, b)
					if a.z == b.z then
						return a.paint < b.paint
					end
					return a.z < b.z
				end)
				for i, n in slice do
					ctx.nodes[start + i - 1] = n
				end
			end
		end
	end
	for i, n in ctx.nodes do
		n.paint = i
	end
	return { nodes = ctx.nodes, byInst = ctx.byInst, screens = screens, device = dev }
end

-- Visual properties shared by the lint and the renderer.
function Layout.visible(node: any): boolean
	if node.clip then
		local c = node.clip
		if c.x1 - c.x0 <= 0.5 or c.y1 - c.y0 <= 0.5 then
			return false
		end
		if node.x >= c.x1 or node.y >= c.y1 or node.x + node.w <= c.x0 or node.y + node.h <= c.y0 then
			return false
		end
	end
	return node.w > 0.5 and node.h > 0.5
end

-- Effective transparency multiplier from CanvasGroup ancestors (GroupTransparency).
function Layout.groupAlpha(node: any): number
	local a = 1
	local n = node
	while n do
		if n.class == "CanvasGroup" then
			a *= 1 - (P(n.inst, "GroupTransparency") or 0)
		end
		n = n.parent
	end
	return a
end

return Layout
