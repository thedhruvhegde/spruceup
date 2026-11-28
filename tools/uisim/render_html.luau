--!strict
--[[
	tools/uisim/render_html.luau — turns a computed layout (Layout.run) into a static HTML page of
	absolutely positioned boxes, using the real BackgroundColor3 / BackgroundTransparency,
	UICorner, UIStroke, UIGradient, BorderSizePixel, text colour / size / weight / alignment /
	stroke, CanvasGroup GroupTransparency and clip rectangles. Each text line is placed where the
	simulator put it (the same metrics the lint uses), so the picture shows what the lint saw.
	ImageLabel / ImageButton draw a tinted placeholder (asset ids cannot be fetched);
	ViewportFrame draws a "3D" placeholder box.

	  local Render = require("./render_html")
	  local html = Render.page(layoutResult, { title, background = "rooms/x.png", footer = true })
]]
local Layout = require("./Layout")

local fs = require("@lune/fs")

local Render = {}

-- Chromium refuses CSS masks from file:// URLs, so local PNGs are inlined as data URIs
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(data: string): string
	local out = {}
	for i = 1, #data, 3 do
		local a, b, c = string.byte(data, i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local c1 = n // 262144 % 64 + 1
		local c2 = n // 4096 % 64 + 1
		local c3 = n // 64 % 64 + 1
		local c4 = n % 64 + 1
		table.insert(
			out,
			string.sub(B64, c1, c1)
				.. string.sub(B64, c2, c2)
				.. (if b then string.sub(B64, c3, c3) else "=")
				.. (if c then string.sub(B64, c4, c4) else "=")
		)
	end
	return table.concat(out)
end
local dataUris: { [string]: string } = {}
local function dataUri(path: string): string
	local u = dataUris[path]
	if u == nil then
		u = "data:image/png;base64," .. base64(fs.readFile(path))
		dataUris[path] = u
	end
	return u
end

-- set by Render.page: rbxassetid -> local PNG path (the --uploaded-icons mode)
local assetMap: { [string]: string }? = nil

local P = Layout.prop

local function esc(s: string): string
	return (string.gsub(s, '[<>&"]', { ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ['"'] = "&quot;" }))
end

local function rgba(c: any, alpha: number): string
	if c == nil then
		return "transparent"
	end
	return string.format(
		"rgba(%d,%d,%d,%.3f)",
		math.floor(c.R * 255 + 0.5),
		math.floor(c.G * 255 + 0.5),
		math.floor(c.B * 255 + 0.5),
		math.clamp(alpha, 0, 1)
	)
end

local function firstChild(inst: any, cls: string): any
	for _, c in rawget(inst, "__children") do
		if rawget(c, "__class") == cls then
			if cls ~= "UIStroke" and cls ~= "UIGradient" then
				return c
			end
			if P(c, "Enabled") ~= false then
				return c
			end
		end
	end
	return nil
end

local function strokes(inst: any): { any }
	local out = {}
	for _, c in rawget(inst, "__children") do
		if rawget(c, "__class") == "UIStroke" and P(c, "Enabled") ~= false then
			table.insert(out, c)
		end
	end
	return out
end

local function f(n: number): string
	return string.format("%.1f", n)
end

local WEIGHT_CSS = { Regular = 400, Medium = 500, SemiBold = 600, Bold = 700, ExtraBold = 800, Black = 900 }

-- gradient: Color (ColorSequence) x Transparency (NumberSequence) over a base colour
local function gradientCss(g: any, base: any, baseAlpha: number): string
	local cs = P(g, "Color")
	local ts = P(g, "Transparency")
	local rot = P(g, "Rotation") or 0
	local stops = {}
	local times = {}
	local seen = {}
	for _, kp in cs.Keypoints do
		if not seen[kp.Time] then
			seen[kp.Time] = true
			table.insert(times, kp.Time)
		end
	end
	for _, kp in ts.Keypoints do
		if not seen[kp.Time] then
			seen[kp.Time] = true
			table.insert(times, kp.Time)
		end
	end
	table.sort(times)
	local function colorAt(t: number): any
		local kps = cs.Keypoints
		for i = 1, #kps - 1 do
			local a, b = kps[i], kps[i + 1]
			if t >= a.Time and t <= b.Time then
				local u = if b.Time > a.Time then (t - a.Time) / (b.Time - a.Time) else 0
				return a.Value:Lerp(b.Value, u)
			end
		end
		return kps[#kps].Value
	end
	local function transAt(t: number): number
		local kps = ts.Keypoints
		for i = 1, #kps - 1 do
			local a, b = kps[i], kps[i + 1]
			if t >= a.Time and t <= b.Time then
				local u = if b.Time > a.Time then (t - a.Time) / (b.Time - a.Time) else 0
				return a.Value + (b.Value - a.Value) * u
			end
		end
		return kps[#kps].Value
	end
	for _, t in times do
		local c = colorAt(t)
		local mixed = { R = c.R * base.R, G = c.G * base.G, B = c.B * base.B }
		table.insert(stops, rgba(mixed, baseAlpha * (1 - transAt(t))) .. " " .. f(t * 100) .. "%")
	end
	return string.format("linear-gradient(%sdeg, %s)", f(90 + rot), table.concat(stops, ", "))
end

local function clipCss(n: any): string
	local c = n.clip
	if c == nil then
		return ""
	end
	return string.format(
		"clip-path:polygon(%spx %spx,%spx %spx,%spx %spx,%spx %spx);",
		f(c.x0 - n.x),
		f(c.y0 - n.y),
		f(c.x1 - n.x),
		f(c.y0 - n.y),
		f(c.x1 - n.x),
		f(c.y1 - n.y),
		f(c.x0 - n.x),
		f(c.y1 - n.y)
	)
end

local function nodeHtml(n: any, out: { string })
	local inst = n.inst
	if not Layout.visible(n) and not (n.clip == nil and n.text) then
		return
	end
	if n.clip and not Layout.visible(n) then
		return
	end
	local cs = (rawget(inst, "__info") and rawget(inst, "__info").chainSet) or {}
	local alpha = Layout.groupAlpha(n)
	local css = {}
	table.insert(
		css,
		string.format("left:%spx;top:%spx;width:%spx;height:%spx;", f(n.x), f(n.y), f(n.w), f(n.h))
	)
	local bgT = P(inst, "BackgroundTransparency") or 0
	local bg = P(inst, "BackgroundColor3")
	local corner = firstChild(inst, "UICorner")
	local radius = 0
	if corner then
		local cr = P(corner, "CornerRadius")
		radius = math.min(cr.Scale * math.min(n.w, n.h) + cr.Offset * n.scale, math.min(n.w, n.h) / 2)
		table.insert(css, "border-radius:" .. f(radius) .. "px;")
	end
	local grad = firstChild(inst, "UIGradient")
	if bgT < 1 then
		if grad then
			table.insert(css, "background:" .. gradientCss(grad, bg, (1 - bgT) * alpha) .. ";")
		else
			table.insert(css, "background:" .. rgba(bg, (1 - bgT) * alpha) .. ";")
		end
		local border = P(inst, "BorderSizePixel") or 0
		if border > 0 and corner == nil and not cs.ScrollingFrame then
			table.insert(
				css,
				string.format(
					"box-shadow:0 0 0 %spx %s;",
					f(border * n.scale),
					rgba(P(inst, "BorderColor3"), (1 - bgT) * alpha)
				)
			)
		end
	end
	local shadows = {}
	local textShadow = nil
	for _, s in strokes(inst) do
		local mode = tostring(P(s, "ApplyStrokeMode"))
		local col = rgba(P(s, "Color"), (1 - (P(s, "Transparency") or 0)) * alpha)
		local th = (P(s, "Thickness") or 1) * n.scale
		if string.find(mode, "Border") or not n.text then
			table.insert(shadows, string.format("0 0 0 %spx %s", f(th), col))
		else
			textShadow = string.format(
				"-%spx 0 0 %s, %spx 0 0 %s, 0 -%spx 0 %s, 0 %spx 0 %s",
				f(th),
				col,
				f(th),
				col,
				f(th),
				col,
				f(th),
				col
			)
		end
	end
	if #shadows > 0 then
		table.insert(css, "box-shadow:" .. table.concat(shadows, ",") .. ";")
	end
	table.insert(css, clipCss(n))
	local inner = {}
	if cs.ImageLabel or cs.ImageButton then
		local img = P(inst, "Image") or ""
		local it = P(inst, "ImageTransparency") or 0
		local localPng = assetMap and assetMap[img]
		if localPng and it < 1 then
			-- the uploaded icons are white monoline PNGs tinted by ImageColor3 (a multiply):
			-- a CSS mask filled with the tint colour gives the same result; ScaleType Fit
			local url = dataUri(localPng)
			table.insert(
				inner,
				string.format(
					"<div class=\"icon\" style=\"background:%s;-webkit-mask-image:url('%s');mask-image:url('%s')\"></div>",
					rgba(P(inst, "ImageColor3"), (1 - it) * alpha),
					url,
					url
				)
			)
		elseif img ~= "" and it < 1 then
			local ic = P(inst, "ImageColor3")
			table.insert(
				inner,
				string.format(
					'<div class="img" style="background:%s;border-radius:%spx"></div>',
					rgba(ic, (1 - it) * 0.45 * alpha),
					f(radius)
				)
			)
		end
	elseif cs.ViewportFrame then
		table.insert(inner, string.format('<div class="vpf" style="border-radius:%spx">3D</div>', f(radius)))
	end
	if n.text and n.text.str ~= "" then
		local t = n.text
		local tt = P(inst, "TextTransparency") or 0
		local color = P(inst, "TextColor3")
		if cs.TextBox and (P(inst, "Text") or "") == "" then
			color = P(inst, "PlaceholderColor3") or color
		end
		if tt < 1 then
			local st = P(inst, "TextStrokeTransparency") or 1
			if st < 1 and textShadow == nil then
				local sc = rgba(P(inst, "TextStrokeColor3"), (1 - st) * alpha)
				textShadow = string.format("-1px 0 0 %s,1px 0 0 %s,0 -1px 0 %s,0 1px 0 %s", sc, sc, sc, sc)
			end
			local lh = t.size * (P(inst, "LineHeight") or 1)
			local xa = tostring(P(inst, "TextXAlignment"))
			local spans = {}
			for i, line in t.lines do
				local lx
				if string.find(xa, "Left") then
					lx = t.x
				elseif string.find(xa, "Right") then
					lx = t.x + t.w - line.w
				else
					lx = t.x + (t.w - line.w) / 2
				end
				local ly = t.y + (i - 1) * lh
				if not t.truncated or ly + lh <= t.box.y + t.box.h + 1 then
					local str = line.text
					local maxw = ""
					if t.truncated then
						maxw = "max-width:" .. f(t.box.w) .. "px;overflow:hidden;text-overflow:ellipsis;"
						lx = math.max(lx, t.box.x)
					end
					table.insert(
						spans,
						string.format(
							'<span class="ln" style="left:%spx;top:%spx;height:%spx;line-height:%spx;%s">%s</span>',
							f(lx - n.x),
							f(ly - n.y),
							f(lh),
							f(lh),
							maxw,
							esc(str)
						)
					)
				end
			end
			table.insert(
				inner,
				string.format(
					'<div class="tx" style="color:%s;font-size:%spx;font-weight:%d;%s">%s</div>',
					rgba(color, (1 - tt) * alpha),
					f(t.size),
					WEIGHT_CSS[t.weight] or 500,
					if textShadow then "text-shadow:" .. textShadow .. ";" else "",
					table.concat(spans)
				)
			)
		end
	end
	if #inner == 0 and bgT >= 1 and #shadows == 0 then
		return
	end
	table.insert(
		out,
		string.format(
			'<div class="n" data-name="%s" data-class="%s" style="%s">%s</div>',
			esc(tostring(n.name)),
			n.class,
			table.concat(css),
			table.concat(inner)
		)
	)
end

function Render.body(L: any): string
	local out = {}
	for _, n in L.nodes do
		nodeHtml(n, out)
	end
	return table.concat(out, "\n")
end

-- opts: { title, background (path relative to the html file), fontUrl, footer: boolean,
--         overlay: { {x,y,w,h,color,label} }? }
function Render.page(L: any, opts: any): string
	local dev = L.device
	local o = opts or {}
	assetMap = o.assetMap
	local bg = if o.background
		then string.format("background:#2b211a url('%s') center/cover no-repeat;", o.background)
		else "background:linear-gradient(160deg,#6f8a7a,#3b2f27);"
	local overlay = {}
	for _, r in o.overlay or {} do
		table.insert(
			overlay,
			string.format(
				'<div class="ov" style="left:%spx;top:%spx;width:%spx;height:%spx;border-color:%s"><b style="background:%s">%s</b></div>',
				f(r.x),
				f(r.y),
				f(r.w),
				f(r.h),
				r.color,
				r.color,
				esc(r.label or "")
			)
		)
	end
	local insets = {}
	if o.showInsets and dev.safe then
		local s = dev.safe
		if s.t > 0 then
			table.insert(
				insets,
				string.format(
					'<div class="inset" style="left:0;top:0;width:%dpx;height:%dpx"></div>',
					dev.w,
					s.t
				)
			)
		end
		if s.b > 0 then
			table.insert(
				insets,
				string.format(
					'<div class="inset" style="left:0;top:%dpx;width:%dpx;height:%dpx"></div>',
					dev.h - s.b,
					dev.w,
					s.b
				)
			)
		end
		if s.l > 0 then
			table.insert(
				insets,
				string.format(
					'<div class="inset notch" style="left:0;top:%dpx;width:%dpx;height:%dpx"></div>',
					math.floor(dev.h * 0.3),
					s.l - 14,
					math.floor(dev.h * 0.4)
				)
			)
		end
		if s.t >= 40 then
			table.insert(
				insets,
				string.format(
					'<div class="inset notch" style="left:%dpx;top:0;width:%dpx;height:%dpx"></div>',
					math.floor(dev.w * 0.3),
					math.floor(dev.w * 0.4),
					s.t - 14
				)
			)
		end
	end
	local topbar = {}
	if o.showTopbar ~= false then
		-- Roblox core buttons (menu, chat) in the top bar: drawn as translucent pills
		local s = dev.safe or { l = 0, t = 0 }
		table.insert(
			topbar,
			string.format('<div class="core" style="left:%dpx;top:%dpx">☰</div>', s.l + 12, s.t + 7)
		)
		table.insert(
			topbar,
			string.format('<div class="core" style="left:%dpx;top:%dpx">💬</div>', s.l + 64, s.t + 7)
		)
	end
	local footer = if o.footer ~= false
		then '<div class="foot">Real UI code, simulated layout (not an engine capture)' .. (if o.caption
			then " · " .. esc(o.caption)
			else "") .. "</div>"
		else ""
	return string.format(
		[[<!doctype html><html><head><meta charset="utf-8"><title>%s</title><style>
@font-face{font-family:Nunito;src:url('%s') format('woff2');font-weight:200 1000}
html,body{margin:0;padding:0}
#screen{position:relative;width:%dpx;height:%dpx;overflow:hidden;%s font-family:Nunito,"DejaVu Sans","Noto Color Emoji",sans-serif}
.n{position:absolute;box-sizing:border-box}
.tx{position:absolute;left:0;top:0;width:0;height:0}
.ln{position:absolute;white-space:pre;display:block}
.icon{position:absolute;inset:0;-webkit-mask-size:contain;mask-size:contain;-webkit-mask-repeat:no-repeat;mask-repeat:no-repeat;-webkit-mask-position:center;mask-position:center}
.img{position:absolute;inset:0;background-image:repeating-linear-gradient(45deg,rgba(255,255,255,.18) 0 4px,transparent 4px 8px)}
.vpf{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;color:rgba(255,255,255,.75);font:700 12px Nunito;background:repeating-linear-gradient(135deg,rgba(80,70,60,.35) 0 6px,rgba(120,110,95,.35) 6px 12px)}
.ov{position:absolute;border:2px solid;box-sizing:border-box;pointer-events:none}
.ov b{position:absolute;left:-2px;top:-15px;font:700 10px/14px sans-serif;color:#fff;padding:0 3px;white-space:nowrap}
.inset{position:absolute;background:rgba(0,0,0,.55)}
.inset.notch{background:#000;border-radius:0 0 18px 18px}
.core{position:absolute;width:44px;height:44px;border-radius:22px;background:rgba(18,18,21,.6);color:#fff;font:20px/44px sans-serif;text-align:center}
.foot{position:absolute;right:6px;bottom:4px;font:600 9px/12px sans-serif;color:#fff;background:rgba(0,0,0,.55);padding:1px 6px;border-radius:6px;z-index:9999}
</style></head><body><div id="screen">
%s
%s
%s
%s
%s
</div></body></html>]],
		esc(o.title or "UI sim"),
		o.fontUrl or "fonts/Nunito-latin.woff2",
		dev.w,
		dev.h,
		bg,
		Render.body(L),
		table.concat(topbar),
		table.concat(insets),
		table.concat(overlay),
		footer
	)
end

return Render
