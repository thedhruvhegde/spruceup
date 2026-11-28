--!strict
-- ProcessReceipt decision against a failing fake DataStore (QA #2, D-016):
-- PurchaseGranted only after the grant is in the profile AND saved.
local FakeStore = require("../data/FakeStore")
local Session = require("../../../src/shared/Data/Session")
local Schema = require("../../../src/shared/Data/Schema")
local Size = require("../../../src/shared/Data/Size")
local ReceiptFlow = require("../../../src/shared/Economy/ReceiptFlow")

local cfg = {
	lockStaleSeconds = 600,
	lockWaitAttempts = 3,
	retryAttempts = 3,
	retryBaseSeconds = 1,
	retryMaxSeconds = 4,
	hardMaxBytes = 4_000_000,
}
local PACK = { key = "pack", productId = 111, kind = "item_pack", packKey = "velvet_lounge" }

-- Minimal stand-in for the Data service: copy-on-write update with a soft
-- size budget, and saveNow through Session (same contract as Data.luau).
local function fakeData(store: any, softMax: number)
	local env = {
		store = store,
		now = function()
			return 1000
		end,
		sleep = function(_s: number) end,
		cfg = cfg,
	}
	local profile: any = assert(Session.load(env, "u_1", "A:1", "A"))
	local d = { loaded = true, version = 0, saved = 0 }
	function d.update(fn: (any) -> any): (boolean, any)
		local copy = Schema.deepCopy(profile)
		local r = fn(copy)
		if r == false then
			return false, "aborted"
		end
		if not Size.check(copy, softMax) then
			return false, "over_budget"
		end
		profile = copy
		d.version += 1
		return true, r
	end
	function d.saveNow(): (boolean, string?)
		if d.saved >= d.version then
			return true, nil
		end
		local v = d.version
		local ok, err = Session.save(env, "u_1", "A:1", profile, false)
		if ok then
			d.saved = v
		end
		return ok, err
	end
	function d.profile(): any
		return profile
	end
	return d
end

local function deps(d: any): any
	return {
		hasProfile = function()
			return d.loaded
		end,
		update = d.update,
		saveNow = d.saveNow,
		product = function(id: number)
			return if id == PACK.productId then PACK else nil
		end,
		now = function()
			return 1000
		end,
		cfg = { maxReceipts = 1000, receiptKeepDays = 120 },
	}
end

local function receipt(id: string): any
	return { PurchaseId = id, ProductId = PACK.productId, PlayerId = 1 }
end

return function(T)
	T.describe("Economy.ReceiptFlow", function()
		T.it("grants and saves, then acknowledges; replays acknowledge without regranting", function()
			local store = FakeStore.new()
			local d = fakeData(store, 1e6)
			T.expect((ReceiptFlow.decide(deps(d), receipt("p1")))).toBe("PurchaseGranted")
			T.expect(store:read("u_1").data.purchases.p1 ~= nil).toBe(true)
			local calls = store.calls
			local dec, status = ReceiptFlow.decide(deps(d), receipt("p1"))
			T.expect(dec).toBe("PurchaseGranted")
			T.expect(status).toBe("duplicate")
			T.expect(store.calls).toBe(calls) -- already saved: no extra write
		end)
		T.it("save failure -> NotProcessedYet; the retry after recovery grants once", function()
			local store = FakeStore.new()
			local d = fakeData(store, 1e6)
			for _ = 1, cfg.retryAttempts do
				store:failNext("before")
			end
			local dec, why = ReceiptFlow.decide(deps(d), receipt("p2"))
			T.expect(dec).toBe("NotProcessedYet")
			T.expect(string.find(why or "", "save_failed", 1, true) ~= nil).toBe(true)
			T.expect(store:read("u_1").data.purchases.p2).toBe(nil) -- nothing persisted
			-- Roblox retries: the in-memory profile already holds p2, so the
			-- retry only saves it (no second grant) and then acknowledges.
			local dec2, status2 = ReceiptFlow.decide(deps(d), receipt("p2"))
			T.expect(dec2).toBe("PurchaseGranted")
			T.expect(status2).toBe("duplicate")
			T.expect(store:read("u_1").data.packs.velvet_lounge).toBe(true)
		end)
		T.it("update refused (over budget) -> NotProcessedYet and nothing granted", function()
			local store = FakeStore.new()
			local d = fakeData(store, 10) -- any profile is "over budget"
			local dec, why = ReceiptFlow.decide(deps(d), receipt("p3"))
			T.expect(dec).toBe("NotProcessedYet")
			T.expect(string.find(why or "", "update_failed", 1, true) ~= nil).toBe(true)
			T.expect(d.profile().purchases.p3).toBe(nil)
			T.expect(d.profile().packs.velvet_lounge).toBe(nil)
		end)
		T.it("crash mid-save: not acknowledged, and nothing half-written", function()
			local store = FakeStore.new()
			local d = fakeData(store, 1e6)
			store:failNext("crash")
			T.expect((ReceiptFlow.decide(deps(d), receipt("p4")))).toBe("NotProcessedYet")
			store:recover()
			local raw = store:read("u_1")
			T.expect(raw.data.purchases.p4).toBe(nil)
		end)
		T.it("profile not loaded or unknown product -> NotProcessedYet", function()
			local store = FakeStore.new()
			local d = fakeData(store, 1e6)
			d.loaded = false
			T.expect((ReceiptFlow.decide(deps(d), receipt("p5")))).toBe("NotProcessedYet")
			d.loaded = true
			local bad = receipt("p6")
			bad.ProductId = 999
			T.expect((ReceiptFlow.decide(deps(d), bad))).toBe("NotProcessedYet")
			T.expect(d.profile().purchases.p6).toBe(nil)
		end)
	end)
end
