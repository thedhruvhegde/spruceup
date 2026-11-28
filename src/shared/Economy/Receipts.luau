--!strict
--[[
	Economy/Receipts — developer product grants (pure; D-016).

	Receipts.apply(profile, purchaseId, product, now, cfg) -> (status, detail?)
	  "granted"   grant applied and PurchaseId recorded (caller must SAVE the
	              profile before returning PurchaseGranted)
	  "duplicate" PurchaseId already recorded: grant nothing, just make sure
	              the profile is saved, then return PurchaseGranted
	  "invalid"   unknown/disabled product or malformed grant: return
	              NotProcessedYet (Roblox retries; the human fixes store.json)

	Product kinds (data/store.json):
	  item_pack      { packKey, items? }   -> profile.packs[packKey] (+ owned items)
	  gallery_slots  { slots }             -> profile.extraGallerySlots += slots
	  template_pack  { templates }         -> profile.templates[id] = true
	No product grants random contents (D-015).
]]
local Schema = require("../Data/Schema")

export type Product = {
	key: string,
	productId: number,
	kind: string,
	packKey: string?,
	items: { string }?,
	slots: number?,
	templates: { string }?,
}

export type Status = "granted" | "duplicate" | "invalid"

local Receipts = {}

function Receipts.apply(
	profile: Schema.Profile,
	purchaseId: string,
	product: Product?,
	now: number,
	cfg: { maxReceipts: number, receiptKeepDays: number, gallerySlotsMax: number? }
): (Status, string?)
	if type(purchaseId) ~= "string" or #purchaseId == 0 then
		return "invalid", "bad_purchase_id"
	end
	if profile.purchases[purchaseId] ~= nil then
		return "duplicate", nil
	end
	if product == nil or product.productId == 0 then
		return "invalid", "unknown_product"
	end
	local kind = product.kind
	if kind == "item_pack" then
		if type(product.packKey) ~= "string" then
			return "invalid", "bad_pack"
		end
		profile.packs[product.packKey :: string] = true
		for _, id in product.items or {} do
			profile.owned[id] = true
		end
	elseif kind == "gallery_slots" then
		local n = product.slots
		if type(n) ~= "number" or n <= 0 or n % 1 ~= 0 then
			return "invalid", "bad_slots"
		end
		local cap = cfg.gallerySlotsMax or math.huge
		profile.extraGallerySlots = math.min(cap, profile.extraGallerySlots + n)
	elseif kind == "template_pack" then
		if type(product.templates) ~= "table" then
			return "invalid", "bad_templates"
		end
		for _, id in product.templates :: { string } do
			profile.templates[id] = true
		end
	else
		return "invalid", "unknown_kind"
	end
	profile.purchases[purchaseId] = now
	Schema.pruneReceipts(profile, now, cfg)
	return "granted", nil
end

return Receipts
