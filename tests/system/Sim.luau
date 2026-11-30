--!strict
--[[
	tests/system/Sim.luau — drives the REAL server (tests/stubs/Roblox.luau)
	with scripted fake players and checks system invariants as it goes.

	local sim = Sim.new({ seed = 7, players = 8, variant = "classic" })
	sim:runRounds(10, function(sim, roundNo, phase) ... end)   -- scenario hook
	local report = sim:finish()       -- shutdown + end-of-run invariants
	report.violations                 -- { string } (empty = all invariants hold)

	Invariants (each violation is a string naming the rule and the evidence):
	  errors        no uncaught Lua error in any thread, no "[Net] handler
	                error", "[Signal] listener error", "[Round] hook ... failed"
	  phases        every PhaseChanged a client sees follows Machine.TRANSITIONS
	                (plus restart / abort to Intermission)
	  balance       every loaded and every persisted profile has coins >= 0
	  receipts      PurchaseGranted only after the PurchaseId is in the saved
	                profile; each PurchaseId grants its effect exactly once
	  selfvote      PeerScore never receives a vote whose voter owns the room
	  authorship    no Tour/round payload sent to a non-owner carries an owner
	                id, an owner name, or an encoded room with ownerUserId ~= 0
	  canvas        no encoded room with drawings reaches a non-owner before
	                the Results phase
	  saveOnLeave   after a leave the profile is persisted with the lock
	                released (or re-taken by the rejoined session)
	  growth        memory, instances, connections, threads, DataStore and
	                MemoryStore keys stay bounded across rounds
]]
local Roblox = require("../stubs/Roblox")
local Attacks = require("../exploit/Attacks")
local fixtures = require("../exploit/fixtures").primary

local Sim = {}
Sim.__index = Sim

local PROFILE_STORE = "SpruceUpProfiles_v1"
local PRODUCT_PACK, PRODUCT_SLOTS, PRODUCT_TEMPLATES = 1001, 1002, 1003

-- warnings that are expected under injected failures (never a bug by themselves)
local EXPECTED_WARN = {
	"%[Data%] save failed",
	"%[Data%] load ",
	"%[Data%] .* failed %(",
	"%[Data%] .*attempt",
	"%[Data%] .*locked by another session",
	"%[Data%] .*stole session lock",
	"%[Store%] receipt",
	"%[Leaderboard%] write failed",
	"%[Bots%]",
	"%[Telemetry%] dropped",
	"DataStore request was added to queue",
	"Infinite yield possible",
}
local ERROR_WARN = {
	"handler error",
	"listener error",
	"hook %S+ failed",
	"%[Round%] %S+ failed",
	"failed: ",
	"attempt to ",
	"error",
}

