--!strict
local Finishes = require("../../../src/shared/Decor/Finishes")
local Ops = require("../../../src/shared/Decor/Ops")
local WallSpec = require("../../../src/shared/Decor/WallSpec")
local F = require("./Wave2Fixtures")

local cfg = F.decor.finishes
local rc = F.decor.render

local function wall(extra: any?): any
	local w = Finishes.defaultWall(cfg)
	for k, v in extra or {} do
		w[k] = v
	end
	return w
end

return function(T)
	T.describe("Decor wave-2 finishes", function()
		T.it("validateWall2 accepts every new pattern and treatment, normalises, defaults", function()
			for _, p in cfg.wall2.patterns do
				local f, why = Finishes.validateWall2(wall({ pattern = p }), cfg, F.stamps)
				assert(f, p .. ": " .. tostring(why))
			end
			local f = assert(
				Finishes.validateWall2(
					wall({ treatment = "split", paint = "#aabbcc", splitHeight = 5, accent = true }),
					cfg,
					F.stamps
				)
			)
			T.expect(f.paint).toBe("#AABBCC")
			T.expect(f.splitHeight).toBe(cfg.wall2.splitHeight[2])
			T.expect(f.secondColor).toBe(f.patternColor) -- default second colour
			T.expect(f.accent).toBe(true)
			local o =
				assert(Finishes.validateWall2(wall({ treatment = "ombre", secondColor = "#112233" }), cfg))
			T.expect(o.secondColor).toBe("#112233")
			T.expect(o.splitHeight).toBe(nil)
			local solid =
				assert(Finishes.validateWall2(wall({ treatment = "solid", secondColor = "#112233" }), cfg))
			T.expect(solid.treatment).toBe(nil)
			T.expect(solid.secondColor).toBe(nil)
		end)

		T.it("validateWall2 rejects bad input", function()
			T.expect((Finishes.validateWall2(wall({ pattern = "zebra" }), cfg))).toBe(nil)
			T.expect((Finishes.validateWall2(wall({ treatment = "glitter" }), cfg))).toBe(nil)
			T.expect((Finishes.validateWall2(wall({ paint = "red" }), cfg))).toBe(nil)
			T.expect((Finishes.validateWall2(wall({ stencil = "no_such_stamp" }), cfg, F.stamps))).toBe(nil)
			T.expect((Finishes.validateWall2(wall({ accent = "yes" }), cfg))).toBe(nil)
			T.expect((Finishes.validateWall2(wall({ patternScale = 0 / 0 }), cfg))).toBe(nil)
			T.expect((Finishes.validateWall2("x", cfg))).toBe(nil)
		end)

		T.it("stencil spacing/scale are clamped; '' clears a stencil in a patch", function()
			local f = assert(
				Finishes.validateWall2(wall({ stencil = "heart", stencilSpacing = 999 }), cfg, F.stamps)
			)
			T.expect(f.stencilSpacing).toBe(cfg.wall2.stencilSpacing[2])
			T.expect(f.stencilScale).toBe(1)
			local merged = Finishes.mergeWall(f, { stencil = "" }, cfg)
			T.expect(merged.stencil).toBe(nil)
		end)

		T.it("SetWallFinish2: patch merge, scope all, single accent wall, one undo", function()
			local room = F.room()
			local ctx = F.ctx(room)
			assert(Ops.setWallFinish2(room, { wallIndex = 1, finish = { paint = "#123456" } }, ctx))
			T.expect(room.walls[1].paint).toBe("#123456")
			T.expect(room.walls[1].pattern).toBe("plain") -- from the default
			assert(Ops.setWallFinish2(room, { wallIndex = 1, finish = { pattern = "chevron" } }, ctx))
			T.expect(room.walls[1].paint).toBe("#123456") -- kept
			local okAll, _, undoAll = Ops.setWallFinish2(
				room,
				{ wallIndex = 2, scope = "all", finish = { paint = "#FFEEDD" } },
				ctx
			)
			assert(okAll, "Finishes2:79")
			for _, w in ctx.geometry.walls do
				T.expect(room.walls[w.index].paint).toBe("#FFEEDD")
			end
			assert(undoAll, "Finishes2:83")(room)
			T.expect(room.walls[1].paint).toBe("#123456")
			T.expect(room.walls[3]).toBe(nil)
			assert(Ops.setWallFinish2(room, { wallIndex = 1, finish = { accent = true } }, ctx))
			assert(
				Ops.setWallFinish2(
					room,
					{ wallIndex = 3, finish = { accent = true, paint = "#AA0000" } },
					ctx
				)
			)
			T.expect(room.walls[1].accent).toBe(nil)
			T.expect(room.walls[3].accent).toBe(true)
			T.expect(room.walls[1].paint).toBe("#123456")
			T.expect(select(2, Ops.setWallFinish2(room, { wallIndex = 9, finish = {} }, ctx))).toBe("no_wall")
			T.expect(
				select(2, Ops.setWallFinish2(room, { wallIndex = 1, finish = { pattern = "zebra" } }, ctx))
			)
				.toBe("bad_pattern")
		end)

		T.it("SetFloorFinish2: patterns, inlay border on/off, material coercion", function()
			local room = F.room()
			local ctx = F.ctx(room)
			local ok, why, undo = Ops.setFloorFinish2(room, {
				finish = {
					pattern = "terrazzo",
					border = { enabled = true, color = "#334455", width = 99 },
				},
			}, ctx)
			assert(ok, why)
			T.expect(room.floor.pattern).toBe("terrazzo")
			T.expect(room.floor.border.width).toBe(cfg.floor2.borderWidth[2])
			T.expect(room.floor.border.inset).toBe(cfg.floor2.defaultBorder.inset)
			T.expect(room.floor.style).toBe("planks")
			assert(Ops.setFloorFinish2(room, { finish = { style = "tiles" } }, ctx))
			T.expect(room.floor.material.material).toBe("tile")
			T.expect(room.floor.border.color).toBe("#334455") -- kept by the merge
			assert(
				Ops.setFloorFinish2(
					room,
					{ finish = { border = { enabled = false }, pattern = "none" } },
					ctx
				)
			)
			T.expect(room.floor.border).toBe(nil)
			T.expect(room.floor.pattern).toBe(nil)
			T.expect(select(2, Ops.setFloorFinish2(room, { finish = { pattern = "lava" } }, ctx)))
				.toBe("bad_pattern")
			assert(undo, "Finishes2:132")
		end)

		T.it("every wall pattern stays within the instance budget on a huge wall", function()
			for _, p in WallSpec.PATTERNS do
				for _, scale in { 0.5, 1, 2 } do
					local spec = WallSpec.wall(
						wall({ pattern = p, patternScale = scale }),
						60,
						30,
						{ along = 0, bottom = 0, w = 60, h = 30 },
						rc,
						F.stamps
					)
					-- wave 4: brick_print is the real Brick material, no printed mortar
					assert(
						#spec.shapes > 0 or (p == "brick_print" and spec.material == "Brick"),
						p .. " drew nothing"
					)
					assert(#spec.shapes <= rc.wallPatternBudget, `{p} x{scale}: {#spec.shapes} shapes`)
				end
			end
		end)

		T.it("pattern shapes line up across panels and are deterministic", function()
			local f = wall({ pattern = "plaid" }) -- full-width horizontal bands
			local W, H = 20, 10
			local whole = WallSpec.wall(f, W, H, { along = 0, bottom = 0, w = W, h = H }, rc)
			local again = WallSpec.wall(f, W, H, { along = 0, bottom = 0, w = W, h = H }, rc)
			T.expect(F.equal(whole, again)).toBe(true)
			local left = WallSpec.wall(f, W, H, { along = 0, bottom = 0, w = 10, h = H }, rc)
			local right = WallSpec.wall(f, W, H, { along = 10, bottom = 0, w = 10, h = H }, rc)
			-- a row-long band appears in both halves at the same height
			local function rows(spec: any): { [string]: boolean }
				local out: { [string]: boolean } = {}
				for _, s in spec.shapes do
					if s.w >= 1 then
						out[string.format("%.4f", s.y)] = true
					end
				end
				return out
			end
			assert(next(rows(left)) ~= nil, "no full-width rows to compare")
			T.expect(F.equal(rows(left), rows(right))).toBe(true)
			assert(#left.shapes + #right.shapes >= #whole.shapes, "panels cover the wall")
		end)

		T.it("treatments: split adds an upper band, ombre a gradient matching the wall", function()
			local split = WallSpec.wall(
				assert(
					Finishes.validateWall2(
						wall({ treatment = "split", secondColor = "#000000", splitHeight = 0.5 }),
						cfg
					)
				),
				10,
				10,
				{ along = 0, bottom = 0, w = 10, h = 10 },
				rc
			)
			T.expect(#split.shapes).toBe(2) -- band + rail
			T.expect(split.shapes[1].color).toBe("#000000")
			T.expect(split.shapes[1].h).toBe(0.5)
			local f = assert(
				Finishes.validateWall2(
					wall({ treatment = "ombre", paint = "#000000", secondColor = "#FFFFFF" }),
					cfg
				)
			)
			local whole = WallSpec.wall(f, 10, 10, { along = 0, bottom = 0, w = 10, h = 10 }, rc)
			T.expect(whole.gradient.top).toBe("#FFFFFF")
			T.expect(whole.gradient.bottom).toBe("#000000")
			local lower = WallSpec.wall(f, 10, 10, { along = 0, bottom = 0, w = 10, h = 5 }, rc)
			T.expect(lower.gradient.bottom).toBe("#000000")
			T.expect(lower.gradient.top).toBe("#808080")
		end)

		T.it("stencils repeat a stamp within the stencil budget", function()
			local f =
				assert(Finishes.validateWall2(wall({ stencil = "heart", stencilSpacing = 4 }), cfg, F.stamps))
			local spec = WallSpec.wall(f, 30, 12, { along = 0, bottom = 0, w = 30, h = 12 }, rc, F.stamps)
			assert(#spec.shapes > 10, "stencil drew too little: " .. #spec.shapes)
			assert(#spec.shapes <= rc.stencilBudget, "stencil over budget")
			for _, s in spec.shapes do
				T.expect(s.color).toBe(f.patternColor)
			end
		end)

		T.it("floor patterns clip per part and the inlay border has one strip per edge", function()
			local f = {
				style = "planks",
				color = "#B98A5E",
				pattern = "checker",
				patternColor = "#222222",
				patternScale = 1,
			}
			local bbox = { x0 = 0, z0 = 0, x1 = 20, z1 = 10 }
			local spec = WallSpec.floor(f, bbox, bbox, rc)
			assert(#spec.shapes > 0 and #spec.shapes <= rc.floorPatternBudget, "floor budget")
			local half = WallSpec.floor(f, bbox, { x0 = 0, z0 = 0, x1 = 10, z1 = 10 }, rc)
			assert(#half.shapes < #spec.shapes, "clipped")
			T.expect(#WallSpec.floor({ color = "#FFFFFF" }, bbox, bbox, rc).shapes).toBe(0)
			local strips = WallSpec.border(
				{ { 0, 0 }, { 20, 0 }, { 20, 10 }, { 0, 10 } },
				{ width = 1, inset = 1 }
			)
			T.expect(#strips).toBe(4)
			for _, s in strips do
				assert(s.cx > 0 and s.cx < 20 and s.cz > 0 and s.cz < 10, "strip inside room")
			end
			T.expect(strips[1].length).toBe(18)
			T.expect(strips[1].cz).toBe(1.5)
		end)
	end)
end
