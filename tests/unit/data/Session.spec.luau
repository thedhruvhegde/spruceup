--!strict
-- Session load/save against an in-memory fake DataStore, including the
-- brief §15 data-loss test: a server shuts down mid-save.
local FakeStore = require("./FakeStore")
local Session = require("../../../src/shared/Data/Session")
local Schema = require("../../../src/shared/Data/Schema")
local Receipts = require("../../../src/shared/Economy/Receipts")
local Ledger = require("../../../src/shared/Economy/Ledger")

local cfg = {
	lockStaleSeconds = 600,
	lockWaitAttempts = 3,
	retryAttempts = 4,
	retryBaseSeconds = 1,
	retryMaxSeconds = 8,
	hardMaxBytes = 4_000_000,
}
local ledgerCfg = { maxLedgerEntries = 50, maxGrantKeys = 300, grantKeyKeepDays = 30 }
local receiptCfg = { maxReceipts = 1000, receiptKeepDays = 120 }
local pack = { key = "pack_velvet_lounge", productId = 111, kind = "item_pack", packKey = "velvet_lounge" }

local function makeEnv(store: any, clock: { t: number })
	local slept = { total = 0, count = 0 }
	local env = {
		store = store,
		now = function()
			return clock.t
		end,
		sleep = function(s: number)
			slept.total += s
			slept.count += 1
			clock.t += s
		end,
		cfg = cfg,
	}
	return env, slept
end

-- What the Store service does on ProcessReceipt, minus Roblox: grant in
-- memory, save, and only report "PurchaseGranted" if the save committed.
local function processReceipt(
	env: any,
	key: string,
	session: string,
	profile: any,
	purchaseId: string
): (string, any)
	local copy = Schema.deepCopy(profile)
	local status = Receipts.apply(copy, purchaseId, pack, env.now(), receiptCfg)
	if status == "invalid" then
		return "NotProcessedYet", profile
	end
	local ok = Session.save(env, key, session, copy, false)
	return if ok then "PurchaseGranted" else "NotProcessedYet", copy
end

