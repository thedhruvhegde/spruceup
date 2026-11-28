--!strict
local TourPath = require("../../../src/shared/UI/TourPath")
local TourClock = require("../../../src/shared/UI/TourClock")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ui = serde.decode("json", fs.readFile("data/ui.json"))
local bounds = { min = { 0, 0, 0 }, max = { 20, 10, 16 } }

local function inside(p: { number }): boolean
	for i = 1, 3 do
		if p[i] < bounds.min[i] or p[i] > bounds.max[i] then
			return false
		end
	end
	return true
end

return function(T)
	T.describe("UI.TourPath", function()
		local shots = TourPath.build(bounds, { 15, 1, 12 }, 12, ui.tour)
		T.it("builds wide, pan, close covering the slot", function()
			T.expect(#shots).toBe(3)
			T.expect(shots[1].kind).toBe("wide")
			T.expect(shots[2].kind).toBe("pan")
			T.expect(shots[3].kind).toBe("close")
			T.expect(shots[1].t0).toBe(0)
			T.expect(shots[3].t1).toBe(12)
			T.expect(math.abs(shots[1].t1 - 12 * 0.35) < 1e-9).toBe(true)
		end)
		T.it("keeps every sampled camera position inside the room", function()
			for t = 0, 12, 0.25 do
				local p, _, _ = TourPath.sample(shots, t, false, bounds)
				T.expect(inside(p)).toBe(true)
			end
		end)
		T.it("looks at the focus during pan and close", function()
			local _, look, kind = TourPath.sample(shots, 6, false, bounds)
			T.expect(kind).toBe("pan")
			T.expect(look[1]).toBe(15)
			local _, look2, kind2 = TourPath.sample(shots, 11.5, false, bounds)
			T.expect(kind2).toBe("close")
			T.expect(look2[3]).toBe(12)
		end)
		T.it("reduced motion holds one framing per shot (static cuts)", function()
			local a = TourPath.sample(shots, 0.1, true)
			local b = TourPath.sample(shots, 4.0, true)
			for i = 1, 3 do
				T.expect(a[i]).toBe(b[i])
			end
			local c = TourPath.sample(shots, 5.0, true)
			T.expect(c[1] ~= a[1] or c[3] ~= a[3]).toBe(true)
		end)
		T.it("works without a focus and with a tiny room", function()
			local s = TourPath.build({ min = { 0, 0, 0 }, max = { 0.5, 0.5, 0.5 } }, nil, 12, ui.tour)
			local p = TourPath.sample(s, 3, false)
			T.expect(p[1] == p[1]).toBe(true) -- not NaN
		end)
		T.it("shotAt clamps past the end", function()
			local s, u = TourPath.shotAt(shots, 99)
			T.expect(s.kind).toBe("close")
			T.expect(u).toBe(1)
		end)
	end)
	T.describe("UI.TourClock", function()
		local slots = TourClock.sorted({
			{ token = "b", startsAt = 112, endsAt = 124, isOwn = false },
			{ token = "a", startsAt = 100, endsAt = 112, isOwn = true },
			{ token = "c", startsAt = 124, endsAt = 136, isOwn = false },
		})
		T.it("sorts by start", function()
			T.expect(slots[1].token).toBe("a")
		end)
		T.it("tracks the current slot and prefetch", function()
			local w = TourClock.at(slots, 98, 2)
			T.expect(w.status).toBe("waiting")
			T.expect(w.prefetch).toBe(1)
			local r = TourClock.at(slots, 106, 2)
			T.expect(r.status).toBe("room")
			T.expect(r.index).toBe(1)
			T.expect(r.elapsed).toBe(6)
			T.expect(r.progress).toBe(0.5)
			T.expect(r.prefetch).toBe(nil)
			T.expect(TourClock.at(slots, 111, 2).prefetch).toBe(2)
			T.expect(TourClock.at(slots, 140, 2).status).toBe("final")
			T.expect(TourClock.at({}, 0, 2).status).toBe("empty")
		end)
		T.it("handles gaps between slots", function()
			local gappy = { { startsAt = 0, endsAt = 10 }, { startsAt = 12, endsAt = 20 } }
			local s = TourClock.at(gappy, 11, 2)
			T.expect(s.status).toBe("room")
			T.expect(s.index).toBe(1)
			T.expect(s.prefetch).toBe(2)
		end)
		T.it("lists unrated votable rooms", function()
			local u = TourClock.unrated(slots, { b = 4 })
			T.expect(#u).toBe(1)
			T.expect(u[1]).toBe(3)
		end)
	end)
end
