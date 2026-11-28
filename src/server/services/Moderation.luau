--!strict
--[[
	Moderation service (QA & Security). Brief §16.

	Public API (docs/CONVENTIONS.md):
	  Moderation:filterForBroadcast(text, fromUserId) -> string   yields; "" on any failure
	  Moderation:filteredRoomName(userId) -> string               yields; "Room #n" fallback
	  Moderation:trustTier(player | userId) -> number             0 = low trust
	  Moderation:isHidden(kind, id, viewerUserId?) -> boolean     kind: room | canvas | room_name
	  Moderation:canvasPolicy(authorUserId, viewerUserId?, context) -> { include, blur }
	  Moderation:noteFairJudgeFlag(userId) / :noteAnomalyFlag(userId)
	  Moderation:roundKey(ownerUserId) -> string  (id used by isHidden for current-round rooms)
	  Moderation.HiddenChanged: Signal(kind, id, scope, viewerUserId?)
	Remotes handled: Report, AdminHide, QuickEmote.
	Server-only admin hook: ServerStorage.ModerationAdmin (BindableFunction)
	  :Invoke("hide" | "unhide", kind, id) -> boolean
	Ids for isHidden: for current-round content use Moderation:roundKey(ownerUserId);
	for gallery rooms use "g:<galleryRoomId>".
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TextService = game:GetService("TextService")
local DataStoreService = game:GetService("DataStoreService")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local ModShared = Shared:WaitForChild("Moderation")
local Trust = require(ModShared:WaitForChild("Trust")) :: any
local Reports = require(ModShared:WaitForChild("Reports")) :: any
local Visibility = require(ModShared:WaitForChild("Visibility")) :: any
local FilterCache = require(ModShared:WaitForChild("FilterCache")) :: any
local GalleryRules = require(Shared:WaitForChild("Data"):WaitForChild("Gallery")) :: any

local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any

local Moderation = { Priority = 20 }
Moderation.HiddenChanged = Signal.new()

local cfg: any
local galleryCfg: any
local book: any
local cache: any
local admins: { [number]: boolean } = {}
local fairJudgeFlags: { [number]: number } = {}
local anomalyFlags: { [number]: number } = {}
local upheld: { [number]: number } = {}
local roomNumbers: { [number]: number } = {}
local nextRoomNumber = 0
local roundId = "0"
local phase = "Intermission"
local hiddenStore: DataStore? = nil

local function tryService(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

-- ------------------------------------------------------------------ text

function Moderation:filterForBroadcast(text: string, fromUserId: number): string
	if type(text) ~= "string" or text == "" or type(fromUserId) ~= "number" then
		return ""
	end
	local hit = cache:get(fromUserId, text, os.clock())
	if hit ~= nil then
		return hit
	end
	-- NOTE: FilterStringAsync throws when fromUserId is not in this server
	-- (docs note + staff reply, see docs/qa/notes.md). pcall => "".
	local ok, result = pcall(function()
		local filterResult =
			TextService:FilterStringAsync(text, fromUserId, Enum.TextFilterContext.PublicChat)
		return filterResult:GetNonChatStringForBroadcastAsync()
	end)
	if not ok or type(result) ~= "string" then
		return ""
	end
	cache:put(fromUserId, text, result, os.clock())
	return result
end

local function roomNumber(userId: number): number
	local n = roomNumbers[userId]
	if n == nil then
		nextRoomNumber += 1
		n = nextRoomNumber
		roomNumbers[userId] = n
	end
	return n
end

function Moderation:roundKey(ownerUserId: number): string
	return Reports.key("round", roundId, ownerUserId)
end

function Moderation:filteredRoomName(userId: number): string
	local fallback = Visibility.defaultRoomName(cfg.defaultRoomName, roomNumber(userId))
	if book:isServerHidden(self:roundKey(userId), "room_name") then
		return fallback
	end
	local Room = tryService("Room")
	if Room == nil then
		return fallback
	end
	local okRoom, room = pcall(Room.getRoomByUserId, Room, userId)
	if not okRoom or type(room) ~= "table" or type(room.name) ~= "string" or room.name == "" then
		return fallback
	end
	local raw = string.sub(room.name, 1, Config.get("limits").roomNameMaxLength or 40)
	local filtered = self:filterForBroadcast(raw, userId)
	-- An all-hashes result or empty result reads as broken UI; use the friendly default.
	if filtered == "" or string.match(filtered, "^[#%s]*$") then
		return fallback
	end
	return filtered
end

-- ------------------------------------------------------------------ trust

local function userIdOf(p: any): number?
	if typeof(p) == "Instance" and p:IsA("Player") then
		return (p :: Player).UserId
	elseif type(p) == "number" then
		return p
	end
	return nil
end

function Moderation:trustTier(p: Player | number): number
	local userId = userIdOf(p)
	if userId == nil then
		return 0
	end
	local player = if type(p) == "number" then Players:GetPlayerByUserId(p) else p :: Player
	local age = if player then player.AccountAge else 0
	local tier = Trust.compute({
		accountAgeDays = age,
		upheldReports = upheld[userId] or 0,
		fairJudgeFlags = fairJudgeFlags[userId] or 0,
		anomalyFlags = anomalyFlags[userId] or 0,
	}, cfg.trust)
	return tier
end

function Moderation:noteFairJudgeFlag(userId: number)
	fairJudgeFlags[userId] = (fairJudgeFlags[userId] or 0) + 1
end

function Moderation:noteAnomalyFlag(userId: number)
	anomalyFlags[userId] = (anomalyFlags[userId] or 0) + 1
end

-- ------------------------------------------------------------------ hiding

-- Gallery rooms are keyed by their normalised share code ("g:<CODE>"), so the
-- Report payload's galleryRoomId and Gallery's own lookups agree.
local function galleryKey(raw: string): string
	local okN, code = pcall(GalleryRules.normalizeCode, raw, galleryCfg.codeAlphabet, galleryCfg.codeLength)
	return Reports.key("gallery", if okN and type(code) == "string" then code else string.upper(raw))
end

local fetchedGallery: { [string]: boolean } = {}
local fetchedCount = 0

-- Persisted (cross-server) hides for one gallery key; loaded once per server, in the background.
local function ensureGalleryLoaded(key: string)
	if hiddenStore == nil or fetchedGallery[key] or fetchedCount > 5000 then
		return
	end
	fetchedGallery[key] = true
	fetchedCount += 1
	task.spawn(function()
		for _, kind in { "room", "canvas", "room_name" } do
			local ok, v = pcall(function()
				return (hiddenStore :: DataStore):GetAsync(kind .. "|" .. key)
			end)
			if ok and type(v) == "table" then
				book:hide(key, kind, tostring(v.by or "persisted"))
			end
		end
	end)
end

-- id: Moderation:roundKey(ownerUserId) for round content, "g:<code>" or a bare
-- share code for gallery rooms.
function Moderation:isHidden(kind: string, id: string, viewerUserId: number?): boolean
	if not Reports.isKind(kind) or type(id) ~= "string" or #id > 80 then
		return false
	end
	local key = id
	local prefix = string.sub(id, 1, 2)
	if prefix ~= "r:" and prefix ~= "g:" then
		key = galleryKey(id)
	end
	if string.sub(key, 1, 2) == "g:" then
		ensureGalleryLoaded(key)
	end
	return book:isHiddenFor(viewerUserId, key, kind)
end

function Moderation:canvasPolicy(authorUserId: number, viewerUserId: number?, context: string): any
	return Visibility.canvasPolicy({
		context = context,
		phase = phase,
		authorTier = self:trustTier(authorUserId),
		hidden = viewerUserId ~= authorUserId
			and (book:isHiddenFor(viewerUserId, self:roundKey(authorUserId), "canvas")),
		viewerIsAuthor = viewerUserId == authorUserId,
	}, cfg.canvas)
end

local function persistGlobal(id: string, kind: string, by: string?)
	if hiddenStore == nil or string.sub(id, 1, 2) ~= "g:" then
		return -- round content is ephemeral; only gallery hides persist across servers
	end
	task.spawn(function()
		pcall(function()
			local store = hiddenStore :: DataStore
			if by then
				store:SetAsync(kind .. "|" .. id, { by = by, at = os.time() })
			else
				store:RemoveAsync(kind .. "|" .. id)
			end
		end)
	end)
end

local function persistPersonal(player: Player)
	local Data = tryService("Data")
	if Data == nil then
		return
	end
	local list = {}
	for _, s in book:personalList(player.UserId) do
		if string.find(s, "|g:", 1, true) then -- round content is not worth persisting
			table.insert(list, s)
		end
	end
	while #list > cfg.reports.maxPersonalHidesPersisted do
		table.remove(list, 1)
	end
	pcall(Data.update, Data, player, function(profile: any)
		profile.moderation = profile.moderation or {}
		profile.moderation.hidden = list
	end)
end

-- alreadyMarked: the report book flagged it itself (threshold reached)
local function serverHide(kind: string, id: string, by: string, alreadyMarked: boolean?)
	if book:hide(id, kind, by) or alreadyMarked then
		Moderation.HiddenChanged:fire(kind, id, "server", nil)
		persistGlobal(id, kind, by)
		local T = tryService("Telemetry")
		if T then
			T:log("moderation_hide", { kind = kind, by = by, scope = "server" })
		end
	end
end

local function adminHide(kind: string, id: string, unhide: boolean?): boolean
	if not Reports.isKind(kind) or type(id) ~= "string" or #id > 80 then
		return false
	end
	if unhide then
		book:unhide(id, kind)
		persistGlobal(id, kind, nil)
		Moderation.HiddenChanged:fire(kind, id, "unhide", nil)
		return true
	end
	serverHide(kind, id, "admin")
	return true
end

-- Resolve a ReportRequest/AdminHide target to (id, authorUserId?, token?).
local function resolveTarget(player: Player, payload: any): (string?, number?, string?)
	if payload.token ~= nil and payload.galleryRoomId ~= nil then
		return nil, nil, nil
	end
	if payload.token ~= nil then
		local Round = tryService("Round")
		if Round == nil or Round.resolveToken == nil then
			return nil, nil, nil
		end
		local ok, info = pcall(Round.resolveToken, Round, player, payload.token)
		if not ok or type(info) ~= "table" or type(info.ownerUserId) ~= "number" then
			return nil, nil, nil
		end
		return Moderation:roundKey(info.ownerUserId), info.ownerUserId, payload.token
	end
	if payload.galleryRoomId ~= nil then
		local author: number? = nil
		local Gallery = tryService("Gallery")
		if Gallery and Gallery.authorOf then
			local ok, a = pcall(Gallery.authorOf, Gallery, payload.galleryRoomId)
			if ok and type(a) == "number" then
				author = a
			end
		end
		return galleryKey(payload.galleryRoomId), author, nil
	end
	return nil, nil, nil
end

local function onReport(player: Player, payload: any): any
	local id, author, token = resolveTarget(player, payload)
	if id == nil then
		return { ok = false, reason = "bad_target" }
	end
	local r = book:file(player.UserId, author, id, payload.target, Moderation:trustTier(player))
	if not r.accepted then
		return { ok = false, reason = r.reason }
	end
	Moderation.HiddenChanged:fire(payload.target, id, "personal", player.UserId)
	if r.newlyServerHidden then
		serverHide(payload.target, id, "reports", true)
	end
	task.spawn(persistPersonal, player)
	local T = tryService("Telemetry")
	if T then
		T:log(
			"report_filed",
			{ target = payload.target, reason = payload.reason, serverHidden = r.serverHidden }
		)
	end
	-- Echo the hide so the reporter's client removes it immediately.
	Net.fire("ContentHidden", player, {
		target = payload.target,
		token = token,
		galleryRoomId = payload.galleryRoomId,
		scope = "personal",
	})
	return {
		ok = true,
		hidden = { target = payload.target, token = token, galleryRoomId = payload.galleryRoomId },
	}
end

local function onAdminHide(player: Player, payload: any): any
	if not admins[player.UserId] then
		return { ok = false, reason = "forbidden" }
	end
	local id, author = resolveTarget(player, payload)
	if id == nil then
		return { ok = false, reason = "bad_target" }
	end
	adminHide(payload.target, id, payload.unhide)
	if author and not payload.unhide then
		upheld[author] = (upheld[author] or 0) + 1
	end
	return { ok = true }
end

local function onQuickEmote(player: Player, payload: any)
	if not Visibility.isQuickEmote(payload.emote, cfg.chat) then
		return
	end
	Net.fireAll("EmoteShown", { userId = player.UserId, emote = payload.emote })
end

-- ------------------------------------------------------------------ chat

local function isBuilder(player: Player): boolean
	local Round = tryService("Round")
	if Round == nil or Round.getContext == nil then
		return true -- fail closed: no chat in Build when the round context is unknown
	end
	local ok, ctx = pcall(Round.getContext, Round)
	if not ok or type(ctx) ~= "table" or type(ctx.builders) ~= "table" then
		return true
	end
	for _, p in ctx.builders do
		if p == player then
			return true
		end
	end
	return false
end

local function chatAllowedFor(player: Player): boolean
	return Visibility.chatAllowed(phase, isBuilder(player), cfg.chat)
end

-- Server-side enforcement: TextChannel.ShouldDeliverCallback (server-only,
-- documented). Returning false stops delivery to that recipient; the
-- sender's own client may still echo the message locally (devforum), which
-- is why ChatPolicy also tells the client UI to hide the input bar.
local function hookChannel(ch: Instance)
	if not ch:IsA("TextChannel") then
		return
	end
	pcall(function()
		(ch :: TextChannel).ShouldDeliverCallback = function(message: TextChatMessage, _recipient: TextSource)
			local src = message.TextSource
			if src == nil then
				return true
			end
			local sender = Players:GetPlayerByUserId(src.UserId)
			if sender == nil then
				return true
			end
			return chatAllowedFor(sender)
		end
	end)
end

local function broadcastChatPolicy()
	for _, p in Players:GetPlayers() do
		local allowed = chatAllowedFor(p)
		pcall(Net.fire, "ChatPolicy", p, { enabled = allowed })
		-- Best effort: also flip TextSource.CanSend for the default channels.
		pcall(function()
			local channels = TextChatService:FindFirstChild("TextChannels")
			if channels then
				for _, ch in channels:GetChildren() do
					local src = ch:FindFirstChild(tostring(p.UserId))
					if src and src:IsA("TextSource") then
						(src :: TextSource).CanSend = allowed
					end
				end
			end
		end)
	end
end

local function onPhase(a: any, b: any)
	local newPhase = if type(a) == "string" then a elseif type(a) == "table" then a.phase else nil
	if type(newPhase) ~= "string" then
		return
	end
	if newPhase == "Intermission" and phase ~= "Intermission" then
		book:resetRound()
		table.clear(roomNumbers)
		nextRoomNumber = 0
	end
	if newPhase == "Briefing" or (newPhase == "Practice" and phase ~= "Practice") then
		local info = if type(a) == "table" then a elseif type(b) == "table" then b else nil
		roundId = if info and info.roundId then tostring(info.roundId) else tostring(os.clock())
	end
	phase = newPhase
	broadcastChatPolicy()
	if newPhase == "Lockout" then
		-- Pre-warm the filter cache so Scoring:computeResults / Room:snapshot
		-- don't serialise one FilterStringAsync yield per room on the round loop.
		local Round = tryService("Round")
		local okCtx, ctx = pcall(function()
			return Round and Round:getContext()
		end)
		if okCtx and type(ctx) == "table" and type(ctx.builders) == "table" then
			for _, p in ctx.builders do
				local uid = userIdOf(p)
				if uid and uid > 0 then
					task.spawn(function()
						pcall(Moderation.filteredRoomName, Moderation, uid)
					end)
				end
			end
		end
	end
end

-- ------------------------------------------------------------------ lifecycle

function Moderation:Init()
	cfg = Config.get("moderation")
	galleryCfg = Config.get("economy").gallery
	book = Reports.new(cfg.reports)
	cache = FilterCache.new(cfg.filter)
	for _, id in cfg.adminUserIds do
		if type(id) == "number" then
			admins[id] = true
		end
	end
	local ok, store = pcall(DataStoreService.GetDataStore, DataStoreService, "SpruceUpModerationHidden_v1")
	hiddenStore = if ok then store else nil

	Net.handle("Report", onReport)
	Net.handle("AdminHide", onAdminHide)
	Net.handle("QuickEmote", onQuickEmote)

	local bf = Instance.new("BindableFunction")
	bf.Name = "ModerationAdmin"
	bf.OnInvoke = function(action: string, kind: string, id: string): boolean
		if action == "hide" then
			return adminHide(kind, id, false)
		elseif action == "unhide" then
			return adminHide(kind, id, true)
		end
		return false
	end
	bf.Parent = ServerStorage
end

function Moderation:Start()
	local Round = tryService("Round")
	if Round and Round.PhaseChanged then
		Round.PhaseChanged:connect(onPhase)
	end
	if Round and Round.getPhase then
		local ok, p = pcall(Round.getPhase, Round)
		if ok then
			onPhase(p)
		end
	end
	local Data = tryService("Data")
	if Data and Data.ProfileLoaded then
		Data.ProfileLoaded:connect(function(player: Player, profile: any)
			local list = type(profile) == "table"
				and type(profile.moderation) == "table"
				and profile.moderation.hidden
			if type(list) == "table" then
				for _, s in list do
					if type(s) == "string" then
						local kind, key = Reports.parseSlot(s)
						if kind and key then
							book:addPersonal(player.UserId, key, kind)
						end
					end
				end
			end
		end)
	end
	pcall(function()
		local channels = TextChatService:WaitForChild("TextChannels", 10)
		if channels then
			for _, ch in channels:GetChildren() do
				hookChannel(ch)
			end
			channels.ChildAdded:Connect(hookChannel)
		end
	end)
	Players.PlayerAdded:Connect(function(p)
		task.defer(function()
			pcall(Net.fire, "ChatPolicy", p, { enabled = chatAllowedFor(p) })
		end)
	end)
	Players.PlayerRemoving:Connect(function(p)
		book:forgetViewer(p.UserId)
		fairJudgeFlags[p.UserId] = nil
		anomalyFlags[p.UserId] = nil
	end)
end

-- Gallery prefetch: load persisted server-wide hides for these gallery ids (optional; isHidden also does this lazily).
function Moderation:prefetchGallery(ids: { string })
	for _, gid in ids do
		if type(gid) == "string" and #gid <= 40 then
			ensureGalleryLoaded(galleryKey(gid))
		end
	end
end

return Moderation
