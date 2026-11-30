--!strict
local Ops = require("../../../src/shared/Decor/Ops")
local Canvas = require("../../../src/shared/Decor/Canvas")
local Strokes = require("../../../src/shared/Decor/Strokes")
local Tools = require("../../../src/shared/Decor/Tools")
local Codec = require("../../../src/shared/Room/Codec")
local State = require("../../../src/shared/Room/State")
local F = require("./Wave2Fixtures")

local MURAL = { mural_canvas = true, light_anim = true }

local function batch(
	room: any,
	wallIndex: number,
	ops: { any },
	extra: any?,
	perks: any?
): (boolean, string?, any)
	local p: any = { wallIndex = wallIndex, ops = ops }
	for k, v in extra or {} do
		p[k] = v
	end
	return Ops.canvasBatch(room, p, F.ctx(room, perks))
end

local function paintOp(pixels: { { number } }): any
	return { op = "paint", pixels = pixels }
end

-- random op (paint / runs / fill / stamp / clear) for canvas size n
local function randomOp(rand: (number) -> number, n: number): any
	local k = rand(10)
	if k < 4 then
		local px = {}
		for _ = 1, 1 + rand(40) do
			table.insert(px, { rand(n), rand(n), rand(17) })
		end
		return paintOp(px)
	elseif k < 6 then
		local runs = {}
		for _ = 1, 1 + rand(10) do
			local x = rand(n)
			table.insert(runs, { x, rand(n), 1 + rand(n - x), rand(17) })
		end
		return { op = "runs", runs = runs }
	elseif k < 8 then
		return { op = "fill", at = { rand(n), rand(n) }, paletteIndex = rand(17) }
	elseif k < 9 then
		return { op = "stamp", at = { rand(n), rand(n) }, stampId = "heart" }
	end
	return { op = "clear" }
end

