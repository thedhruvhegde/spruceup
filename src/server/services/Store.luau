--!strict
--[[
	Store service — developer products, game passes and VIP servers.

	ProcessReceipt (D-016), in order:
	  1. player not in this server or profile not loaded -> NotProcessedYet
	  2. PurchaseId already in profile.purchases -> make sure it is saved,
	     then PurchaseGranted (replays never grant twice)
	  3. unknown / disabled product -> NotProcessedYet (Roblox retries later)
	  4. grant in the profile (Shared/Economy/Receipts), SAVE, and only once
	     the save has committed return PurchaseGranted; otherwise
	     NotProcessedYet (the PurchaseId is in the unsaved profile, so a
	     retry on this server can't double-grant; a retry on another server
	     sees the last committed profile, which doesn't have it).

	Game passes: UserOwnsGamePassAsync, cached per player for
	store.passCacheSeconds, refreshed on PromptGamePassPurchaseFinished.
	VIP servers: game.PrivateServerId ~= "" and PrivateServerOwnerId ~= 0.
	Perks are cosmetic/convenience only; nothing here touches scoring.

	API
	  Store:ownedPasses(player) -> { [passKey]: boolean }   (non-yielding, cached)
	  Store:ownsPass(player, passKey) -> boolean             (may yield on cache miss)
	  Store:isVipServer() -> boolean, Store:vipServerOwnerId() -> number
	  Store:vipPerks() -> { string }
]]
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Services = require(script.Parent.Parent.Services) :: any
local Net = require(script.Parent.Parent.Net) :: any

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local ReceiptFlow = require(Shared:WaitForChild("Economy"):WaitForChild("ReceiptFlow")) :: any

local Store = { Priority = 15 }

local storeCfg: any
local profileCfg: any
local gallerySlotsCfg: any
local productsById: { [number]: any } = {}
local passesByKey: { [string]: any } = {}
local passKeyById: { [number]: string } = {}
type PassCache = { at: number, owned: { [string]: boolean }, refreshing: boolean }
local passCache: { [Player]: PassCache } = {}

local function data(): any
	return Services.get("Data")
end

local function telemetry(event: string, fields: { [string]: any }, player: Player?)
	local ok, t = pcall(Services.get, "Telemetry")
	if ok and t and t.log then
		pcall(t.log, t, event, fields, player)
	end
end

-- ---------------------------------------------------------------- passes

local function refreshPasses(player: Player)
	local entry = passCache[player]
	if entry == nil then
		entry = { at = 0, owned = {}, refreshing = false }
		passCache[player] = entry
	end
	if entry.refreshing then
		while entry.refreshing do
			task.wait(0.1)
		end
		return
	end
	entry.refreshing = true
	for key, pass in passesByKey do
		local ok, owns = pcall(function()
			return MarketplaceService:UserOwnsGamePassAsync(player.UserId, pass.gamePassId)
		end)
		if ok then
			entry.owned[key] = owns == true
		end -- on failure keep the previous value (never revoke on an outage)
	end
	entry.at = os.clock()
	entry.refreshing = false
end

function Store:ownedPasses(player: Player): { [string]: boolean }
	local entry = passCache[player]
	if entry == nil or os.clock() - entry.at > (storeCfg.passCacheSeconds or 300) then
		task.spawn(refreshPasses, player)
	end
	return if entry then table.clone(entry.owned) else {}
end

function Store:ownsPass(player: Player, key: string): boolean
	if passesByKey[key] == nil then
		return false
	end
	local entry = passCache[player]
	if entry == nil then
		refreshPasses(player)
		entry = passCache[player]
	end
	return entry ~= nil and entry.owned[key] == true
end

-- ---------------------------------------------------------------- VIP servers

function Store:isVipServer(): boolean
	return game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0
end

function Store:vipServerOwnerId(): number
	return if self:isVipServer() then game.PrivateServerOwnerId else 0
end

function Store:vipPerks(): { string }
	if not self:isVipServer() then
		return {}
	end
	return table.clone(storeCfg.vipServer and storeCfg.vipServer.perks or {})
end

-- ---------------------------------------------------------------- receipts

local function processReceipt(info: any): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(info.PlayerId)
	if player == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local product = productsById[info.ProductId]
	local decision, detail = ReceiptFlow.decide({
		hasProfile = function()
			return data():waitForProfile(player, 15) ~= nil
		end,
		update = function(fn)
			return data():update(player, fn)
		end,
		saveNow = function()
			return data():saveNow(player)
		end,
		product = function(id)
			return productsById[id]
		end,
		now = os.time,
		cfg = {
			maxReceipts = profileCfg.maxReceipts,
			receiptKeepDays = profileCfg.receiptKeepDays,
			gallerySlotsMax = gallerySlotsCfg.max,
		},
	}, info)
	if decision ~= "PurchaseGranted" then
		warn(`[Store] receipt {tostring(info.PurchaseId)} (product {info.ProductId}) not processed: {detail}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if detail == "granted" and product then
		telemetry(
			"purchase",
			{ productKey = product.key, robux = info.CurrencySpent, kind = product.kind },
			player
		)
		Net.fire("Notice", player, { code = "purchase_granted", args = { key = product.key } })
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

-- ---------------------------------------------------------------- catalog

local function catalogFor(player: Player)
	local products = {}
	for id, p in productsById do
		table.insert(products, {
			key = p.key,
			productId = id,
			kind = p.kind,
			title = p.title,
			description = p.description,
		})
	end
	local owned = Store:ownedPasses(player)
	local passes = {}
	for key, p in passesByKey do
		table.insert(passes, {
			key = key,
			gamePassId = p.gamePassId,
			title = p.title,
			description = p.description,
			owned = owned[key] == true,
		})
	end
	telemetry("store_view", { tab = "catalog" }, player)
	return { ok = true, products = products, passes = passes, isVipServer = Store:isVipServer() }
end

-- ---------------------------------------------------------------- lifecycle

function Store:Init()
	storeCfg = Config.get("store")
	local econ = Config.get("economy")
	profileCfg = econ.profile
	gallerySlotsCfg = econ.gallerySlots
	for _, p in storeCfg.products do
		if type(p.productId) == "number" and p.productId ~= 0 then
			productsById[p.productId] = p
		end
	end
	for _, p in storeCfg.passes do
		if type(p.gamePassId) == "number" and p.gamePassId ~= 0 then
			passesByKey[p.key] = p
			passKeyById[p.gamePassId] = p.key
		end
	end
	-- Exactly one script may set this callback (Store owns it).
	MarketplaceService.ProcessReceipt = processReceipt
	Net.handle("GetStoreCatalog", catalogFor)
end

function Store:Start()
	Players.PlayerAdded:Connect(function(p)
		refreshPasses(p)
	end)
	for _, p in Players:GetPlayers() do
		task.spawn(refreshPasses, p)
	end
	Players.PlayerRemoving:Connect(function(p)
		passCache[p] = nil
	end)
	-- The client-side prompt result is only a hint: re-verify with
	-- UserOwnsGamePassAsync before any perk is granted (QA #7). Roblox can
	-- take a moment to report a fresh purchase, so retry a few times.
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, gamePassId, wasPurchased)
		local key = passKeyById[gamePassId]
		if key == nil or not wasPurchased then
			return
		end
		task.spawn(function()
			for attempt = 1, 4 do
				local ok, owns = pcall(function()
					return MarketplaceService:UserOwnsGamePassAsync(player.UserId, gamePassId)
				end)
				if ok and owns == true then
					local entry = passCache[player]
					if entry == nil then
						entry = { at = os.clock(), owned = {}, refreshing = false }
						passCache[player] = entry
					end
					entry.owned[key] = true
					telemetry("pass_purchase", { passKey = key }, player)
					Net.fire("Notice", player, { code = "pass_granted", args = { key = key } })
					return
				end
				if player.Parent ~= Players then
					return
				end
				task.wait(2 * attempt)
			end
		end)
	end)
end

return Store