local function rngNew(seed: number)
	local state = (seed * 2654435761) % 4294967296
	local r = {}
	function r.next(): number
		state = (state * 1103515245 + 12345) % 4294967296
		return state / 4294967296
	end
	function r.int(a: number, b: number): number
		return a + math.floor(r.next() * (b - a + 1))
	end
	function r.pick(t: { any }): any
		return t[r.int(1, #t)]
	end
	function r.chance(p: number): boolean
		return r.next() < p
	end
	return r
end

local function deepScan(v: any, visit: (any, string) -> (), path: string, depth: number)
	if depth > 40 then
		return
	end
	visit(v, path)
	if type(v) == "table" then
		for k, x in v do
			deepScan(x, visit, path .. "." .. tostring(k), depth + 1)
		end
	end
end

function Sim.new(o: any?): any
	local opts = o or {}
	local self = setmetatable({}, Sim)
	self.opts = opts
	self.seed = opts.seed or 1
	self.rng = rngNew(self.seed)
	self.violations = {}
	self.violationSeen = {}
	self.notes = {}
	self.votesSeen = 0
	self.selfVotes = 0
	self.roundsDone = 0
	self.metrics = {}
	self.leaves = {}
	self.players = {} -- userId -> { p, c, name, ... }
	self.order = {}
	self.shareCodes = {}
	self.purchases = {} -- pid -> { userId, productId }
	self.variantsSeen = {}
	self.phaseLog = {}
	self.serverPhase = "Intermission"
	self.resultsSeen = 0
	self.receiptChecks = 0
	local variant = opts.variant
	local patch = {
		store = function(t)
			t.products[1].productId = PRODUCT_PACK
			t.products[2].productId = PRODUCT_SLOTS
			t.products[3].productId = PRODUCT_TEMPLATES
			for i, pass in t.passes do
				pass.gamePassId = 2000 + i
			end
			return t
		end,
		round = function(t)
			if variant and t.variants then
				t.variants.pinned = variant
			end
			if opts.patchRound then
				opts.patchRound(t)
			end
			return t
		end,
	}
	for k, f in opts.dataPatch or {} do
		patch[k] = f
	end
	local spies = {
		["ReplicatedStorage.Shared.Scoring.PeerScore"] = function(mod)
			local wrapped = table.clone(mod)
			wrapped.compute = function(votes, rooms, ...)
				for _, v in votes do
					self.votesSeen += 1
					if v.voterUserId == v.ownerUserId then
						self.selfVotes += 1
						self:violate("selfvote", `PeerScore received a self-vote by {v.voterUserId}`)
					end
				end
				return mod.compute(votes, rooms, ...)
			end
			return wrapped
		end,
	}
	self.w = Roblox.new({
		seed = self.seed,
		dataPatch = patch,
		spies = spies,
		signalBehavior = opts.signalBehavior,
		studio = opts.studio,
		dsDoubleTransformRate = opts.dsDoubleTransformRate or 0.05,
	})
	local w = self.w
	w:boot()
	self.Config = w:requireModule("ReplicatedStorage.Shared.Config")
	self.Codec = w:requireModule("ReplicatedStorage.Shared.Room.Codec")
	self.Machine = w:requireModule("ReplicatedStorage.Shared.Round.Machine")
	self.Defs = w:requireModule("ReplicatedStorage.Shared.Remotes.Definitions")
	self.Round = w:service("Round")
	self.freeItems = {}
	for id, def in self.Config.items() do
		if def.unlock and def.unlock.type == "free" and table.find(def.surfaces or {}, "floor") then
			table.insert(self.freeItems, id)
		end
	end
	table.sort(self.freeItems)
	self.allItems = {}
	for id in self.Config.items() do
		table.insert(self.allItems, id)
	end
	table.sort(self.allItems)
	self.stampIds = {}
	for id in self.Config.stamps() do
		table.insert(self.stampIds, id)
	end
	table.sort(self.stampIds)
	self:_installMonitors()
	return self
end

function Sim:violate(rule: string, msg: string)
	local key = rule .. ":" .. msg
	if self.violationSeen[key] then
		return
	end
	self.violationSeen[key] = true
	table.insert(self.violations, `[{rule}] {msg}`)
end

function Sim:note(msg: string)
	table.insert(self.notes, msg)
end

function Sim:now(): number
	return self.w.epoch + self.w.now
end

function Sim:phase(): string
	return self.Round:getPhase()
end

-- ------------------------------------------------------------ monitors

function Sim:_decode(encoded: string): any
	local ok, room = pcall(self.Codec.decode, encoded)
	return if ok then room else nil
end

function Sim:_installMonitors()
	local w = self.w
	local preResults = { Briefing = true, Build = true, Practice = true, Lockout = true, Tour = true }
	w:onClientEvent(function(c, remote, args)
		local payload = args[1]
		local info = self.players[c.userId]
		if info then
			info.lastEvent = remote
		end
		if remote == "PhaseChanged" and type(payload) == "table" then
			if info then
				self:_checkPhase(info, payload)
			end
		end
		local phase = self.serverPhase
		local roundPhase = info and info.clientPhase ~= "Freeplay"
		-- ownership of private room channels
		if remote == "RoomSync" or remote == "RoomAssigned" then
			local enc = type(payload) == "table" and payload.encoded
			local room = type(enc) == "string" and self:_decode(enc)
			local shared = false
			if room and room.ownerUserId ~= c.userId then
				-- duo: co-builders share the lead's room (Room:getRoom resolves members)
				local okR, mine = pcall(function()
					return self.w:service("Room"):getRoom(c.player)
				end)
				shared = okR and type(mine) == "table" and mine.ownerUserId == room.ownerUserId
			end
			if room and room.ownerUserId ~= c.userId and not shared then
				self:violate("authorship", `{remote} for room of {room.ownerUserId} sent to {c.userId}`)
			end
			return
		end
		if remote == "TwistDealt" and type(payload) == "table" and payload.kind == "secret" then
			-- a builder may only ever learn its own room's secret card
			self.secretsSeen = self.secretsSeen or {}
			local key = tostring(payload.roundId) .. ":" .. c.userId
			local prev = self.secretsSeen[key]
			local id = type(payload.card) == "table" and payload.card.id
			if prev and prev ~= id then
				self:violate(
					"authorship",
					`{c.userId} received two different secret cards in {payload.roundId}`
				)
			end
			self.secretsSeen[key] = id
		end
		if remote == "TourSchedule" and type(payload) == "table" then
			local tokens = self.tokensSeen or {}
			self.tokensSeen = tokens
			for _, slot in payload do
				if type(slot) == "table" and type(slot.token) == "string" then
					if tokens[slot.token] and tokens[slot.token] ~= c.userId then
						self:violate(
							"authorship",
							"tour token shared between voters (linkable): " .. slot.token
						)
					end
					tokens[slot.token] = c.userId
				end
			end
		end
		-- authorship + canvas checks on everything a client receives
		local owners = self.currentOwners or {}
		deepScan(payload, function(v, path)
			if type(v) == "string" and #v > 2 and string.sub(v, 1, 2) == "R1" then
				local room = self:_decode(v)
				if room then
					local mine = room.ownerUserId == c.userId
					if room.ownerUserId ~= 0 and not mine and preResults[phase] and roundPhase then
						self:violate(
							"authorship",
							`{remote}{path} during {phase} carries ownerUserId {room.ownerUserId} (to {c.userId})`
						)
					end
					if
						not mine
						and room.ownerUserId ~= c.userId
						and #(room.canvases or {}) > 0
						and preResults[phase]
						and roundPhase
					then
						self:violate(
							"canvas",
							`{remote}{path} during {phase} carries {#room.canvases} canvas(es) to non-owner {c.userId}`
						)
					end
				end
			end
			if remote == "TourSchedule" or (remote == "GetRoundState" and phase == "Tour") then
				if type(v) == "number" and owners[v] and v ~= c.userId then
					self:violate("authorship", `{remote}{path} contains owner id {v}`)
				end
				if type(v) == "string" then
					for id, name in self.names or {} do
						if owners[id] and id ~= c.userId and string.find(v, name, 1, true) then
							self:violate("authorship", `{remote}{path} contains owner name {name}`)
						end
					end
				end
				if
					type(path) == "string"
					and string.find(path, "ownerUserId", 1, true)
					and v ~= 0
					and type(v) == "number"
				then
					self:violate("authorship", `{remote}{path} = {v}`)
				end
			end
		end, "", 0)
	end)
	-- receipts: PurchaseGranted only once the PurchaseId is persisted
	w:onReceiptGranted(function(rec)
		self.receiptChecks += 1
		local env = w.ds:read(PROFILE_STORE, "u_" .. tostring(rec.info.PlayerId))
		local data = env and env.data
		if data == nil or data.purchases == nil or data.purchases[tostring(rec.info.PurchaseId)] == nil then
			self:violate("receipts", `PurchaseGranted for {rec.info.PurchaseId} before it was saved`)
		end
		if rec.grants > 1 then
			self:note(`receipt {rec.info.PurchaseId} acknowledged {rec.grants} times (replay)`)
		end
	end)
	self.Round.PhaseChanged:connect(function(info, prev)
		local ph = if type(info) == "table" then info.phase else info
		local from = if type(prev) == "table" then prev.phase else prev
		table.insert(self.phaseLog, { from = from, to = ph, t = w.now })
		if #self.phaseLog > 400 then
			table.remove(self.phaseLog, 1)
		end
		self:_checkTransition("server", from, ph)
		self.serverPhase = ph
		if ph == "Tour" then
			local ctx = self.Round:getContext()
			self.currentOwners = {}
			for _, id in ctx.roomOwners or {} do
				self.currentOwners[id] = true
			end
		elseif ph == "Intermission" then
			self.currentOwners = {}
		end
		if ph == "Briefing" and self.Round.getVariant then
			local okV, v = pcall(self.Round.getVariant, self.Round)
			if okV and v then
				self.variantsSeen[v] = (self.variantsSeen[v] or 0) + 1
			end
		end
		if ph == "Results" then
			self.resultsSeen += 1
		end
	end)
end

local EXTRA = {
	Intermission = { Intermission = true },
	Briefing = { Intermission = true },
	Build = { Intermission = true },
	Practice = { Intermission = true },
	Lockout = { Intermission = true },
	Tour = {},
	Results = {},
}

function Sim:_checkTransition(who: string, from: string?, to: string)
	if from == nil or from == "Freeplay" or to == "Freeplay" then
		return
	end
	local T = self.Machine.TRANSITIONS
	local ok = T[from] == to or (EXTRA[from] and EXTRA[from][to]) or (from == "Briefing" and to == "Practice")
	if not ok then
		self:violate("phases", `{who}: {from} -> {to}`)
	end
end

function Sim:_checkPhase(info: any, payload: any)
	local ph = payload.phase
	if info.clientPhase and info.clientPhase ~= ph and info.clientRound == payload.roundId then
		local before = #self.violations
		self:_checkTransition("client " .. info.userId, info.clientPhase, ph)
		if #self.violations > before then
			self.violations[#self.violations] ..= ` (round {payload.roundId}, joins {info.joins}, server {self.serverPhase})`
		end
	end
	info.clientPhase = ph
	info.clientRound = payload.roundId
end

-- ------------------------------------------------------------ players

function Sim:join(userId: number, o: any?): any
	local opts = o or {}
	local name = opts.name or ("Builder" .. tostring(userId))
	local pre = self.players[userId]
	if pre then
		-- PlayerAdded handlers run inside addPlayer and already send events
		pre.clientPhase = nil
		pre.joins += 1
		pre.counted = true
	end
	local p, c = self.w:addPlayer({ userId = userId, name = name, accountAge = opts.accountAge or 300 })
	self.names = self.names or {}
	self.names[userId] = name
	local info = self.players[userId]
	if info == nil then
		info = {
			userId = userId,
			name = name,
			exploiter = opts.exploiter,
			joins = 0,
			votedTokens = {},
			slots = {},
		}
		self.players[userId] = info
		table.insert(self.order, userId)
	end
	info.p, info.c = p, c
	info.online = true
	if not info.counted then
		info.joins += 1
	end
	info.counted = false
	info.clientPhase = nil
	info.votedTokens = {}
	return info
end

function Sim:leave(userId: number)
	local info = self.players[userId]
	if info == nil or not info.online then
		return
	end
	local data = self.w:service("Data")
	local prof = data and data:getProfile(info.p)
	table.insert(
		self.leaves,
		{ userId = userId, t = self.w.now, coins = prof and prof.coins, phase = self:phase() }
	)
	info.online = false
	self.w:removePlayer(info.p)
end

function Sim:online(): { any }
	local out = {}
	for _, id in self.order do
		local info = self.players[id]
		if info.online then
			table.insert(out, info)
		end
	end
	return out
end

function Sim:profile(info: any): any
	local data = self.w:service("Data")
	return data and info.online and data:getProfile(info.p)
end

-- ------------------------------------------------------------ behaviour

function Sim:_bounds(info: any): any
	local room = self.w:service("Room")
	local ok, geo = pcall(room.getGeometry, room, info.userId)
	if ok and type(geo) == "table" and geo.bounds then
		return geo.bounds
	end
	return { minX = 0, maxX = 20, minZ = 0, maxZ = 20 }
end

function Sim:_myRoom(info: any): any
	local room = self.w:service("Room")
	local ok, st = pcall(room.getRoomByUserId, room, info.userId)
	return if ok then st else nil
end

function Sim:_build(info: any)
	local r = self.rng
	local c = info.c
	local b = self:_bounds(info)
	local roll = r.next()
	local state = self:_myRoom(info)
	local uids = {}
	if state then
		for uid in state.items do
			table.insert(uids, uid)
		end
		table.sort(uids)
	end
	if roll < 0.45 or #uids == 0 then
		c:invokeAsync("PlaceItem", {
			itemId = r.pick(self.freeItems),
			surface = "floor",
			cell = {
				x = r.int(math.floor(b.minX), math.floor(b.maxX) - 1),
				y = 0,
				z = r.int(math.floor(b.minZ), math.floor(b.maxZ) - 1),
			},
			rotation = r.int(0, 3),
		})
	elseif roll < 0.55 then
		c:invokeAsync("MoveItem", {
			uid = r.pick(uids),
			surface = "floor",
			cell = {
				x = r.int(math.floor(b.minX), math.floor(b.maxX) - 1),
				y = 0,
				z = r.int(math.floor(b.minZ), math.floor(b.maxZ) - 1),
			},
			rotation = r.int(0, 3),
		})
	elseif roll < 0.6 then
		c:invokeAsync("RemoveItem", { uid = r.pick(uids) })
	elseif roll < 0.65 then
		c:invokeAsync(if r.chance(0.5) then "Undo" else "Redo", {})
	elseif roll < 0.72 then
		c:invokeAsync(
			"SetItemSlot",
			{ uid = r.pick(uids), slot = "body", color = string.format("#%06X", r.int(0, 0xFFFFFF)) }
		)
	elseif roll < 0.8 then
		local pixels = {}
		for _ = 1, r.int(1, 20) do
			table.insert(pixels, { r.int(0, 31), r.int(0, 31), r.int(1, 15) })
		end
		c:invokeAsync("CanvasOp", { wallIndex = r.int(1, 4), op = "paint", pixels = pixels })
	elseif roll < 0.83 and #self.stampIds > 0 then
		c:invokeAsync("CanvasOp", {
			wallIndex = r.int(1, 4),
			op = "stamp",
			stampId = r.pick(self.stampIds),
			at = { r.int(0, 20), r.int(0, 20) },
		})
	elseif roll < 0.86 then
		c:invokeAsync(
			"SetLight",
			{ uid = r.pick(uids), color = "#FFDDAA", brightness = r.next() * 5, range = r.int(4, 30) }
		)
	elseif roll < 0.89 then
		c:invokeAsync("SetWallFinish", {
			wallIndex = r.int(1, 4),
			finish = {
				paint = "#DDCCBB",
				pattern = "stripes",
				patternColor = "#AA9988",
				patternScale = 1,
				wainscoting = false,
				baseboard = true,
				crownMolding = false,
			},
		})
	elseif roll < 0.91 then
		c:invokeAsync(
			"SetAmbient",
			{ timeOfDay = r.int(0, 23), preset = r.pick({ "cozy", "bright", "moody" }) }
		)
	elseif roll < 0.93 then
		local names = { "Sunny nook", "badword lair", "Room 5551234567", "Tiny 🌸 den", "" }
		c:invokeAsync("SetRoomName", { name = r.pick(names) })
	elseif roll < 0.95 then
		c:invokeAsync("RequestThemePreview", {})
	elseif roll < 0.97 and #uids > 0 then
		c:invokeAsync("DuplicateItem", {
			uid = r.pick(uids),
			cell = {
				x = r.int(math.floor(b.minX), math.floor(b.maxX) - 1),
				y = 0,
				z = r.int(math.floor(b.minZ), math.floor(b.maxZ) - 1),
			},
			rotation = 0,
		})
	else
		c:fire("QuickEmote", { emote = "wave" })
	end
end

function Sim:_tour(info: any)
	local c = info.c
	local sched = c:last("TourSchedule")
	if type(sched) ~= "table" then
		return
	end
	local t = self:now()
	for _, slot in sched do
		if type(slot) == "table" and slot.token then
			if slot.isOwn then
				if not info.votedTokens[slot.token] then
					info.votedTokens[slot.token] = true
					local h = c:invokeAsync("SubmitVote", { token = slot.token, stars = 5 })
					table.insert(
						self.pendingChecks,
						{ h = h, expectFail = "self-vote accepted", userId = info.userId }
					)
				end
			elseif t >= slot.startsAt + 4 and t < slot.endsAt and not info.votedTokens[slot.token] then
				info.votedTokens[slot.token] = true
				c:invokeAsync("SubmitVote", { token = slot.token, stars = self.rng.int(1, 5) })
				if self.rng.chance(0.08) then
					c:invokeAsync("Report", {
						token = slot.token,
						target = self.rng.pick({ "room", "canvas", "room_name" }),
						reason = "other",
					})
				end
				if self.rng.chance(0.2) then
					c:fire("React", { token = slot.token, reaction = "heart" })
				end
			end
		end
	end
	-- steal another voter's token: must never count
	if self.rng.chance(0.05) then
		for _, other in self:online() do
			local s2 = other ~= info and other.c:last("TourSchedule")
			if type(s2) == "table" and s2[1] and s2[1].token then
				local h = c:invokeAsync("SubmitVote", { token = s2[1].token, stars = 1 })
				table.insert(
					self.pendingChecks,
					{ h = h, expectFail = "stolen token accepted", userId = info.userId }
				)
				break
			end
		end
	end
end

function Sim:_results(info: any)
	local r = self.rng
	local c = info.c
	if not info.savedThisRound and r.chance(0.5) then
		info.savedThisRound = true
		local h = c:invokeAsync(
			"GallerySave",
			{ name = r.pick({ "My best room", "Cozy corner", "badword palace" }) }
		)
		info.pendingSave = h
	end
	if info.pendingSave and info.pendingSave.done then
		local res = info.pendingSave.value
		info.pendingSave = nil
		if type(res) == "table" and res.ok and res.room and res.room.id then
			info.lastSlot = res.room.id
			info.shareHandle = c:invokeAsync("GalleryShareCode", { slotId = res.room.id })
		end
	end
	if info.shareHandle and info.shareHandle.done then
		local res = info.shareHandle.value
		info.shareHandle = nil
		if type(res) == "table" and res.ok and res.code then
			self.shareCodes[res.code] = info.userId
		end
	end
	local codes = {}
	for code in self.shareCodes do
		table.insert(codes, code)
	end
	table.sort(codes)
	if #codes > 0 and r.chance(0.3) then
		local code = r.pick(codes)
		c:invokeAsync("GalleryVisit", { code = code })
		if r.chance(0.5) then
			c:invokeAsync("GalleryLike", { code = code })
		end
		if r.chance(0.05) then
			c:invokeAsync("Report", { galleryRoomId = code, target = "room_name", reason = "spam" })
		end
	end
	if r.chance(0.1) then
		c:invokeAsync("GalleryTop", {})
	end
	if r.chance(0.1) then
		c:invokeAsync("GetLeaderboard", {})
	end
	if r.chance(0.1) then
		c:invokeAsync("GetProfileView", {})
	end
end

function Sim:_intermission(info: any)
	local r = self.rng
	local c = info.c
	info.savedThisRound = false
	if r.chance(0.3) then
		c:fire("VoteThemeChoice", { choice = r.int(1, 3) })
	end
	if r.chance(0.2) then
		c:fire("VoteVariantChoice", { choice = r.int(1, 3) })
	end
	if r.chance(0.05) then
		c:invokeAsync("GalleryList", {})
	end
	if r.chance(0.03) and info.lastSlot then
		c:invokeAsync("GalleryDelete", { slotId = info.lastSlot })
		info.lastSlot = nil
	end
	if r.chance(0.05) then
		c:invokeAsync("SaveSettings", { musicVolume = r.next() })
	end
	if r.chance(0.04) then
		c:invokeAsync("BuyItemWithCoins", { itemId = r.pick(self.allItems) })
	end
	if r.chance(0.03) then
		c:invokeAsync("ClaimSeasonReward", { tier = r.int(1, 3), track = "free" })
	end
end

-- An exploit storm: forged payloads at every client->server remote, plus
-- client fires of server->client events.
function Sim:storm(info: any, perRemote: number)
	local r = self.rng
	local c = info.c
	if self.stormCases == nil then
		self.stormCases = {}
		self.stormBase = Attacks.baseline()
	end
	local base = self.stormBase
	local names = {}
	for name in self.Defs do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		local def = self.Defs[name]
		if def.direction == "ClientToServer" then
			local cases = self.stormCases[name]
			if cases == nil then
				cases = if fixtures[name] then Attacks.mutations(fixtures[name]) else base
				self.stormCases[name] = cases
			end
			for _ = 1, perRemote do
				local case = cases[r.int(1, #cases)]
				if def.kind == "Function" then
					c:invokeAsync(name, case.payload)
				else
					c:fire(name, case.payload)
				end
			end
			-- valid-shaped replay of a fixture outside its phases
			if fixtures[name] then
				if def.kind == "Function" then
					c:invokeAsync(name, Attacks.deepClone(fixtures[name]))
				else
					c:fire(name, Attacks.deepClone(fixtures[name]))
				end
			end
		elseif def.kind == "Event" then
			c:fire(name, { forged = true })
		end
	end
end

function Sim:purchase(info: any, productId: number?, pid: string?): string
	local id = productId or self.rng.pick({ PRODUCT_PACK, PRODUCT_SLOTS, PRODUCT_TEMPLATES })
	local purchaseId = self.w.market:purchase(info.userId, id, { purchaseId = pid })
	self.purchases[purchaseId] = { userId = info.userId, productId = id }
	return purchaseId
end

function Sim:act()
	local phase = self:phase()
	self.pendingChecks = self.pendingChecks or {}
	for _, info in self:online() do
		local myPhase = self.Round:getPhase(info.p)
		if myPhase == "Freeplay" then
			if self.rng.chance(0.3) then
				self:_build(info)
			end
		elseif phase == "Intermission" then
			self:_intermission(info)
		elseif phase == "Build" or phase == "Practice" then
			if self.rng.chance(self.opts.buildRate or 0.7) then
				self:_build(info)
			end
		elseif phase == "Lockout" then
			if self.rng.chance(0.3) then
				info.c:invokeAsync("SetRoomName", { name = "Final touch" })
				info.c:invokeAsync("PlaceItem", {
					itemId = self.freeItems[1],
					surface = "floor",
					cell = { x = 1, y = 0, z = 1 },
					rotation = 0,
				})
			end
		elseif phase == "Tour" then
			self:_tour(info)
		elseif phase == "Results" then
			self:_results(info)
		end
		if
			info.exploiter
			and (
				(self.opts.stormEachPhase ~= false and info.stormPhase ~= phase)
				or self.rng.chance(self.opts.stormRate or 0.005)
			)
		then
			info.stormPhase = phase
			self:storm(info, self.opts.stormPerRemote or 2)
		end
	end
	-- check async expectations
	for i = #self.pendingChecks, 1, -1 do
		local pc = self.pendingChecks[i]
		if pc.h.done then
			table.remove(self.pendingChecks, i)
			local v = pc.h.value
			if type(v) == "table" and v.ok == true then
				self:violate("selfvote", `{pc.expectFail} (user {pc.userId})`)
			end
		end
	end
end

-- ------------------------------------------------------------ metrics

function Sim:sample(label: any)
	local w = self.w

	-- reachable-state proxy: table entries reachable from every loaded module's
	-- exported value (services, signals, registries); static data is excluded.
	local seen = {}
	local entries = 0
	local function walk(v: any, depth: number)
		if type(v) ~= "table" or seen[v] or depth > 12 or Roblox.isInstance(v) then
			return
		end
		seen[v] = true
		for k, x in v do
			entries += 1
			walk(k, depth + 1)
			walk(x, depth + 1)
		end
	end
	for inst, mod in w.modules do
		if mod.state == "done" and rawget(inst, "__json") == nil then
			walk(mod.value, 0)
		end
	end
	local m = {
		label = label,
		reachable = entries,
		kb = collectgarbage("count"),
		instances = w:instanceCount(),
		connections = w.stats.connections,
		threads = w:pendingThreads(),
		dsKeys = w.ds:keyCount(),
		msKeys = w.ms:entryCount(),
		online = #self:online(),
	}
	table.insert(self.metrics, m)
	return m
end

function Sim:checkBalances()
	for _, info in self:online() do
		local p = self:profile(info)
		if p and (type(p.coins) ~= "number" or p.coins < 0 or p.coins ~= p.coins) then
			self:violate("balance", `user {info.userId} has coins {tostring(p.coins)}`)
		end
	end
end

-- Run until `n` more Results phases have completed. `hook(sim, roundNo, phase)`
-- runs every simulated second before players act.
function Sim:runRounds(n: number, hook: any?)
	local w = self.w
	local target = self.resultsSeen + n
	local lastPhase = self:phase()
	local guard = 0
	local leftResults = false
	while true do
		guard += 1
		if guard > n * 3000 then
			self:violate("phases", `round loop stalled in {self:phase()} after {guard} s`)
			break
		end
		local ph = self:phase()
		if hook then
			hook(self, self.resultsSeen + (if ph == "Results" then 0 else 1), ph)
		end
		self:act()
		w:advance(1)
		local now = self:phase()
		if now ~= lastPhase then
			if lastPhase == "Results" then
				self.roundsDone += 1
				self:checkBalances()
				self:sample(self.roundsDone)
				for _, info in self:online() do
					info.c:clear()
				end
				if self.resultsSeen >= target then
					leftResults = true
				end
			end
			lastPhase = now
		end
		if leftResults then
			break
		end
	end
end

-- ------------------------------------------------------------ end of run

function Sim:checkGrowth()
	local m = self.metrics
	if #m < 6 then
		return
	end
	local early = m[math.max(3, math.floor(#m / 3))]
	local late = m[#m]
	local function bound(field: string, slackAbs: number, factor: number)
		if late[field] > early[field] * factor + slackAbs then
			self:violate(
				"growth",
				`{field} grew from {early[field]} (round {early.label}) to {late[field]} (round {late.label})`
			)
		end
	end
	bound("reachable", 500, 1.3)
	bound("kb", 20000, 2.5) -- Luau has no forced full GC: a loose bound only
	bound("instances", 60, 1.3)
	bound("connections", 40, 1.3)
	bound("threads", 40, 1.5)
	bound("msKeys", 80, 2)
end

function Sim:checkErrors()
	local w = self.w
	for _, e in w.errors do
		self:violate("errors", e.where .. ": " .. e.msg)
	end
	for _, l in w.logs do
		if l.level == "warn" or l.level == "print" then
			local expected = false
			for _, pat in EXPECTED_WARN do
				if string.find(l.msg, pat) then
					expected = true
					break
				end
			end
			if not expected then
				for _, pat in ERROR_WARN do
					if string.find(l.msg, pat) then
						self:violate("errors", `{l.level}: {l.msg}`)
						break
					end
				end
			end
		end
	end
end

function Sim:checkSaves()
	local w = self.w
	for _, lv in self.leaves do
		local env = w.ds:read(PROFILE_STORE, "u_" .. tostring(lv.userId))
		local info = self.players[lv.userId]
		if env == nil or env.data == nil then
			self:violate("saveOnLeave", `no saved profile for {lv.userId} after leaving in {lv.phase}`)
		else
			if env.lock ~= nil and not info.online then
				self:violate(
					"saveOnLeave",
					`lock still held for {lv.userId} (left in {lv.phase} at t={lv.t})`
				)
			end
			if
				lv.coins
				and type(env.data.coins) == "number"
				and env.data.coins < lv.coins
				and not info.online
			then
				self:violate(
					"saveOnLeave",
					`saved coins {env.data.coins} < coins at leave {lv.coins} for {lv.userId}`
				)
			end
		end
	end
end

function Sim:checkReceipts()
	local w = self.w
	local cfg = self.Config.get("economy")
	-- Every granted PurchaseId is in the saved profile, and the saved effect
	-- equals exactly one application per recorded PurchaseId (a receipt that was
	-- applied but not yet acknowledged counts once too: Roblox's retry will see
	-- "duplicate" and grant nothing more).
	local users = {}
	for _pid, rec in w.market.receipts do
		local u = users[rec.info.PlayerId] or {}
		users[rec.info.PlayerId] = u
		table.insert(u, rec)
	end
	for userId, recs in users do
		local env = w.ds:read(PROFILE_STORE, "u_" .. tostring(userId))
		local data = env and env.data
		local slots, granted = 0, 0
		for _, rec in recs do
			local pid = tostring(rec.info.PurchaseId)
			local saved = data and data.purchases and data.purchases[pid] ~= nil
			if rec.status == "granted" then
				granted += 1
				if not saved then
					self:violate("receipts", `granted {pid} missing from saved profile of {userId}`)
				end
			end
			if saved and rec.info.ProductId == PRODUCT_SLOTS then
				slots += 5
			end
		end
		if data then
			local expect = math.min(cfg.gallerySlots.max, slots)
			if data.extraGallerySlots ~= expect then
				self:violate(
					"receipts",
					`user {userId}: extraGallerySlots {data.extraGallerySlots}, expected {expect} ({#recs} receipts, {granted} granted)`
				)
			end
		end
	end
end

function Sim:finish(): any
	local w = self.w
	local okClose = w:shutdown(30)
	if not okClose then
		self:violate("saveOnLeave", "BindToClose handlers did not finish within 30 s")
	end
	w:advance(5)
	for _, info in self.players do
		local env = w.ds:read(PROFILE_STORE, "u_" .. tostring(info.userId))
		local data = env and env.data
		if data and (type(data.coins) ~= "number" or data.coins < 0) then
			self:violate("balance", `saved coins of {info.userId} = {tostring(data.coins)}`)
		end
	end
	self:checkErrors()
	self:checkSaves()
	self:checkReceipts()
	self:checkGrowth()
	return {
		violations = self.violations,
		notes = self.notes,
		rounds = self.roundsDone,
		variants = self.variantsSeen,
		metrics = self.metrics,
		votes = self.votesSeen,
		misuse = w.misuse,
		gaps = w.gaps,
		wire = w.wireIssues,
		receiptChecks = self.receiptChecks,
	}
end

return Sim