return function(T)
	T.describe("Decor.Ops CanvasBatch (wave 2)", function()
		T.it("applies several ops as one atomic step with one undo", function()
			local room = F.room()
			local ok, reason, undo = batch(room, 1, {
				paintOp({ { 0, 0, 3 }, { 1, 0, 3 } }),
				{ op = "runs", runs = { { 0, 5, 10, 4 } } },
				{ op = "stamp", at = { 16, 16 }, stampId = "star" },
			})
			assert(ok, reason)
			local g = assert(F.gridOf(room, 1))
			T.expect(Canvas.get(g, 1, 0)).toBe(3)
			T.expect(Canvas.get(g, 9, 5)).toBe(4)
			T.expect(Canvas.get(g, 10, 5)).toBe(0)
			undo(room)
			T.expect(#room.canvases).toBe(0)
		end)

		T.it("rejects the whole batch when any op fails (no partial writes)", function()
			local room = F.room()
			assert(batch(room, 1, { paintOp({ { 3, 3, 2 } }) }))
			local before = F.deepCopy(room.canvases)
			local ok, reason = batch(room, 1, {
				paintOp({ { 0, 0, 5 } }),
				paintOp({ { 99, 0, 5 } }),
			})
			T.expect(ok).toBe(false)
			T.expect(reason).toBe("out_of_bounds")
			T.expect(F.equal(room.canvases, before)).toBe(true)
			T.expect((batch(room, 1, { { op = "stamp", at = { 1, 1 }, stampId = "nope" } }))).toBe(false)
			T.expect((batch(room, 1, { { op = "explode" } }))).toBe(false)
			T.expect(F.equal(room.canvases, before)).toBe(true)
		end)

		T.it("enforces op count, per-op caps and the batch pixel budget", function()
			local room = F.room()
			local b = F.decor.canvas.batch
			local many = {}
			for i = 1, b.maxOps + 1 do
				table.insert(many, paintOp({ { i % 32, 0, 1 } }))
			end
			T.expect(select(2, batch(room, 1, many))).toBe("too_many_ops")
			T.expect(select(2, batch(room, 1, {}))).toBe("no_ops")
			local big = {}
			for i = 0, b.maxPixelsPerOp do
				table.insert(big, { i % 32, i // 32, 1 })
			end
			T.expect(select(2, batch(room, 1, { paintOp(big) }))).toBe("too_many_pixels")
			-- two full-canvas fills on a 64 mural = 8192 px > budget
			local ok2, why2 = batch(room, 1, {
				{ op = "fill", at = { 0, 0 }, paletteIndex = 2 },
				{ op = "fill", at = { 0, 0 }, paletteIndex = 3 },
			}, { size = 64 }, MURAL)
			T.expect(ok2).toBe(false)
			T.expect(why2).toBe("batch_budget")
			T.expect(#room.canvases).toBe(0)
		end)

		T.it("64x64 needs the mural_canvas perk and respects the mural cap", function()
			local room = F.room()
			T.expect(select(2, batch(room, 1, { paintOp({ { 40, 40, 1 } }) }, { size = 64 })))
				.toBe("perk_required")
			T.expect(select(2, batch(room, 1, { paintOp({ { 1, 1, 1 } }) }, { size = 48 }, MURAL)))
				.toBe("bad_size")
			for w = 1, F.decor.canvas.maxMuralsPerRoom do
				local ok, why = batch(room, w, { paintOp({ { 63, 63, 2 } }) }, { size = 64 }, MURAL)
				assert(ok, why)
			end
			T.expect(Ops.muralCount(room, F.ctx(room))).toBe(F.decor.canvas.maxMuralsPerRoom)
			local nextWall = F.decor.canvas.maxMuralsPerRoom + 1
			T.expect(select(2, batch(room, nextWall, { paintOp({ { 1, 1, 2 } }) }, { size = 64 }, MURAL)))
				.toBe("mural_cap")
			-- a 32 canvas still fits on that wall
			assert(batch(room, nextWall, { paintOp({ { 1, 1, 2 } }) }, { size = 32 }, MURAL))
			-- size must match an existing canvas
			T.expect(select(2, batch(room, 1, { paintOp({ { 1, 1, 2 } }) }, { size = 32 }, MURAL)))
				.toBe("size_mismatch")
		end)

		T.it("canvas size survives Room/Codec (inferred from the runs)", function()
			local room = F.room()
			assert(batch(room, 1, { paintOp({ { 60, 61, 7 } }) }, { size = 64 }, MURAL))
			local c = F.canvasOf(room, 1)
			T.expect(c.size).toBe(64)
			local stripped = F.deepCopy(c)
			stripped.size = nil
			T.expect(Canvas.sizeOf(stripped, F.decor.canvas.sizes, 32)).toBe(64)
			T.expect(Canvas.sizeOf({ pixels = { { 0, 1024 } } }, F.decor.canvas.sizes, 32)).toBe(32)
			-- later ops on the stripped canvas keep working at 64
			room.canvases = { stripped }
			assert(batch(room, 1, { paintOp({ { 63, 0, 3 } }) }, nil, MURAL))
			local g = assert(F.gridOf(room, 1))
			T.expect(g.size).toBe(64)
			T.expect(Canvas.get(g, 60, 61)).toBe(7)
		end)

		T.it("CanvasSetPalette picks one of 8 curated 16-colour sets, undoable", function()
			T.expect(#F.decor.canvas.paletteSets).toBe(8)
			local ids: { [string]: boolean } = {}
			for _, s in F.decor.canvas.paletteSets do
				T.expect(#s.colors).toBe(16)
				for _, hex in s.colors do
					assert(string.match(hex, "^#%x%x%x%x%x%x$"), s.id .. " bad colour")
				end
				assert(not ids[s.id], "duplicate palette id")
				ids[s.id] = true
			end
			T.expect(F.equal(Canvas.paletteSet(F.decor.canvas, nil), F.decor.canvas.palette)).toBe(true)
			local room = F.room()
			local ctx = F.ctx(room)
			T.expect(select(2, Ops.canvasSetPalette(room, { wallIndex = 1, palette = "ocean_deep" }, ctx)))
				.toBe("no_canvas")
			assert(batch(room, 1, { paintOp({ { 0, 0, 3 } }) }))
			T.expect(select(2, Ops.canvasSetPalette(room, { wallIndex = 1, palette = "neon_lies" }, ctx)))
				.toBe("bad_palette")
			local ok, _, undo = Ops.canvasSetPalette(room, { wallIndex = 1, palette = "ocean_deep" }, ctx)
			assert(ok, "CanvasBatch:170")
			T.expect(F.canvasOf(room, 1).palette).toBe("ocean_deep")
			T.expect(Canvas.paletteFor(F.canvasOf(room, 1), F.decor.canvas)[1]).toBe("#0E1C2B")
			assert(undo, "CanvasBatch:173")(room)
			T.expect(F.canvasOf(room, 1).palette).toBe(nil)
			-- a batch may carry the palette when it creates the canvas
			assert(batch(room, 2, { paintOp({ { 0, 0, 3 } }) }, { palette = "candy_pop" }))
			T.expect(F.canvasOf(room, 2).palette).toBe("candy_pop")
		end)

		T.it("hidden canvases only accept clear batches", function()
			local room = F.room()
			assert(batch(room, 1, { paintOp({ { 0, 0, 3 } }) }))
			room.canvases[1].hidden = true
			T.expect(select(2, batch(room, 1, { paintOp({ { 1, 0, 3 } }) }))).toBe("canvas_hidden")
			assert(batch(room, 1, { { op = "clear" } }))
			T.expect(#room.canvases).toBe(0)
		end)

		T.it("property: random op sequence followed by stroke undo restores the original", function()
			local rand = F.rng(2024)
			local cfg = F.decor.canvas.batch
			for trial = 1, 25 do
				local n = if trial % 3 == 0 then 64 else 32
				local room = F.room()
				-- some starting art
				assert(batch(room, 1, { paintOp({ { 1, 1, 5 }, { 2, 2, 6 } }) }, { size = n }, MURAL))
				local original = F.deepCopy(room.canvases)
				local h = Strokes.new(100)
				local steps = 1 + rand(8)
				for _ = 1, steps do
					local before = F.gridOf(room, 1)
					local ops = {}
					for _ = 1, 1 + rand(3) do
						table.insert(ops, randomOp(rand, n))
					end
					if batch(room, 1, ops, { size = n }, MURAL) then
						Strokes.push(h, 1, n, Strokes.diff(before, F.gridOf(room, 1), n))
					end
				end
				while Strokes.canUndo(h) do
					local s = assert(Strokes.undo(h))
					for _, ops in Strokes.batches(s, "before", cfg) do
						local ok, why = batch(room, 1, ops, { size = n }, MURAL)
						assert(ok, why)
					end
				end
				local g0 = assert(Canvas.decode(original[1].pixels, n, 16))
				local g1 = F.gridOf(room, 1)
				assert(
					g1 and F.equal(g0.px, g1.px),
					"undo did not restore the canvas (trial " .. trial .. ")"
				)
				-- and redo replays to the same final state as a second undo/redo cycle
				while Strokes.canRedo(h) do
					local s = assert(Strokes.redo(h))
					for _, ops in Strokes.batches(s, "after", cfg) do
						assert(batch(room, 1, ops, { size = n }, MURAL))
					end
				end
			end
		end)

		T.it("stroke batches respect every batch limit", function()
			local cfg = { maxOps = 3, maxRunsPerOp = 4, maxPixels = 50 }
			local changes = {}
			for k = 0, 64 * 64 - 1, 3 do
				table.insert(changes, { k, 0, 1 + (k % 5) })
			end
			local s = { wallIndex = 1, size = 64, changes = changes }
			local total = 0
			for _, ops in Strokes.batches(s, "after", cfg) do
				assert(#ops <= cfg.maxOps, "too many ops")
				local px = 0
				for _, op in ops do
					assert(#op.runs <= cfg.maxRunsPerOp, "too many runs")
					for _, r in op.runs do
						px += r[3]
					end
				end
				assert(px <= cfg.maxPixels, "budget")
				total += px
			end
			T.expect(total).toBe(#changes)
		end)

		T.it("history: depth cap, redo cleared by a new stroke, forgetWall", function()
			local h = Strokes.new(2)
			for i = 1, 3 do
				Strokes.push(h, 1, 32, { { i, 0, 1 } })
			end
			T.expect(#h.undo).toBe(2)
			T.expect(Strokes.push(h, 1, 32, {})).toBe(nil)
			Strokes.undo(h)
			T.expect(Strokes.canRedo(h)).toBe(true)
			Strokes.push(h, 2, 32, { { 5, 0, 1 } })
			T.expect(Strokes.canRedo(h)).toBe(false)
			Strokes.forgetWall(h, 1)
			T.expect(#h.undo).toBe(1)
		end)

		T.it(
			"property: RLE round-trip is exact for 32 and 64 canvases (encode, pack, unpack, decode)",
			function()
				local rand = F.rng(5)
				for trial = 1, 40 do
					local n = if trial % 2 == 0 then 64 else 32
					local g = Canvas.new(n)
					local sticky = rand(10)
					for i = 1, n * n do
						g.px[i] = if i > 1 and rand(10) < sticky then g.px[i - 1] else rand(17)
					end
					local rle = Canvas.encode(g)
					T.expect(Canvas.runTotal(rle)).toBe(n * n)
					local back = assert(Canvas.decode(rle, n, 16))
					assert(F.equal(g.px, back.px), "decode(encode)")
					local un = assert(Canvas.unpack(Canvas.pack(rle), n * n))
					assert(F.equal(g.px, assert(Canvas.decode(un, n, 16)).px), "pack round trip")
				end
			end
		)

		T.it("size budget: the data mural cap fits 20 KB in the worst case (report)", function()
			local rand = F.rng(77)
			local function noisy(n: number): { { number } }
				local runs = {}
				local last = -1
				for _ = 1, n * n do
					local idx = rand(17)
					if idx == last then
						idx = (idx + 1) % 17
					end
					last = idx
					table.insert(runs, { idx, 1 })
				end
				return runs
			end
			local function heavyRoom(murals: number, smalls: number): any
				local room: any = State.new(123456789, "long_rect", "L", nil)
				for uid = 1, 150 do
					room.items[uid] = {
						uid = uid,
						itemId = "sofa_round_cozy_velvet_" .. (uid % 9),
						surface = "floor",
						cell = { x = rand(120), y = rand(40), z = rand(120) },
						rotation = rand(4),
						colors = {
							frame = string.format("#%06X", rand(16777216)),
							cushion = string.format("#%06X", rand(16777216)),
						},
						materials = { frame = { material = "wood", wood = "walnut" } },
						placedAt = rand(240000) / 1000,
					}
				end
				room.nextUid = 151
				room.itemCount = 150
				for w = 1, murals do
					table.insert(room.canvases, {
						wallIndex = w,
						origin = { 4, 4 },
						scale = 0.125,
						pixels = noisy(64),
						hidden = false,
					})
				end
				for w = murals + 1, murals + smalls do
					table.insert(room.canvases, {
						wallIndex = w,
						origin = { 4, 4 },
						scale = 0.125,
						pixels = noisy(32),
						hidden = false,
					})
				end
				return room
			end
			local maxBytes = F.limits.serializedRoomMaxBytes
			local four = #Codec.encode(heavyRoom(4, 0))
			local capped = F.decor.canvas.maxMuralsPerRoom
			local fits = #Codec.encode(heavyRoom(capped, F.limits.maxCanvasesPerRoom - capped))
			print(
				`    [decor] 150 items + 4 noisy 64x64 murals = {four} B; cap {capped} murals + small = {fits} B`
			)
			-- Wave 3: the cap stays at 2 until Rooms' Codec compression lands and the
			-- full wave-3 worst case (windows + patterns) is measured with it.
			T.expect(capped).toBe(2)
			assert(capped <= F.limits.maxCanvasesPerRoom, "cap above the canvas cap")
			assert(fits < maxBytes, `capped worst case {fits} B exceeds {maxBytes} B`)
			local _ = four
			-- the decoded room keeps 64x64 canvases
			local back = Codec.decode(Codec.encode(heavyRoom(1, 0)))
			T.expect(Canvas.sizeOf(back.canvases[1], F.decor.canvas.sizes, 32)).toBe(64)
		end)

		T.it("legacy CanvasOp still works on a 64 canvas and on 32 canvases", function()
			local room = F.room()
			assert(batch(room, 1, { paintOp({ { 50, 50, 1 } }) }, { size = 64 }, MURAL))
			local ok, why =
				Ops.canvas(room, { wallIndex = 1, op = "fill", at = { 0, 0 }, paletteIndex = 4 }, F.ctx(room))
			assert(ok, why)
			local g = assert(F.gridOf(room, 1))
			T.expect(g.size).toBe(64)
			T.expect(Canvas.get(g, 63, 63)).toBe(4)
			T.expect(Canvas.get(g, 50, 50)).toBe(1)
			local _ = Tools
		end)
	end)
end
