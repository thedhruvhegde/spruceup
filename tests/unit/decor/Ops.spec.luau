--!strict
local Ops = require("../../../src/shared/Decor/Ops")
local Canvas = require("../../../src/shared/Decor/Canvas")
local Walls = require("../../../src/shared/Decor/Walls")
local Finishes = require("../../../src/shared/Decor/Finishes")
local Config = require("../../../src/shared/Config")

local LAMP = {
	id = "lamp",
	light = {
		kind = "point",
		defaultColor = "#FFB25A",
		defaultBrightness = 1.2,
		defaultRange = 10,
		castsShadows = false,
	},
}

return function(T)
	Config.setSource(nil)
	local decor = Config.get("decor")
	local limits = Config.get("limits")
	local stamps = Canvas.loadStamps(Config.stamps(), 32, 16)

	local function newRoom(): any
		return {
			templateId = "square_small",
			size = "M",
			tweaks = {},
			items = {
				[1] = { uid = 1, itemId = "lamp", surface = "floor" },
				[2] = { uid = 2, itemId = "sofa", surface = "floor" },
			},
			walls = {},
			floor = Finishes.defaultFloor(decor.finishes),
			ambient = { timeOfDay = 14, preset = "custom" },
			canvases = {},
			pipes = {},
			nextUid = 10,
			lightCount = 1,
		}
	end
	local function ctx(room: any): Ops.Ctx
		return {
			decor = decor,
			limits = limits,
			stamps = stamps,
			catalog = { lamp = LAMP, sofa = { id = "sofa" } },
			geometry = Walls.resolve(room, nil, Config.templates(), limits),
		}
	end
	local function paint(wallIndex: number, x: number): any
		return { wallIndex = wallIndex, op = "paint", pixels = { { x, 0, 3 } } }
	end

	T.describe("Decor.Ops", function()
		T.it("creates, edits, caps, empties and undoes canvases", function()
			local room = newRoom()
			local ok, reason, undo = Ops.canvas(room, paint(1, 4), ctx(room))
			assert(ok, reason)
			T.expect(#room.canvases).toBe(1)
			local c = room.canvases[1]
			local geo = assert(ctx(room).geometry, "Ops:63")
			local wall = assert(geo.walls[1], "Ops:64")
			assert(
				Walls.rectFits(wall, Walls.canvasRect(c.origin, c.scale, 32, limits.gridUnitStuds), 0),
				"placed on real wall area"
			)
			-- second op on the same wall edits the same canvas
			assert(
				Ops.canvas(
					room,
					{ wallIndex = 1, op = "stamp", stampId = "heart", at = { 16, 16 } },
					ctx(room)
				)
			)
			T.expect(#room.canvases).toBe(1)
			T.expect(
				(
					Ops.canvas(
						room,
						{ wallIndex = 1, op = "stamp", stampId = "nope", at = { 1, 1 } },
						ctx(room)
					)
				)
			)
				.toBe(false)
			-- fill to cover the whole canvas, then undo restores the previous state
			local before = room.canvases
			local okF, _, undoF =
				Ops.canvas(room, { wallIndex = 1, op = "fill", at = { 0, 31 }, paletteIndex = 5 }, ctx(room))
			assert(okF, "Ops:92")
			assert(undoF, "Ops:93")(room)
			T.expect(room.canvases).toBe(before)
			-- cap
			for w = 2, 4 do
				assert(Ops.canvas(room, paint(w, 1), ctx(room)))
			end
			T.expect(#room.canvases).toBe(limits.maxCanvasesPerRoom)
			T.expect(select(2, Ops.canvas(room, paint(9, 1), ctx(room)))).toBe("no_wall")
			-- clear removes and frees a slot
			assert(Ops.canvas(room, { wallIndex = 2, op = "clear" }, ctx(room)))
			T.expect(#room.canvases).toBe(3)
			T.expect(select(2, Ops.canvas(room, { wallIndex = 2, op = "clear" }, ctx(room))))
				.toBe("no_canvas")
			-- first undo returns to empty
			local fresh = newRoom()
			local _, _, u = Ops.canvas(fresh, paint(1, 4), ctx(fresh))
			assert(u, "Ops:109")(fresh)
			T.expect(#fresh.canvases).toBe(0)
			assert(undo, "Ops:111")
		end)

		T.it("rejects oversize batches and edits to hidden canvases", function()
			local room = newRoom()
			local px = {}
			for i = 1, 65 do
				px[i] = { i % 32, i // 32, 1 }
			end
			T.expect(select(2, Ops.canvas(room, { wallIndex = 1, op = "paint", pixels = px }, ctx(room))))
				.toBe("too_many_pixels")
			T.expect(#room.canvases).toBe(0)
			assert(Ops.canvas(room, paint(1, 4), ctx(room)))
			room.canvases[1].hidden = true
			T.expect(select(2, Ops.canvas(room, paint(1, 5), ctx(room)))).toBe("canvas_hidden")
			assert(Ops.canvas(room, { wallIndex = 1, op = "clear" }, ctx(room)))
		end)

		T.it("sets lights with clamping and undo; rejects non-lights", function()
			local room = newRoom()
			local ok, _, undo, uid =
				Ops.setLight(room, { uid = 1, color = "#ff0000", brightness = 9, range = 50 }, ctx(room))
			assert(ok, "Ops:133")
			T.expect(uid).toBe(1)
			T.expect(room.items[1].light.brightness).toBe(5)
			T.expect(room.items[1].light.range).toBe(30)
			assert(undo, "Ops:137")(room)
			T.expect(room.items[1].light).toBe(nil)
			T.expect(
				select(
					2,
					Ops.setLight(room, { uid = 2, color = "#ff0000", brightness = 1, range = 5 }, ctx(room))
				)
			).toBe("not_a_light")
			T.expect(
				select(
					2,
					Ops.setLight(room, { uid = 99, color = "#ff0000", brightness = 1, range = 5 }, ctx(room))
				)
			).toBe("no_item")
		end)

		T.it("ambient presets retint lights and undo restores them", function()
			local room = newRoom()
			local ok, _, undo = Ops.setAmbient(room, { timeOfDay = 21, preset = "neon" }, ctx(room))
			assert(ok, "Ops:156")
			T.expect(room.items[1].light.color).toBe("#FF3FD1")
			assert(undo, "Ops:158")(room)
			T.expect(room.items[1].light).toBe(nil)
			T.expect(room.ambient.preset).toBe("custom")
		end)

		T.it("wall and floor finishes validate wall index and undo", function()
			local room = newRoom()
			local f = Finishes.defaultWall(decor.finishes)
			f.paint = "#123456"
			local ok, _, undo = Ops.setWallFinish(room, { wallIndex = 2, finish = f }, ctx(room))
			assert(ok, "Ops:168")
			T.expect(room.walls[2].paint).toBe("#123456")
			assert(undo, "Ops:170")(room)
			T.expect(room.walls[2]).toBe(nil)
			T.expect(select(2, Ops.setWallFinish(room, { wallIndex = 7, finish = f }, ctx(room))))
				.toBe("no_wall")
			local fl = Finishes.defaultFloor(decor.finishes)
			fl.style = "tiles"
			assert(Ops.setFloorFinish(room, { finish = fl }, ctx(room)))
			T.expect(room.floor.material.material).toBe("tile")
		end)

		T.it("pipe ops allocate uids from the room and undo", function()
			local room = newRoom()
			local seg =
				{ kind = "straight", cell = { x = 4, y = 0, z = 4 }, rotation = { 0, 0, 1 }, length = 4 }
			local ok, reason, undo, uid = Ops.pipe(room, { op = "add", segment = seg }, ctx(room))
			assert(ok, reason)
			T.expect(uid).toBe(10)
			T.expect(room.nextUid).toBe(12)
			T.expect(room.pipes[1].anchored).toBe(true)
			local bounds = Ops.pipeBounds(assert(ctx(room).geometry, "Ops:189"), limits)
			T.expect(bounds.ceilingY).toBe(24)
			assert(undo, "Ops:191")(room)
			T.expect(#room.pipes).toBe(0)
			T.expect(select(2, Ops.pipe(room, { op = "remove" }, ctx(room)))).toBe("bad_request")
		end)
	end)
end
