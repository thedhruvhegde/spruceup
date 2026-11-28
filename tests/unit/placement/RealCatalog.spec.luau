--!strict
-- Placement against the real catalog (data/items via Shared/Catalog).
local Config = require("../../../src/shared/Config")
local Catalog = require("../../../src/shared/Catalog")
local Validate = require("../../../src/shared/Placement/Validate")
local Commands = require("../../../src/shared/Room/Commands")
local History = require("../../../src/shared/Room/History")
local State = require("../../../src/shared/Room/State")
local Codec = require("../../../src/shared/Room/Codec")

return function(T)
	local catalog = Catalog.new(Config.items())
	local limits = Config.get("limits")
	local templates = Config.templates()

	T.describe("Placement with the real catalog", function()
		T.it("every item has a valid spot on one of its surfaces in a large room", function()
			local t = templates.long_rect
			local failures = {}
			for _, def in catalog:all() do
				local room = State.new(1, "long_rect", "L", t)
				local okAny = false
				local hasMountOnly = #def.surfaces == 1 and def.surfaces[1] == "mount"
				for _, s in def.surfaces do
					local req: any =
						{ itemId = def.id, surface = s, cell = { x = 20, y = 0, z = 12 }, rotation = 0 }
					if s == "wall" then
						req.wallIndex = 1
						req.cell = { x = 4, y = 2, z = 0 }
					end
					if s ~= "mount" and Validate.place(room, req, catalog, t, limits) then
						okAny = true
					end
				end
				if not okAny and not hasMountOnly then
					table.insert(failures, def.id)
				end
			end
			assert(#failures == 0, "no spot for: " .. table.concat(failures, ", "))
		end)

		T.it("mount-only items fit on at least one catalog parent", function()
			local t = templates.long_rect
			local parents = {}
			for _, def in catalog:all() do
				if #def.mountPoints > 0 and table.find(def.surfaces, "floor") then
					table.insert(parents, def)
				end
			end
			local failures = {}
			for _, def in catalog:all() do
				if #def.surfaces == 1 and def.surfaces[1] == "mount" then
					local found = false
					for _, p in parents do
						if found then
							break
						end
						local room = State.new(1, "long_rect", "L", t)
						local d = { catalog = catalog, template = t, limits = limits }
						local ok, _, puid = Commands.place({
							itemId = p.id,
							surface = "floor",
							cell = { x = 30, y = 0, z = 12 },
							rotation = 0,
						}, d).apply(room)
						if ok then
							for _, mp in p.mountPoints do
								local req = {
									itemId = def.id,
									surface = "mount",
									cell = { x = 0, y = 0, z = 0 },
									rotation = 0,
									parentUid = puid,
									mountPoint = mp.name,
								}
								if Validate.place(room, req, catalog, t, limits) then
									found = true
									break
								end
							end
						end
					end
					if not found then
						table.insert(failures, def.id)
					end
				end
			end
			if #failures > 0 then
				print(
					"    [placement] mount-only items without a compatible parent: "
						.. table.concat(failures, ", ")
				)
			end
			T.expect(#failures).toBe(0)
		end)

		T.it("a busy room of real items round-trips through the codec", function()
			local t = templates.long_rect
			local room = State.new(1, "long_rect", "L", t)
			local h = History.new(30)
			local d = { catalog = catalog, template = t, limits = limits }
			local x, z = 0, 0
			for _, def in catalog:all() do
				if table.find(def.surfaces, "floor") and room.itemCount < limits.itemCap then
					h:execute(
						room,
						Commands.place({
							itemId = def.id,
							surface = "floor",
							cell = { x = x, y = 0, z = z },
							rotation = 0,
						}, d)
					)
					x += 8
					if x > 72 then
						x, z = 0, z + 8
					end
				end
			end
			T.expect(room.itemCount > 10).toBe(true)
			T.expect(room.lightCount <= limits.lightCap).toBe(true)
			local s = Codec.encode(room)
			T.expect(State.equal(Codec.decode(s, limits), room)).toBe(true)
			local ok = Validate.checkRoom(room, catalog, t, limits)
			T.expect(ok).toBe(true)
		end)
	end)
end
