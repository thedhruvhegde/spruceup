--!strict
--[[
	Economy/ReceiptFlow — the ProcessReceipt decision, independent of Roblox
	so it can be tested against a failing fake store (D-016).

	ReceiptFlow.decide(deps, info) -> "PurchaseGranted" | "NotProcessedYet"

	deps:
	  hasProfile() -> boolean            profile loaded for info.PlayerId
	  update(fn) -> (ok, err?)           Data:update for that player; fn may
	                                     return false to abort (no change)
	  saveNow() -> (ok, err?)            persists every prior update
	  product(productId) -> Product?
	  now() -> number
	  cfg                                Receipts cfg

	Rules: PurchaseGranted is returned ONLY when the PurchaseId is recorded
	in the profile AND a save including it committed. Anything else
	(not loaded, unknown product, update refused, save failed) returns
	NotProcessedYet so Roblox retries; the PurchaseId ledger makes retries
	grant at most once.
]]
local Receipts = require("./Receipts")

export type Decision = "PurchaseGranted" | "NotProcessedYet"

export type Deps = {
	hasProfile: () -> boolean,
	update: (fn: (any) -> any) -> (boolean, any),
	saveNow: () -> (boolean, string?),
	product: (productId: number) -> Receipts.Product?,
	now: () -> number,
	cfg: { maxReceipts: number, receiptKeepDays: number, gallerySlotsMax: number? },
	log: ((msg: string) -> ())?,
}

local ReceiptFlow = {}

function ReceiptFlow.decide(deps: Deps, info: { PurchaseId: any, ProductId: number }): (Decision, string?)
	if not deps.hasProfile() then
		return "NotProcessedYet", "not_loaded"
	end
	local purchaseId = tostring(info.PurchaseId)
	local product = deps.product(info.ProductId)
	local status: Receipts.Status = "invalid"
	local detail: string? = nil
	local okUpdate, err = deps.update(function(p)
		status, detail = Receipts.apply(p, purchaseId, product, deps.now(), deps.cfg)
		return status == "granted"
	end)
	if status == "invalid" then
		return "NotProcessedYet", detail
	end
	if status == "granted" and not okUpdate then
		-- the grant was computed but not committed to the profile
		return "NotProcessedYet", "update_failed:" .. tostring(err)
	end
	-- "duplicate": already in the profile; make sure that's persisted too
	local okSave, saveErr = deps.saveNow()
	if not okSave then
		return "NotProcessedYet", "save_failed:" .. tostring(saveErr)
	end
	return "PurchaseGranted", status
end

return ReceiptFlow
