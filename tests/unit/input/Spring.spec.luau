--!strict
local Spring = require("../../../src/shared/Input/Spring")

return function(T)
	local function near(a: number, b: number, eps: number?): boolean
		return math.abs(a - b) <= (eps or 1e-6)
	end

	T.describe("Input.Spring", function()
		T.it("converges to the target", function()
			local x, v = 0, 0
			for _ = 1, 120 do
				x, v = Spring.step(x, v, 10, 12, 1 / 60)
			end
			T.expect(near(x, 10, 1e-3)).toBe(true)
			T.expect(near(v, 0, 1e-2)).toBe(true)
		end)
		T.it("never overshoots from rest (critically damped)", function()
			local x, v = 0, 0
			for _ = 1, 600 do
				x, v = Spring.step(x, v, 1, 20, 1 / 240)
				T.expect(x <= 1 + 1e-9).toBe(true)
			end
		end)
		T.it("is frame-rate independent", function()
			local a, av = 0, 0
			a, av = Spring.step(a, av, 5, 8, 0.5)
			local b, bv = 0, 0
			for _ = 1, 500 do
				b, bv = Spring.step(b, bv, 5, 8, 0.001)
			end
			T.expect(near(a, b, 1e-6)).toBe(true)
			T.expect(near(av, bv, 1e-6)).toBe(true)
		end)
		T.it("dt <= 0 is a no-op and omega 0 coasts", function()
			local x, v = Spring.step(3, 2, 10, 5, 0)
			T.expect(x).toBe(3)
			T.expect(v).toBe(2)
			x, v = Spring.step(3, 2, 10, 0, 1)
			T.expect(x).toBe(5)
		end)
		T.it("halfLifeToOmega halves the gap after one half-life", function()
			local w = Spring.halfLifeToOmega(0.2)
			local x = Spring.step(0, 0, 1, w, 0.2)
			T.expect(near(x, 0.5, 1e-4)).toBe(true)
		end)
		T.it("angles take the short way round", function()
			local x, v = math.rad(350), 0
			for _ = 1, 200 do
				x, v = Spring.stepAngle(x, v, math.rad(10), 15, 1 / 60)
			end
			T.expect(near(Spring.wrapAngle(x - math.rad(10)), 0, 1e-3)).toBe(true)
			-- moved up through 360, not down through 180
			T.expect(x > math.rad(350)).toBe(true)
		end)
		T.it("scalar objects snap and report settled", function()
			local s = Spring.new(0, 10)
			s.target = 4
			s:update(0.05)
			T.expect(s:settled()).toBe(false)
			s:snap()
			T.expect(s.value).toBe(4)
			T.expect(s:settled()).toBe(true)
			s:snap(7)
			T.expect(s.value).toBe(7)
		end)
		T.it("vector springs move every component", function()
			local vs = Spring.vector({ 0, 0, 0 }, 10)
			vs.target = { 1, -2, 3 }
			for _ = 1, 200 do
				vs:update(1 / 60)
			end
			T.expect(near(vs.value[1], 1, 1e-3)).toBe(true)
			T.expect(near(vs.value[2], -2, 1e-3)).toBe(true)
			T.expect(near(vs.value[3], 3, 1e-3)).toBe(true)
			T.expect(vs:settled(1e-2)).toBe(true)
			vs:snap({ 9, 9, 9 })
			T.expect(vs.value[2]).toBe(9)
			T.expect(vs.velocity[2]).toBe(0)
		end)
	end)
end
