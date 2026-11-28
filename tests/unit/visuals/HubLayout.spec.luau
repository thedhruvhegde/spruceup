--!strict
local Config = require("../../../src/shared/Config")
local HubLayout = require("../../../src/shared/Visuals/HubLayout")

local function cfg(): any
	Config.setSource(nil)
	return Config.get("visuals").hub
end

local SOLID =
	{ stage = true, fountain = true, spawn = true, bench = true, planter = true, lamp = true, portal = true }

return function(T)
	T.describe("Visuals.HubLayout hub", function()
		T.it("stays inside the instance and light budgets", function()
			local c = cfg()
			local L = HubLayout.hub(c)
			assert(#L.pieces <= c.maxParts, "hub parts " .. #L.pieces)
			assert(L.lights <= c.maxLights, "hub lights " .. L.lights)
			T.expect(#L.pieces > 150).toBe(true) -- it is actually decorated
		end)
		T.it("has every required feature marker", function()
			local L = HubLayout.hub(cfg())
			local seen: { [string]: number } = {}
			for _, p in L.pieces do
				if p.marker then
					seen[p.marker] = (seen[p.marker] or 0) + 1
				end
			end
			T.expect(seen.spawn).toBe(1)
			T.expect(seen.billboard).toBe(1)
			T.expect(seen.portal).toBe(2)
			T.expect(seen.gallery).toBe(cfg().gallery.frames)
			T.expect(seen.leaderboard).toBe(cfg().leaderboards.boards)
			T.expect(seen.spray).toBe(1)
		end)
		T.it("portals carry the SetMode modes", function()
			local modes = {}
			for _, p in HubLayout.hub(cfg()).pieces do
				if p.marker == "portal" then
					modes[p.data.mode] = true
				end
			end
			T.expect(modes.Competitive).toBe(true)
			T.expect(modes.Freeplay).toBe(true)
		end)
		T.it("ground-level features don't overlap each other", function()
			local L = HubLayout.hub(cfg())
			local zs = {}
			for _, z in L.zones do
				if
					SOLID[z.name]
					or z.name == "Gallery"
					or z.name == "Leaderboards"
					or z.name == "billboardLeg"
					or z.name == "rigpost"
				then
					table.insert(zs, z)
				end
			end
			for i = 1, #zs do
				for j = i + 1, #zs do
					if HubLayout.overlaps(zs[i], zs[j]) then
						error(
							`{zs[i].name} overlaps {zs[j].name} at ({zs[i].minX},{zs[i].minZ}) / ({zs[j].minX},{zs[j].minZ})`
						)
					end
				end
			end
		end)
		T.it("plaza features sit inside the plaza; trees outside it", function()
			local c = cfg()
			for _, z in HubLayout.hub(c).zones do
				local x, zz = (z.minX + z.maxX) / 2, (z.minZ + z.maxZ) / 2
				local d = math.sqrt(x * x + zz * zz)
				if z.name == "tree" then
					assert(d > c.plazaRadius + 4, "tree inside plaza")
					assert(d + 4 < c.groundRadius, "tree off the lawn")
				else
					assert(d < c.plazaRadius, z.name .. " outside plaza")
				end
			end
		end)
		T.it("is clear of every Room plot and every tour stage", function()
			Config.setSource(nil)
			local c = cfg()
			local lim = Config.get("limits")
			local ui = Config.get("ui")
			local hubB = HubLayout.bounds(HubLayout.hub(c).pieces)
			local plotLayout = HubLayout.plot({ minX = 0, maxX = 100, minZ = 0, maxZ = 100 }, c.plots)
			local pb = HubLayout.bounds(plotLayout.pieces)
			for i = 0, c.plots.count - 1 do
				local ox = lim.plotOriginStuds[1] + i * lim.plotSpacingStuds
				local b = {
					min = {
						pb.min[1] + ox,
						pb.min[2] + lim.plotOriginStuds[2],
						pb.min[3] + lim.plotOriginStuds[3],
					},
					max = {
						pb.max[1] + ox,
						pb.max[2] + lim.plotOriginStuds[2],
						pb.max[3] + lim.plotOriginStuds[3],
					},
				}
				T.expect(HubLayout.overlaps(hubB, b)).toBe(false)
			end
			-- neighbouring plot surroundings don't touch (100-stud room, the biggest we expect)
			T.expect(pb.max[1] - pb.min[1] < lim.plotSpacingStuds).toBe(true)
			local sb = HubLayout.bounds(HubLayout.tourStage(c.tourStage).pieces)
			local o = ui.tour.stageOrigin
			for i = 0, c.tourStage.count - 1 do
				local ox = o[1] + i * ui.tour.stageSpacing
				local b = {
					min = { sb.min[1] + ox, sb.min[2] + o[2], sb.min[3] + o[3] },
					max = { sb.max[1] + ox, sb.max[2] + o[2], sb.max[3] + o[3] },
				}
				T.expect(HubLayout.overlaps(hubB, b)).toBe(false)
			end
			T.expect(sb.max[1] - sb.min[1] < ui.tour.stageSpacing).toBe(true)
		end)
	end)

	T.describe("Visuals.HubLayout plot + tour stage", function()
		T.it("plot surroundings sit outside the room footprint and below its floor", function()
			local c = cfg().plots
			local b = { minX = 0, maxX = 40, minZ = 0, maxZ = 30 }
			local L = HubLayout.plot(b, c)
			T.expect(#L.pieces < 80).toBe(true)
			for _, p in L.pieces do
				if p.group == "Island" then
					assert(p.pos[2] + p.size[2] / 2 <= c.groundTop + 1e-6, "island above floor")
				elseif p.group ~= "Island" then
					-- path, hedge, fence and flowers never intrude into the room
					local hx, hz = p.size[1] / 2, p.size[3] / 2
					local inside = p.pos[1] + hx > b.minX
						and p.pos[1] - hx < b.maxX
						and p.pos[3] + hz > b.minZ
						and p.pos[3] - hz < b.maxZ
					local longStrip = p.size[1] > 20 or p.size[3] > 20
					if inside and not longStrip then
						error(p.name .. " inside the room footprint")
					end
					if longStrip then
						-- strips run along the outside: their centre line is outside
						local outside = p.pos[1] < b.minX
							or p.pos[1] > b.maxX
							or p.pos[3] < b.minZ
							or p.pos[3] > b.maxZ
						assert(outside, p.name .. " strip crosses the room")
					end
				end
			end
		end)
		T.it("the fence leaves a gate gap", function()
			local c = cfg().plots
			local b = { minX = 0, maxX = 40, minZ = 0, maxZ = 30 }
			for _, p in HubLayout.plot(b, c).pieces do
				if p.name == "Post" and p.pos[3] < b.minZ then
					assert(math.abs(p.pos[1] - 20) >= c.gapWidth / 2, "post in the gate")
				end
			end
		end)
		T.it("tour stage has curtains, lit towers and a floor below the room", function()
			local c = cfg().tourStage
			local L = HubLayout.tourStage(c)
			local folds, spots = 0, 0
			for _, p in L.pieces do
				if p.name == "Fold" then
					folds += 1
				end
				if p.light and p.light.kind == "Spot" then
					spots += 1
				end
				if p.name == "Floor" then
					assert(p.pos[2] + p.size[2] / 2 <= c.groundTop + 1e-6, "stage floor too high")
				end
			end
			T.expect(folds).toBe(4 * c.folds)
			T.expect(spots).toBe(4)
			T.expect(#L.pieces < 80).toBe(true)
		end)
		T.it("facingYaw points a part's front where asked", function()
			local function front(yaw: number): (number, number)
				return -math.sin(math.rad(yaw)), -math.cos(math.rad(yaw))
			end
			for _, d in { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 0.6, -0.8 } } do
				local fx, fz = front(HubLayout.facingYaw(d[1], d[2]))
				assert(math.abs(fx - d[1]) < 1e-6 and math.abs(fz - d[2]) < 1e-6, "facing")
			end
		end)
	end)
end
