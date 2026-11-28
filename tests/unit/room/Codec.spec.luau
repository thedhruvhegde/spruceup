--!strict
local F = require("../placement/Fixtures")
local Codec = require("../../../src/shared/Room/Codec")
local State = require("../../../src/shared/Room/State")

local seed = 12345
local function rand(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed % n
end
local function hex(): string
	return string.format("#%02X%02X%02X", rand(256), rand(256), rand(256))
end

local IDS = {
	"sofa_round_cozy_velvet",
	"bookshelf_tall_walnut",
	"armchair_wingback_plaid",
	"table_lamp_mushroom",
	"potted_monstera_large",
	"rug_persian_runner",
	"poster_frame_landscape",
	"candle_cluster",
}

local function bigRoom(): any
	local room = State.new(123456789, "loft_mezzanine", "L", F.templates.loft_mezzanine)
	room.name = "The Wizard's Study ✨"
	room.tweaks = {
		wallLengthDeltas = { [2] = 4, [4] = -2 },
		ceilingHeight = 48,
		doorOffset = 10,
		windows = { { kind = "window", wallIndex = 3, offset = 18, width = 12, height = 10, sill = 26 } },
	}
	for uid = 1, 150 do
		local isLight = uid <= 12
		local surface = ({ "floor", "wall", "ceiling", "mount" })[(uid % 4) + 1]
		local it: any = {
			uid = uid,
			itemId = IDS[(uid % #IDS) + 1] .. (if uid % 3 == 0 then "_alt" else ""),
			surface = surface,
			cell = { x = rand(120) - 20, y = rand(40), z = rand(120) - 20 },
			rotation = rand(4),
			colors = { frame = hex(), cushion = hex(), legs = hex() },
			materials = {
				frame = { material = "wood", wood = "walnut" },
				legs = { material = "metal" },
			},
			placedAt = rand(240000) / 1000,
		}
		if surface == "wall" then
			it.wallIndex = (uid % 4) + 1
		elseif surface == "mount" then
			it.parentUid = uid - 1
			it.mountPoint = "seat_left"
		end
		if isLight then
			it.light = { color = hex(), brightness = rand(50) / 10, range = 2 + rand(28) }
		end
		room.items[uid] = it
	end
	room.nextUid = 151
	room.itemCount = 150
	room.lightCount = 12
	for i = 1, 4 do
		room.walls[i] = {
			paint = hex(),
			pattern = "damask",
			patternColor = hex(),
			patternScale = 1.25,
			wainscoting = i % 2 == 0,
			wainscotColor = if i % 2 == 0 then hex() else nil,
			baseboard = true,
			crownMolding = i == 3,
		}
	end
	room.floor = { style = "herringbone", color = "#8B5A2B", material = { material = "wood", wood = "oak" } }
	room.ambient = { timeOfDay = 19.5, preset = "cozy" }
	-- worst case: every pixel differs from its neighbour (1024 runs per canvas)
	for c = 1, 4 do
		local pixels = {}
		local last = -1
		for _ = 1, 1024 do
			local idx = rand(17)
			if idx == last then
				idx = (idx + 1) % 17
			end
			last = idx
			table.insert(pixels, { idx, 1 })
		end
		table.insert(
			room.canvases,
			{ wallIndex = c, origin = { 4, 6 }, scale = 0.125, pixels = pixels, hidden = c == 4 }
		)
	end
	for p = 1, 2 do
		local segs = {}
		for s = 1, 20 do
			table.insert(segs, {
				uid = 1000 + p * 100 + s,
				kind = if s % 2 == 0 then "straight" else "elbow",
				cell = { x = s, y = p, z = 3 },
				rotation = { rand(4), rand(4), rand(4) },
				length = if s % 2 == 0 then 4 else nil,
			})
		end
		table.insert(room.pipes, {
			id = 900 + p,
			segments = segs,
			finish = { material = "metal" },
			color = "#B87333",
			anchored = p == 1,
		})
	end
	room.submittedAt = 1732800000.123
	return room
end

return function(T)
	T.describe("Room.Codec", function()
		T.it("round-trips an empty room exactly", function()
			local room = F.room()
			local s = Codec.encode(room)
			T.expect(State.equal(Codec.decode(s), room)).toBe(true)
		end)

		T.it("round-trips a full 150-item / 12-light / 4-canvas room under 20 KB", function()
			local room = bigRoom()
			local s = Codec.encode(room)
			local back = Codec.decode(s)
			T.expect(State.equal(back, room)).toBe(true)
			assert(#s < F.limits.serializedRoomMaxBytes, `encoded size {#s} bytes`)
			print(`    [codec] worst-case room = {#s} bytes`)
			-- re-encoding is stable
			T.expect(Codec.encode(back)).toBe(s)
		end)

		T.it("keeps odd numbers exact", function()
			local room = F.room()
			room.ownerUserId = -4
			room.ambient.timeOfDay = 0.1 + 0.2
			room.submittedAt = 2 ^ 45 + 0.5
			local back = Codec.decode(Codec.encode(room))
			T.expect(back.ambient.timeOfDay).toBe(0.1 + 0.2)
			T.expect(back.ownerUserId).toBe(-4)
			T.expect(back.submittedAt).toBe(2 ^ 45 + 0.5)
		end)

		T.it("rejects invalid canvas runs and clamps hostile light values", function()
			local room = F.room()
			table.insert(room.canvases, {
				wallIndex = 1,
				origin = { 0, 0 },
				scale = 0.25,
				pixels = { { 3, 0 }, { 40, 2 } },
				hidden = false,
			})
			T.expect((Codec.tryDecode(Codec.encode(room)))).toBe(false)
			local lit = F.room()
			lit.items[1] = {
				uid = 1,
				itemId = "lamp",
				surface = "floor",
				cell = { x = 1, y = 0, z = 1 },
				rotation = 0,
				colors = {},
				materials = {},
				light = { color = "#FFFFFF", brightness = 9, range = 1 },
				placedAt = 0,
			}
			lit.itemCount, lit.lightCount, lit.nextUid = 1, 1, 2
			local back = Codec.decode(Codec.encode(lit), F.limits)
			T.expect(back.items[1].light.brightness).toBe(F.limits.lightBrightness[2])
			T.expect(back.items[1].light.range).toBe(F.limits.lightRange[1])
			local badRot = State.clone(lit)
			badRot.items[1].rotation = 7
			T.expect((Codec.tryDecode(Codec.encode(badRot)))).toBe(false)
		end)

		T.it("rejects malformed input", function()
			local s = Codec.encode(F.room())
			T.expect((Codec.tryDecode("garbage"))).toBe(false)
			T.expect((Codec.tryDecode(string.sub(s, 1, #s - 3)))).toBe(false)
			T.expect((Codec.tryDecode(s .. "0"))).toBe(false)
			T.expect((Codec.tryDecode(s))).toBe(true)
		end)
	end)
end
