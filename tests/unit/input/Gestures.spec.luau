--!strict
local Gestures = require("../../../src/shared/Input/Gestures")
local Config = require("../../../src/shared/Config")

type G = Gestures.Gesture

return function(T)
	local function new(): any
		return Gestures.new(Config.get("input").gestures)
	end

	-- tiny driver: g, collected gestures
	local function driver()
		local g = new()
		local out: { G } = {}
		local d = {}
		function d.ev(id: any, phase: string, x: number, y: number, t: number, radius: number?)
			for _, x2 in g:feed({ id = id, phase = phase, pos = { x = x, y = y }, t = t, radius = radius }) do
				table.insert(out, x2)
			end
		end
		function d.tick(t: number)
			for _, x2 in g:update(t) do
				table.insert(out, x2)
			end
		end
		function d.types(): string
			local s = {}
			for _, x2 in out do
				table.insert(s, x2.type .. (if x2.phase then ":" .. x2.phase else ""))
			end
			return table.concat(s, ",")
		end
		function d.find(kind: string, phase: string?): G?
			for _, x2 in out do
				if x2.type == kind and (phase == nil or x2.phase == phase) then
					return x2
				end
			end
			return nil
		end
		function d.count(kind: string): number
			local n = 0
			for _, x2 in out do
				if x2.type == kind then
					n += 1
				end
			end
			return n
		end
		d.g = g
		d.out = out
		return d
	end

	-- moves two fingers in n steps from (a0, b0) to (a1, b1)
	local function twoFinger(
		d: any,
		a0: { number },
		b0: { number },
		a1: { number },
		b1: { number },
		t0: number,
		n: number
	)
		d.ev(1, "began", a0[1], a0[2], t0)
		d.ev(2, "began", b0[1], b0[2], t0 + 0.01)
		for i = 1, n do
			local f = i / n
			local t = t0 + 0.02 + i * 0.016
			d.ev(1, "moved", a0[1] + (a1[1] - a0[1]) * f, a0[2] + (a1[2] - a0[2]) * f, t)
			d.ev(2, "moved", b0[1] + (b1[1] - b0[1]) * f, b0[2] + (b1[2] - b0[2]) * f, t)
		end
	end

	T.describe("Input.Gestures", function()
		T.describe("single finger", function()
			T.it("a quick press is a tap", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(1, "ended", 102, 101, 0.1)
				T.expect(d.types()).toBe("tap")
				T.expect(d.g:state()).toBe("idle")
			end)
			T.it("a slow press (over tapMaxTime, under long-press) is not a tap", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.tick(0.35)
				d.ev(1, "ended", 100, 100, 0.4)
				T.expect(d.types()).toBe("")
			end)
			T.it("two quick taps close together are tap then doubletap", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(1, "ended", 100, 100, 0.08)
				d.ev(2, "began", 105, 103, 0.2)
				d.ev(2, "ended", 105, 103, 0.27)
				T.expect(d.types()).toBe("tap,doubletap")
			end)
			T.it("two taps far apart are two taps", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(1, "ended", 100, 100, 0.08)
				d.ev(2, "began", 300, 100, 0.2)
				d.ev(2, "ended", 300, 100, 0.27)
				T.expect(d.types()).toBe("tap,tap")
			end)
			T.it("two taps too slow are two taps", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(1, "ended", 100, 100, 0.08)
				d.ev(2, "began", 100, 100, 0.6)
				d.ev(2, "ended", 100, 100, 0.65)
				T.expect(d.types()).toBe("tap,tap")
			end)
			T.it("a triple tap is tap, doubletap, tap", function()
				local d = driver()
				for i = 0, 2 do
					d.ev(i, "began", 100, 100, i * 0.15)
					d.ev(i, "ended", 100, 100, i * 0.15 + 0.05)
				end
				T.expect(d.types()).toBe("tap,doubletap,tap")
			end)
			T.it("holding still fires long-press once and no tap on release", function()
				local d = driver()
				d.ev(1, "began", 50, 50, 0)
				d.tick(0.3)
				d.tick(0.55)
				d.tick(0.9)
				d.ev(1, "ended", 51, 50, 1.0)
				T.expect(d.types()).toBe("longpress")
			end)
			T.it("small jitter inside the slop does not prevent a long-press", function()
				local d = driver()
				d.ev(1, "began", 50, 50, 0)
				d.ev(1, "moved", 56, 54, 0.2)
				d.tick(0.6)
				T.expect(d.count("longpress")).toBe(1)
			end)
			T.it("moving past the slop is a drag with begin/change/end", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 20, 0, 0.15)
				d.ev(1, "moved", 40, 0, 0.2)
				d.ev(1, "ended", 40, 0, 0.25)
				T.expect(d.types()).toBe("drag:begin,drag:change,drag:end")
				local b = d.find("drag", "begin") :: G
				T.expect((b.start :: any).x).toBe(0)
				T.expect((b.translation :: any).x).toBe(20)
				local c = d.find("drag", "change") :: G
				T.expect((c.delta :: any).x).toBe(20)
				T.expect((c.translation :: any).x).toBe(40)
				T.expect(b.fromLongPress).toBe(false)
			end)
			T.it("a drag never also fires long-press", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 30, 0, 0.2)
				d.tick(0.8)
				T.expect(d.count("longpress")).toBe(0)
				T.expect(d.g:state()).toBe("drag")
			end)
			T.it("a drag that starts as a long-press is flagged fromLongPress", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.tick(0.6)
				d.ev(1, "moved", 30, 0, 0.8)
				d.ev(1, "ended", 30, 0, 0.9)
				T.expect(d.types()).toBe("longpress,drag:begin,drag:end")
				T.expect((d.find("drag", "begin") :: G).fromLongPress).toBe(true)
				T.expect((d.find("drag", "end") :: G).fromLongPress).toBe(true)
			end)
			T.it("drag start is deferred inside the two-finger window", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 30, 0, 0.05)
				T.expect(d.types()).toBe("")
				d.tick(0.13)
				T.expect(d.types()).toBe("drag:begin")
			end)
			T.it("a fast flick released inside the window is still a drag", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 60, 0, 0.04)
				d.ev(1, "ended", 80, 0, 0.06)
				T.expect(d.types()).toBe("drag:begin,drag:end")
			end)
			T.it("a cancelled touch ends a drag with cancel", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 30, 0, 0.2)
				d.ev(1, "cancelled", 30, 0, 0.3)
				T.expect(d.types()).toBe("drag:begin,drag:cancel")
			end)
		end)

		T.describe("lasso", function()
			T.it("in lasso mode a one-finger drag reports the path", function()
				local d = driver()
				d.g:setOneFingerKind("lasso")
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 100, 0, 0.2)
				d.ev(1, "moved", 100, 100, 0.3)
				d.ev(1, "moved", 0, 100, 0.4)
				d.ev(1, "ended", 0, 100, 0.5)
				local e = d.find("lasso", "end") :: G
				T.expect(e ~= nil).toBe(true)
				local pts = e.points :: { any }
				T.expect(#pts >= 4).toBe(true)
				T.expect(Gestures.pointInLasso(pts, { x = 50, y = 50 })).toBe(true)
				T.expect(Gestures.pointInLasso(pts, { x = 150, y = 50 })).toBe(false)
				T.expect(Gestures.lassoArea(pts) > 9000).toBe(true)
			end)
			T.it("the kind resolver overrides lasso when the finger starts on the selection", function()
				local d = driver()
				d.g:setOneFingerKind("lasso")
				d.g:setKindResolver(function(p: any): string?
					return if p.x < 10 then "drag" else nil
				end)
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 50, 0, 0.2)
				d.ev(1, "ended", 50, 0, 0.3)
				T.expect(d.types()).toBe("drag:begin,drag:end")
			end)
			T.it("lasso points are decimated and capped", function()
				local d = driver()
				d.g:setOneFingerKind("lasso")
				d.ev(1, "began", 0, 0, 0)
				for i = 1, 2000 do
					d.ev(1, "moved", 20 + i, (i % 2) * 1, 0.2 + i * 0.001)
				end
				d.ev(1, "ended", 2020, 0, 3)
				local pts = (d.find("lasso", "end") :: G).points :: { any }
				T.expect(#pts <= 256).toBe(true)
				T.expect(#pts > 100).toBe(true)
			end)
		end)

		T.describe("two fingers", function()
			T.it("spreading apart is a pinch with scale > 1", function()
				local d = driver()
				twoFinger(d, { 100, 200 }, { 200, 200 }, { 50, 200 }, { 250, 200 }, 0, 8)
				local b = d.find("pinch", "begin") :: G
				T.expect(b ~= nil).toBe(true)
				T.expect(d.count("twist")).toBe(0)
				T.expect(d.count("pan")).toBe(0)
				T.expect(d.count("drag")).toBe(0)
				local last = d.out[#d.out]
				T.expect(math.abs((last.scale :: number) - 2) < 1e-6).toBe(true)
			end)
			T.it("pinching in gives scale < 1 and step deltas multiply to the total", function()
				local d = driver()
				twoFinger(d, { 0, 0 }, { 200, 0 }, { 50, 0 }, { 150, 0 }, 0, 10)
				local prod = 1
				for _, x in d.out do
					if x.type == "pinch" then
						prod *= x.scaleDelta :: number
					end
				end
				T.expect(math.abs(prod - 0.5) < 1e-6).toBe(true)
			end)
			T.it("rotating about the centre is a twist (clockwise = positive)", function()
				local d = driver()
				-- radius 80 around (200,200), rotate 30 degrees clockwise on screen (y down)
				local function at(deg: number): ({ number }, { number })
					local r = math.rad(deg)
					return { 200 - 80 * math.cos(r), 200 - 80 * math.sin(r) }, {
						200 + 80 * math.cos(r),
						200 + 80 * math.sin(r),
					}
				end
				d.ev(1, "began", 120, 200, 0)
				d.ev(2, "began", 280, 200, 0.01)
				for i = 1, 10 do
					local a, b = at(3 * i)
					d.ev(1, "moved", a[1], a[2], 0.02 + i * 0.016)
					d.ev(2, "moved", b[1], b[2], 0.02 + i * 0.016)
				end
				T.expect(d.count("pinch")).toBe(0)
				T.expect(d.count("pan")).toBe(0)
				local last = d.out[#d.out]
				T.expect(last.type).toBe("twist")
				T.expect(math.abs(math.deg(last.angle :: number) - 30) < 0.01).toBe(true)
			end)
			T.it("moving both fingers the same way is a pan", function()
				local d = driver()
				twoFinger(d, { 100, 100 }, { 200, 100 }, { 100, 160 }, { 200, 160 }, 0, 6)
				T.expect(d.find("pan", "begin") ~= nil).toBe(true)
				T.expect(d.count("pinch")).toBe(0)
				T.expect(d.count("twist")).toBe(0)
				local last = d.out[#d.out]
				T.expect(math.abs((last.translation :: any).y - 60) < 1e-6).toBe(true)
			end)
			T.it("ambiguous: a pinch with a little rotation stays a pinch", function()
				local d = driver()
				-- spread by 60px while rotating 5 degrees
				local r = math.rad(5)
				twoFinger(
					d,
					{ 100, 200 },
					{ 200, 200 },
					{ 150 - 80 * math.cos(r), 200 - 80 * math.sin(r) },
					{ 150 + 80 * math.cos(r), 200 + 80 * math.sin(r) },
					0,
					8
				)
				T.expect(d.find("pinch", "begin") ~= nil).toBe(true)
				T.expect(d.count("twist")).toBe(0)
			end)
			T.it("ambiguous: a twist with slight spreading stays a twist", function()
				local d = driver()
				local r = math.rad(40)
				-- radius 100 -> 106 while turning 40 degrees
				twoFinger(
					d,
					{ 100, 200 },
					{ 300, 200 },
					{ 200 - 106 * math.cos(r), 200 - 106 * math.sin(r) },
					{ 200 + 106 * math.cos(r), 200 + 106 * math.sin(r) },
					0,
					12
				)
				T.expect(d.find("twist", "begin") ~= nil).toBe(true)
				T.expect(d.count("pinch")).toBe(0)
			end)
			T.it("ambiguous: a pan with a slight spread stays a pan", function()
				local d = driver()
				twoFinger(d, { 100, 100 }, { 200, 100 }, { 95, 180 }, { 205, 180 }, 0, 8)
				T.expect(d.find("pan", "begin") ~= nil).toBe(true)
				T.expect(d.count("pinch")).toBe(0)
			end)
			T.it("fingers too close together cannot twist", function()
				local d = driver()
				-- radius 15 (< twistMinRadiusPx) rotating 90 degrees: arcs are tiny, nothing locks
				d.ev(1, "began", 185, 200, 0)
				d.ev(2, "began", 215, 200, 0.01)
				d.ev(1, "moved", 200, 185, 0.1)
				d.ev(2, "moved", 200, 215, 0.1)
				T.expect(d.count("twist")).toBe(0)
			end)
			T.it("once locked, the gesture does not switch", function()
				local d = driver()
				twoFinger(d, { 100, 200 }, { 200, 200 }, { 50, 200 }, { 250, 200 }, 0, 4) -- pinch locks
				-- now pan both fingers a lot: still reported as pinch changes
				for i = 1, 5 do
					d.ev(1, "moved", 50, 200 + i * 20, 1 + i * 0.016)
					d.ev(2, "moved", 250, 200 + i * 20, 1 + i * 0.016)
				end
				T.expect(d.count("pan")).toBe(0)
				T.expect(d.out[#d.out].type).toBe("pinch")
			end)
			T.it("a second finger cancels a running drag and starts the two-finger stage", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 40, 0, 0.2)
				d.ev(2, "began", 200, 0, 0.3)
				T.expect(d.types()).toBe("drag:begin,drag:cancel")
				T.expect(d.g:state()).toBe("two")
				d.ev(2, "moved", 260, 0, 0.35)
				T.expect(d.find("pinch", "begin") ~= nil).toBe(true)
			end)
			T.it("two fingers landing together never produce a drag or tap", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(1, "moved", 120, 100, 0.03)
				d.ev(2, "began", 220, 100, 0.05)
				d.ev(1, "ended", 120, 100, 0.1)
				d.ev(2, "ended", 220, 100, 0.1)
				T.expect(d.count("drag")).toBe(0)
				T.expect(d.count("tap")).toBe(0)
			end)
			T.it("lifting one finger ends the gesture and the leftover finger does nothing", function()
				local d = driver()
				twoFinger(d, { 100, 100 }, { 200, 100 }, { 50, 100 }, { 250, 100 }, 0, 4)
				d.ev(2, "ended", 250, 100, 1)
				T.expect(d.find("pinch", "end") ~= nil).toBe(true)
				T.expect(d.g:state()).toBe("wait")
				d.ev(1, "moved", 0, 300, 1.2)
				d.tick(2)
				d.ev(1, "ended", 0, 300, 2.1)
				T.expect(d.count("drag")).toBe(0)
				T.expect(d.count("longpress")).toBe(0)
				T.expect(d.g:state()).toBe("idle")
			end)
			T.it("a third finger is ignored by a running pinch", function()
				local d = driver()
				twoFinger(d, { 100, 100 }, { 200, 100 }, { 60, 100 }, { 240, 100 }, 0, 4)
				local before = d.out[#d.out].scale :: number
				d.ev(3, "began", 400, 400, 1)
				d.ev(3, "moved", 600, 600, 1.1)
				d.ev(3, "ended", 600, 600, 1.2)
				T.expect(d.out[#d.out].scale).toBe(before)
				d.ev(1, "moved", 20, 100, 1.3)
				T.expect((d.out[#d.out].scale :: number) > before).toBe(true)
				T.expect(d.g:activeCount()).toBe(2)
			end)
			T.it("a third finger during the undecided stage does not hijack it", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(2, "began", 200, 100, 0.01)
				d.ev(3, "began", 300, 300, 0.2)
				d.ev(3, "moved", 400, 300, 0.25)
				T.expect(#d.out).toBe(0)
				d.ev(1, "moved", 60, 100, 0.3)
				d.ev(2, "moved", 240, 100, 0.3)
				T.expect(d.find("pinch", "begin") ~= nil).toBe(true)
			end)
		end)

		T.describe("palm rejection", function()
			T.it("a large contact is ignored entirely", function()
				local d = driver()
				d.ev(9, "began", 10, 500, 0, 80)
				d.ev(9, "moved", 200, 500, 0.2, 80)
				d.ev(9, "ended", 200, 500, 0.3, 80)
				T.expect(#d.out).toBe(0)
				T.expect(d.g:activeCount()).toBe(0)
			end)
			T.it("a resting palm does not turn a finger drag into a two-finger gesture", function()
				local d = driver()
				d.ev(9, "began", 10, 500, 0, 90)
				d.ev(1, "began", 100, 100, 0.1)
				d.ev(1, "moved", 140, 100, 0.3)
				d.ev(9, "moved", 30, 520, 0.35, 90)
				d.ev(1, "ended", 140, 100, 0.4)
				T.expect(d.types()).toBe("drag:begin,drag:end")
			end)
			T.it("a burst of contacts cancels the gesture and waits for all-up", function()
				local d = driver()
				d.ev(1, "began", 100, 100, 0)
				d.ev(1, "moved", 140, 100, 0.2)
				d.ev(2, "began", 300, 300, 1.0)
				d.ev(3, "began", 310, 300, 1.02)
				d.ev(4, "began", 320, 300, 1.04)
				d.ev(5, "began", 330, 300, 1.05)
				T.expect(d.g:state()).toBe("wait")
				for id = 1, 5 do
					d.ev(id, "ended", 0, 0, 1.2)
				end
				T.expect(d.g:state()).toBe("idle")
				T.expect(d.count("tap")).toBe(0)
			end)
		end)

		T.describe("misc", function()
			T.it("cancel() aborts a running drag", function()
				local d = driver()
				d.ev(1, "began", 0, 0, 0)
				d.ev(1, "moved", 50, 0, 0.2)
				local out = d.g:cancel(0.3)
				T.expect(#out).toBe(1)
				T.expect(out[1].phase).toBe("cancel")
				d.ev(1, "ended", 50, 0, 0.4)
				T.expect(d.g:state()).toBe("idle")
			end)
			T.it("events for unknown ids are ignored", function()
				local d = driver()
				d.ev(42, "moved", 1, 1, 0)
				d.ev(42, "ended", 1, 1, 0.1)
				T.expect(#d.out).toBe(0)
			end)
			T.it("config merge keeps defaults for missing and mistyped keys", function()
				local c = Gestures.mergeConfig({ tapMaxTime = 0.5, dragSlopPx = "big" } :: any)
				T.expect(c.tapMaxTime).toBe(0.5)
				T.expect(c.dragSlopPx).toBe(Gestures.DEFAULTS.dragSlopPx)
			end)
			T.it("data/input.json provides every gesture tunable", function()
				local cfg = Config.get("input").gestures
				for k in Gestures.DEFAULTS :: any do
					T.expect(type(cfg[k])).toBe("number")
				end
			end)
		end)
	end)
end
