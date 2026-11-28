--!strict
--[[
	Bots — TEST-ONLY driver that fills a Studio play-test with fake builders
	and voters so the full round loop can be exercised alone.

	Enabled only when BOTH hold:
	  * RunService:IsStudio()
	  * workspace has attribute "SpruceUpBots" (true => data/round.json bots.count
	    bots; a number => that many bots)
	It never runs in a live server.

	Bots are plain tables { UserId = -n, Name, DisplayName, isBot = true } that
	join the Round service like players. Each round they:
	  Intermission  cast (and sometimes change) a theme vote
	  Build         place random catalog items through Room/Commands.place +
	                Room:apply (the real, validated path; rejects are fine)
	                `bots.leaveDuringBuild` bots leave mid-build and
	                `bots.lateJoinDuringBuild` new bots join late (spectate)
	  Tour          vote 1–5 stars on every non-own slot after >= 4 s dwell
	                through Scoring:submitVoteAs(bot, { token, stars }) when the
	                Scoring service provides it (interface request)
	  Results       print a one-line summary
	Every cross-service call is pcall-guarded.
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Services = require(script.Parent.Parent:WaitForChild("Services")) :: any

local Bots = { Priority = 95 }

local random = Random.new()
local bots: { [number]: any } = {}
local nextBotId = 0
local themeVoted: { [number]: boolean } = {}
local placed: { [number]: number } = {}
local starVoted: { [string]: boolean } = {}
local buildPlan: { leaveAt: { [number]: number }, joinAt: { number } } = { leaveAt = {}, joinAt = {} }

local function tryService(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

local function enabled(): boolean
	return RunService:IsStudio()
		and workspace:GetAttribute("SpruceUpBots") ~= nil
		and workspace:GetAttribute("SpruceUpBots") ~= false
end

local function addBot(round: any): any
	nextBotId += 1
	local bot = {
		UserId = -nextBotId,
		Name = `Bot{nextBotId}`,
		DisplayName = `Bot {nextBotId}`,
		isBot = true,
	}
	bots[bot.UserId] = bot
	round:addParticipant(bot)
	return bot
end

local function removeBot(round: any, bot: any)
	bots[bot.UserId] = nil
	round:removeParticipant(bot)
end

local function loadCommands(): any
	local roomFolder = Shared:FindFirstChild("Room")
	local m = roomFolder and roomFolder:FindFirstChild("Commands")
	return if m then (require :: any)(m) else nil
end

-- Item ids that would help with a twist card (empty = no preference).
local function idsForCard(card: any, items: { [string]: any }): { string }
	local check = card and card.check
	local out = {}
	if type(check) ~= "table" then
		return out
	end
	for id, def in items do
		if table.find(def.surfaces, "floor") then
			local hit = false
			if check.type == "tag" then
				hit = table.find(def.tags or {}, check.tag) ~= nil
					or ((def.themeTags or {})[check.tag] or 0) > 0
			elseif check.type == "category" then
				hit = def.category == check.category
			elseif check.type == "count" then
				hit = (check.itemId == nil or id == check.itemId)
					and (check.family == nil or def.family == check.family)
			end
			if hit then
				table.insert(out, id)
			end
		end
	end
	table.sort(out)
	return out
end

local cardFor: { [number]: any } = {}

local function placeRandomItem(bot: any)
	local room = tryService("Room")
	local Commands = loadCommands()
	if room == nil or Commands == nil or type(room.apply) ~= "function" then
		return
	end
	local state = room:getRoomByUserId(bot.UserId)
	if state == nil then
		return
	end
	local items = Config.items()
	local ids = {}
	local card = cardFor[bot.UserId]
	if card ~= nil and random:NextInteger(1, 2) == 1 then
		ids = idsForCard(card, items)
	end
	if #ids == 0 then
		for id, def in items do
			if table.find(def.surfaces, "floor") then
				table.insert(ids, id)
			end
		end
	end
	if #ids == 0 then
		return
	end
	table.sort(ids)
	local template = Config.templates()[state.templateId]
	local cmd = Commands.place({
		itemId = ids[random:NextInteger(1, #ids)],
		surface = "floor",
		cell = { x = random:NextInteger(2, 38), y = 0, z = random:NextInteger(2, 38) },
		rotation = random:NextInteger(0, 3),
	}, {
		catalog = {
			get = function(_: any, id: string): any
				return items[id]
			end,
		},
		template = template,
		limits = Config.get("limits"),
		now = os.clock,
	})
	local res = room:apply(bot, cmd)
	local check = card and card.check
	if
		type(res) == "table"
		and res.ok
		and res.uid
		and type(check) == "table"
		and check.type == "color_hue"
	then
		local def = items[(state.items[res.uid] or {}).itemId or ""]
		local slot = def and def.colorSlots and def.colorSlots[1]
		if slot and type(Commands.setSlot) == "function" then
			local from, to = check.hueFrom % 360, check.hueTo % 360
			if to < from then
				to += 360 -- band wraps over red
			end
			local hue = ((from + to) / 2) % 360
			local c = Color3.fromHSV(hue / 360, 0.7, 0.8)
			room:apply(
				bot,
				Commands.setSlot({ uid = res.uid, slot = slot, color = "#" .. string.upper(c:ToHex()) }, {
					catalog = {
						get = function(_: any, id: string): any
							return items[id]
						end,
					},
					template = template,
					limits = Config.get("limits"),
				})
			)
		end
	end
end

local function onPhase(_round: any, info: any)
	local cfg = Config.get("round")
	local botCfg = cfg.bots or {}
	if info.phase == "Intermission" then
		table.clear(themeVoted)
		table.clear(placed)
		table.clear(cardFor)
	elseif info.phase == "Build" or info.phase == "Practice" then
		buildPlan = { leaveAt = {}, joinAt = {} }
		local list = {}
		for id in bots do
			table.insert(list, id)
		end
		for _ = 1, math.min(botCfg.leaveDuringBuild or 0, #list) do
			local id = table.remove(list, random:NextInteger(1, #list)) :: number
			buildPlan.leaveAt[id] = info.startedAt
				+ random:NextNumber(0.2, 0.8) * (info.endsAt - info.startedAt)
		end
		for _ = 1, botCfg.lateJoinDuringBuild or 0 do
			table.insert(
				buildPlan.joinAt,
				info.startedAt + random:NextNumber(0.2, 0.8) * (info.endsAt - info.startedAt)
			)
		end
	elseif info.phase == "Results" then
		local n = 0
		for _ in bots do
			n += 1
		end
		print(`[Bots] round {info.roundId} finished ({info.mode}); bots present: {n}`)
	end
end

local function step(round: any, now: number)
	local phase = round:getPhase()
	local botCfg = Config.get("round").bots or {}
	if phase == "Intermission" then
		for id, bot in bots do
			if not themeVoted[id] or random:NextInteger(1, 30) == 1 then
				themeVoted[id] = true
				round:voteTheme(bot, random:NextInteger(1, 3))
				if type(round.voteVariant) == "function" then
					round:voteVariant(bot, random:NextInteger(1, 3))
				end
			end
		end
	elseif phase == "Build" or phase == "Practice" then
		for id, at in buildPlan.leaveAt do
			if now >= at and bots[id] then
				buildPlan.leaveAt[id] = nil
				removeBot(round, bots[id])
			end
		end
		for i = #buildPlan.joinAt, 1, -1 do
			if now >= buildPlan.joinAt[i] then
				table.remove(buildPlan.joinAt, i)
				addBot(round)
			end
		end
		if type(round.getTwistCardFor) == "function" then
			for id in bots do
				if cardFor[id] == nil then
					cardFor[id] = round:getTwistCardFor(id) -- full card (server only)
				end
			end
		end
		for id, bot in bots do
			if (placed[id] or 0) < (botCfg.placementsPerBot or 10) and random:NextInteger(1, 4) == 1 then
				placed[id] = (placed[id] or 0) + 1
				local ok, err = pcall(placeRandomItem, bot)
				if not ok then
					warn("[Bots] place failed: " .. tostring(err))
				end
			end
		end
	elseif phase == "Tour" then
		local scoring = tryService("Scoring")
		if scoring == nil or type(scoring.submitVoteAs) ~= "function" then
			return
		end
		for id, bot in bots do
			local slots = round:getTourFor(id) or {}
			for _, s in slots do
				local key = s.token
				if not s.isOwn and not starVoted[key] and now >= s.startsAt + 4 and now < s.endsAt then
					starVoted[key] = true
					local ok, err = pcall(scoring.submitVoteAs, scoring, bot, {
						token = s.token,
						stars = random:NextInteger(1, 5),
					})
					if not ok then
						warn("[Bots] vote failed: " .. tostring(err))
					end
				end
			end
		end
	end
end

function Bots:Init() end

function Bots:Start()
	if not enabled() then
		return
	end
	local round = tryService("Round")
	if round == nil then
		warn("[Bots] Round service missing; bots disabled")
		return
	end
	local attr = workspace:GetAttribute("SpruceUpBots")
	local count = if type(attr) == "number"
		then math.clamp(math.floor(attr), 0, 30)
		else ((Config.get("round").bots or {}).count or 7)
	warn(`[Bots] TEST MODE: adding {count} bots`)
	for _ = 1, count do
		addBot(round)
	end
	round.PhaseChanged:connect(function(info: any)
		local ok, err = pcall(onPhase, round, info)
		if not ok then
			warn("[Bots] " .. tostring(err))
		end
	end)
	while true do
		local ok, err = pcall(step, round, round:now())
		if not ok then
			warn("[Bots] " .. tostring(err))
		end
		task.wait(1)
	end
end

return Bots
