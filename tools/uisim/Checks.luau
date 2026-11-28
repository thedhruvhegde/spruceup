--!strict
--[[
	tools/uisim/Checks.luau — layout lint rules over one computed layout (Layout.run).

	  local findings = Checks.run(L, { touch = true, sites = cs.sites, state = "build_half" })

	Rules (a rect is the on-screen rect after ancestor clipping; "occluded" means a later-painted,
	non-related element with BackgroundTransparency <= 0.6 fully covers it, e.g. a modal scrim):
	  overlap.text      (HIGH)   two visible text inks intersect (> 2 px each way); MEDIUM when the
	                    overlap is under 20% of the smaller line height (line boxes touch)
	  overlap.control   (HIGH when the control is painted above the text, else MEDIUM)
	                    a text ink intersects a GuiButton / TextBox it does not belong to
	  overflow          (MEDIUM) text wider / taller than its box (padding applied), not
	                    TextScaled, not truncated (TextTruncate makes truncation deliberate)
	  clipped           (MEDIUM) text cut by a ClipsDescendants / ScrollingFrame ancestor on an
	                    axis that cannot scroll
	  tap.small         (MEDIUM < 36 px, LOW 36-43 px) touch layouts: a visible button or
	                    TextBox smaller than 44 x 44
	  offscreen         (HIGH > 25% outside, else MEDIUM) visible text / control outside the
	                    viewport
	  unsafe            (MEDIUM) text / control under a device inset (notch, home indicator) or
	                    on a top-bar core button (Roblox menu / chat), LOW elsewhere in the top
	                    bar band
	  spill             (HIGH > 25% outside, else MEDIUM) a label laid out by a UIListLayout /
	                    UIGridLayout inside a button ends up outside that button's rect
	  truncated         (INFO) text deliberately truncated with TextTruncate
]]
local Layout = require("./Layout")

local Checks = {}
local P = Layout.prop

local function clipRect(n: any, x: number, y: number, w: number, h: number): (number, number, number, number)
	local c = n.clip
	if c == nil then
		return x, y, x + w, y + h
	end
	return math.max(x, c.x0), math.max(y, c.y0), math.min(x + w, c.x1), math.min(y + h, c.y1)
end

local function rectOf(n: any): any
	local x0, y0, x1, y1 = clipRect(n, n.x, n.y, n.w, n.h)
	if x1 - x0 < 0.5 or y1 - y0 < 0.5 then
		return nil
	end
	return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

local function inkOf(n: any): any
	local t = n.text
	if t == nil or t.str == nil or string.match(t.str, "^%s*$") then
		return nil
	end
	local x0, y0, x1, y1 = clipRect(n, t.x, t.y, t.w, t.h)
	if x1 - x0 < 1 or y1 - y0 < 1 then
		return nil
	end
	return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

local function overlap(a: any, b: any): (number, number)
	return math.min(a.x1, b.x1) - math.max(a.x0, b.x0), math.min(a.y1, b.y1) - math.max(a.y0, b.y0)
end

local function contains(outer: any, inner: any): boolean
	return outer.x0 <= inner.x0 + 0.5
		and outer.y0 <= inner.y0 + 0.5
		and outer.x1 >= inner.x1 - 0.5
		and outer.y1 >= inner.y1 - 0.5
end

local function related(a: any, b: any): boolean
	local n = a.parent
	while n do
		if n == b then
			return true
		end
		n = n.parent
	end
	n = b.parent
	while n do
		if n == a then
			return true
		end
		n = n.parent
	end
	return false
end

local function chain(n: any): { [string]: boolean }
	local info = rawget(n.inst, "__info")
	return if info then info.chainSet else {}
end

local function isControl(n: any): boolean
	local cs = chain(n)
	if not (cs.GuiButton or cs.TextBox) then
		return false
	end
	if P(n.inst, "Interactable") == false then
		return false
	end
	return true
end

