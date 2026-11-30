--!strict
local Pipes = require("../../../src/shared/Decor/Pipes")
local Config = require("../../../src/shared/Config")

local BOUNDS: Pipes.Bounds = { polygon = { { 0, 0 }, { 20, 0 }, { 20, 20 }, { 0, 20 } }, ceilingY = 24 }

local function seg(kind: string, x: number, y: number, z: number, rot: { number }, len: number?): any
	return { kind = kind, cell = { x = x, y = y, z = z }, rotation = rot, length = len }
end

local function allocator(start: number): () -> number
	local n = start
	return function()
		n += 1
		return n
	end
end

return function(T)
	Config.setSource(nil)
	local cfg = Config.get("decor").pipes

	local function add(
		pipes: { any },
		s: any,
		structureId: number?,
		alloc: () -> number
	): (boolean, string?, { any }?, number?)
		return Pipes.add(pipes, { structureId = structureId, segment = s }, BOUNDS, cfg, alloc)
	end

	T.describe("Decor.Pipes", function()
		T.it("quarter-turn rotations are proper and cyclic", function()
			local p = { x = 1, y = 2, z = 3 }
			for axis = 1, 3 do
				local rot = { 0, 0, 0 }
				rot[axis] = 4
				local r = Pipes.rotate(p, rot)
				T.expect(r.x).toBe(1)
				T.expect(r.y).toBe(2)
				T.expect(r.z).toBe(3)
			end
			local r = Pipes.rotate({ x = 1, y = 0, z = 0 }, { 0, 1, 0 })
			T.expect(r.z).toBe(-1) -- Roblox Ry(+90): +X -> -Z
			local u = Pipes.rotate({ x = 0, y = 1, z = 0 }, { 1, 0, 0 })
			T.expect(u.z).toBe(1) -- Rx(+90): +Y -> +Z
			local w = Pipes.rotate({ x = 1, y = 0, z = 0 }, { 0, 0, 1 })
			T.expect(w.y).toBe(1) -- Rz(+90): +X -> +Y
		end)

		T.it("every kind has the expected number of ports", function()
			local expected = {
				straight = 2,
				elbow = 2,
				tee = 3,
				cross = 4,
				valve = 2,
				end_cap = 1,
				bracket = 1,
				board = 2,
			}
			for kind, n in expected do
				T.expect(#Pipes.localShape(kind, 3).ports).toBe(n)
			end
			T.expect(#Pipes.localShape("board", 1).ports).toBe(1)
		end)

		T.it("builds an anchored riser + elbow + run and splits on removal", function()
			local alloc = allocator(100)
			local ok, reason, pipes, riserUid = add({}, seg("straight", 5, 0, 5, { 0, 0, 1 }, 4), nil, alloc)
			assert(ok, reason)
			local p1 = assert(pipes, "Pipes:72")
			T.expect(#p1).toBe(1)
			T.expect(p1[1].anchored).toBe(true)
			local sid = p1[1].id
			local ok2, r2, p2, elbowUid = add(p1, seg("elbow", 5, 4, 5, { 0, 0, 1 }), sid, alloc)
			assert(ok2, r2)
			local ok3, r3, p3 =
				add(assert(p2, "Pipes:78"), seg("straight", 5, 4, 6, { 0, 3, 0 }, 4), sid, alloc)
			assert(ok3, r3)
			local s3 = assert(p3, "Pipes:80")
			T.expect(#s3).toBe(1)
			T.expect(#s3[1].segments).toBe(3)
			assert(Pipes.isConnected(s3[1].segments))
			-- inputs are never mutated
			T.expect(#p1[1].segments).toBe(1)

			-- remove the elbow: run becomes its own, unanchored structure
			local ok4, r4, p4 = Pipes.remove(s3, assert(elbowUid, "Pipes:88"), BOUNDS, alloc)
			assert(ok4, r4)
			local s4 = assert(p4, "Pipes:90")
			T.expect(#s4).toBe(2)
			local anchoredCount = 0
			for _, st in s4 do
				if st.anchored then
					anchoredCount += 1
				end
			end
			T.expect(anchoredCount).toBe(1)
			T.expect(s4[1].id).toBe(sid) -- largest component keeps the id (tie: first)
			local ok5, _, p5 = Pipes.remove(s4, assert(riserUid, "Pipes:100"), BOUNDS, alloc)
			assert(ok5, "Pipes:101")
			T.expect(#assert(p5, "Pipes:102")).toBe(1)
			T.expect((Pipes.remove(s4, 9999, BOUNDS, alloc))).toBe(false)
		end)

		T.it("rejects overlap, out of bounds, bad segments and unconnected joins", function()
			local alloc = allocator(0)
			local _, _, pipes = add({}, seg("straight", 5, 0, 5, { 0, 0, 1 }, 4), nil, alloc)
			local p = assert(pipes, "Pipes:109")
			local sid = p[1].id
			T.expect(select(2, add(p, seg("valve", 5, 2, 5, { 0, 0, 0 }), nil, alloc))).toBe("overlap")
			T.expect(select(2, add(p, seg("valve", 25, 2, 5, { 0, 0, 0 }), nil, alloc))).toBe("out_of_bounds")
			T.expect(select(2, add(p, seg("straight", 1, 22, 1, { 0, 0, 1 }, 4), nil, alloc)))
				.toBe("out_of_bounds")
			T.expect(select(2, add(p, seg("valve", 10, 10, 10, { 0, 0, 0 }), sid, alloc)))
				.toBe("not_connected")
			T.expect(select(2, add(p, seg("valve", 10, 10, 10, { 0, 0, 0 }), 777, alloc)))
				.toBe("no_structure")
			T.expect(select(2, add(p, seg("straight", 10, 10, 10, { 0, 0, 0 }, 0), nil, alloc)))
				.toBe("bad_length")
			T.expect(select(2, add(p, seg("elbow", 10, 10, 10, { 0, 4, 0 }), nil, alloc)))
				.toBe("bad_rotation")
			T.expect(select(2, add(p, seg("elbow", 10, 10, 10, { 0, 0, 0 }, 3), nil, alloc)))
				.toBe("bad_length")
			T.expect(select(2, add(p, seg("hose", 10, 10, 10, { 0, 0, 0 }), nil, alloc))).toBe("bad_kind")
			-- a floating piece is allowed but flagged unanchored
			local okF, _, pf = add(p, seg("cross", 10, 10, 10, { 0, 0, 0 }), nil, alloc)
			assert(okF, "Pipes:128")
			local f = assert(pf, "Pipes:129")
			T.expect(#f).toBe(2)
			T.expect(f[2].anchored).toBe(false)
		end)

		T.it("anchors on walls and ceiling; bridges merge structures", function()
			local alloc = allocator(0)
			-- bracket touching wall x = 0
			local _, _, a = add({}, seg("bracket", 0, 10, 5, { 0, 0, 0 }), nil, alloc)
			T.expect(assert(a)[1].anchored).toBe(true)
			local _, _, c = add({}, seg("end_cap", 10, 23, 10, { 0, 0, 0 }), nil, alloc)
			T.expect(assert(c)[1].anchored).toBe(true)
			local _, _, m = add({}, seg("valve", 10, 12, 10, { 0, 0, 0 }), nil, alloc)
			T.expect(assert(m)[1].anchored).toBe(false)

			-- shelf: two uprights and a board spanning them => one structure
			local _, _, s1 = add({}, seg("straight", 2, 0, 2, { 0, 0, 1 }, 3), nil, alloc)
			local _, _, s2 =
				add(assert(s1, "Pipes:146"), seg("straight", 6, 0, 2, { 0, 0, 1 }, 3), nil, alloc)
			T.expect(#assert(s2, "Pipes:147")).toBe(2)
			local okB, rB, s3 =
				add(assert(s2, "Pipes:148"), seg("board", 2, 3, 2, { 0, 0, 0 }, 5), nil, alloc)
			assert(okB, rB)
			T.expect(#assert(s3, "Pipes:150")).toBe(1)
			T.expect(#assert(s3)[1].segments).toBe(3)
		end)

		T.it("enforces segment and structure caps", function()
			local small = table.clone(cfg)
			small.maxSegmentsPerRoom = 2
			small.maxStructuresPerRoom = 1
			local alloc = allocator(0)
			local _, _, p1 = Pipes.add(
				{},
				{ segment = seg("valve", 1, 1, 1, { 0, 0, 0 }) },
				BOUNDS,
				small,
				alloc
			)
			local okS, rS = Pipes.add(
				assert(p1, "Pipes:167"),
				{ segment = seg("valve", 9, 9, 9, { 0, 0, 0 }) },
				BOUNDS,
				small,
				alloc
			)
			T.expect(okS).toBe(false)
			T.expect(rS).toBe("structure_cap")
			local _, _, p2 = Pipes.add(
				assert(p1, "Pipes:171"),
				{ segment = seg("valve", 2, 1, 1, { 0, 0, 0 }) },
				BOUNDS,
				small,
				alloc
			)
			local okC, rC = Pipes.add(
				assert(p2, "Pipes:173"),
				{ segment = seg("valve", 3, 1, 1, { 0, 0, 0 }) },
				BOUNDS,
				small,
				alloc
			)
			T.expect(okC).toBe(false)
			T.expect(rC).toBe("pipe_cap")
		end)

		T.it("setFinish copies and validates target", function()
			local alloc = allocator(0)
			local _, _, p = add({}, seg("valve", 1, 0, 1, { 0, 0, 0 }), nil, alloc)
			local pipes = assert(p, "Pipes:181")
			local ok, _, out =
				Pipes.setFinish(pipes, pipes[1].id, { material = "wood", wood = "oak" }, "#112233", BOUNDS)
			assert(ok, "Pipes:184")
			T.expect(assert(out)[1].color).toBe("#112233")
			T.expect(pipes[1].color).toBe(cfg.defaultColor)
			T.expect((Pipes.setFinish(pipes, 999, nil, "#000000", BOUNDS))).toBe(false)
			T.expect((Pipes.setFinish(pipes, pipes[1].id, nil, nil, BOUNDS))).toBe(false)
		end)
	end)
end
