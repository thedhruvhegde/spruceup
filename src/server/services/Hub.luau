--!strict
--[[
	Hub service — builds the procedural lobby plaza, the plot surroundings and
	the tour stage set from anchored Parts. Every placement decision is in the
	pure Shared/Visuals/HubLayout (tested); this file only instantiates and
	keeps the live boards up to date.

	  workspace.SpruceHub        plaza: lawn, podium stage + spotlight rig,
	                             theme billboard (prompt + timer), Hall of Fame
	                             gallery wall, leaderboard boards, Competitive /
	                             Freeplay portals (ProximityPrompts with attribute
	                             SpruceMode; the client calls Round's SetMode),
	                             fountain, benches, planters, lamp posts + string
	                             lights, trees, SpawnLocation
	  workspace.SprucePlots      garden island / path / hedge / fence around each
	                             plot in use, sized from Room:getGeometry (built on
	                             Room.Changed, rebuilt only when the footprint changes)
	  workspace.SpruceStageSet   floor, curtains and spotlight towers around each of
	                             the 4 tour stage slots (data/ui.json tour.stageOrigin)

	Live data: Round.PhaseChanged + Round:getContext() (billboard), Round.RoundEnded
	(gallery: filtered room names from the result), Leaderboard:getTop() (boards).
	Players with no room are walked back to the plaza at Intermission.
	Everything is anchored, CanTouch off, decorative parts CanQuery/CanCollide off
	and small parts cast no shadow. Decorative lights carry the tag
	SpruceHubLight (the client World controller turns them off on the low tier).
]]
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local HubLayout = require(Shared:WaitForChild("Visuals"):WaitForChild("HubLayout")) :: any
local Grade = require(Shared:WaitForChild("Visuals"):WaitForChild("Grade")) :: any
local Services = require(script.Parent.Parent:WaitForChild("Services")) :: any

local Hub = { Priority = 90 }

local cfg: any = nil
local hubModel: Model? = nil
local plotsFolder: Folder? = nil
local stageFolder: Folder? = nil
local spawnPart: BasePart? = nil
local billboard: any = nil
local galleryPanels: { [number]: any } = {}
local boardPanels: { [number]: any } = {}
local galleryEntries: { any } = {}
local plotBuilt: { [string]: { key: string, model: Model } } = {}
local phaseInfo: any = nil
local partCount = 0

local FONT = Enum.Font.FredokaOne
local BODY = Enum.Font.Gotham

local PHASE_LINES: { [string]: string } = {
	Intermission = "Vote for the next theme!",
	Briefing = "Get ready...",
	Build = "Now building",
	Lockout = "Pencils down!",
	Tour = "Room tour",
	Results = "And the winners are...",
	Practice = "Practice round",
	Freeplay = "Freeplay",
}

local function tryService(name: string): any
	local ok, s = pcall(Services.get, name)
	return if ok then s else nil
end

local function c3(hex: string): Color3
	local r, g, b = Grade.toRGB(hex)
	return Color3.new(r, g, b)
end

local function material(name: string?): Enum.Material
	local ok, m = pcall(function()
		return (Enum.Material :: any)[name or "SmoothPlastic"]
	end)
	return if ok and m then m else Enum.Material.SmoothPlastic
end

local function v3(t: { number }): Vector3
	return Vector3.new(t[1], t[2], t[3])
end

-- ------------------------------------------------------------------ parts

local function groupFolder(root: Instance, name: string): Instance
	local f = root:FindFirstChild(name)
	if f == nil then
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = root
	end
	return f :: Instance
end

local function makePart(p: any, offset: Vector3, parent: Instance): BasePart
	local part: Part = if p.marker == "spawn"
		then Instance.new("SpawnLocation") :: any
		else Instance.new("Part")
	part.Name = p.name
	part.Anchored = true
	part.Shape = (Enum.PartType :: any)[p.shape] or Enum.PartType.Block
	part.Size = v3(p.size)
	local pos = v3(p.pos) + offset
	if p.look then
		local target = v3(p.look) + offset
		part.CFrame = if (target - pos).Magnitude > 0.01 then CFrame.lookAt(pos, target) else CFrame.new(pos)
	else
		local r = p.rot or { 0, 0, 0 }
		part.CFrame = CFrame.new(pos) * CFrame.fromOrientation(math.rad(r[1]), math.rad(r[2]), math.rad(r[3]))
	end
	part.Color = c3(p.color or "#FFFFFF")
	part.Material = material(p.material)
	part.Transparency = p.transparency or 0
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	local solid = p.collide ~= false
	part.CanCollide = solid
	part.CanQuery = solid
	part.CanTouch = p.marker == "spawn"
	local big = math.max(p.size[1], p.size[2], p.size[3]) >= 3
	part.CastShadow = big and solid and p.material ~= "Neon" and (p.transparency or 0) < 0.5
	if p.light then
		local l = p.light
		local light: any
		if l.kind == "Spot" then
			light = Instance.new("SpotLight")
			light.Angle = l.angle or 45
			light.Face = (Enum.NormalId :: any)[l.face or "Front"]
		elseif l.kind == "Surface" then
			light = Instance.new("SurfaceLight")
			light.Face = (Enum.NormalId :: any)[l.face or "Front"]
		else
			light = Instance.new("PointLight")
		end
		light.Color = c3(l.color or "#FFFFFF")
		light.Brightness = l.brightness or 1
		light.Range = l.range or 12
		light.Shadows = false
		light.Parent = part
	end
	if p.tag then
		CollectionService:AddTag(part, p.tag)
	end
	if p.marker == "spawn" then
		local s = part :: any
		s.Neutral = true
		s.Duration = 0
		s.AllowTeamChangeOnTouch = false
		spawnPart = part
	end
	part.Parent = groupFolder(parent, p.group or "Misc")
	partCount += 1
	return part
end

-- ------------------------------------------------------------------ surface guis

local function surfaceGui(part: BasePart, pps: number?): SurfaceGui
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Front
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = pps or 20
	g.LightInfluence = 0
	g.Brightness = 1.3
	g.MaxDistance = 260
	g.Parent = part
	return g
end

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.TextColor3 = Color3.new(1, 1, 1)
	t.Font = BODY
	t.TextScaled = true
	t.TextWrapped = true
	for k, v in props do
		(t :: any)[k] = v
	end
	t.Parent = parent
	return t
end

local function decorateSign(part: BasePart, data: any)
	local g = surfaceGui(part, 24)
	label(g, {
		Size = UDim2.fromScale(0.92, 0.8),
		Position = UDim2.fromScale(0.04, 0.1),
		Text = tostring(data.text or ""),
		Font = FONT,
		TextColor3 = if data.color then c3(data.color) else Color3.new(1, 1, 1),
	})
end

local function decorateBillboard(part: BasePart)
	local g = surfaceGui(part, 20)
	local pal = cfg.hub.palette
	billboard = {
		phase = label(g, {
			Size = UDim2.fromScale(0.9, 0.14),
			Position = UDim2.fromScale(0.05, 0.06),
			Text = "Welcome to Spruce Up!",
			Font = FONT,
			TextColor3 = c3(pal.accentSoft),
		}),
		title = label(g, {
			Size = UDim2.fromScale(0.9, 0.3),
			Position = UDim2.fromScale(0.05, 0.22),
			Text = "Spruce Up",
			Font = FONT,
		}),
		blurb = label(g, {
			Size = UDim2.fromScale(0.86, 0.14),
			Position = UDim2.fromScale(0.07, 0.54),
			Text = "Design a room, tour everyone's, vote kindly.",
			TextColor3 = c3(pal.trim),
		}),
		timer = label(g, {
			Size = UDim2.fromScale(0.5, 0.22),
			Position = UDim2.fromScale(0.25, 0.72),
			Text = "",
			Font = FONT,
			TextColor3 = c3(pal.gold),
		}),
	}
end

local function decoratePanel(part: BasePart, kind: string, index: number)
	local g = surfaceGui(part, 24)
	local pal = cfg.hub.palette
	if kind == "gallery" then
		galleryPanels[index] = {
			rank = label(g, {
				Size = UDim2.fromScale(0.9, 0.22),
				Position = UDim2.fromScale(0.05, 0.06),
				Text = "",
				Font = FONT,
				TextColor3 = c3(pal.gold),
			}),
			name = label(g, {
				Size = UDim2.fromScale(0.9, 0.34),
				Position = UDim2.fromScale(0.05, 0.3),
				Text = "Your room here?",
				Font = FONT,
			}),
			theme = label(g, {
				Size = UDim2.fromScale(0.9, 0.18),
				Position = UDim2.fromScale(0.05, 0.68),
				Text = "Win a round to hang in the Hall of Fame",
				TextColor3 = c3(pal.trim),
			}),
		}
	else
		local rows = {}
		local title = label(g, {
			Size = UDim2.fromScale(0.9, 0.1),
			Position = UDim2.fromScale(0.05, 0.03),
			Text = if index == 1 then "Most wins this week" else "Best average score",
			Font = FONT,
			TextColor3 = c3(pal.gold),
		})
		for r = 1, 10 do
			rows[r] = label(g, {
				Size = UDim2.fromScale(0.9, 0.075),
				Position = UDim2.fromScale(0.05, 0.15 + (r - 1) * 0.083),
				Text = if r == 1 then "No rounds yet. Be the first!" else "",
				TextXAlignment = Enum.TextXAlignment.Left,
			})
		end
		boardPanels[index] = { title = title, rows = rows }
	end
end

local function decoratePortal(part: BasePart, data: any)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = data.action or ("Enter " .. tostring(data.label))
	prompt.ObjectText = data.label or data.mode
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("SpruceMode", data.mode)
	prompt.Parent = part
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Rate = 5
	pe.Lifetime = NumberRange.new(1.2, 2)
	pe.Speed = NumberRange.new(0.5, 1.5)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.LightEmission = 1
	pe.Size = NumberSequence.new(0.4, 0)
	pe.Color = ColorSequence.new(part.Color)
	pe.Parent = part
end

local function decorateSpray(part: BasePart)
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Rate = 22
	pe.Lifetime = NumberRange.new(0.8, 1.1)
	pe.Speed = NumberRange.new(8, 10)
	pe.SpreadAngle = Vector2.new(12, 12)
	pe.Acceleration = Vector3.new(0, -24, 0)
	pe.EmissionDirection = Enum.NormalId.Top
	pe.LightEmission = 0.3
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0.8) })
	pe.Transparency =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	pe.Color = ColorSequence.new(Color3.fromRGB(220, 245, 255))
	pe.Parent = part
	CollectionService:AddTag(part, "SpruceHubFx")
