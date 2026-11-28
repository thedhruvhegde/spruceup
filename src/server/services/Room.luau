--!strict
--[[
	Room service — server authority over every builder's RoomState.

	CONVENTIONS interface:
	  Room:createRooms(participants, templateId, size, mode)
	      participants are Players or bots shaped { UserId: number, Name: string }
	  Room:getRoom(player) -> RoomState?      Room:getRoomByUserId(userId) -> RoomState?
	  Room:apply(participant, cmd) -> OpResult  every mutation (Decor too); undoable; rejects when locked
	  Room:lockAll()   Room:clearAll(keepUserIds?)   Room:dropRoom(userId)
	  Room:snapshot(userId, viewerTrust) -> RoomSnapshot
	  Room:loadForFreeplay(player, room) -> OpResult
	  Room:createFreeplayRoom(player, templateId, size)
	  Room.Changed: (userId, room)
	Extras: Room:getPlotOrigin(userId) -> CFrame?,
	  Room:getGeometry(userId), Room:spawnCFrame(userId) -> CFrame?, Room:isLocked(userId).

	Remotes handled: PlaceItem, MoveItem, RemoveItem, DuplicateItem, SetItemSlot,
	TweakLayout, Undo, Redo, SetRoomName, RequestResync, and (wave 2)
	SelectionOp, Paste, SetFineTransform (Ext/Build.luau; pure logic in
	Room/Group and Room/Commands).
	Wave 2 perks go through Economy:hasPerk(player, perk) inside a pcall; when
	the Economy service (or hasPerk) is missing only "multi_select" is allowed.
	Perk failures answer { ok = false, reason = "perk_required", perk = <key> }.
	SelectionOp / Paste always queue a RoomSync for the owner (authoritative
	after a group op, predicted or not); SetFineTransform behaves like the other
	predicted item ops (RoomSync only on rejection). The copy clipboard is per
	player, kept across rounds, dropped on PlayerRemoving; Room:getClipboard(userId). OpResults carry an extra
	`rev` (room revision). The owner gets `RoomSync { rev, encoded, reason }`
	after anything it did not predict (undo/redo, tweaks, Room:apply from other
	services, rejected item ops). Rooms are NOT dropped on PlayerRemoving: Round
	reads completeness first and then calls dropRoom.

	Rooms are never built in the replicated world (blind tour, D-003). Each
	plot (limits.plotOriginStuds + index * limits.plotSpacingStuds along X)
	only gets an invisible collision slab named "Plot"; the owner's client
	renders its room locally (Build controller) from RoomState, and the tour /
	results render client-side from snapshots. RoomAssigned / RoomSync /
	RequestResync carry the owner's plot `origin` {x, y, z}.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any
local Config = require(Shared:WaitForChild("Config")) :: any
local Signal = require(Shared:WaitForChild("Signal")) :: any
local RoomShared = Shared:WaitForChild("Room")
local State = require(RoomShared:WaitForChild("State")) :: any
local History = require(RoomShared:WaitForChild("History")) :: any
local Commands = require(RoomShared:WaitForChild("Commands")) :: any
local Group = require(RoomShared:WaitForChild("Group")) :: any
local Codec = require(RoomShared:WaitForChild("Codec")) :: any
local Geometry = require(RoomShared:WaitForChild("Geometry")) :: any
local Validate = require(Shared:WaitForChild("Placement"):WaitForChild("Validate")) :: any
local Grid = require(Shared:WaitForChild("Placement"):WaitForChild("Grid")) :: any

local Room = { Priority = 20 }
Room.Changed = Signal.new()

type Rec = {
	userId: number,
	participant: any,
	state: any,
	history: any,
	locked: boolean,
	mode: string,
	plot: number,
	origin: CFrame,
	slab: BasePart?,
	slabTweaks: any,
	rev: number,
	members: { any }, -- participants sharing this room (duo); members[1] is the owner
}

local rooms: { [number]: Rec } = {}
local aliases: { [number]: number } = {} -- shared-room member userId -> owner userId

-- The room a user builds in: their own, or the shared room they are a member of.
local function recOf(userId: number?): Rec?
	if userId == nil then
		return nil
	end
	local rec = rooms[userId :: number]
	if rec then
		return rec
	end
	local owner = aliases[userId :: number]
	return if owner then rooms[owner] else nil
end
local plotsInUse: { [number]: number } = {} -- plot index -> userId
local roomsFolder: Folder? = nil
local snapshotCache: { [string]: any } = {}

local function snapshotCacheClear(userId: number?)
	if userId == nil then
		table.clear(snapshotCache)
		return
	end
	local prefix = tostring(userId) .. "|"
	for k in snapshotCache do
		if string.sub(k, 1, #prefix) == prefix then
			snapshotCache[k] = nil
		end
	end
end
local catalogCache: any = nil
local clipboards: { [number]: any } = {} -- userId -> Room/Group clip

-- ------------------------------------------------------------ helpers

local function tryService(name: string): any
	local ok, svc = pcall(Services.get, name)
	return if ok then svc else nil
end

local function limits(): any
	return Config.get("limits")
end

local function catalog(): any
	if catalogCache == nil then
		local ok, Catalog = pcall(function()
			return (require :: any)(Shared:WaitForChild("Catalog", 5))
		end)
		if ok and type(Catalog) == "table" and type(Catalog.new) == "function" then
			local built, c = pcall(Catalog.new, Config.items())
			if built then
				catalogCache = c
			end
		end
		if catalogCache == nil then
			local items = Config.items()
			catalogCache = {
				get = function(_: any, id: string): any
					return items[id]
				end,
			}
		end
	end
	return catalogCache
end

local function userIdOf(p: any): number?
	if typeof(p) == "Instance" and p:IsA("Player") then
		return (p :: Player).UserId
	elseif type(p) == "table" and type(p.UserId) == "number" then
		return p.UserId
	elseif type(p) == "number" then
		return p
	end
	return nil
end

local function isPlayer(p: any): boolean
	return typeof(p) == "Instance" and p:IsA("Player")
end

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- placedAt is stored to the millisecond (Room/Codec keeps ms), so the live
-- state and every encoded copy agree exactly
local function nowMs(): number
	return math.floor(Workspace:GetServerTimeNow() * 1000 + 0.5) / 1000
end

local function getFolder(): Folder
	if roomsFolder == nil or roomsFolder.Parent == nil then
		local f = Workspace:FindFirstChild("Rooms")
		if f == nil then
			f = Instance.new("Folder")
			f.Name = "Rooms"
			f.Parent = Workspace
		end
		roomsFolder = f :: Folder
	end
	return roomsFolder :: Folder
end

local function allocPlot(userId: number): (number, CFrame)
	for i, uid in plotsInUse do
		if uid == userId then
			plotsInUse[i] = nil
		end
	end
	local i = 0
	while plotsInUse[i] ~= nil do
		i += 1
	end
	plotsInUse[i] = userId
	local lim = limits()
	local o = lim.plotOriginStuds or { 2000, 0, 0 }
	local spacing = lim.plotSpacingStuds or 260
	return i, CFrame.new(o[1] + i * spacing, o[2], o[3])
end

local function freePlot(rec: Rec)
	if plotsInUse[rec.plot] == rec.userId then
		plotsInUse[rec.plot] = nil
	end
end

local function templateOf(rec: Rec): any
	return Config.templates()[rec.state.templateId]
end

local function ownsFor(participant: any): (string) -> boolean
	return function(itemId: string): boolean
		local def = catalog():get(itemId)
		if def == nil then
			return false
		end
		local economy = tryService("Economy")
		if isPlayer(participant) and economy and type(economy.ownsItem) == "function" then
			local ok, owns = pcall(economy.ownsItem, economy, participant, itemId)
			if ok then
				return owns == true
			end
		end
		-- no Economy (or a bot): only free items
		return def.unlock ~= nil and def.unlock.type == "free"
	end
end

-- Material / wood-finish unlocks (Economy:canUseMaterial). Fails open only when
-- the Economy service is absent (Studio without data), never on a "false" answer.
local function materialAllowed(participant: any, choice: any): boolean
	if choice == nil or not isPlayer(participant) then
		return true
	end
	local economy = tryService("Economy")
	if economy == nil or type(economy.canUseMaterial) ~= "function" then
		return true
	end
	local ok, allowed = pcall(economy.canUseMaterial, economy, participant, choice)
	return ok and allowed == true
end

local function depsFor(rec: Rec, actor: any?): any
	return {
		catalog = catalog(),
		template = templateOf(rec),
		limits = limits(),
		owns = ownsFor(actor or rec.participant),
		canUseMaterial = function(choice: any): boolean
			return materialAllowed(actor or rec.participant, choice)
		end,
		now = nowMs,
	}
end

local function economyCall(participant: any, method: string, ...: any)
	if not isPlayer(participant) then
		return
	end
	local args = table.pack(...)
	task.spawn(function()
		local economy = tryService("Economy")
		if economy and type(economy[method]) == "function" then
			local ok, err = pcall(economy[method], economy, participant, table.unpack(args, 1, args.n))
			if not ok then
				warn(`[Room] Economy:{method} failed: {err}`)
			end
		end
	end)
end

-- Wave 2 perks (data/economy.json). Fails closed, except that "multi_select" is
-- allowed when the Economy service is absent (Studio / tests without data).
local function hasPerk(participant: any, perk: string): boolean
	if not isPlayer(participant) then
		return false
	end
	local economy = tryService("Economy")
	if economy == nil or type(economy.hasPerk) ~= "function" then
		return perk == "multi_select"
	end
	local ok, has = pcall(economy.hasPerk, economy, participant, perk)
	return ok and has == true
end

local function originArray(rec: Rec): { number }
	local p = rec.origin.Position
	return { p.X, p.Y, p.Z }
end

local function sendSync(rec: Rec, reason: string?)
	local encoded: string? = nil
	for _, member in rec.members do
		if isPlayer(member) and member.Parent ~= nil then
			if encoded == nil then
				local ok, e = pcall(Codec.encode, rec.state)
				if not ok then
					return
				end
				encoded = e
			end
			Net.fire(
				"RoomSync",
				member,
				{ rev = rec.rev, encoded = encoded, reason = reason, origin = originArray(rec) }
			)
		end
	end
end

local syncQueued: { [number]: boolean } = {}
local SYNC_DEBOUNCE = 0.2

-- Debounced RoomSync (decor strokes can arrive at 10/s).
local function queueSync(rec: Rec)
	if syncQueued[rec.userId] then
		return
	end
	syncQueued[rec.userId] = true
	task.delay(SYNC_DEBOUNCE, function()
		syncQueued[rec.userId] = nil
		if rooms[rec.userId] == rec then
			sendSync(rec, nil)
		end
	end)
end

-- ------------------------------------------------------------ plots
-- Rooms are NOT built in the replicated world (that would let anyone link
-- rooms to authors during the blind tour, D-003). Each owner's client renders
-- its own room locally from RoomState; the server only keeps an invisible,
-- opaquely named collision slab under each plot so characters never fall
-- before the client has built the floor.

local function placeSlab(rec: Rec)
	if rec.slab then
		rec.slab:Destroy()
		rec.slab = nil
	end
	local template = templateOf(rec)
	local geo = template and Geometry.cached(template, rec.state.size, rec.state.tweaks, limits())
	if geo == nil then
		return
	end
	local u = limits().gridUnitStuds
	local b = geo.bounds
	local w, d = (b.maxX - b.minX) * u, (b.maxZ - b.minZ) * u
	local slab = Instance.new("Part")
	slab.Name = "Plot"
	slab.Anchored = true
	slab.CanQuery = false
	slab.CanTouch = false
	slab.Transparency = 1
	slab.Size = Vector3.new(w, 1, d)
	slab.CFrame = rec.origin * CFrame.new((b.minX + b.maxX) / 2 * u, -1.5, (b.minZ + b.maxZ) / 2 * u)
	slab.Parent = getFolder()
	rec.slab = slab
	rec.slabTweaks = rec.state.tweaks
end

local function mutate(rec: Rec, fn: (any) -> (boolean, string?, number?)): (boolean, string?, number?)
	local ok, reason, uid = fn(rec.state)
	if not ok then
		return false, reason, uid
	end
	rec.rev += 1
	snapshotCacheClear(rec.userId)
	if rec.state.tweaks ~= rec.slabTweaks then
		placeSlab(rec)
	end
	Room.Changed:fire(rec.userId, rec.state)
	return true, nil, uid
end

local function result(rec: Rec?, ok: boolean, reason: string?, uid: number?): any
	return { ok = ok, reason = reason, uid = uid, rev = if rec then rec.rev else nil }
end

-- ------------------------------------------------------------ lifecycle

local function spawnLocal(rec: Rec): CFrame
	local template = templateOf(rec)
	local u = limits().gridUnitStuds
	local geo = template and Geometry.cached(template, rec.state.size, rec.state.tweaks, limits())
	if geo == nil then
		return CFrame.new(0, 3, 0)
	end
	local b = geo.bounds
	local cx, cz = (b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2
	local best, bestD = nil, math.huge
	for k in (geo.levelIndex and geo.levelIndex[0]) or geo.cells do
		local x, z = Grid.unkey(k)
		local d = (x + 0.5 - cx) ^ 2 + (z + 0.5 - cz) ^ 2
		if d < bestD then
			best, bestD = { x = x + 0.5, z = z + 0.5 }, d
		end
	end
	local p = best or { x = cx, z = cz }
	return CFrame.new(p.x * u, 3, p.z * u)
end

local announce: (Rec, any) -> ()

local function teleport(rec: Rec, who: any?)
	local target = who or rec.participant
	if not isPlayer(target) then
		return
	end
	local character = (target :: Player).Character
	if character then
		pcall(function()
			character:PivotTo(rec.origin * spawnLocal(rec))
		end)
	end
end

-- RoomAssigned + teleport for one member of `rec`.
announce = function(rec: Rec, participant: any)
	if isPlayer(participant) then
		-- Roblox turns non-sequential number keys into strings on the wire, so the
		-- raw state is sent without them (items as an array `itemList`); clients
		-- decode `encoded` for the authoritative room.
		local payload = State.clone(rec.state)
		local list = {}
		for _, uid in State.sortedUids(payload) do
			table.insert(list, payload.items[uid])
		end
		payload.items = {}
		payload.itemList = list
		if payload.tweaks then
			payload.tweaks.wallLengthDeltas = nil
		end
		local ok, encoded = pcall(Codec.encode, rec.state)
		payload.encoded = if ok then encoded else nil
		payload.rev = rec.rev
		payload.origin = originArray(rec)
		pcall(Net.fire, "RoomAssigned", participant, payload)
		teleport(rec, participant)
	end
end

local function install(participant: any, state: any, mode: string): Rec?
	local userId = userIdOf(participant)
	if userId == nil then
		return nil
	end
	local old = rooms[userId]
	if old then
		if old.slab then
			old.slab:Destroy()
		end
		freePlot(old)
		snapshotCacheClear(userId)
		for _, m in old.members do
			local mid = userIdOf(m)
			if mid and aliases[mid] == userId then
				aliases[mid] = nil
			end
		end
	end
	-- leaving a shared room as a member
	local sharedOwner = aliases[userId]
	if sharedOwner then
		aliases[userId] = nil
		local shared = rooms[sharedOwner]
		if shared then
			for i = #shared.members, 1, -1 do
				if userIdOf(shared.members[i]) == userId then
					table.remove(shared.members, i)
				end
			end
		end
	end
	local plot, origin = allocPlot(userId)
	local rec: Rec = {
		userId = userId,
		participant = participant,
		state = state,
		history = History.new(limits().undoDepth),
		locked = false,
		mode = mode,
		plot = plot,
		origin = origin,
		slab = nil,
		slabTweaks = nil,
		rev = 1,
		members = { participant },
	}
	rooms[userId] = rec
	placeSlab(rec)
	announce(rec, participant)
	Room.Changed:fire(userId, state)
	return rec
end

function Room:createRooms(participants: { any }, templateId: string, size: string, mode: string)
	local template = Config.templates()[templateId]
	if template == nil then
		warn("[Room] createRooms: unknown template " .. tostring(templateId))
		return
	end
	for _, p in participants do
		local userId = userIdOf(p)
		if userId then
			install(p, State.new(userId, templateId, size, template), mode or "Competitive")
		end
	end
end

function Room:createFreeplayRoom(player: any, templateId: string, size: string)
	self:createRooms({ player }, templateId, size, "Freeplay")
end

function Room:getRoom(player: any): any
	local rec = recOf(userIdOf(player))
	return if rec then rec.state else nil
end

function Room:getRoomByUserId(userId: number): any
	local rec = recOf(userId)
	return if rec then rec.state else nil
end

function Room:getPlotOrigin(userId: number): CFrame?
	local rec = recOf(userId)
	return if rec then rec.origin else nil
end

function Room:spawnCFrame(userId: number): CFrame?
	local rec = recOf(userId)
	return if rec then rec.origin * spawnLocal(rec) else nil
end

function Room:getGeometry(userId: number): any
	local rec = recOf(userId)
	local template = rec and templateOf(rec)
	if template == nil then
		return nil
	end
	return Geometry.cached(template, rec.state.size, rec.state.tweaks, limits())
end

function Room:getClipboard(userId: number): any
	return clipboards[userId]
end

function Room:isLocked(userId: number): boolean
	local rec = recOf(userId)
	return rec ~= nil and rec.locked
end

-- Shared by Room:apply (which echoes RoomSync) and the predicted item remotes (which don't).
local function applyCmd(participant: any, cmd: any): (any, Rec?)
	local rec = recOf(userIdOf(participant))
	if rec == nil then
		return result(nil, false, "no_room"), nil
	end
	if rec.locked then
		return result(rec, false, "locked"), rec
	end
	if type(cmd) ~= "table" or type(cmd.apply) ~= "function" or type(cmd.revert) ~= "function" then
		return result(rec, false, "bad_command"), rec
	end
	local ok, reason, uid = mutate(rec, function(room)
		return rec.history:execute(room, cmd)
	end)
	return result(rec, ok, reason, uid), rec
end

function Room:apply(participant: any, cmd: any): any
	local res, rec = applyCmd(participant, cmd)
	if res.ok and rec then
		queueSync(rec)
	end
	return res
end

function Room:lockAll()
	local t = now()
	for _, rec in rooms do
		if rec.mode ~= "Freeplay" then
			rec.locked = true
			rec.state.submittedAt = rec.state.submittedAt or t
		end
	end
end

local function drop(rec: Rec)
	if rec.slab then
		rec.slab:Destroy()
	end
	freePlot(rec)
	rooms[rec.userId] = nil
	for _, m in rec.members do
		local mid = userIdOf(m)
		if mid and aliases[mid] == rec.userId then
			aliases[mid] = nil
		end
	end
	snapshotCacheClear(rec.userId)
end

--- Drops a user's room. For a shared room, a leaving member (or owner) only
--- leaves it; the room (still keyed by the owner's id) is dropped with its
--- last member.
function Room:dropRoom(userId: number)
	local rec = recOf(userId)
	if rec == nil then
		return
	end
	if #rec.members > 1 then
		for i = #rec.members, 1, -1 do
			if userIdOf(rec.members[i]) == userId then
				table.remove(rec.members, i)
			end
		end
		aliases[userId] = nil
		if userIdOf(rec.participant) == userId then
			rec.participant = rec.members[1]
		end
		return
	end
	drop(rec)
end

--- Duo: one room for every participant in `players`, keyed by players[1].UserId.
--- Every member resolves to it (getRoom, apply, snapshot, remotes) and shares
--- its undo history and plot. Returns the RoomState, or false.
function Room:createSharedRoom(players: { any }, templateId: string, size: string, mode: string): any
	local template = Config.templates()[templateId]
	if template == nil or type(players) ~= "table" or #players == 0 then
		return false
	end
	local ownerId = userIdOf(players[1])
	if ownerId == nil or template.sizes[size] == nil then
		return false
	end
	for _, p in players do
		local id = userIdOf(p)
		if id == nil then
			return false
		end
		if id ~= ownerId then
			local own = rooms[id]
			if own then
				drop(own)
			end
		end
	end
	local rec = install(players[1], State.new(ownerId, templateId, size, template), mode or "Competitive")
	if rec == nil then
		return false
	end
	for i = 2, #players do
		local id = userIdOf(players[i]) :: number
		if id ~= ownerId then
			aliases[id] = ownerId
			table.insert(rec.members, players[i])
			announce(rec, players[i])
		end
	end
	return rec.state
end

function Room:clearAll(keepUserIds: { number }?)
	local keep: { [number]: boolean } = {}
	for _, id in keepUserIds or {} do
		keep[id] = true
	end
	for userId, rec in rooms do
		if not keep[userId] then
			drop(rec)
		end
	end
end

-- Removes items that are unknown or no longer valid (e.g. a saved room loaded
-- after a catalog or template change), dropping mounted children with them.
local function sanitizeLoaded(state: any, template: any, owns: (string) -> boolean)
	local cat = catalog()
	local lim = limits()
	local geo = Geometry.build(template, state.size, state.tweaks, lim)
	if geo == nil then
		state.tweaks = {}
	end
	for uid, it in state.items do
		if cat:get(it.itemId) == nil or not owns(it.itemId) then
			state.items[uid] = nil -- unknown, or no longer owned
		end
	end
	for _ = 1, 200 do
		local ok, _, uid = Validate.checkRoom(state, cat, template, lim)
		if ok or uid == nil then
			break
		end
		for _, d in State.descendants(state, uid) do
			state.items[d] = nil
		end
		state.items[uid] = nil
	end
	-- orphaned mounts
	local changed = true
	while changed do
		changed = false
		for uid, it in state.items do
			if it.parentUid and state.items[it.parentUid] == nil then
				state.items[uid] = nil
				changed = true
			end
		end
	end
	local maxUid = 0
	for uid in state.items do
		maxUid = math.max(maxUid, uid)
	end
	state.nextUid = math.max(state.nextUid or 1, maxUid + 1)
	State.recount(state, cat)
	-- enforce caps by dropping the newest items
	local uids = State.sortedUids(state)
	while (state.itemCount > lim.itemCap or state.lightCount > lim.lightCap) and #uids > 0 do
		local u = table.remove(uids) :: number
		if state.items[u] then
			for _, d in State.descendants(state, u) do
				state.items[d] = nil
			end
			state.items[u] = nil
			State.recount(state, cat)
		end
	end
	while #state.canvases > (lim.maxCanvasesPerRoom or 4) do
		table.remove(state.canvases)
	end
end

function Room:loadForFreeplay(player: any, room: any): any
	local userId = userIdOf(player)
	if userId == nil or type(room) ~= "table" then
		return { ok = false, reason = "bad_room" }
	end
	local template = Config.templates()[room.templateId]
	if template == nil or template.sizes[room.size] == nil then
		return { ok = false, reason = "unknown_template" }
	end
	-- Round-trip through the codec with limits: rejects malformed values and
	-- clamps lights / ambient into range (counts are recomputed below).
	local okDec, state = pcall(function()
		local copy = State.clone(room)
		State.recount(copy, catalog())
		for uid in copy.items do
			copy.nextUid = math.max(copy.nextUid or 1, uid + 1)
		end
		return Codec.decode(Codec.encode(copy), limits())
	end)
	if not okDec or type(state) ~= "table" then
		return { ok = false, reason = "bad_room" }
	end
	state.ownerUserId = userId
	state.submittedAt = nil
	sanitizeLoaded(state, template, ownsFor(player))
	local rec = install(player, state, "Freeplay")
	return result(rec, rec ~= nil, if rec then nil else "bad_room")
end

--- Replaces a room's contents with a validated copy of `seed` (remix): runs it
--- through the Codec with limits and Placement (invalid items dropped; any
--- catalog item is allowed, ownership is not required for a seed), keeps the
--- room name, clears the undo history, fires Changed and RoomSync. It is not a
--- player action (no quests, no history entry). False when there is no room,
--- the room is locked or the seed is unusable.
function Room:seedRoom(userId: number, seed: any): boolean
	local rec = recOf(userId)
	if rec == nil or rec.locked or type(seed) ~= "table" then
		return false
	end
	local template = Config.templates()[seed.templateId]
	if template == nil or template.sizes[seed.size] == nil then
		return false
	end
	local okDec, state = pcall(function()
		local copy = State.clone(seed)
		copy.ownerUserId = rec.userId
		local cat = catalog()
		for uid, it in copy.items do
			if type(it) ~= "table" or cat:get(it.itemId) == nil then
				copy.items[uid] = nil -- unknown items (mounted children go with sanitizeLoaded)
			end
		end
		State.recount(copy, cat)
		for uid in copy.items do
			copy.nextUid = math.max(copy.nextUid or 1, uid + 1)
		end
		return Codec.decode(Codec.encode(copy), limits())
	end)
	if not okDec or type(state) ~= "table" then
		warn("[Room] seedRoom: bad seed: " .. tostring(state))
		return false
	end
	state.ownerUserId = rec.userId
	state.name = rec.state.name
	state.submittedAt = nil
	sanitizeLoaded(state, template, function(itemId: string): boolean
		return catalog():get(itemId) ~= nil
	end)
	rec.state = state
	rec.history = History.new(limits().undoDepth)
	rec.rev += 1
	snapshotCacheClear(rec.userId)
	if state.tweaks ~= rec.slabTweaks then
		placeSlab(rec)
	end
	Room.Changed:fire(rec.userId, state)
	sendSync(rec, "seeded")
	return true
end

-- ------------------------------------------------------------ snapshot

local function themeFromContext(): any
	local round = tryService("Round")
	if round and type(round.getContext) == "function" then
		local ok, ctx = pcall(round.getContext, round)
		if ok and type(ctx) == "table" then
			local th = ctx.theme
			if type(th) == "table" then
				return th
			elseif type(th) == "string" then
				return Config.themes()[th]
			end
		end
	end
	return nil
end

local function focusOf(state: any, theme: any): any
	local cat = catalog()
	local bestUid, bestScore = nil, 0
	if theme then
		for uid, it in state.items do
			local def = cat:get(it.itemId)
			if def then
				local score = 0
				for tag, w in def.themeTags do
					score += w * ((theme.requiredTags and theme.requiredTags[tag] or 0) + (theme.bonusTags and theme.bonusTags[tag] or 0))
				end
				if score > bestScore or (score == bestScore and bestUid and uid < bestUid) then
					bestUid, bestScore = uid, score
				end
			end
		end
		if bestUid and bestScore > 0 then
			return { uid = bestUid, reason = "top_tagged" }
		end
	end
	bestUid, bestScore = nil, -1
	for uid, it in state.items do
		local n = 0
		for _ in it.colors do
			n += 1
		end
		if n > bestScore or (n == bestScore and bestUid and uid < bestUid) then
			bestUid, bestScore = uid, n
		end
	end
	return if bestUid then { uid = bestUid, reason = "most_colorful" } else nil
end

local function phaseNow(): string
	local round = tryService("Round")
	if round and type(round.getPhase) == "function" then
		local ok, ph = pcall(round.getPhase, round)
		if ok and type(ph) == "string" then
			return ph
		end
	end
	return "Tour"
end

-- viewer: a Player or bot table (per-viewer hides), or a trust number (legacy, cached per tier).
local function buildSnapshot(userId: number, viewer: any, context: string): any
	local rec = recOf(userId)
	if rec == nil then
		return nil
	end
	-- a bare number is Round's legacy viewer trust tier, not a user
	local viewerId = if type(viewer) == "number" then nil else userIdOf(viewer)
	local resultsOrLater = context == "results"
	if context == "tour" then
		local ph = phaseNow()
		resultsOrLater = ph == "Results" or ph == "Intermission" or ph == "Freeplay"
	end
	local key = `{userId}|{viewerId or ("t" .. tostring(viewer))}|{context}|{resultsOrLater}|{rec.rev}`
	local cached = snapshotCache[key]
	if cached then
		return cached
	end
	local state = State.clone(rec.state)
	local moderation = tryService("Moderation")
	-- Canvas policy: tour snapshots carry no canvases before Results; results
	-- snapshots carry them. Hidden canvases are always dropped; low-trust
	-- authors are blurred (per Moderation's canvasPolicy, or by trust tier).
	local include = resultsOrLater
	local blur = true
	if moderation and type(moderation.trustTier) == "function" then
		local ok, tier = pcall(moderation.trustTier, moderation, userId)
		if ok and type(tier) == "number" then
			local okCfg, mcfg = pcall(Config.get, "moderation")
			local below = if okCfg
					and type(mcfg) == "table"
					and mcfg.canvas
				then mcfg.canvas.blurBelowTier or 1
				else 1
			blur = tier < below
		end
	end
	if moderation and type(moderation.canvasPolicy) == "function" then
		local ctx = if resultsOrLater then "results" else "tour"
		local ok, policy = pcall(moderation.canvasPolicy, moderation, userId, viewerId, ctx)
		if ok and type(policy) == "table" then
			include = include and policy.include == true
			blur = policy.blur == true
		end
	end
	if viewerId == userId then
		include, blur = true, false
	end
	local kept = {}
	if include then
		for _, c in state.canvases do
			if not c.hidden then
				table.insert(kept, c)
			end
		end
	end
	state.canvases = kept
	local name = State.DEFAULT_NAME
	if moderation and type(moderation.filteredRoomName) == "function" then
		local ok, n = pcall(moderation.filteredRoomName, moderation, userId)
		if ok and type(n) == "string" and n ~= "" then
			name = n
		end
	end
	state.name = name
	state.ownerUserId = 0 -- authors stay hidden
	state.submittedAt = nil
	for _, it in state.items do
		it.placedAt = 0 -- timing could fingerprint a builder
	end
	local theme = themeFromContext()
	local snap = {
		name = name,
		themeId = if theme then theme.id else "",
		moodBadge = state.ambient and state.ambient.preset or "custom",
		encoded = Codec.encode(state),
		blurCanvases = blur and #kept > 0,
		focus = focusOf(state, theme),
	}
	snapshotCache[key] = snap
	return snap
end

--- Tour snapshot (no canvases before Results). `viewer` may be a Player, a bot
--- table or (legacy) the viewer's trust number. Cached per viewer and revision.
function Room:snapshot(userId: number, viewer: any): any
	return buildSnapshot(userId, viewer, "tour")
end

--- Results / highlight reel / gallery snapshot: canvases included (hidden ones
--- dropped, per-viewer hides honoured), blur set for low-trust authors.
function Room:resultsSnapshot(userId: number, viewer: any): any
	return buildSnapshot(userId, viewer, "results")
end

-- ------------------------------------------------------------ remote handlers

-- The player's room; a rejoined player (new Player instance, same UserId)
-- replaces the stale instance so ownership checks and RoomSync reach them.
local function recFor(player: Player): Rec?
	local rec = recOf(player.UserId)
	if rec then
		for i, m in rec.members do
			if m ~= player and userIdOf(m) == player.UserId then
				rec.members[i] = player
			end
		end
		if rec.participant ~= player and userIdOf(rec.participant) == player.UserId then
			rec.participant = player
		end
	end
	return rec
end

local function itemOp(player: Player, makeCmd: (Rec) -> any, after: ((Rec, any) -> ())?): any
	local rec = recFor(player)
	if rec == nil then
		return { ok = false, reason = "no_room" }
	end
	local res = applyCmd(player, makeCmd(rec))
	if res.ok then
		if after then
			after(rec, res)
		end
	else
		queueSync(rec) -- the client predicted this op; correct it (debounced)
	end
	return res
end

local function syncedOp(player: Player, fn: (Rec) -> any): any
	local rec = recFor(player)
	if rec == nil then
		return { ok = false, reason = "no_room" }
	end
	local res = fn(rec)
	queueSync(rec)
	return res
end

function Room:Init()
	Net.handle("PlaceItem", function(player: Player, req: any)
		return itemOp(player, function(rec)
			return Commands.place(req, depsFor(rec, player))
		end, function()
			economyCall(player, "questEvent", "item_placed")
			economyCall(player, "noteRecent", req.itemId)
		end)
	end)
	Net.handle("MoveItem", function(player: Player, req: any)
		return itemOp(player, function(rec)
			return Commands.move(req, depsFor(rec, player))
		end)
	end)
	Net.handle("RemoveItem", function(player: Player, req: any)
		return itemOp(player, function(rec)
			return Commands.remove(req.uid, depsFor(rec, player))
		end)
	end)
	Net.handle("DuplicateItem", function(player: Player, req: any)
		local cmd: any = nil
		return itemOp(player, function(rec)
			cmd = Commands.duplicate(req, depsFor(rec, player))
			return cmd
		end, function(rec, res)
			local it = res.uid and rec.state.items[res.uid]
			if it then
				-- the copy includes mounted children: tell the client every new uid
				res.uids = if cmd and cmd.uids then table.clone(cmd.uids) else nil
				economyCall(player, "questEvent", "item_placed")
			end
		end)
	end)
	Net.handle("SetItemSlot", function(player: Player, req: any)
		if not materialAllowed(player, req.material) then
			return { ok = false, reason = "locked_material" }
		end
		return itemOp(player, function(rec)
			return Commands.setSlot(req, depsFor(rec, player))
		end, function()
			economyCall(player, "questEvent", "item_recolored")
		end)
	end)
	Net.handle("SelectionOp", function(player: Player, req: any)
		local rec = recFor(player)
		if rec == nil then
			return { ok = false, reason = "no_room" }
		end
		if #req.uids > 1 and not hasPerk(player, "multi_select") then
			return { ok = false, reason = "perk_required", perk = "multi_select", rev = rec.rev }
		end
		if req.op == "copy" then
			local clip, why = Group.capture(rec.state, req.uids, catalog(), limits().gridUnitStuds)
			if clip == nil then
				return { ok = false, reason = why, rev = rec.rev }
			end
			clipboards[player.UserId] = clip
			local copied = {}
			for _, e in clip.entries do
				table.insert(copied, e.root.uid)
			end
			return { ok = true, uids = copied, rev = rec.rev }
		end
		if rec.locked then
			return result(rec, false, "locked")
		end
		local cmd, info = Group.selectionOp(req, depsFor(rec, player))
		local res = applyCmd(player, cmd)
		if res.ok then
			res.uids = table.clone(info.uids)
			if req.op == "duplicate" then
				economyCall(player, "questEvent", "item_placed")
			elseif req.op == "recolor" then
				economyCall(player, "questEvent", "item_recolored")
			end
		end
		queueSync(rec)
		return res
	end)
	Net.handle("Paste", function(player: Player, req: any)
		local rec = recFor(player)
		if rec == nil then
			return { ok = false, reason = "no_room" }
		end
		local clip = clipboards[player.UserId]
		if clip == nil then
			return { ok = false, reason = "empty_clipboard", rev = rec.rev }
		end
		if #clip.entries > 1 and not hasPerk(player, "multi_select") then
			return { ok = false, reason = "perk_required", perk = "multi_select", rev = rec.rev }
		end
		local cmd, info = Group.paste(clip, req, depsFor(rec, player))
		local res = applyCmd(player, cmd)
		if res.ok then
			res.uids = table.clone(info.uids)
			economyCall(player, "questEvent", "item_placed")
		end
		queueSync(rec)
		return res
	end)
	Net.handle("SetFineTransform", function(player: Player, req: any)
		if (req.angle ~= nil or req.fine ~= nil) and not hasPerk(player, "free_rotate") then
			return { ok = false, reason = "perk_required", perk = "free_rotate" }
		end
		if req.scale ~= nil and not hasPerk(player, "resize") then
			return { ok = false, reason = "perk_required", perk = "resize" }
		end
		return itemOp(player, function(rec)
			return Commands.fineTransform(req, depsFor(rec, player))
		end)
	end)
	Net.handle("ReplaceItem", function(player: Player, req: any)
		local cmd: any = nil
		return itemOp(player, function(rec)
			cmd = Commands.replaceItem(req, depsFor(rec, player))
			return cmd
		end, function(_rec, res)
			res.uids = { req.uid } -- the item keeps its uid
			res.removed = if cmd and #cmd.removed > 0 then table.clone(cmd.removed) else nil
			economyCall(player, "noteRecent", req.itemId)
		end)
	end)
	Net.handle("CopyStyle", function(player: Player, req: any)
		local cmd: any = nil
		return itemOp(player, function(rec)
			cmd = Commands.copyStyle(req, depsFor(rec, player))
			return cmd
		end, function(_rec, res)
			res.uids = if cmd then table.clone(cmd.uids) else nil
			economyCall(player, "questEvent", "item_recolored")
		end)
	end)
	Net.handle("TweakLayout", function(player: Player, tweaks: any)
		return syncedOp(player, function(rec)
			return (applyCmd(player, Commands.tweak(tweaks, depsFor(rec, player))))
		end)
	end)
	Net.handle("Undo", function(player: Player)
		return syncedOp(player, function(rec)
			if rec.locked then
				return result(rec, false, "locked")
			end
			local ok, reason = mutate(rec, function(room)
				local done, why = rec.history:undo(room)
				return done, why, nil
			end)
			return result(rec, ok, reason)
		end)
	end)
	Net.handle("Redo", function(player: Player)
		return syncedOp(player, function(rec)
			if rec.locked then
				return result(rec, false, "locked")
			end
			local ok, reason = mutate(rec, function(room)
				local done, why = rec.history:redo(room)
				return done, why, nil
			end)
			return result(rec, ok, reason)
		end)
	end)
	Net.handle("SetRoomName", function(player: Player, req: any)
		local rec = recFor(player)
		if rec == nil then
			return { ok = false, reason = "no_room" }
		end
		local maxLen = limits().roomNameMaxLength or 40
		local raw = string.sub(req.name, 1, maxLen)
		raw = string.gsub(raw, "^%s+", "")
		raw = string.gsub(raw, "%s+$", "")
		local name = raw
		local moderation = tryService("Moderation")
		if moderation and type(moderation.filterForBroadcast) == "function" then
			local ok, filtered = pcall(moderation.filterForBroadcast, moderation, raw, player.UserId)
			name = if ok and type(filtered) == "string" then filtered else ""
		end
		if name == "" or string.match(name, "^[#%s]*$") then
			name = State.DEFAULT_NAME
		end
		if recOf(player.UserId) ~= rec then
			return { ok = false, reason = "no_room" } -- room replaced while the filter yielded
		end
		rec.state.name = name
		rec.rev += 1
		snapshotCacheClear(rec.userId)
		Room.Changed:fire(rec.userId, rec.state)
		return result(rec, true)
	end)
	Net.handle("RequestResync", function(player: Player)
		local rec = recFor(player)
		if rec == nil then
			return { ok = false, reason = "no_room" }
		end
		local ok, encoded = pcall(Codec.encode, rec.state)
		if not ok then
			return { ok = false, reason = "server_error" }
		end
		return { ok = true, rev = rec.rev, encoded = encoded, locked = rec.locked, origin = originArray(rec) }
	end)
end

function Room:Start()
	Players.PlayerRemoving:Connect(function(player)
		clipboards[player.UserId] = nil
	end)
	-- Re-teleport builders who respawn while their room exists.
	Players.PlayerAdded:Connect(function(player)
		-- a builder rejoining into a kept room gets it back (rebound to the new Player)
		local kept = recFor(player)
		if kept then
			task.defer(function()
				if recOf(player.UserId) == kept and player.Parent ~= nil then
					announce(kept, player)
				end
			end)
		end
		player.CharacterAdded:Connect(function()
			local rec = recFor(player)
			if rec then
				task.defer(teleport, rec, player)
			end
		end)
	end)
	for _, player in Players:GetPlayers() do
		player.CharacterAdded:Connect(function()
			local rec = recFor(player)
			if rec then
				task.defer(teleport, rec, player)
			end
		end)
	end
end

return Room