return function(T)
	T.describe("Data.Session", function()
		T.it("loads a fresh profile, saves and reloads it", function()
			local store = FakeStore.new()
			local clock = { t = 1000 }
			local env = makeEnv(store, clock)
			local p: any = Session.load(env, "u_1", "A:1", "A")
			T.expect(p and p.version).toBe(1)
			p.coins = 42
			T.expect((Session.save(env, "u_1", "A:1", p, true))).toBe(true)
			local raw = store:read("u_1")
			T.expect(raw.lock).toBe(nil)
			T.expect(raw.data.coins).toBe(42)
			local again: any = Session.load(env, "u_1", "B:1", "B")
			T.expect(again.coins).toBe(42)
		end)

		T.it("migrates a legacy raw v0 record on load and writes it back as v1", function()
			local store = FakeStore.new()
			store:write("u_2", { Coins = 300, Items = { "lamp" } })
			local env = makeEnv(store, { t = 1 })
			local p: any = Session.load(env, "u_2", "A:1", "A")
			T.expect(p.coins).toBe(300)
			T.expect(store:read("u_2").data.version).toBe(1)
		end)

		T.it("waits for a fresh foreign lock, then steals it", function()
			local store = FakeStore.new()
			local clock = { t = 1000 }
			local env, slept = makeEnv(store, clock)
			Session.load(env, "u_3", "A:1", "A")
			local p = Session.load(env, "u_3", "B:1", "B")
			T.expect(p ~= nil).toBe(true)
			T.expect(slept.count).toBe(2) -- waited twice, stole on the third attempt
			T.expect(store:read("u_3").lock.owner).toBe("B:1")
		end)

		T.it("steals a stale lock without waiting", function()
			local store = FakeStore.new()
			local clock = { t = 1000 }
			local env, slept = makeEnv(store, clock)
			Session.load(env, "u_4", "A:1", "A")
			clock.t += 601
			Session.load(env, "u_4", "B:1", "B")
			T.expect(slept.count).toBe(0)
		end)

		T.it("the old owner stops writing once its lock was stolen", function()
			local store = FakeStore.new()
			local clock = { t = 1000 }
			local env = makeEnv(store, clock)
			local a: any = Session.load(env, "u_5", "A:1", "A")
			clock.t += 700
			local b: any = Session.load(env, "u_5", "B:1", "B")
			b.coins = 5
			Session.save(env, "u_5", "B:1", b, false)
			a.coins = 999
			local ok, err = Session.save(env, "u_5", "A:1", a, true)
			T.expect(ok).toBe(false)
			T.expect(err).toBe("session_lost")
			T.expect(store:read("u_5").data.coins).toBe(5)
		end)

		T.it("retries transient errors with exponential backoff", function()
			local store = FakeStore.new()
			local env, slept = makeEnv(store, { t = 1 })
			local p: any = Session.load(env, "u_6", "A:1", "A")
			store:failNext("before")
			store:failNext("before")
			p.coins = 3
			T.expect((Session.save(env, "u_6", "A:1", p, false))).toBe(true)
			T.expect(slept.total).toBe(1 + 2)
			T.expect(store:read("u_6").data.coins).toBe(3)
		end)

		T.it("gives up after the retry budget with datastore_error", function()
			local store = FakeStore.new()
			local env = makeEnv(store, { t = 1 })
			for _ = 1, 10 do
				store:failNext("before")
			end
			local p, err = Session.load(env, "u_7", "A:1", "A")
			T.expect(p).toBe(nil)
			T.expect(err).toBe("datastore_error")
			T.expect(store:read("u_7")).toBe(nil) -- nothing written, nothing lost
		end)

		T.it("refuses to load (and never overwrites) data from a newer build", function()
			local store = FakeStore.new()
			store:write("u_8", { meta = { saves = 1, updatedAt = 0 }, data = { version = 7, coins = 1 } })
			local env = makeEnv(store, { t = 1 })
			local p, err = Session.load(env, "u_8", "A:1", "A")
			T.expect(p).toBe(nil)
			T.expect(err).toBe("future_version")
			T.expect(store:read("u_8").lock).toBe(nil)
			T.expect(store:read("u_8").data.version).toBe(7)
		end)

		T.it("refuses to save an oversized profile", function()
			local store = FakeStore.new()
			local env = makeEnv(store, { t = 1 })
			local p: any = Session.load(env, "u_9", "A:1", "A")
			p.junk = string.rep("x", 4_100_000)
			local ok, err = Session.save(env, "u_9", "A:1", p, false)
			T.expect(ok).toBe(false)
			T.expect(err).toBe("too_large")
		end)

		T.it("a lost response after commit is retried idempotently", function()
			local store = FakeStore.new()
			local env = makeEnv(store, { t = 1 })
			local p: any = Session.load(env, "u_10", "A:1", "A")
			Ledger.apply(p, 50, "round", "round:r1", 1, ledgerCfg)
			store:failNext("after")
			T.expect((Session.save(env, "u_10", "A:1", p, false))).toBe(true)
			local stored = store:read("u_10").data
			T.expect(stored.coins).toBe(50)
			T.expect(#stored.ledger).toBe(1)
		end)
	end)

	T.describe("Data loss test: shutdown mid-save", function()
		T.it("no committed progress is lost and a purchase is granted exactly once", function()
			local store = FakeStore.new()
			local clock = { t = 10_000 }
			local env = makeEnv(store, clock)

			-- Server A: player earns coins, autosave commits.
			local a: any = Session.load(env, "u_42", "A:1", "A")
			Ledger.apply(a, 120, "round", "round:r1", clock.t, ledgerCfg)
			T.expect((Session.save(env, "u_42", "A:1", a, false))).toBe(true)

			-- Player earns more and buys a pack; the server dies during the save
			-- that would have persisted both.
			Ledger.apply(a, 90, "round", "round:r2", clock.t, ledgerCfg)
			store:failNext("crash")
			local decision = processReceipt(env, "u_42", "A:1", a, "purchase-777")
			-- the crashed save never committed, so the receipt was NOT acknowledged
			T.expect(decision).toBe("NotProcessedYet")
			T.expect(store.crashed).toBe(true)
			-- Server A is gone: no PlayerRemoving / BindToClose save happens.
			store:recover()

			-- Server B: the player rejoins. A's lock is still fresh, so B waits,
			-- then takes over. The last committed state is intact.
			clock.t += 5
			local b: any = Session.load(env, "u_42", "B:1", "B")
			T.expect(b.coins).toBe(120)
			T.expect(b.grants["round:r1"] ~= nil).toBe(true)
			T.expect(b.purchases["purchase-777"]).toBe(nil)
			T.expect(b.packs.velvet_lounge).toBe(nil)

			-- Roblox re-delivers the unacknowledged receipt on server B.
			local d1, b1 = processReceipt(env, "u_42", "B:1", b, "purchase-777")
			T.expect(d1).toBe("PurchaseGranted")
			T.expect(b1.packs.velvet_lounge).toBe(true)
			-- ...and again (replay / duplicate delivery): grants nothing new.
			local d2, b2 = processReceipt(env, "u_42", "B:1", b1, "purchase-777")
			T.expect(d2).toBe("PurchaseGranted")
			local n = 0
			for _ in b2.purchases do
				n += 1
			end
			T.expect(n).toBe(1)

			-- Round r1 re-granted by a confused caller: idempotent.
			local _, res = Ledger.apply(b2, 120, "round", "round:r1", clock.t, ledgerCfg)
			T.expect(res).toBe("duplicate")
			T.expect(b2.coins).toBe(120)

			-- Server A "comes back" (e.g. a zombie process) and tries to save
			-- its stale copy: refused, so B's data is not clobbered.
			local okA, errA = Session.save(env, "u_42", "A:1", a, true)
			T.expect(okA).toBe(false)
			T.expect(errA).toBe("session_lost")

			-- B saves and releases on leave; final stored state.
			T.expect((Session.save(env, "u_42", "B:1", b2, true))).toBe(true)
			local final = store:read("u_42")
			T.expect(final.lock).toBe(nil)
			T.expect(final.data.coins).toBe(120)
			T.expect(final.data.packs.velvet_lounge).toBe(true)
			T.expect(final.data.purchases["purchase-777"] ~= nil).toBe(true)
		end)

		T.it("BindToClose-style release of many players commits all of them", function()
			local store = FakeStore.new()
			local clock = { t = 1 }
			local env = makeEnv(store, clock)
			local profiles = {}
			for i = 1, 8 do
				local p: any = Session.load(env, "u_" .. i, "A:" .. i, "A")
				p.coins = i * 10
				profiles[i] = p
			end
			store:failNext("before") -- one transient failure during shutdown
			for i = 1, 8 do
				T.expect((Session.save(env, "u_" .. i, "A:" .. i, profiles[i], true))).toBe(true)
			end
			for i = 1, 8 do
				local r = store:read("u_" .. i)
				T.expect(r.data.coins).toBe(i * 10)
				T.expect(r.lock).toBe(nil)
			end
		end)
	end)
end