end

local function decorate(part: BasePart, p: any)
	local ok, err = pcall(function()
		if p.marker == "billboard" then
			decorateBillboard(part)
		elseif p.marker == "gallery" or p.marker == "leaderboard" then
			decoratePanel(part, p.marker, p.data.index)
		elseif p.marker == "portal" then
			decoratePortal(part, p.data)
		elseif p.marker == "sign" then
			decorateSign(part, p.data)
		elseif p.marker == "spray" then
			decorateSpray(part)
		end
	end)
	if not ok then
		warn("[Hub] decorate " .. tostring(p.marker) .. ": " .. tostring(err))
	end
end

local function buildLayout(layout: any, offset: Vector3, parent: Instance)
	for _, p in layout.pieces do
		local part = makePart(p, offset, parent)
		if p.marker then
			decorate(part, p)
		end
	end
end

-- ------------------------------------------------------------------ builders

local function buildHub()
	local m = Instance.new("Model")
	m.Name = "SpruceHub"
	local layout = HubLayout.hub(cfg.hub)
	buildLayout(layout, Vector3.zero, m)
	m.Parent = Workspace
	hubModel = m
	if partCount > cfg.hub.maxParts then
		warn(`[Hub] plaza uses {partCount} parts (budget {cfg.hub.maxParts})`)
	end
