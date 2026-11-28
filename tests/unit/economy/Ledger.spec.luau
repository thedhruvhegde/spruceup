--!strict
local Ledger = require("../../../src/shared/Economy/Ledger")

local cfg = { maxLedgerEntries = 5, maxGrantKeys = 4, grantKeyKeepDays = 30 }
local function wallet(): any
	return { coins = 0, grants = {}, ledger = {} }
end

return function(T)
	T.describe("Economy.Ledger", function()
		T.it("applies a grant once per idempotency key", function()
			local w = wallet()
			T.expect(select(2, Ledger.apply(w, 50, "round", "round:1", 0, cfg))).toBe("applied")
			local ok, res = Ledger.apply(w, 50, "round", "round:1", 1, cfg)
			T.expect(ok).toBe(true)
			T.expect(res).toBe("duplicate")
			T.expect(w.coins).toBe(50)
			T.expect(#w.ledger).toBe(1)
		end)
		T.it("never lets the balance go negative", function()
			local w = wallet()
			Ledger.apply(w, 30, "round", "a", 0, cfg)
			local ok, res = Ledger.apply(w, -31, "buy", "buy:x", 0, cfg)
			T.expect(ok).toBe(false)
			T.expect(res).toBe("insufficient")
			T.expect(w.coins).toBe(30)
			T.expect(Ledger.has(w, "buy:x")).toBe(false) -- a refused spend can be retried
			T.expect((Ledger.apply(w, -30, "buy", "buy:x", 0, cfg))).toBe(true)
			T.expect(w.coins).toBe(0)
		end)
		T.it("rejects non-integer, NaN, huge amounts and bad keys", function()
			local w = wallet()
			T.expect(select(2, Ledger.apply(w, 1.5, "r", "k1", 0, cfg))).toBe("invalid")
			T.expect(select(2, Ledger.apply(w, 0 / 0, "r", "k2", 0, cfg))).toBe("invalid")
			T.expect(select(2, Ledger.apply(w, math.huge, "r", "k3", 0, cfg))).toBe("invalid")
			T.expect(select(2, Ledger.apply(w, 5, "r", "", 0, cfg))).toBe("invalid")
			T.expect(w.coins).toBe(0)
		end)
		T.it("records the running balance and keeps the log bounded", function()
			local w = wallet()
			for i = 1, 8 do
				Ledger.apply(w, 10, "r", "k" .. i, i, cfg)
			end
			T.expect(#w.ledger).toBe(5)
			T.expect(w.ledger[5].b).toBe(80)
			T.expect(w.ledger[1].k).toBe("k4")
		end)
		T.it("prunes only idempotency keys that are old and over the cap", function()
			local w = wallet()
			local day = 86400
			for i = 1, 6 do
				Ledger.apply(w, 1, "r", "old" .. i, i, cfg) -- day 0
			end
			-- all young relative to t=6, so none are dropped yet
			local n = 0
			for _ in w.grants do
				n += 1
			end
			T.expect(n).toBe(6)
			Ledger.apply(w, 1, "r", "new", 40 * day, cfg)
			n = 0
			for _ in w.grants do
				n += 1
			end
			T.expect(n).toBe(4)
			T.expect(Ledger.has(w, "new")).toBe(true)
		end)
		T.it("claimKey marks non-coin grants once", function()
			local w = wallet()
			T.expect(Ledger.claimKey(w, "season:s1:1:free", 0)).toBe(true)
			T.expect(Ledger.claimKey(w, "season:s1:1:free", 0)).toBe(false)
		end)
	end)
end