local function textAlpha(n: any): number
	local tt = P(n.inst, "TextTransparency") or 0
	return (1 - tt) * Layout.groupAlpha(n)
end

local function bgAlpha(n: any): number
	return (1 - (P(n.inst, "BackgroundTransparency") or 0)) * Layout.groupAlpha(n)
end

local function hasStroke(n: any): boolean
	for _, c in rawget(n.inst, "__children") do
		if
			rawget(c, "__class") == "UIStroke"
			and P(c, "Enabled") ~= false
			and (P(c, "Transparency") or 0) < 0.9
		then
			return true
		end
	end
	return false
end

-- a control that draws something (not an invisible hit catcher)
local function controlDrawn(n: any): boolean
	if bgAlpha(n) > 0.05 or hasStroke(n) then
		return true
	end
	if n.text and n.text.str ~= "" and textAlpha(n) > 0.05 then
		return true
	end
	local cs = chain(n)
	if
		cs.ImageButton
		and (P(n.inst, "Image") or "") ~= ""
		and (P(n.inst, "ImageTransparency") or 0) < 0.95
	then
		return true
	end
	return false
end

function Checks.path(n: any): string
	local parts = {}
	local cur = n
	while cur do
		table.insert(parts, 1, tostring(cur.name))
		cur = cur.parent
	end
	return table.concat(parts, "/")
end

