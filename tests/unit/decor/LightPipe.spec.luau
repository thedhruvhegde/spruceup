--!strict
local LightFx = require("../../../src/shared/Decor/LightFx")
local Ops = require("../../../src/shared/Decor/Ops")
local PipeTool = require("../../../src/shared/Decor/PipeTool")
local Pipes = require("../../../src/shared/Decor/Pipes")
local F = require("./Wave2Fixtures")

local fx = F.decor.lighting.fx

return function(T)
	T.describe("Decor.LightFx", function()
		T.it("factor is 1 for none and stays in [minFactor, 1] for every anim", function()
			T.expect(LightFx.factor(nil, 1, 3.3, 1, 0)).toBe(1)
			T.expect(LightFx.factor("none", 1, 3.3, 1, 0)).toBe(1)
			for _, anim in { "flicker", "pulse", "chase", "twinkle" } do
				local lo, hi = 1, 0
				for i = 0, 2000 do
					local f = LightFx.factor(anim, 1 + (i % 4), i * 0.017, i % 7, i % 5, fx.minFactor)
					assert(f >= fx.minFactor and f <= 1, anim .. " out of range")
					lo, hi = math.min(lo, f), math.max(hi, f)
				end
				assert(hi - lo > 0.2, anim .. " barely animates")
			end
		end)

		T.it("is deterministic, speed scales time, and chase phases by index", function()
			T.expect(LightFx.factor("pulse", 2, 1.5, 9, 0)).toBe(LightFx.factor("pulse", 1, 3, 9, 0))
			T.expect(LightFx.factor("flicker", 1, 12.34, 5, 0))
				.toBe(LightFx.factor("flicker", 1, 12.34, 5, 0))
			local differ = false
			for i = 0, 50 do
				if
					LightFx.factor("chase", 1, i * 0.05, 1, 0) ~= LightFx.factor("chase", 1, i * 0.05, 1, 2)
				then
					differ = true
				end
			end
			assert(differ, "chase lights are in lockstep")
		end)

		T.it("validate clamps speed and rejects bad anims; step rate drops on low quality", function()
			local a, s = LightFx.validate({ anim = "pulse", animSpeed = 99 }, fx)
			T.expect(a).toBe("pulse")
			T.expect(s).toBe(fx.speed[2])
			T.expect(select(2, LightFx.validate({ anim = "pulse" }, fx))).toBe(fx.defaultSpeed)
			T.expect((LightFx.validate({ anim = "strobe" }, fx))).toBe(nil)
			T.expect((LightFx.validate({ anim = "pulse", animSpeed = 0 / 0 }, fx))).toBe(nil)
			assert(LightFx.stepSeconds(1, fx) > LightFx.stepSeconds(5, fx), "low > medium")
			assert(LightFx.stepSeconds(5, fx) > LightFx.stepSeconds(10, fx), "medium > high")
		end)

		T.it("SetLightFx needs light_anim, keeps colour, undoes; SetLight keeps the anim", function()
			local room = F.room()
			room.items[1].light = { color = "#112233", brightness = 2, range = 8 }
			local p = { uid = 1, anim = "twinkle", animSpeed = 2 }
			T.expect(select(2, Ops.setLightFx(room, p, F.ctx(room)))).toBe("perk_required")
			local ok, why, undo = Ops.setLightFx(room, p, F.ctx(room, { light_anim = true }))
			assert(ok, why)
			T.expect(room.items[1].light.anim).toBe("twinkle")
			T.expect(room.items[1].light.animSpeed).toBe(2)
			T.expect(room.items[1].light.color).toBe("#112233")
			-- re-tint keeps the animation
			assert(Ops.setLight(room, { uid = 1, color = "#FFFFFF", brightness = 1, range = 5 }, F.ctx(room)))
			T.expect(room.items[1].light.anim).toBe("twinkle")
			T.expect(room.items[1].light.color).toBe("#FFFFFF")
			-- turning it off needs no perk
			assert(Ops.setLightFx(room, { uid = 1, anim = "none" }, F.ctx(room)))
			T.expect(room.items[1].light.anim).toBe(nil)
			T.expect(
				select(
					2,
					Ops.setLightFx(room, { uid = 2, anim = "pulse" }, F.ctx(room, { light_anim = true }))
				)
			)
				.toBe("not_a_light")
			T.expect(select(2, Ops.setLightFx(room, { uid = 77, anim = "pulse" }, F.ctx(room))))
				.toBe("no_item")
			assert(undo, "LightPipe:78")
		end)
	end)

	T.describe("Decor.PipeTool", function()
		local bounds = { polygon = { { 0, 0 }, { 40, 0 }, { 40, 40 }, { 0, 40 } }, ceilingY = 30 }
		local cfg = F.decor.pipes
		local function alloc(): () -> number
			local n = 100
			return function(): number
				n += 1
				return n
			end
		end
		local function base(): { any }
			local ok, why, out = Pipes.add({}, {
				segment = {
					kind = "straight",
					cell = { x = 5, y = 0, z = 5 },
					rotation = { 0, 0, 0 },
					length = 3,
				},
			}, bounds, cfg, alloc())
			assert(ok, why)
			return out :: { any }
		end

		T.it("enumerates exactly 24 orientations and rotate cycles back after 4 turns", function()
			T.expect(#PipeTool.ROTATIONS).toBe(24)
			for _, axis in { "x", "y", "z" } do
				local r = { 0, 0, 0 }
				for _ = 1, 4 do
					r = PipeTool.rotate(r, axis)
				end
				T.expect(F.equal(PipeTool.canonical(r), PipeTool.canonical({ 0, 0, 0 }))).toBe(true)
				T.expect(F.equal(PipeTool.canonical(PipeTool.rotate({ 0, 0, 0 }, axis)), { 0, 0, 0 }))
					.toBe(false)
			end
		end)

		T.it("lists open ports and snaps a ghost to the nearest one", function()
			local pipes = base()
			local ports = PipeTool.openPorts(pipes, bounds)
			T.expect(#ports).toBe(2)
			local ghost = PipeTool.ghost("elbow")
			local place = PipeTool.place(pipes, ghost, { x = 9, y = 0, z = 5 }, bounds, cfg, 3)
			assert(place.valid and place.snapped, tostring(place.reason))
			T.expect(place.structureId).toBe(pipes[1].id)
			-- the server accepts the request as-is and joins the structure
			local ok, why, out = Pipes.add(pipes, PipeTool.addRequest(place), bounds, cfg, alloc())
			assert(ok, why)
			T.expect(#(out :: any)).toBe(1)
			T.expect(#(out :: any)[1].segments).toBe(2)
		end)

		T.it("far from any port the ghost stays at the cursor; overlaps are invalid", function()
			local pipes = base()
			local free =
				PipeTool.place(pipes, PipeTool.ghost("valve"), { x = 30, y = 0, z = 30 }, bounds, cfg, 3)
			T.expect(free.snapped).toBe(false)
			T.expect(free.valid).toBe(true)
			T.expect(free.segment.cell.x).toBe(30)
			local clash =
				PipeTool.place(pipes, PipeTool.ghost("valve"), { x = 6, y = 0, z = 5 }, bounds, cfg, 0)
			T.expect(clash.valid).toBe(false)
			T.expect(clash.reason).toBe("overlap")
		end)

		T.it("length is clamped; segmentAt finds segments; request builders match PipeOp", function()
			local g = PipeTool.setLength(PipeTool.ghost("straight"), 999, cfg)
			T.expect(g.length).toBe(cfg.maxLength)
			T.expect(PipeTool.setLength(PipeTool.ghost("elbow"), 5, cfg).length).toBe(nil)
			local pipes = base()
			local uid, sid = PipeTool.segmentAt(pipes, { x = 7, y = 0, z = 5 })
			T.expect(uid).toBe(pipes[1].segments[1].uid)
			T.expect(sid).toBe(pipes[1].id)
			T.expect((PipeTool.segmentAt(pipes, { x = 8, y = 0, z = 5 }))).toBe(nil)
			T.expect(PipeTool.removeRequest(5).op).toBe("remove")
			T.expect(PipeTool.finishRequest(5, nil, "#FFFFFF").op).toBe("set_finish")
		end)
	end)
end
