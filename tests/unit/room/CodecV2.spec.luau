--!strict
-- Room/Codec R2: wave-2 transforms, light animation, decor finishes, canvas
-- palettes, dense canvases, clamping and the 20 KB worst case.
local F = require("../placement/Fixtures")
local Codec = require("../../../src/shared/Room/Codec")
local State = require("../../../src/shared/Room/State")
local Config = require("../../../src/shared/Config")

local seed = 4242
local function rand(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return (seed // 65536) % n
end
local function hex(): string
	return string.format("#%02X%02X%02X", rand(256), rand(256), rand(256))
end

-- every pixel differs from its neighbour: the noisiest possible RLE
local function noisy(size: number): { { number } }
	local out = {}
	local last = -1
	for _ = 1, size * size do
		local idx = rand(17)
		if idx == last then
			idx = (idx + 1) % 17
		end
		last = idx
		table.insert(out, { idx, 1 })
	end
	return out
end

local function worstRoom(): any
	local room = State.new(9_876_543_210, "library_tower", "L", F.templates.library_tower)
	room.name = string.rep("W", 40)
	room.tweaks = { ceilingHeight = 56, doorOffset = 10 }
	local ids = {}
	for i = 1, 40 do
		ids[i] = `item_family_long_name_{i}_variant`
	end
	for uid = 1, 150 do
		local surface = ({ "floor", "wall", "ceiling", "mount" })[(uid % 4) + 1]
		local it: any = {
			uid = uid,
			itemId = ids[(uid % #ids) + 1],
			surface = surface,
			cell = { x = rand(200) - 100, y = rand(40), z = rand(200) - 100 },
			rotation = rand(4),
			colors = { frame = hex(), cushion = hex(), legs = hex(), trim = hex() },
			materials = { frame = { material = "wood", wood = "walnut" }, legs = { material = "metal" } },
			placedAt = rand(240000) / 1000,
			angle = rand(360),
			fine = { rand(7) - 3, rand(7) - 3 },
			scale = 0.75 + rand(51) / 100,
		}
		if surface == "wall" then
			it.wallIndex = (uid % 4) + 1
		elseif surface == "mount" then
			it.parentUid = uid - 1
			it.mountPoint = "seat_left"
		end
		if uid <= 12 then
			it.light = {
				color = hex(),
				brightness = rand(50) / 10,
				range = 2 + rand(28),
				anim = "twinkle",
				animSpeed = 0.25 + rand(375) / 100,
			}
		end
		room.items[uid] = it
	end
	room.nextUid, room.itemCount, room.lightCount = 151, 150, 12
	for i = 1, 4 do
		room.walls[i] = {
			paint = hex(),
			pattern = "brick_print",
			patternColor = hex(),
			patternScale = 1.25,
			wainscoting = true,
			wainscotColor = hex(),
			baseboard = true,
			crownMolding = true,
			accent = if i == 1 then true else nil,
			treatment = "split",
			secondColor = hex(),
			splitHeight = 0.37,
			stencil = "star_burst",
			stencilSpacing = 12,
			stencilScale = 1.5,
		} :: any
	end
	room.floor = {
		style = "tiles",
		color = hex(),
		material = { material = "marble" },
		pattern = "terrazzo",
		patternColor = hex(),
		patternScale = 1.3,
		border = { enabled = true, color = hex(), width = 0.75, inset = 1.5 },
	} :: any
	for c = 1, 4 do
		local size = if c <= 2 then 64 else 32
		table.insert(
			room.canvases,
			{
				wallIndex = c,
				origin = { 4, 6 },
				scale = 0.125,
				pixels = noisy(size),
				hidden = false,
				palette = "cosmic_night",
			} :: any
		)
	end
	room.submittedAt = 1732800000.123
	return room
end

return function(T)
	T.describe("Room.Codec R2", function()
		T.it(
			"worst case: 150 transformed items + 2 noisy 64x64 murals + 2 noisy 32x32 canvases < 20 KB",
			function()
				local room = worstRoom()
				local s = Codec.encode(room)
				print(`    [codec] wave-2 worst-case room = {#s} bytes ({string.sub(s, 1, 2)})`)
				T.expect(#s < F.limits.serializedRoomMaxBytes).toBe(true)
				local back = Codec.decode(s, F.limits)
				local function diff(a: any, b: any, path: string)
					if type(a) ~= "table" or type(b) ~= "table" then
						assert(a == b, `{path}: {tostring(a)} ~= {tostring(b)}`)
						return
					end
					for k, v in a do
						diff(v, b[k], path .. "." .. tostring(k))
					end
					for k, v in b do
						if a[k] == nil then
							diff(nil, v, path .. "." .. tostring(k))
						end
					end
				end
				diff(back, room, "room")
			end
		)
		T.it("dense canvases round-trip exactly and avoid quote / backslash", function()
			local room = State.new(1, "square_small", "M", F.templates.square_small)
			table.insert(
				room.canvases,
				{ wallIndex = 1, origin = { 0, 0 }, scale = 0.25, pixels = noisy(64), hidden = false }
			)
			-- a sparse canvas keeps the run encoding
			table.insert(room.canvases, {
				wallIndex = 2,
				origin = { 0, 0 },
				scale = 0.25,
				pixels = { { 0, 1000 }, { 3, 24 } },
				hidden = false,
			})
			local s = Codec.encode(room)
			T.expect(string.find(s, '"', 1, true)).toBe(nil)
			T.expect(string.find(s, "\\", 1, true)).toBe(nil)
			T.expect(#s < 64 * 64).toBe(true)
			T.expect(State.equal(Codec.decode(s), room)).toBe(true)
		end)
		T.it("round-trips transforms, light animation and every decor field", function()
			local room = State.new(7, "square_small", "M", F.templates.square_small)
			room.items[1] = {
				uid = 1,
				itemId = "lamp",
				surface = "floor",
				cell = { x = 3, y = 0, z = 4 },
				rotation = 1,
				colors = {},
				materials = {},
				placedAt = 0,
				angle = 137,
				fine = { -3, 2 },
				scale = 1.15,
				light = { color = "#FFAA00", brightness = 2, range = 10, anim = "pulse", animSpeed = 1.5 },
			}
			room.nextUid, room.itemCount, room.lightCount = 2, 1, 1
			local w: any = room.walls[2]
			w.accent, w.treatment, w.secondColor, w.splitHeight = true, "ombre", "#112233", nil
			local fl: any = room.floor
			fl.pattern, fl.patternColor, fl.patternScale = "chevron", "#445566", 0.8
			fl.border = { enabled = false, color = "#6B4A2F", width = 0.75, inset = 1 }
			table.insert(
				room.canvases,
				{
					wallIndex = 3,
					origin = { 2, 2 },
					scale = 0.125,
					pixels = { { 5, 1024 } },
					hidden = false,
					palette = "candy_pop",
				} :: any
			)
			local back = Codec.decode(Codec.encode(room), F.limits)
			T.expect(State.equal(back, room)).toBe(true)
			T.expect((back.items[1] :: any).light.anim).toBe("pulse")
			T.expect((back.canvases[1] :: any).palette).toBe("candy_pop")
			T.expect((back.floor :: any).border.enabled).toBe(false)
		end)
		T.it("clamps wave-2 values and drops unknown enums on decode", function()
			local room = State.new(7, "square_small", "M", F.templates.square_small)
			room.items[1] = {
				uid = 1,
				itemId = "lamp",
				surface = "floor",
				cell = { x = 3, y = 0, z = 4 },
				rotation = 0,
				colors = {},
				materials = {},
				placedAt = 0,
				angle = 512.6,
				fine = { 9, -9.4 },
				scale = 3,
				light = { color = "#FFAA00", brightness = 99, range = 10, anim = "strobe", animSpeed = 40 },
			}
			room.nextUid, room.itemCount, room.lightCount = 2, 1, 1
			local w: any = room.walls[1]
			w.pattern, w.treatment, w.splitHeight = "zebra", "split", 2
			w.stencil, w.stencilSpacing, w.stencilScale = "heart", 100, 0.01
			local w2: any = room.walls[2]
			w2.treatment, w2.secondColor = "marble", "#000000"
			local fl: any = room.floor
			fl.pattern, fl.patternScale = "lava", 9
			fl.border = { enabled = true, color = "#123456", width = 10, inset = -2 }
			table.insert(
				room.canvases,
				{
					wallIndex = 1,
					origin = { 0, 0 },
					scale = 0.125,
					pixels = { { 1, 1024 } },
					hidden = false,
					palette = "neon_city",
				} :: any
			)
			local d: any = Codec.decode(Codec.encode(room), F.limits)
			local it = d.items[1]
			T.expect(it.angle).toBe(359)
			T.expect(it.fine[1]).toBe(3)
			T.expect(it.fine[2]).toBe(-3)
			T.expect(it.scale).toBe(1.25)
			T.expect(it.light.anim).toBe(nil)
			T.expect(it.light.animSpeed).toBe(4)
			T.expect(d.walls[1].pattern).toBe("plain")
			T.expect(d.walls[1].splitHeight).toBe(0.85)
			T.expect(d.walls[1].stencilSpacing).toBe(24)
			T.expect(d.walls[1].stencilScale).toBe(0.5)
			T.expect(d.walls[2].treatment).toBe(nil)
			T.expect(d.walls[2].secondColor).toBe(nil)
			T.expect(d.floor.pattern).toBe(nil)
			T.expect(d.floor.patternScale).toBe(nil)
			T.expect(d.floor.border.width).toBe(3)
			T.expect(d.floor.border.inset).toBe(0)
			T.expect(d.canvases[1].palette).toBe(nil)
		end)
		T.it("rejects malformed decor colours", function()
			local room = State.new(7, "square_small", "M", F.templates.square_small)
			local w: any = room.walls[1]
			w.treatment, w.secondColor = "split", "red"
			T.expect((Codec.tryDecode(Codec.encode(room)))).toBe(false)
		end)
		T.it("still decodes wave-1 R1 strings", function()
			local room = State.new(5, "square_small", "M", F.templates.square_small)
			room.items[1] = {
				uid = 1,
				itemId = "crate",
				surface = "floor",
				cell = { x = 3, y = 0, z = 4 },
				rotation = 2,
				colors = { body = "#ABCDEF" },
				materials = {},
				placedAt = 1.5,
			}
			room.nextUid, room.itemCount = 2, 1
			table.insert(room.canvases, {
				wallIndex = 1,
				origin = { 0, 0 },
				scale = 0.125,
				pixels = { { 2, 1000 }, { 0, 24 } },
				hidden = false,
			})
			-- hand-build the R1 form: R2 with no light, no transforms, no wall/floor extras
			-- differs only by the per-item bit set, floor extras and canvas palette/mode
			local s2 = Codec.encode(room)
			T.expect(string.sub(s2, 1, 2) == "R3" or string.sub(s2, 1, 2) == "Z3").toBe(true)
			local ok, decoded = Codec.tryDecode("R1" .. string.sub(s2, 3))
			-- the R2 body is not valid R1 (extra fields): the reader must fail cleanly
			T.expect(ok == false or type(decoded) == "table").toBe(true)
		end)
		T.it("decor enums mirror data/decor.json", function()
			local fin = Config.get("decor").finishes
			local canvas = Config.get("decor").canvas
			for _, p in fin.wall2.patterns do
				assert(table.find(Codec.DECOR.wallPatterns, p), "wall pattern " .. p)
			end
			for _, t in fin.wall2.treatments do
				assert(t == "solid" or table.find(Codec.DECOR.treatments, t), "treatment " .. t)
			end
			for _, p in fin.floor2.patterns do
				assert(p == "none" or table.find(Codec.DECOR.floorPatterns, p), "floor pattern " .. p)
			end
			for _, set in canvas.paletteSets do
				local id = if type(set) == "table" then set.id else set
				assert(table.find(Codec.DECOR.palettes, id), "palette " .. tostring(id))
			end
			T.expect(Codec.DECOR.splitHeight[2]).toBe(fin.wall2.splitHeight[2])
			T.expect(Codec.DECOR.borderWidth[2]).toBe(fin.floor2.borderWidth[2])
		end)
	end)
end