end

local function buildStages()
	local f = Instance.new("Folder")
	f.Name = "SpruceStageSet"
	local ok, ui = pcall(Config.get, "ui")
	if not ok or not (ui.tour and ui.tour.stageOrigin) then
		return
	end
	local layout = HubLayout.tourStage(cfg.hub.tourStage)
	local o = ui.tour.stageOrigin
	for i = 0, cfg.hub.tourStage.count - 1 do
		local stage = Instance.new("Folder")
		stage.Name = "Stage" .. i
		buildLayout(layout, Vector3.new(o[1] + i * ui.tour.stageSpacing, o[2], o[3]), stage)
		stage.Parent = f
	end
	f.Parent = Workspace
	stageFolder = f
end

local function refreshPlot(userId: number)
	local Room = tryService("Room")
	if not Room then
		return
	end
	local okO, origin = pcall(Room.getPlotOrigin, Room, userId)
	local okG, geo = pcall(Room.getGeometry, Room, userId)
	if not (okO and okG and origin and geo and geo.bounds) then
		return
	end
	local lim = Config.get("limits")
	local u = lim.gridUnitStuds or 0.5
	local b = geo.bounds
	local bounds = { minX = b.minX * u, maxX = b.maxX * u, minZ = b.minZ * u, maxZ = b.maxZ * u }
	local p = origin.Position
	local plotKey =
		string.format("%d_%d_%d", math.floor(p.X + 0.5), math.floor(p.Y + 0.5), math.floor(p.Z + 0.5))
	local key = string.format("%.1f_%.1f_%.1f_%.1f", bounds.minX, bounds.maxX, bounds.minZ, bounds.maxZ)
	local existing = plotBuilt[plotKey]
	if existing and existing.key == key and existing.model.Parent then
		return
	end
	if existing then
		existing.model:Destroy()
	end
	if plotsFolder == nil then
		local f = Instance.new("Folder")
		f.Name = "SprucePlots"
		f.Parent = Workspace
		plotsFolder = f
	end
	local m = Instance.new("Model")
	m.Name = "Plot_" .. plotKey -- position-based: no owner id (blind tour, D-003)
	buildLayout(HubLayout.plot(bounds, cfg.hub.plots), p, m)
	m.Parent = plotsFolder
	plotBuilt[plotKey] = { key = key, model = m }
