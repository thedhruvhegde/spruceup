--!strict
--[[
	Gallery service — personal saved rooms, share codes, visits, likes and
	the public top-rooms list (brief §15, §19A).

	Storage
	  * saved rooms: on the player's profile (Data service), capped by
	    economy.gallerySlots (+ Expanded Gallery pass, + slot packs).
	  * share codes: DataStore gallery.shareStoreName, key "c_<CODE>" ->
	    { o = ownerUserId, s = slotId, n = filteredName, t = themeId,
	      e = encoded, l = likes, at = savedAt }. A snapshot is copied at share
	    time (and refreshed when that slot is re-saved), so visiting never
	    reads another player's session-locked profile.
	  * likes: DataStore gallery.likeStoreName, key "l_<CODE>_<userId>" (one
	    like per user per room, enforced with UpdateAsync).
	  * top rooms: MemoryStore sorted map gallery.topMapName, key = code,
	    sortKey = likes, expiring after gallery.topExpirySeconds.

	Moderation: ids are "g:<code>" (galleryRoomId = share code).
	Moderation:isHidden("room", id, viewer) excludes reported/hidden
	rooms from visit and top lists; names are filtered with
	Moderation:filterForBroadcast at share time. Visits blur canvases by
	default (tap to reveal is client-side).
	Remotes: GallerySave, GalleryList, GalleryLoad, GalleryDelete,
	GalleryShareCode, GalleryVisit, GalleryLike, GalleryTop.
]]
local DataStoreService = game:GetService("DataStoreService")
local MemoryStoreService = game:GetService("MemoryStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local GalleryRules = require(Shared:WaitForChild("Data"):WaitForChild("Gallery")) :: any

local Gallery = { Priority = 30 }

local DEFAULT_NAME = "A cozy room"

local cfg: any
local slotsCfg: any
local rng = Random.new()

type KV = {
	get: (self: KV, key: string) -> (boolean, any),
	update: (self: KV, key: string, fn: (any) -> any) -> (boolean, any),
	remove: (self: KV, key: string) -> boolean,
}
local shareKV: KV = nil :: any
local likeKV: KV = nil :: any
local topMap: any = nil -- MemoryStoreSortedMap, nil in mock mode
local mockTop: { [string]: { likes: number, value: any } } = {}

local visitCache: { [string]: { at: number, rec: any } } = {}
local topCache: { at: number, rooms: { any } }? = nil

-- ---------------------------------------------------------------- helpers

local function optional(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

local function data(): any
	return Services.get("Data")
end

-- kind: "room" | "canvas" | "room_name"; viewer nil = server-wide only
local function isHidden(code: string, viewerUserId: number?, kind: string?): boolean
	local m = optional("Moderation")
	if m and m.isHidden then
		local ok, hidden = pcall(m.isHidden, m, kind or "room", "g:" .. code, viewerUserId)
		return ok and hidden == true
	end
	return false
end

-- Load persisted hides for codes this server hasn't seen yet (yields).
local prefetched: { [string]: boolean } = {}
local function prefetch(codes: { string })
	local m = optional("Moderation")
	if m == nil or m.prefetchGallery == nil then
		return
	end
	local fresh = {}
	for _, c in codes do
		if not prefetched[c] then
			prefetched[c] = true
			table.insert(fresh, c)
		end
	end
	if #fresh > 0 then
		pcall(m.prefetchGallery, m, fresh)
	end
end

local function filterName(name: string, userId: number): string
	local m = optional("Moderation")
	if m and m.filterForBroadcast then
		local ok, res = pcall(m.filterForBroadcast, m, name, userId)
		if ok and type(res) == "string" and res ~= "" then
			return res
		end
	end
	return DEFAULT_NAME -- filter unavailable or failed: never show raw text
end

local function questEvent(player: Player, event: string)
	local econ = optional("Economy")
	if econ and econ.questEvent then
		task.spawn(function()
			pcall(econ.questEvent, econ, player, event, 1)
		end)
	end
end

local function codec(): any
	local ok, mod = pcall(function()
		return require(Shared:WaitForChild("Room", 5):WaitForChild("Codec", 5) :: any)
	end)
	return if ok then mod else nil
end

local function hasExpandedPass(player: Player): boolean
	local store = optional("Store")
	if store and store.ownsPass then
		local ok, owns = pcall(store.ownsPass, store, player, "expanded_gallery")
		return ok and owns == true
	end
	return false
end

local function memoryKV(): KV
	local mem: { [string]: any } = {}
	return {
		get = function(_self, key)
			return true, mem[key]
		end,
		update = function(_self, key, fn)
			local new = fn(mem[key])
			if new ~= nil then
				mem[key] = new
			end
			return true, new
		end,
		remove = function(_self, key)
			mem[key] = nil
			return true
		end,
	} :: any
end

local function budgetOk(kind: Enum.DataStoreRequestType): boolean
	return DataStoreService:GetRequestBudgetForRequestType(kind) > 0
end

local function dataStoreKV(name: string): KV
	local ds = DataStoreService:GetDataStore(name)
	return {
		get = function(_self, key)
			if not budgetOk(Enum.DataStoreRequestType.GetAsync) then
				return false, "busy"
			end
			return pcall(function()
				return ds:GetAsync(key)
			end)
		end,
		update = function(_self, key, fn)
			if not budgetOk(Enum.DataStoreRequestType.UpdateAsync) then
				return false, "busy"
			end
			return pcall(function()
				return ds:UpdateAsync(key, function(old)
					return fn(old)
				end)
			end)
		end,
		remove = function(_self, key)
			if not budgetOk(Enum.DataStoreRequestType.SetIncrementAsync) then
				return false
			end
			return (pcall(function()
				ds:RemoveAsync(key)
			end))
		end,
	} :: any
end

-- Stores are chosen lazily: Data decides mock mode during its Start.
local storesReady = false
local function ensureStores()
	if storesReady then
		return
	end
	storesReady = true
	if data():isMock() then
		shareKV = memoryKV()
		likeKV = memoryKV()
		return
	end
	shareKV = dataStoreKV(cfg.shareStoreName)
	likeKV = dataStoreKV(cfg.likeStoreName)
	local ok, map = pcall(function()
		return MemoryStoreService:GetSortedMap(cfg.topMapName)
	end)
	topMap = if ok then map else nil
end

local function setTop(code: string, rec: any)
	local value = { n = rec.n, t = rec.t, l = rec.l }
	if topMap then
		pcall(function()
			topMap:SetAsync(code, value, cfg.topExpirySeconds, rec.l)
		end)
	else
		mockTop[code] = { likes = rec.l, value = value }
	end
	topCache = nil
end

local function removeTop(code: string)
	if topMap then
		pcall(function()
			topMap:RemoveAsync(code)
		end)
	else
		mockTop[code] = nil
	end
	topCache = nil
end

local function summary(r: any)
	return {
		id = r.id,
		name = r.name,
		themeId = r.themeId,
		savedAt = r.savedAt,
		shareCode = r.shareCode,
		likes = r.likes,
	}
end

-- Writes/refreshes the public snapshot for a shared slot.
local function publishSnapshot(ownerId: number, room: any)
	if room.shareCode == nil then
		return
	end
	local filtered = filterName(room.name, ownerId)
	local code = room.shareCode
	local ok, rec = shareKV:update("c_" .. code, function(old)
		if type(old) ~= "table" or old.o ~= ownerId then
			return nil -- code retired or not ours
		end
		old.n = filtered
		old.t = room.themeId
		old.e = room.encoded
		old.at = room.savedAt
		return old
	end)
	visitCache[code] = nil
	if ok and type(rec) == "table" and (rec.l or 0) > 0 then
		setTop(code, rec)
	end
end

-- ---------------------------------------------------------------- handlers

local function save(player: Player, payload: any)
	local profile = data():getProfile(player)
	if profile == nil then
		return { ok = false, reason = "not_loaded" }
	end
	local roomSvc = optional("Room")
	local c = codec()
	if roomSvc == nil or c == nil then
		return { ok = false, reason = "no_room" }
	end
	local okRoom, room = pcall(roomSvc.getRoom, roomSvc, player)
	if not okRoom or room == nil then
		return { ok = false, reason = "no_room" }
	end
	local okEnc, encoded = pcall(c.encode, room)
	if not okEnc or type(encoded) ~= "string" then
		return { ok = false, reason = "no_room" }
	end
	local ctxTheme: string? = nil
	local round = optional("Round")
	if round and round.getContext then
		local okCtx, ctx = pcall(round.getContext, round)
		if okCtx and type(ctx) == "table" and type(ctx.theme) == "table" then
			ctxTheme = ctx.theme.id
		elseif okCtx and type(ctx) == "table" and type(ctx.theme) == "string" then
			ctxTheme = ctx.theme
		end
	end
	local name = payload.name or (type(room.name) == "string" and room.name ~= "" and room.name) or "My room"
	name = string.sub(name, 1, cfg.roomNameMax)
	local cap = GalleryRules.slotCap(profile, hasExpandedPass(player), slotsCfg)
	local saved: any, reason: string? = nil, nil
	local ok, err = data():update(player, function(p)
		local r, why = GalleryRules.save(
			p,
			{ name = name, encoded = encoded, themeId = ctxTheme },
			payload.slotId,
			cap,
			cfg.maxEncodedBytes,
			os.time()
		)
		if r == nil then
			reason = why
			return false
		end
		saved = table.clone(r)
		return true
	end)
	if not ok then
		return { ok = false, reason = reason or (if err == "over_budget" then "gallery_full" else err) }
	end
	if saved.shareCode then
		task.spawn(publishSnapshot, player.UserId, saved)
	end
	questEvent(player, "gallery_saved")
	return { ok = true, room = summary(saved) }
end

local function list(player: Player)
	local p = data():getProfile(player)
	if p == nil then
		return { ok = false, reason = "not_loaded" }
	end
	local rooms = {}
	for _, r in p.gallery do
		table.insert(rooms, summary(r))
	end
	return { ok = true, rooms = rooms, cap = GalleryRules.slotCap(p, hasExpandedPass(player), slotsCfg) }
end

local function load(player: Player, payload: any)
	local p = data():getProfile(player)
	if p == nil then
		return { ok = false, reason = "not_loaded" }
	end
	local r = GalleryRules.find(p, payload.slotId)
	if r == nil then
		return { ok = false, reason = "no_slot" }
	end
	local roomSvc = optional("Room")
	local c = codec()
	if roomSvc == nil or c == nil or roomSvc.loadForFreeplay == nil then
		return { ok = false, reason = "unavailable" }
	end
	local okDec, room = pcall(c.decode, r.encoded)
	if not okDec or room == nil then
		return { ok = false, reason = "corrupt_room" }
	end
	local okLoad, res = pcall(roomSvc.loadForFreeplay, roomSvc, player, room)
	if not okLoad then
		warn("[Gallery] loadForFreeplay failed: " .. tostring(res))
		return { ok = false, reason = "server_error" }
	end
	if type(res) == "table" and res.ok ~= nil then
		return res
	end
	return { ok = true }
end

local function delete(player: Player, payload: any)
	local removed: any = nil
	local ok = data():update(player, function(p)
		removed = GalleryRules.delete(p, payload.slotId)
		return removed ~= nil
	end)
	if not ok then
		return { ok = false, reason = "no_slot" }
	end
	if removed and removed.shareCode then
		local code = removed.shareCode
		task.spawn(function()
			shareKV:remove("c_" .. code)
			removeTop(code)
			visitCache[code] = nil
		end)
	end
	return { ok = true }
end

local function shareCode(player: Player, payload: any)
	local p = data():getProfile(player)
	if p == nil then
		return { ok = false, reason = "not_loaded" }
	end
	local r = GalleryRules.find(p, payload.slotId)
	if r == nil then
		return { ok = false, reason = "no_slot" }
	end
	if r.shareCode then
		return { ok = true, code = r.shareCode }
	end
	local filtered = filterName(r.name, player.UserId)
	local code: string? = nil
	for _ = 1, 5 do
		local candidate = GalleryRules.makeCode(function(lo, hi)
			return rng:NextInteger(lo, hi)
		end, cfg.codeAlphabet, cfg.codeLength)
		local created = false
		local okW = shareKV:update("c_" .. candidate, function(old)
			if old ~= nil then
				return nil -- collision
			end
			created = true
			return {
				o = player.UserId,
				s = r.id,
				n = filtered,
				t = r.themeId,
				e = r.encoded,
				l = 0,
				at = r.savedAt,
			}
		end)
		if okW and created then
			code = candidate
			break
		end
	end
	if code == nil then
		return { ok = false, reason = "busy" }
	end
	local okU = data():update(player, function(prof)
		local room = GalleryRules.find(prof, payload.slotId)
		if room == nil then
			return false
		end
		room.shareCode = code
		return true
	end)
	if not okU then
		shareKV:remove("c_" .. (code :: string))
		return { ok = false, reason = "no_slot" }
	end
	questEvent(player, "gallery_shared")
	return { ok = true, code = code }
end

local function fetchRecord(code: string): (any, string?)
	local cached = visitCache[code]
	if cached and os.clock() - cached.at < 60 then
		return cached.rec, nil
	end
	local ok, rec = shareKV:get("c_" .. code)
	if not ok then
		return nil, "busy"
	end
	if type(rec) ~= "table" then
		return nil, "not_found"
	end
	visitCache[code] = { at = os.clock(), rec = rec }
	return rec, nil
end

local function visit(player: Player, payload: any)
	local code = GalleryRules.normalizeCode(payload.code, cfg.codeAlphabet, cfg.codeLength)
	if code == nil then
		return { ok = false, reason = "bad_code" }
	end
	prefetch({ code })
	if isHidden(code, player.UserId, "room") then
		return { ok = false, reason = "unavailable" }
	end
	local rec, err = fetchRecord(code)
	if rec == nil then
		return { ok = false, reason = err }
	end
	local isOwn = rec.o == player.UserId
	local nameHidden = not isOwn and isHidden(code, player.UserId, "room_name")
	local canvasHidden = not isOwn and isHidden(code, player.UserId, "canvas")
	local encoded = rec.e
	if not isOwn then
		-- Visitors never get the author's id or timing data (QA W2-02), and hidden
		-- drawings are stripped server-side; never trust the client to hide them.
		local c = codec()
		local visitorCopy = c and GalleryRules.forVisitor(rec.e, c, canvasHidden)
		if visitorCopy == nil then
			return { ok = false, reason = "unavailable" }
		end
		encoded = visitorCopy
	end
	local okL, liked = likeKV:get(`l_{code}_{player.UserId}`)
	return {
		ok = true,
		room = {
			code = code,
			name = if nameHidden then DEFAULT_NAME else rec.n,
			themeId = rec.t,
			encoded = encoded,
			likes = rec.l or 0,
			likedByMe = okL and liked ~= nil,
			isOwn = isOwn,
			blurCanvases = not isOwn, -- tap to reveal (client-side)
			canvasesHidden = canvasHidden, -- canvases were removed from `encoded`
		},
	}
end

local function like(player: Player, payload: any)
	local code = GalleryRules.normalizeCode(payload.code, cfg.codeAlphabet, cfg.codeLength)
	if code == nil then
		return { ok = false, reason = "bad_code" }
	end
	if isHidden(code, player.UserId, "room") then
		return { ok = false, reason = "unavailable" }
	end
	local rec, err = fetchRecord(code)
	if rec == nil then
		return { ok = false, reason = err }
	end
	if rec.o == player.UserId then
		return { ok = false, reason = "own_room" }
	end
	local isNew = false
	local okLike = likeKV:update(`l_{code}_{player.UserId}`, function(old)
		if old ~= nil then
			isNew = false
			return nil
		end
		isNew = true
		return os.time()
	end)
	if not okLike then
		return { ok = false, reason = "busy" }
	end
	if not isNew then
		return { ok = true, likes = rec.l or 0, reason = "already_liked" }
	end
	local okInc, updated = shareKV:update("c_" .. code, function(old)
		if type(old) ~= "table" then
			return nil
		end
		old.l = (old.l or 0) + 1
		return old
	end)
	if not okInc or type(updated) ~= "table" then
		return { ok = true, likes = rec.l or 0 }
	end
	visitCache[code] = { at = os.clock(), rec = updated }
	setTop(code, updated)
	-- mirror the count on the owner's profile when they're in this server
	local owner = Players:GetPlayerByUserId(updated.o)
	if owner then
		data():update(owner, function(p)
			local room = GalleryRules.find(p, updated.s)
			if room == nil then
				return false
			end
			room.likes = updated.l
			return true
		end)
	end
	questEvent(player, "gallery_liked")
	return { ok = true, likes = updated.l }
end

-- Apply this viewer's (and server-wide) hides to a top-list row.
local function forViewer(r: any, viewerId: number): any
	if isHidden(r.code, viewerId, "room") then
		return nil
	end
	if isHidden(r.code, viewerId, "room_name") then
		local v = table.clone(r)
		v.name = DEFAULT_NAME
		return v
	end
	return r
end

local function top(player: Player)
	if topCache and os.clock() - topCache.at < 60 then
		local mine = {}
		for _, r in topCache.rooms do
			local v = forViewer(r, player.UserId)
			if v then
				table.insert(mine, v)
			end
		end
		return { ok = true, rooms = mine }
	end
	local raw: { { key: string, value: any } } = {}
	if topMap then
		local ok, items = pcall(function()
			return topMap:GetRangeAsync(Enum.SortDirection.Descending, cfg.topSize)
		end)
		if not ok then
			return { ok = true, rooms = topCache and topCache.rooms or {}, stale = true }
		end
		raw = items
	else
		for code, e in mockTop do
			table.insert(raw, { key = code, value = e.value })
		end
		table.sort(raw, function(a, b)
			return (a.value.l or 0) > (b.value.l or 0)
		end)
	end
	local rooms = {}
	for _, item in raw do
		if #rooms >= cfg.topSize then
			break
		end
		if not isHidden(item.key, nil, "room") and type(item.value) == "table" then
			table.insert(
				rooms,
				{ code = item.key, name = item.value.n, themeId = item.value.t, likes = item.value.l }
			)
		end
	end
	topCache = { at = os.clock(), rooms = rooms }
	local codes = {}
	for _, r in rooms do
		table.insert(codes, r.code)
	end
	task.spawn(prefetch, codes) -- next refresh excludes persisted hides
	-- personal hides (rooms this viewer reported) are filtered per request
	local mine = {}
	for _, r in rooms do
		local v = forViewer(r, player.UserId)
		if v then
			table.insert(mine, v)
		end
	end
	return { ok = true, rooms = mine }
end

-- ---------------------------------------------------------------- API

-- Owner of a shared gallery room (used by Moderation for reports). Yields.
function Gallery:authorOf(galleryRoomId: string): number?
	if cfg == nil then
		return nil
	end
	ensureStores()
	local code = GalleryRules.normalizeCode(galleryRoomId, cfg.codeAlphabet, cfg.codeLength)
	if code == nil then
		return nil
	end
	local rec = fetchRecord(code)
	return if type(rec) == "table" and type(rec.o) == "number" then rec.o else nil
end

-- ---------------------------------------------------------------- lifecycle

function Gallery:Init()
	local econ = Config.get("economy")
	cfg = econ.gallery
	slotsCfg = econ.gallerySlots
	local function wrap(fn: (Player, any) -> any): (Player, any) -> any
		return function(player: Player, payload: any)
			ensureStores()
			return fn(player, payload)
		end
	end
	Net.handle("GallerySave", wrap(save))
	Net.handle("GalleryList", wrap(list))
	Net.handle("GalleryLoad", wrap(load))
	Net.handle("GalleryDelete", wrap(delete))
	Net.handle("GalleryShareCode", wrap(shareCode))
	Net.handle("GalleryVisit", wrap(visit))
	Net.handle("GalleryLike", wrap(like))
	Net.handle("GalleryTop", wrap(top))
end

return Gallery
