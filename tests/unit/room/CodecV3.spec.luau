--!strict
-- Room/Codec wave 3: R3/Z3 forms (LZW compression), windows, slot patterns,
-- glass materials, backward-compatible decode of R1/R2, bounded and fuzz-safe
-- decompression, and the wave-3 worst-case budget.
local F = require("../placement/Fixtures")
local Codec = require("../../../src/shared/Room/Codec")
local Compress = require("../../../src/shared/Room/Compress")
local State = require("../../../src/shared/Room/State")

local seed = 31337
local function rand(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return (seed // 65536) % n
end
local function hex(): string
	return string.format("#%02X%02X%02X", rand(256), rand(256), rand(256))
end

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

-- The wave-3 worst case: 150 items, 2 murals (64x64) + 2 canvases (32x32), every
-- window finished, patterns on 100 items. `colour()` picks the colour source.
local function wave3Room(colour: () -> string, murals: number?): any
	local room = State.new(9_876_543_210, "library_tower", "L", F.templates.library_tower)
	room.name = "Moonlit Library ✨ " .. string.rep("x", 20)
	local ids = {}
	for i = 1, 40 do
		ids[i] = `family_item_{i}_variant`
	end
	local tk = 1_732_800_000_000 -- placedAt in ms (the codec keeps milliseconds)
	for uid = 1, 150 do
		local surface = ({ "floor", "wall", "ceiling", "mount" })[(uid % 4) + 1]
		tk += rand(4000)
		local it: any = {
			uid = uid,
			itemId = ids[(uid % #ids) + 1],
			surface = surface,
			cell = { x = rand(120), y = rand(40), z = rand(120) },
			rotation = rand(4),
			colors = { frame = colour(), cushion = colour(), legs = colour(), trim = colour() },
			materials = {
				frame = { material = "wood", wood = "walnut" },
				legs = { material = "metal" },
				trim = { material = "glass", glass = "frosted" },
			},
			placedAt = tk / 1000,
			angle = rand(360),
			fine = { rand(7) - 3, rand(7) - 3 },
			scale = 0.75 + rand(51) / 100,
		}
		if uid <= 100 then
			it.patterns = {
				cushion = { id = "plaid", color = colour(), scale = 1.25 },
				frame = {
					id = ({ "stripes", "floral", "polka", "leopard" })[rand(4) + 1],
					color = colour(),
					scale = 0.75,
				},
			}
		end
		if surface == "wall" then
			it.wallIndex = (uid % 4) + 1
		elseif surface == "mount" then
			it.parentUid = uid - 1
			it.mountPoint = "seat_left"
		end
		if uid <= 12 then
			it.light = { color = colour(), brightness = 2.5, range = 16, anim = "flicker", animSpeed = 1.25 }
		end
		room.items[uid] = it
	end
	room.nextUid, room.itemCount, room.lightCount = 151, 150, 12
	room.windows = {}
	for k = 1, 16 do
		room.windows[k] = {
			style = ({ "classic", "arched", "bay", "stained", "gothic", "skylight" })[(k % 6) + 1],
			glass = ({ "clear", "frosted", "tinted", "rainbow" })[(k % 4) + 1],
			frameColor = colour(),
			tint = colour(),
			treatment = "curtains",
			treatmentColor = colour(),
		} :: any
	end
	for i = 1, 4 do
		room.walls[i] = {
			paint = colour(),
			pattern = "herringbone",
			patternColor = colour(),
			patternScale = 1.25,
			wainscoting = true,
			wainscotColor = colour(),
			baseboard = true,
			crownMolding = true,
			treatment = "ombre",
			secondColor = colour(),
		} :: any
	end
	for c = 1, 4 do
		table.insert(
			room.canvases,
			{
				wallIndex = c,
				origin = { 4, 6 },
				scale = 0.125,
				pixels = noisy(if c <= (murals or 2) then 64 else 32),
				hidden = false,
				palette = "cosmic_night",
			} :: any
		)
	end
	return room
end

-- ---------------------------------------------------------------- legacy strings
-- A tiny hand-written R1 / R2 encoder (the wire format of those versions),
-- so backward-compatible decode is tested against independent bytes.
local ALPHA = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
local function u(n: number): string
	local out = {}
	while n >= 32 do
		local d = n % 32
		table.insert(out, string.sub(ALPHA, d + 33, d + 33))
		n = (n - d) / 32
	end
	table.insert(out, string.sub(ALPHA, n + 1, n + 1))
	return table.concat(out)
end
local function int(n: number): string
	local z = if n >= 0 then n * 2 else -n * 2 - 1
	return u(z * 2)
end
local function float(x: number): string
	local s = tostring(x)
	return u(1) .. u(#s) .. s
end

local function legacy(version: string): string
	local strings = {
		"square_small",
		"M",
		"Old Room",
		"crate",
		"floor",
		"body",
		"#ABCDEF",
		"wood",
		"oak",
		"planks",
		"#C49A6C",
		"bright",
	}
	local idx: { [string]: number } = {}
	for i, s in strings do
		idx[s] = i - 1
	end
	local function str(s: string): string
		return u(idx[s])
	end
	local head = { u(#strings) }
	for _, s in strings do
		table.insert(head, u(#s) .. s) -- R1 table entries; R2 used len+1 (see below)
	end
	if version == "R2" then
		head = { u(#strings) }
		for _, s in strings do
			table.insert(head, u(#s + 1) .. s)
		end
	end
	local b = {}
	local function add(...)
		for _, x in { ... } do
			table.insert(b, x)
		end
	end
	add(int(1), int(5), str("square_small"), str("M"), str("Old Room"))
	add(u(0), u(0), u(0), u(0)) -- tweaks: no deltas, no ceiling, no door, no windows
	add(u(1)) -- one item
	add(int(1), str("crate"), str("floor"), int(3), int(0), int(4), int(2), u(0), u(0), u(0))
	add(u(1), str("body"), str("#ABCDEF")) -- colours
	add(u(1), str("body"), str("wood"), u(1), str("oak")) -- materials
	add(u(0)) -- no light
	if version == "R2" then
		add(u(0)) -- transform bits
	end
	add(float(1.5)) -- placedAt
	add(u(0)) -- walls
	add(str("planks"), str("#C49A6C"), str("wood"), u(1), str("oak"))
	if version == "R2" then
		add(u(0), u(0)) -- floor pattern, border
	end
	add(int(14), str("bright"))
	add(u(1), int(1), u(2), int(0), int(0), float(0.125), u(0)) -- canvas: wall, origin, scale, hidden
	if version == "R2" then
		add(u(0)) -- palette
	end
	add(u(0), u(2), u(2 + 17 * 999), u(0 + 17 * 23)) -- packed runs {2,1000},{0,24}
	add(u(0)) -- pipes
	add(int(2), int(1), int(0), u(0)) -- nextUid, itemCount, lightCount, submittedAt
	return version .. table.concat(head) .. table.concat(b)
end

return function(T)
	T.describe("Room.Codec R3/Z3", function()
		T.it("wave-3 worst case, adversarial (every colour unique and random) stays under 20 KB", function()
			seed = 1
			local room = wave3Room(hex)
			local s = Codec.encode(room)
			print(`    [codec] wave-3 worst case, random colours = {#s} bytes ({string.sub(s, 1, 2)})`)
			T.expect(#s < F.limits.serializedRoomMaxBytes).toBe(true)
			diff(Codec.decode(s, F.limits), room, "room")
		end)
		T.it("wave-3 worst case with palette colours compresses well under 20 KB (Z3)", function()
			seed = 2
			local pal = {}
			for i = 1, 48 do
				pal[i] = hex()
			end
			local room = wave3Room(function(): string
				return pal[rand(#pal) + 1]
			end)
			local s = Codec.encode(room)
			local raw = Codec.encode(room, { form = "raw" })
			print(`    [codec] wave-3 worst case, 48-colour palette = {#s} bytes (raw {#raw})`)
			T.expect(string.sub(s, 1, 2)).toBe("Z3")
			T.expect(#s < #raw).toBe(true)
			T.expect(#s < 15 * 1024).toBe(true)
			diff(Codec.decode(s, F.limits), room, "room")
			diff(Codec.decode(raw, F.limits), room, "room(raw)")
		end)
		T.it("report: the same worst cases with 4 noisy 64x64 murals (Decor's mural cap)", function()
			seed = 4
			local random4 = Codec.encode(wave3Room(hex, 4))
			seed = 5
			local pal = {}
			for i = 1, 48 do
				pal[i] = hex()
			end
			local palette4 = Codec.encode(wave3Room(function(): string
				return pal[rand(#pal) + 1]
			end, 4))
			print(
				`    [codec] 4 murals: random colours = {#random4} bytes, 48-colour palette = {#palette4} bytes`
			)
			T.expect(#palette4 < 20 * 1024).toBe(true)
		end)
		T.it("output stays in a safe alphabet outside interned names", function()
			seed = 3
			local room = wave3Room(hex)
			room.name = "Plain"
			for _, form in { "raw", "compressed" } do
				local s = Codec.encode(room, { form = form })
				T.expect(string.find(s, '["\\\0-\31\127-\255]')).toBe(nil)
			end
		end)
		T.it("round-trips windows, slot patterns and glass materials; clamps and drops bad enums", function()
			local room = State.new(3, "square_small", "M", F.templates.square_small)
			room.items[1] = {
				uid = 1,
				itemId = "crate",
				surface = "floor",
				cell = { x = 3, y = 0, z = 4 },
				rotation = 0,
				colors = { body = "#112233" },
				materials = { body = { material = "glass", glass = "rainbow" } },
				patterns = {
					body = { id = "gingham", color = "#FFEEDD", scale = 7 },
					trim = { id = "none", color = "#000000", scale = 1 },
					["weird key"] = { id = "dots", color = "#000000", scale = 1 },
				},
				placedAt = 0,
			}
			room.items[2] = {
				uid = 2,
				itemId = "crate",
				surface = "floor",
				cell = { x = 9, y = 0, z = 4 },
				rotation = 0,
				colors = {},
				materials = { body = { material = "wood", glass = "mirror" } :: any },
				placedAt = 0.25,
			}
			room.nextUid, room.itemCount = 3, 2
			room.windows = {
				[1] = {
					style = "gothic",
					glass = "stained",
					frameColor = "#334455",
					tint = "#AA0000",
					treatment = "valance",
					treatmentColor = "#00AA00",
				},
				[3] = {
					style = "hologram" :: any,
					glass = "lava" :: any,
					frameColor = "#334455",
					treatment = "beads" :: any,
				},
			}
			local d: any = Codec.decode(Codec.encode(room), F.limits)
			T.expect(d.items[1].materials.body.glass).toBe("rainbow")
			T.expect(d.items[2].materials.body.glass).toBe(nil) -- glass type only on glass
			T.expect(d.items[1].patterns.body.id).toBe("gingham")
			T.expect(d.items[1].patterns.body.scale).toBe(2)
			T.expect(d.items[1].patterns.trim).toBe(nil)
			T.expect(d.items[1].patterns["weird key"]).toBe(nil)
			T.expect(d.windows[1].style).toBe("gothic")
			T.expect(d.windows[1].treatmentColor).toBe("#00AA00")
			T.expect(d.windows[3].style).toBe("classic")
			T.expect(d.windows[3].glass).toBe("clear")
			T.expect(d.windows[3].treatment).toBe(nil)
			T.expect(d.windows[2]).toBe(nil)
			local bad = State.clone(room)
			bad.windows = { [1] = { style = "classic", glass = "clear", frameColor = "blue" } } :: any
			T.expect((Codec.tryDecode(Codec.encode(bad)))).toBe(false)
		end)
		T.it("decodes hand-built R1 and R2 strings (backward compatible)", function()
			for _, v in { "R1", "R2" } do
				local ok, room = Codec.tryDecode(legacy(v), F.limits)
				assert(ok, `{v}: {room}`)
				T.expect(room.name).toBe("Old Room")
				T.expect(room.items[1].colors.body).toBe("#ABCDEF")
				T.expect(room.items[1].materials.body.wood).toBe("oak")
				T.expect(room.items[1].cell.z).toBe(4)
				T.expect(room.items[1].rotation).toBe(2)
				T.expect(room.items[1].placedAt).toBe(1.5)
				T.expect(room.items[1].angle).toBe(nil)
				T.expect(room.canvases[1].pixels[1][2]).toBe(1000)
				T.expect(room.windows).toBe(nil)
				-- and it re-encodes into the current form losslessly
				diff(Codec.decode(Codec.encode(room), F.limits), room, v)
			end
		end)
		T.it("placedAt is kept to the millisecond as a delta from the previous item", function()
			local room = State.new(3, "square_small", "M", F.templates.square_small)
			local times = { 1732800000.125, 1732799999.5, 0.1 + 0.2, 1e-9, 1732800000.1234567 }
			local want = { 1732800000.125, 1732799999.5, 0.3, 0, 1732800000.123 }
			for i, t in times do
				room.items[i] = {
					uid = i,
					itemId = "crate",
					surface = "floor",
					cell = { x = i * 4, y = 0, z = 0 },
					rotation = 0,
					colors = {},
					materials = {},
					placedAt = t,
				}
			end
			room.nextUid, room.itemCount = 6, 5
			local d = Codec.decode(Codec.encode(room))
			for i in times do
				T.expect(d.items[i].placedAt).toBe(want[i])
			end
		end)
	end)

	T.describe("Room.Compress", function()
		T.it("round-trips random and repetitive byte strings", function()
			seed = 9
			for trial = 1, 40 do
				local n = rand(3000)
				local parts = {}
				for _ = 1, n do
					table.insert(parts, string.char(if trial % 2 == 0 then rand(256) else 97 + rand(3)))
				end
				local s = table.concat(parts)
				local p = Compress.pack(s)
				T.expect(Compress.unpack(p, #s)).toBe(s)
				T.expect(string.find(p, "[^A-Za-z0-9_-]")).toBe(nil)
			end
			-- KwKwK case
			T.expect(Compress.unpack(Compress.pack(string.rep("ab", 500)), 1000)).toBe(string.rep("ab", 500))
		end)
		T.it("decompression is bounded: wrong lengths, truncation, garbage and bombs fail fast", function()
			local s = string.rep("abcabcabd", 2000)
			local p = Compress.pack(s)
			T.expect(#p < #s / 4).toBe(true)
			T.expect((pcall(Compress.unpack, p, #s - 1))).toBe(false) -- declared too short
			T.expect((pcall(Compress.unpack, p, #s + 1))).toBe(false) -- declared too long
			T.expect((pcall(Compress.unpack, string.sub(p, 1, #p - 3), #s))).toBe(false)
			T.expect((pcall(Compress.unpack, p .. "A", #s))).toBe(false)
			T.expect((pcall(Compress.unpack, "!!!!", 10))).toBe(false)
			T.expect((pcall(Compress.unpack, p, 10 ^ 9))).toBe(false) -- over MAX_RAW
			-- a highly repetitive "bomb" cannot claim more than the cap
			local bomb = Compress.pack(string.rep("a", 200000))
			T.expect((pcall(Compress.unpack, bomb, 200000, 1000))).toBe(false)
		end)
		T.it("fuzz: mutated Z3 / R3 strings never crash the decoder and stay fast", function()
			seed = 11
			local room = wave3Room(hex)
			local t0 = os.clock()
			local worst = 0
			for _, form in { "compressed", "raw" } do
				local s = Codec.encode(room, { form = form })
				for _ = 1, 150 do
					local m = s
					local kind = rand(4)
					local at = rand(#m) + 1
					if kind == 0 then
						m = string.sub(m, 1, at - 1) .. string.char(33 + rand(90)) .. string.sub(m, at + 1)
					elseif kind == 1 then
						m = string.sub(m, 1, at)
					elseif kind == 2 then
						m = string.sub(m, 1, 2) .. u(rand(2 ^ 30)) .. string.sub(m, 4)
					else
						m = string.sub(m, 1, at) .. string.sub(m, at + 1 + rand(40))
					end
					local t1 = os.clock()
					local ok = pcall(Codec.tryDecode, m, F.limits)
					worst = math.max(worst, os.clock() - t1)
					T.expect(ok).toBe(true) -- tryDecode itself never throws
				end
			end
			print(`    [fuzz] codec R3/Z3: slowest mutated decode {math.floor(worst * 1e4) / 10} ms`)
			T.expect(worst < 0.25).toBe(true)
			T.expect(os.clock() - t0 < 20).toBe(true)
		end)
	end)
end