function Checks.run(L: any, opts: any): { any }
	local o = opts or {}
	local dev = L.device
	local sites = o.sites or {}
	local findings = {}
	local function site(n: any): string
		local s = sites[n.inst]
		if s and #s > 0 then
			return table.concat(s, " < ")
		end
		return "?"
	end
	local function add(rule: string, sev: string, n: any, msg: string, other: any?)
		table.insert(findings, {
			rule = rule,
			severity = sev,
			path = Checks.path(n),
			site = site(n),
			otherPath = if other then Checks.path(other) else nil,
			otherSite = if other then site(other) else nil,
			msg = msg,
			text = if n.text then n.text.str else nil,
			rect = { math.floor(n.x), math.floor(n.y), math.floor(n.w), math.floor(n.h) },
		})
	end

	-- candidate sets
	local texts, controls, coverers = {}, {}, {}
	for _, n in L.nodes do
		if Layout.visible(n) then
			local r = rectOf(n)
			if r then
				n._r = r
				if n.text and textAlpha(n) > 0.1 then
					local ink = inkOf(n)
					if ink then
						n._ink = ink
						table.insert(texts, n)
					end
				end
				if isControl(n) then
					table.insert(controls, n)
				end
				if bgAlpha(n) >= 0.4 and (r.x1 - r.x0) * (r.y1 - r.y0) >= 400 then
					table.insert(coverers, n)
				end
			end
		end
	end
	local function occluded(n: any, rect: any): boolean
		for i = #coverers, 1, -1 do
			local c = coverers[i]
			if c.paint <= n.paint then
				break
			end
			if c ~= n and contains(c._r, rect) and not related(c, n) then
				return true
			end
		end
		return false
	end
	-- coverers are in paint order already (L.nodes order)
	local visibleTexts = {}
	for _, n in texts do
		if not occluded(n, n._ink) then
			table.insert(visibleTexts, n)
		end
	end
	local visibleControls = {}
	for _, n in controls do
		if not occluded(n, n._r) then
			table.insert(visibleControls, n)
		end
	end

	-- (a) text vs text
	for i = 1, #visibleTexts do
		local a = visibleTexts[i]
		for j = i + 1, #visibleTexts do
			local b = visibleTexts[j]
			local ox, oy = overlap(a._ink, b._ink)
			if ox > 2 and oy > 2 and not related(a, b) and a.text.str ~= b.text.str then
				local top, bottom = if a.paint > b.paint then a else b, if a.paint > b.paint then b else a
				-- line boxes are TextSize tall; glyphs only fill ~75% of that, so a sliver of
				-- line-box overlap (<20% of the smaller line) is a near-miss, not a visible collision
				local line = math.min(a.text.size, b.text.size)
				local minor = oy < line * 0.2 or ox < line * 0.2
				add(
					"overlap.text",
					if minor then "MEDIUM" else "HIGH",
					bottom,
					string.format(
						'text "%s" overlaps text "%s" by %dx%d px',
						bottom.text.str,
						top.text.str,
						ox,
						oy
					),
					top
				)
			end
		end
	end
	-- (a) text vs controls
	for _, t in visibleTexts do
		for _, c in visibleControls do
			if c ~= t and not related(t, c) then
				local ox, oy = overlap(t._ink, c._r)
				if ox > 2 and oy > 2 then
					local above = c.paint > t.paint
					local drawn = controlDrawn(c)
					if drawn or above then
						-- a transparent hit area painted above text only matters if it is smallish
						local area = (c._r.x1 - c._r.x0) * (c._r.y1 - c._r.y0)
						local big = area > dev.w * dev.h * 0.4
						if not big then
							add(
								"overlap.control",
								if above
										and drawn
										and ox >= t.text.size * 0.2
										and oy >= t.text.size * 0.2
									then "HIGH"
									else "MEDIUM",
								t,
								string.format(
									'text "%s" overlaps %s %s (%s) by %dx%d px',
									t.text.str,
									if above then "the control above it," else "the control under it,",
									tostring(c.name),
									c.class,
									ox,
									oy
								),
								c
							)
						end
					end
				end
			end
		end
	end
	-- (b) overflow / clipping
	for _, n in texts do
		local t = n.text
		if (t.overflowX or t.overflowY) and not t.scaled then
			add(
				"overflow",
				"MEDIUM",
				n,
				string.format(
					'text "%s" (%dpx) needs %dx%d px but its box is %dx%d',
					t.str,
					t.size,
					t.w,
					t.h,
					t.box.w,
					t.box.h
				)
			)
		end
		if t.truncated then
			add("truncated", "INFO", n, string.format('text "%s" is truncated to %d px', t.str, t.box.w))
		end
		local c = n.clip
		if c then
			local cutX = math.max(0, c.x0 - t.x) + math.max(0, t.x + t.w - c.x1)
			local cutY = math.max(0, c.y0 - t.y) + math.max(0, t.y + t.h - c.y1)
			local scrollY, scrollX = c.scrollY, c.scrollX
			if (cutX > 2 and not scrollX) or (cutY > 2 and not scrollY) then
				if not occluded(n, n._ink) then
					add(
						"clipped",
						"MEDIUM",
						n,
						string.format(
							'text "%s" is clipped by %s (%dpx x, %dpx y cut)',
							t.str,
							tostring(c.by or "a clipping ancestor"),
							cutX,
							cutY
						)
					)
				end
			end
		end
	end
	-- (b2) list-laid-out labels pushed out of their button
	for _, n in visibleTexts do
		local listed = n.listed
		local p = n.parent
		local hops = 0
		while p and hops < 3 do
			if chain(p).GuiButton then
				break
			end
			listed = listed or p.listed
			p = p.parent
			hops += 1
		end
		if p and chain(p).GuiButton and listed and not related(p, p) then
			local ink = n._ink
			local inside = math.max(0, math.min(ink.x1, p.x + p.w) - math.max(ink.x0, p.x))
				* math.max(0, math.min(ink.y1, p.y + p.h) - math.max(ink.y0, p.y))
			local area = (ink.x1 - ink.x0) * (ink.y1 - ink.y0)
			local outside = 1 - inside / math.max(1, area)
			if area > 0 and outside > 0.05 then
				add(
					"spill",
					if outside > 0.25 then "HIGH" else "MEDIUM",
					n,
					string.format(
						'text "%s" is %d%% outside its button %s (a sibling in the list pushes it out)',
						n.text.str,
						math.floor(outside * 100),
						tostring(p.name)
					),
					p
				)
			end
		end
	end
	-- (c) small tap targets
	if o.touch then
		for _, n in visibleControls do
			local r = n._r
			local w, h = n.w, n.h
			local m = math.min(w, h)
			if m < 44 - 0.5 and controlDrawn(n) and (r.x1 - r.x0) > 1 then
				add(
					"tap.small",
					if m < 36 then "MEDIUM" else "LOW",
					n,
					string.format("%s %s is %dx%d px (minimum 44x44)", n.class, tostring(n.name), w, h)
				)
			end
		end
	end
	-- (d) off-screen and unsafe areas
	local safe = dev.safe or { l = 0, t = 0, r = 0, b = 0 }
	local topbar = dev.topbar or 58
	local unsafe = {}
	if safe.l > 0 then
		table.insert(unsafe, { x0 = 0, y0 = 0, x1 = safe.l, y1 = dev.h, what = "the left notch inset" })
	end
	if safe.r > 0 then
		table.insert(
			unsafe,
			{ x0 = dev.w - safe.r, y0 = 0, x1 = dev.w, y1 = dev.h, what = "the right inset" }
		)
	end
	if safe.t > 0 then
		table.insert(
			unsafe,
			{ x0 = 0, y0 = 0, x1 = dev.w, y1 = safe.t, what = "the status bar / notch inset" }
		)
	end
	if safe.b > 0 then
		table.insert(
			unsafe,
			{ x0 = 0, y0 = dev.h - safe.b, x1 = dev.w, y1 = dev.h, what = "the home-indicator inset" }
		)
	end
	-- Roblox core buttons: menu + chat on the left of the top bar (2 x 44 px + gaps)
	table.insert(unsafe, {
		x0 = safe.l,
		y0 = safe.t,
		x1 = safe.l + 120,
		y1 = safe.t + topbar,
		what = "Roblox's menu/chat buttons",
	})
	local band = { x0 = safe.l + 120, y0 = safe.t, x1 = dev.w - safe.r, y1 = safe.t + topbar }
	local function checkPlace(n: any, rect: any, kind: string)
		local w, h = rect.x1 - rect.x0, rect.y1 - rect.y0
		local outX = math.max(0, -rect.x0) + math.max(0, rect.x1 - dev.w)
		local outY = math.max(0, -rect.y0) + math.max(0, rect.y1 - dev.h)
		if outX > 1 or outY > 1 then
			local frac = 1 - (math.max(0, w - outX) * math.max(0, h - outY)) / math.max(1, w * h)
			add(
				"offscreen",
				if frac > 0.25 then "HIGH" else "MEDIUM",
				n,
				string.format(
					"%s %s is %d%% outside the %dx%d screen",
					kind,
					tostring(n.name),
					math.floor(frac * 100),
					dev.w,
					dev.h
				)
			)
			return
		end
		for _, u in unsafe do
			local ox, oy = overlap(rect, u)
			if ox > 1 and oy > 1 then
				add(
					"unsafe",
					"MEDIUM",
					n,
					string.format("%s %s sits under %s (%dx%d px)", kind, tostring(n.name), u.what, ox, oy)
				)
				return
			end
		end
		local ox, oy = overlap(rect, band)
		if ox > 1 and oy > 1 then
			add(
				"unsafe",
				"LOW",
				n,
				string.format(
					"%s %s sits in Roblox's top-bar band (%dx%d px)",
					kind,
					tostring(n.name),
					ox,
					oy
				)
			)
		end
	end
	for _, n in visibleTexts do
		checkPlace(n, n._ink, "text")
	end
	for _, n in visibleControls do
		local r = n._r
		local area = (r.x1 - r.x0) * (r.y1 - r.y0)
		if area < dev.w * dev.h * 0.4 and controlDrawn(n) then
			checkPlace(n, r, "control")
		end
	end
	for _, n in L.nodes do
		n._r = nil
		n._ink = nil
	end
	return findings
end

return Checks