end

-- ------------------------------------------------------------------ live boards

local function themeTitle(theme: any): (string?, string?)
	if type(theme) == "table" then
		return theme.title, theme.blurb
	elseif type(theme) == "string" then
		local ok, themes = pcall(Config.themes)
		local t = ok and themes[theme]
		if t then
			return t.title, t.blurb
		end
	end
	return nil, nil
end

local function clock(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

local function updateBillboard()
	if billboard == nil then
		return
	end
	local Round = tryService("Round")
	local ctx: any = nil
	if Round then
		local ok, c = pcall(Round.getContext, Round)
		if ok then
			ctx = c
		end
	end
	local phase = (phaseInfo and phaseInfo.phase) or (ctx and ctx.phase) or "Intermission"
	billboard.phase.Text = PHASE_LINES[phase] or phase
	local title, blurb = themeTitle(ctx and ctx.theme)
	local showTheme = title ~= nil and phase ~= "Intermission"
	billboard.title.Text = if showTheme then title :: string else "Spruce Up"
	billboard.blurb.Text = if showTheme
		then (blurb or "")
		else "Step into a portal: Compete for the podium, or Freeplay at your own pace."
	local endsAt = phaseInfo and phaseInfo.endsAt
	if type(endsAt) == "number" and endsAt > 0 then
		billboard.timer.Text = clock(endsAt - Workspace:GetServerTimeNow())
	else
		billboard.timer.Text = ""
	end
end

local function updateGallery()
	for i, panel in galleryPanels do
		local e = galleryEntries[i]
		if e then
			panel.rank.Text = e.rankText
			panel.name.Text = e.name
			panel.theme.Text = e.theme
		end
	end
end

local function onRoundEnded(result: any)
	if type(result) ~= "table" or type(result.entries) ~= "table" or #result.entries == 0 then
		return
	end
	if result.mode == "Practice" then
		return
	end
	local title = themeTitle(result.themeId) or "A Spruce Up round"
	local e = result.entries[1]
	table.insert(galleryEntries, 1, {
		rankText = "Winner",
		name = if type(e.roomName) == "string" then e.roomName else "A lovely room",
		theme = string.format("%s  -  %d pts", title, math.floor((e.finalScore or 0) + 0.5)),
	})
	while #galleryEntries > cfg.hub.gallery.frames do
		table.remove(galleryEntries)
	end
	updateGallery()
end

local function updateBoards()
	local LB = tryService("Leaderboard")
	if not LB then
		return
	end
	local ok, top = pcall(LB.getTop, LB)
	if not ok or type(top) ~= "table" or type(top.entries) ~= "table" or #top.entries == 0 then
		return
	end
	local byWins = table.clone(top.entries)
	table.sort(byWins, function(a: any, b: any)
		return (a.wins or 0) > (b.wins or 0)
	end)
	local byAvg = table.clone(top.entries)
	table.sort(byAvg, function(a: any, b: any)
		return (a.avgScore or 0) > (b.avgScore or 0)
	end)
	local lists = { byWins, byAvg }
	for i, panel in boardPanels do
		local list = lists[i] or byWins
		for r, row in panel.rows do
			local e = list[r]
			if e then
				local stat = if i == 1 then `{e.wins or 0} wins` else `{e.avgScore or 0} avg`
				row.Text = `{r}. {tostring(e.name or "Builder")}  -  {stat}`
			else
				row.Text = ""
			end
		end
	end
end

-- ------------------------------------------------------------------ lifecycle

local function returnToPlaza()
	local Room = tryService("Room")
	if not (Room and spawnPart) then
		return
	end
	local spawnCf = (spawnPart :: BasePart).CFrame
	for _, player in Players:GetPlayers() do
		local okR, room = pcall(Room.getRoom, Room, player)
		local ch = player.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if okR and room == nil and root and root:IsA("BasePart") then
			if (root.Position - spawnCf.Position).Magnitude > cfg.hub.plazaRadius * 1.5 then
				local jitter = Vector3.new(math.random(-3, 3), 4, math.random(-3, 3))
				pcall(function()
					(ch :: Model):PivotTo(CFrame.new(spawnCf.Position + jitter))
				end)
			end
		end
	end
end

function Hub:Init()
	cfg = Config.get("visuals")
end

function Hub:Start()
	local ok, err = pcall(buildHub)
	if not ok then
		warn("[Hub] plaza build failed: " .. tostring(err))
	end
	ok, err = pcall(buildStages)
	if not ok then
		warn("[Hub] stage build failed: " .. tostring(err))
	end

	local Room = tryService("Room")
	if Room and Room.Changed then
		Room.Changed:connect(function(userId: number)
			local okP, e = pcall(refreshPlot, userId)
			if not okP then
				warn("[Hub] plot: " .. tostring(e))
			end
		end)
	end
	local Round = tryService("Round")
	if Round and Round.PhaseChanged then
		Round.PhaseChanged:connect(function(info: any)
			phaseInfo = info
			updateBillboard()
			if type(info) == "table" and info.phase == "Intermission" then
				task.defer(returnToPlaza)
			end
		end)
		Round.RoundEnded:connect(function(result: any)
			pcall(onRoundEnded, result)
		end)
	end
	task.spawn(function()
		while true do
			pcall(updateBillboard)
			task.wait(cfg.hub.billboardSeconds or 1)
		end
	end)
	task.spawn(function()
		while true do
			pcall(updateBoards)
			task.wait(cfg.hub.leaderboardSeconds or 60)
		end
	end)
end

-- Extras for other services / tooling.
function Hub:getSpawnCFrame(): CFrame?
	return if spawnPart then (spawnPart :: BasePart).CFrame + Vector3.new(0, 3, 0) else nil
end

function Hub:getStageCFrame(): CFrame?
	local m = hubModel
	local stage = m and m:FindFirstChild("Stage")
	local ped = stage and stage:FindFirstChild("Pedestal")
	return if ped and ped:IsA("BasePart") then ped.CFrame + Vector3.new(0, 3, 0) else nil
end

function Hub:getStageSet(): Folder?
	return stageFolder
end

function Hub:getPartCount(): number
	return partCount
end

return Hub
