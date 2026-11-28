--!strict
--[[
	Fuzz: Room/Codec.
	  C1  random valid rooms (op sequences on the real catalog + random names,
	      finishes, ambient, canvases) round-trip exactly and stay < 20 KB
	  C2  random byte strings, and mutations of valid encodings (byte flips,
	      truncation, splices, huge varints, repeated sections), never crash
	      tryDecode, finish quickly, and decode only to bounded rooms
	  C3  decoding is idempotent: decode(encode(decode(s))) == decode(s)
]]
local Gen = require("./Gen")
local Config = require("../../src/shared/Config")
local Catalog = require("../../src/shared/Catalog")
local Commands = require("../../src/shared/Room/Commands")
local History = require("../../src/shared/Room/History")
local State = require("../../src/shared/Room/State")
local Codec = require("../../src/shared/Room/Codec")
local Geometry = require("../../src/shared/Room/Geometry")
local Canvas = require("../../src/shared/Decor/Canvas")

type Rng = Gen.Rng

local catalog = Catalog.new(Config.items())
local limits = Config.get("limits")
local templates = Config.templates()
local tids = {}
for id in templates do
	table.insert(tids, id)
end
table.sort(tids)
local floor = {}
for _, d in catalog:all() do
	if table.find(d.surfaces, "floor") then
		table.insert(floor, d.id)
	end
end
table.sort(floor)

local NAMES = {
	"",
	"My Room",
	"🌸 cozy 🌸",
	string.rep("x", 40),
	"a\0b",
	'"quoted" \\ back',
	"R1R1R1",
	"日本語の部屋",
}

local function randomRoom(r: Rng): any
	local tid = r.pick(tids)
	local t = templates[tid]
	local room = State.new(r.int(1, 2 ^ 40), tid, "M", t)
	room.name = r.pick(NAMES)
	local h = History.new(30)
	local deps = {
		catalog = catalog,
		template = t,
		limits = limits,
		now = function()
			return r.int(0, 2 ^ 31)
		end,
	}
	local geo = Geometry.cached(t, "M", room.tweaks, limits)
	local b = geo.bounds
	for _ = 1, r.int(0, 40) do
		h:execute(
			room,
			Commands.place({
				itemId = r.pick(floor),
				surface = "floor",
				cell = {
					x = r.int(math.floor(b.minX), math.floor(b.maxX)),
					y = 0,
					z = r.int(math.floor(b.minZ), math.floor(b.maxZ)),
				},
				rotation = r.int(0, 3),
			}, deps)
		)
	end
	for _, uid in State.sortedUids(room) do
		if r.chance(0.3) then
			h:execute(room, Commands.setSlot({ uid = uid, slot = "body", color = Gen.hex(r) }, deps))
		end
	end
	room.ambient = {
		timeOfDay = r.int(6, 22),
		preset = r.pick({ "cozy", "bright", "moody", "neon", "candlelit", "custom" }),
	}
	room.floor.color = Gen.hex(r)
	for i in room.walls do
		if r.chance(0.5) then
			room.walls[i].paint = Gen.hex(r)
			room.walls[i].pattern = r.pick({ "plain", "stripes", "damask", "geometric", "floral", "checker" })
		end
	end
	for wi = 1, r.int(0, limits.maxCanvasesPerRoom) do
		local g = Canvas.new(limits.canvasSize)
		for _ = 1, r.int(0, 300) do
			g.px[r.int(1, #g.px)] = r.int(0, limits.canvasPaletteSize)
		end
		table.insert(room.canvases, {
			wallIndex = wi,
			origin = { r.int(0, 10), r.int(0, 10) },
			scale = r.pick(limits.canvasScales),
			pixels = Canvas.encode(g),
			hidden = r.chance(0.1),
		})
	end
	return room
end

local function boundedRoom(room: any): (boolean, string?)
	local n = 0
	for _ in room.items do
		n += 1
	end
	if n > 2000 then
		return false, `decoded {n} items`
	end
	if #room.canvases > 64 then
		return false, `decoded {#room.canvases} canvases`
	end
	return true, nil
end

local function mutate(r: Rng, s: string): string
	local kind = r.int(1, 7)
	if #s == 0 then
		return Gen.randomBytes(r, r.int(1, 64))
	end
	local i = r.int(1, #s)
	if kind == 1 then
		return string.sub(s, 1, i - 1) .. string.char(r.int(0, 255)) .. string.sub(s, i + 1)
	elseif kind == 2 then
		return string.sub(s, 1, i)
	elseif kind == 3 then
		return string.sub(s, 1, i) .. Gen.randomBytes(r, r.int(1, 32)) .. string.sub(s, i + 1)
	elseif kind == 4 then
		-- a run of continuation digits = enormous varint
		return string.sub(s, 1, i) .. string.rep("z", r.int(5, 400)) .. string.sub(s, i + 1)
	elseif kind == 5 then
		local j = r.int(i, #s)
		return string.sub(s, 1, j) .. string.rep(string.sub(s, i, j), r.int(2, 50)) .. string.sub(s, j + 1)
	elseif kind == 6 then
		return string.sub(s, 1, i - 1) .. string.sub(s, i + 1)
	end
	return "R1" .. string.sub(s, i)
end

return function(T: any)
	T.describe("fuzz: Room/Codec", function()
		T.it("C1: random rooms round-trip exactly and stay under 20 KB", function()
			local worst = 0
			local fail = Gen.forAll("codec-roundtrip", Gen.n(120), function(r, _)
				local room = randomRoom(r)
				local s = Codec.encode(room)
				worst = math.max(worst, #s)
				if #s > limits.serializedRoomMaxBytes then
					return false, `encoded {#s} bytes`
				end
				local ok, back = Codec.tryDecode(s, limits)
				if not ok then
					return false, "decode failed: " .. tostring(back)
				end
				if not State.equal(back, room) then
					return false, "round-trip changed the room"
				end
				return true
			end)
			print(`    [fuzz] codec: worst random room {worst} bytes`)
			T.expect(fail).toBe(nil)
		end)

		T.it("C2/C3: malicious strings never crash, stay fast and decode only to bounded rooms", function()
			local seeds = {}
			local r0 = Gen.rng(Gen.SEED)
			for _ = 1, 8 do
				table.insert(seeds, Codec.encode(randomRoom(r0)))
			end
			local slowest = 0
			local fail = Gen.forAll("codec-malicious", Gen.n(1500), function(r, _)
				local s
				if r.chance(0.2) then
					s = (if r.chance(0.5) then "R1" else "") .. Gen.randomBytes(r, r.int(0, 2000))
				else
					s = r.pick(seeds)
					for _ = 1, r.int(1, 4) do
						s = mutate(r, s)
					end
				end
				local t0 = os.clock()
				local ok, room = Codec.tryDecode(s, limits)
				local dt = os.clock() - t0
				slowest = math.max(slowest, dt)
				if dt > 0.25 then
					return false, `decode of {#s} bytes took {dt} s`
				end
				if ok then
					local good, why = boundedRoom(room)
					if not good then
						return false, why
					end
					local again = Codec.encode(room)
					local ok2, room2 = Codec.tryDecode(again, limits)
					if not ok2 or not State.equal(room, room2) then
						return false, "decode is not idempotent for an accepted mutated string"
					end
				end
				return true
			end)
			print(string.format("    [fuzz] codec: slowest malicious decode %.1f ms", slowest * 1000))
			T.expect(fail).toBe(nil)
		end)
	end)
end
