--!strict
--[[
	Economy/Ledger — coin movements (pure).

	Every change to a balance goes through Ledger.apply with an idempotency
	key ("round:<roundId>", "quest:d:20500:place_20", "buy:<itemId>",
	"receipt:<PurchaseId>", ...). Applying the same key twice is a no-op that
	reports "duplicate", so retries and replays never double-grant.

	Invariants
	  * the balance is an integer and never goes below zero (a spend that
	    would overdraw is refused, nothing changes),
	  * amounts must be finite integers,
	  * the entry log is append-only; storage is bounded by keeping the most
	    recent `maxLedgerEntries` entries and pruning idempotency keys older
	    than `grantKeyKeepDays` once over `maxGrantKeys`.

	Works on any table with { coins, grants, ledger } (a Profile).
]]

export type Wallet = {
	coins: number,
	grants: { [string]: number },
	ledger: { { k: string, a: number, r: string, t: number, b: number } },
}

export type Cfg = { maxLedgerEntries: number, maxGrantKeys: number, grantKeyKeepDays: number }

export type Result = "applied" | "duplicate" | "insufficient" | "invalid"

local Ledger = {}

local MAX_ABS = 1_000_000_000

function Ledger.has(w: Wallet, key: string): boolean
	return w.grants[key] ~= nil
end

local function pruneKeys(w: Wallet, now: number, cfg: Cfg)
	local n = 0
	for _ in w.grants do
		n += 1
	end
	if n <= cfg.maxGrantKeys then
		return
	end
	local list: { { k: string, t: number } } = {}
	for k, t in w.grants do
		table.insert(list, { k = k, t = t })
	end
	table.sort(list, function(a: { k: string, t: number }, b: { k: string, t: number }): boolean
		return a.t < b.t
	end)
	local cutoff = now - cfg.grantKeyKeepDays * 86400
	local excess = n - cfg.maxGrantKeys
	for _, e in list do
		if excess <= 0 or e.t >= cutoff then
			break
		end
		w.grants[e.k] = nil
		excess -= 1
	end
end

-- Returns (ok, result). ok is true for "applied" and "duplicate".
function Ledger.apply(
	w: Wallet,
	amount: number,
	reason: string,
	key: string,
	now: number,
	cfg: Cfg
): (boolean, Result)
	if type(amount) ~= "number" or amount ~= amount or amount % 1 ~= 0 or math.abs(amount) > MAX_ABS then
		return false, "invalid"
	end
	if type(key) ~= "string" or #key == 0 or #key > 120 then
		return false, "invalid"
	end
	if w.grants[key] ~= nil then
		return true, "duplicate"
	end
	local nextBalance = w.coins + amount
	if nextBalance < 0 then
		return false, "insufficient"
	end
	w.coins = nextBalance
	w.grants[key] = now
	table.insert(w.ledger, { k = key, a = amount, r = reason, t = now, b = nextBalance })
	local over = #w.ledger - cfg.maxLedgerEntries
	if over > 0 then
		for _ = 1, over do
			table.remove(w.ledger, 1)
		end
	end
	pruneKeys(w, now, cfg)
	return true, "applied"
end

-- Mark a non-coin grant (item, XP, flair) as applied under an idempotency key.
-- Returns false if the key was already used.
function Ledger.claimKey(w: Wallet, key: string, now: number): boolean
	if w.grants[key] ~= nil then
		return false
	end
	w.grants[key] = now
	return true
end

return Ledger
