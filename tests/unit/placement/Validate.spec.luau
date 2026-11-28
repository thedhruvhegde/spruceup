--!strict
local F = require("./Fixtures")
local Validate = require("../../../src/shared/Placement/Validate")
local Commands = require("../../../src/shared/Room/Commands")
local History = require("../../../src/shared/Room/History")

return function(T)
	local function deps(templateId: string?, owns: any?): any
		return {
			catalog = F.catalog,
			template = F.templates[templateId or "square_small"],
			limits = F.limits,
			owns = owns,
		}
	end
	local function place(room: any, req: any, templateId: string?): (boolean, string?, number?)
		return Commands.place(req, deps(templateId)).apply(room)
	end
	local function check(room: any, req: any, templateId: string?, ctx: any?): (boolean, string?)
		return Validate.place(room, req, F.catalog, F.templates[templateId or "square_small"], F.limits, ctx)
	end
	local function reasonOf(room: any, req: any, templateId: string?, ctx: any?): string?
		local _, reason = check(room, req, templateId, ctx)
		return reason
	end

	T.describe("Placement.Validate", function()
		T.describe("floor overlap & bounds", function()
			T.it("accepts a free cell and rejects overlapping footprints", function()
				local room = F.room()
				T.expect((place(room, F.req("crate", 10, 10)))).toBe(true)
				T.expect(reasonOf(room, F.req("crate", 12, 12))).toBe("overlap")
				T.expect((check(room, F.req("crate", 14, 10)))).toBe(true) -- touching edge is fine
			end)
			T.it("rejects footprints leaving the square room", function()
				local room = F.room()
				T.expect(reasonOf(room, F.req("crate", 37, 10))).toBe("out_of_bounds")
				T.expect(reasonOf(room, F.req("crate", -1, 10))).toBe("out_of_bounds")
				T.expect((check(room, F.req("crate", 36, 36)))).toBe(true)
			end)
			T.it("respects the concave corner of the L-shape", function()
				local room = F.room("l_shape")
				T.expect(reasonOf(room, F.req("crate", 30, 30), "l_shape")).toBe("out_of_bounds")
				T.expect((check(room, F.req("crate", 10, 30), "l_shape"))).toBe(true)
				T.expect((check(room, F.req("crate", 30, 10), "l_shape"))).toBe(true)
				T.expect(reasonOf(room, F.req("crate", 22, 22), "l_shape")).toBe("out_of_bounds")
				T.expect((check(room, F.req("crate", 20, 20), "l_shape"))).toBe(true)
			end)
			T.it("follows the diagonal walls of the round tower", function()
				local room = F.room("round_tower")
				T.expect(reasonOf(room, F.req("crate", 0, 0), "round_tower")).toBe("out_of_bounds")
				T.expect((check(room, F.req("crate", 18, 18), "round_tower"))).toBe(true)
				T.expect((check(room, F.req("crate", 1, 18), "round_tower"))).toBe(true)
				T.expect(reasonOf(room, F.req("crate", 1, 10), "round_tower")).toBe("out_of_bounds")
				T.expect(reasonOf(room, F.req("crate", 33, 3), "round_tower")).toBe("out_of_bounds")
			end)
		end)

		T.describe("rotation", function()
			T.it("swaps the footprint on odd quarter turns", function()
				local room = F.room()
				-- sofa is 12x6 grid; at x=30 it only fits turned (6 wide)
				T.expect(reasonOf(room, F.req("sofa", 30, 10, { rotation = 2 }))).toBe("out_of_bounds")
				T.expect((check(room, F.req("sofa", 30, 10, { rotation = 3 })))).toBe(true)
				T.expect((check(room, F.req("sofa", 30, 10, { rotation = 1 })))).toBe(true)
			end)
			T.it("rejects rotations the item does not allow", function()
				local room = F.room()
				T.expect((check(room, F.req("bench", 10, 10, { rotation = 2 })))).toBe(true)
				T.expect(reasonOf(room, F.req("bench", 10, 10, { rotation = 1 }))).toBe("bad_rotation")
			end)
		end)

		T.describe("clearance", function()
			T.it("needs free space in front of the sofa", function()
				local room = F.room()
				-- rotation 0 faces -Z: front clearance (1.5 studs = 3 grid) at z-3..z-1
				T.expect(reasonOf(room, F.req("sofa", 10, 0))).toBe("clearance")
				T.expect((check(room, F.req("sofa", 24, 3)))).toBe(true) -- clear of the door (x 16..24)
				T.expect((place(room, F.req("sofa", 10, 20)))).toBe(true)
				T.expect(reasonOf(room, F.req("crate", 12, 17))).toBe("clearance")
				T.expect((check(room, F.req("crate", 12, 13)))).toBe(true)
			end)
			T.it("rejects a sofa whose clearance zone covers existing furniture", function()
				local room = F.room()
				T.expect((place(room, F.req("crate", 12, 15)))).toBe(true)
				T.expect(reasonOf(room, F.req("sofa", 10, 20))).toBe("clearance")
			end)
		end)

		T.describe("rugs", function()
			T.it("lets furniture stand on rugs but not rugs on rugs", function()
				local room = F.room()
				T.expect((place(room, F.req("rug", 10, 10)))).toBe(true)
				T.expect((check(room, F.req("crate", 11, 11)))).toBe(true)
				T.expect(reasonOf(room, F.req("rug", 12, 12))).toBe("overlap")
			end)
		end)

		T.describe("surfaces, catalog and ownership", function()
			T.it("rejects unknown items and wrong surfaces", function()
				local room = F.room()
				T.expect(reasonOf(room, F.req("nope", 1, 1))).toBe("unknown_item")
				T.expect(reasonOf(room, F.req("frame", 1, 1))).toBe("bad_surface")
			end)
			T.it("uses the injected owns() function", function()
				local room = F.room()
				local owns = function(id: string): boolean
					return F.items[id].unlock.type == "free"
				end
				T.expect(reasonOf(room, F.req("premium", 5, 5), nil, { owns = owns })).toBe("not_owned")
				T.expect((check(room, F.req("crate", 5, 5), nil, { owns = owns }))).toBe(true)
			end)
		end)

		T.describe("caps", function()
			T.it("enforces the item cap", function()
				local room = F.room()
				room.itemCount = F.limits.itemCap
				T.expect(reasonOf(room, F.req("crate", 5, 5))).toBe("item_cap")
			end)
			T.it("enforces the light cap only for lights", function()
				local room = F.room()
				room.lightCount = F.limits.lightCap
				T.expect(reasonOf(room, F.req("lamp", 5, 5))).toBe("light_cap")
				T.expect((check(room, F.req("crate", 5, 5)))).toBe(true)
			end)
			T.it("counts placed items and lights", function()
				local room = F.room()
				place(room, F.req("lamp", 5, 5))
				place(room, F.req("crate", 10, 10))
				T.expect(room.itemCount).toBe(2)
				T.expect(room.lightCount).toBe(1)
			end)
			T.it("reaches exactly 12 lights and 150 items through commands", function()
				local room = F.room("long_rect", "L")
				local d = deps("long_rect")
				local h = History.new(30)
				local lights = 0
				for i = 0, 11 do
					local ok = h:execute(
						room,
						Commands.place(
							F.req(
								"chandelier",
								(i % 6) * 6 + 2,
								math.floor(i / 6) * 6 + 2,
								{ surface = "ceiling" }
							),
							d
						)
					)
					if ok then
						lights += 1
					end
				end
				T.expect(lights).toBe(12)
				T.expect(reasonOf(room, F.req("lamp", 2, 30), "long_rect")).toBe("light_cap")
				-- fill the rest with 1x1 stands on a 2-grid lattice
				for x = 0, 78, 2 do
					for z = 0, 32, 2 do
						if room.itemCount < 150 then
							h:execute(room, Commands.place(F.req("stand", x, z), d))
						end
					end
				end
				T.expect(room.itemCount).toBe(150)
				T.expect(reasonOf(room, F.req("stand", 79, 33), "long_rect")).toBe("item_cap")
			end)
		end)

		T.describe("walls & openings", function()
			local function wreq(wall: number, x: number, y: number, o: any?): any
				local r = F.req("frame", x, 0, { surface = "wall", wallIndex = wall })
				r.cell = { x = x, y = y, z = 0 }
				if o then
					for k, v in o do
						r[k] = v
					end
				end
				return r
			end
			T.it("places along the wall and avoids the door", function()
				local room = F.room()
				T.expect((check(room, wreq(1, 2, 4)))).toBe(true)
				-- door on wall 1: offset 16, width 8, height 16
				T.expect(reasonOf(room, wreq(1, 17, 4))).toBe("opening")
				T.expect((check(room, wreq(1, 17, 17)))).toBe(true) -- above the door
				T.expect(reasonOf(room, wreq(1, 13, 4))).toBe("opening") -- 13..17 clips the door
				T.expect((check(room, wreq(1, 12, 4)))).toBe(true) -- 12..16 ends at the door edge
			end)
			T.it("avoids windows and respects wall length and height", function()
				local room = F.room()
				-- window on wall 3: offset 14, width 12, sill 8, height 8
				T.expect(reasonOf(room, wreq(3, 16, 10))).toBe("opening")
				T.expect((check(room, wreq(3, 16, 2)))).toBe(true) -- below the sill (2..6)
				T.expect(reasonOf(room, wreq(3, 37, 2))).toBe("out_of_bounds")
				T.expect(reasonOf(room, wreq(3, 2, 22))).toBe("out_of_bounds")
				T.expect(reasonOf(room, wreq(9, 2, 2))).toBe("bad_wall")
				T.expect(reasonOf(room, wreq(2, 2, 2, { rotation = 1 }))).toBe("bad_rotation")
			end)
			T.it("rejects overlapping wall items on the same wall only", function()
				local room = F.room()
				T.expect((place(room, wreq(2, 4, 4)))).toBe(true)
				T.expect(reasonOf(room, wreq(2, 6, 6))).toBe("overlap")
				T.expect((check(room, wreq(4, 6, 6)))).toBe(true)
			end)
			T.it("uses the sloped height on attic side walls", function()
				local room = F.room("attic_slanted")
				-- wall 2 runs z 0 -> 36, height 12 -> 36; frame is 4 grid tall
				T.expect((check(room, wreq(2, 2, 6), "attic_slanted"))).toBe(true)
				T.expect(reasonOf(room, wreq(2, 2, 10), "attic_slanted")).toBe("out_of_bounds")
				T.expect((check(room, wreq(2, 32, 28), "attic_slanted"))).toBe(true)
			end)
		end)

		T.describe("ceiling", function()
			T.it("places ceiling items without overlap", function()
				local room = F.room()
				local r = F.req("chandelier", 18, 18, { surface = "ceiling" })
				T.expect((place(room, r))).toBe(true)
				T.expect(reasonOf(room, F.req("chandelier", 20, 20, { surface = "ceiling" }))).toBe("overlap")
				T.expect(
					reasonOf(
						room,
						F.req("chandelier", 2, 2, { surface = "ceiling", cell = { x = 2, y = 3, z = 2 } })
					)
				).toBe("bad_level")
				-- a floor crate under the chandelier is fine
				T.expect((check(room, F.req("crate", 18, 18)))).toBe(true)
			end)
		end)

		T.describe("mounts", function()
			T.it("mounts compatible children on named points", function()
				local room = F.room()
				local _, _, sofa = place(room, F.req("sofa", 10, 20))
				local m = { surface = "mount", parentUid = sofa, mountPoint = "seat_left" }
				T.expect((place(room, F.req("pillow", 0, 0, m)))).toBe(true)
				T.expect(reasonOf(room, F.req("pillow", 0, 0, m))).toBe("mount_occupied")
				T.expect(
					(
						check(
							room,
							F.req(
								"pillow",
								0,
								0,
								{ surface = "mount", parentUid = sofa, mountPoint = "seat_right" }
							)
						)
					)
				).toBe(true)
				T.expect(
					reasonOf(
						room,
						F.req("pillow", 0, 0, { surface = "mount", parentUid = sofa, mountPoint = "nope" })
					)
				).toBe("no_mount_point")
				T.expect(
					reasonOf(
						room,
						F.req("pillow", 0, 0, { surface = "mount", parentUid = 999, mountPoint = "top" })
					)
				).toBe("no_parent")
				T.expect(
					reasonOf(
						room,
						F.req(
							"book",
							0,
							0,
							{ surface = "mount", parentUid = sofa, mountPoint = "seat_right" }
						)
					)
				).toBe("mount_incompatible")
			end)
			T.it("checks accepts tags and maxFootprint", function()
				local room = F.room()
				local _, _, desk = place(room, F.req("desk", 10, 10))
				local function on(id: string, point: string, rot: number?): any
					return F.req(
						id,
						0,
						0,
						{ surface = "mount", parentUid = desk, mountPoint = point, rotation = rot or 0 }
					)
				end
				T.expect((check(room, on("lamp", "top")))).toBe(true)
				T.expect(reasonOf(room, on("pillow", "top"))).toBe("mount_incompatible")
				T.expect(reasonOf(room, on("tome", "top"))).toBe("mount_too_big")
				T.expect((check(room, on("book", "top_right")))).toBe(true)
				T.expect((check(room, on("book", "top_right", 1)))).toBe(true)
				T.expect((check(room, on("book", "top")))).toBe(true) -- 1x0.5 fits 1x1
			end)
			T.it("mounted items never collide with floor footprints", function()
				local room = F.room()
				local _, _, desk = place(room, F.req("desk", 10, 10))
				T.expect(
					(
						place(
							room,
							F.req("lamp", 0, 0, { surface = "mount", parentUid = desk, mountPoint = "top" })
						)
					)
				).toBe(true)
				T.expect((check(room, F.req("crate", 0, 0)))).toBe(true)
			end)
			T.it("rejects cycles and over-deep chains", function()
				local room = F.room()
				local _, _, a = place(room, F.req("stand", 4, 4))
				local _, _, b = place(
					room,
					F.req("stand", 0, 0, { surface = "mount", parentUid = a, mountPoint = "top" })
				)
				local mv = {
					uid = a,
					surface = "mount",
					parentUid = b,
					mountPoint = "top",
					cell = { x = 0, y = 0, z = 0 },
					rotation = 0,
				}
				local _, why = Validate.move(room, mv :: any, F.catalog, F.templates.square_small, F.limits)
				T.expect(why).toBe("mount_cycle")
				local _, _, c = place(
					room,
					F.req("stand", 0, 0, { surface = "mount", parentUid = b, mountPoint = "top" })
				)
				local ok, _, d = place(
					room,
					F.req("stand", 0, 0, { surface = "mount", parentUid = c, mountPoint = "top" })
				)
				T.expect(ok).toBe(true)
				T.expect(
					reasonOf(
						room,
						F.req("stand", 0, 0, { surface = "mount", parentUid = d, mountPoint = "top" })
					)
				).toBe("mount_depth")
			end)
		end)

		T.describe("mezzanine & slanted ceilings", function()
			T.it("places on the mezzanine level only over the mezzanine", function()
				local room = F.room("loft_mezzanine")
				T.expect(
					(
						check(
							room,
							F.req("crate", 10, 30, { cell = { x = 10, y = 20, z = 30 } }),
							"loft_mezzanine"
						)
					)
				).toBe(true)
				T.expect(
					reasonOf(
						room,
						F.req("crate", 10, 5, { cell = { x = 10, y = 20, z = 5 } }),
						"loft_mezzanine"
					)
				).toBe("out_of_bounds")
				T.expect(
					reasonOf(
						room,
						F.req("crate", 10, 5, { cell = { x = 10, y = 7, z = 5 } }),
						"loft_mezzanine"
					)
				)
					.toBe("bad_level")
				T.expect(
					reasonOf(
						room,
						F.req("crate", 10, 5, { cell = { x = 10, y = 20, z = 5 } }),
						"square_small"
					)
				)
					.toBe("bad_level")
			end)
			T.it("limits height under the mezzanine and keeps the stairs clear", function()
				local room = F.room("loft_mezzanine")
				T.expect(reasonOf(room, F.req("tall", 10, 26), "loft_mezzanine")).toBe("too_tall")
				T.expect((check(room, F.req("tall", 10, 10), "loft_mezzanine"))).toBe(true)
				T.expect((check(room, F.req("crate", 10, 26), "loft_mezzanine"))).toBe(true)
				T.expect(reasonOf(room, F.req("crate", 41, 10), "loft_mezzanine")).toBe("out_of_bounds")
			end)
			T.it("blocks tall items under the low side of the attic", function()
				local room = F.room("attic_slanted")
				T.expect(reasonOf(room, F.req("tall", 10, 0), "attic_slanted")).toBe("too_tall")
				T.expect((check(room, F.req("tall", 10, 30), "attic_slanted"))).toBe(true)
			end)
		end)

		T.describe("move", function()
			T.it("ignores the moved item itself and rejects collisions", function()
				local room = F.room()
				local _, _, a = place(room, F.req("crate", 10, 10))
				place(room, F.req("crate", 20, 10))
				local function mv(x: number, z: number): any
					return { uid = a, surface = "floor", cell = { x = x, y = 0, z = z }, rotation = 0 }
				end
				T.expect((Validate.move(room, mv(11, 11), F.catalog, F.templates.square_small, F.limits)))
					.toBe(true)
				local _, why = Validate.move(room, mv(18, 10), F.catalog, F.templates.square_small, F.limits)
				T.expect(why).toBe("overlap")
				local _, why2 = Validate.move(
					room,
					{ uid = 77, surface = "floor", cell = { x = 1, y = 0, z = 1 }, rotation = 0 } :: any,
					F.catalog,
					F.templates.square_small,
					F.limits
				)
				T.expect(why2).toBe("unknown_uid")
			end)
		end)
	end)
end
