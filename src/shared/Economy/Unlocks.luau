--!strict
--[[
	Economy/Unlocks — can this player use this item? (pure)

	Unlocks.canUse(profile, itemDef, ownedPasses) -> (boolean, reason?)
	  ownedPasses: { [passKey]: true } from the Store service (game passes).
	  An explicit grant (profile.owned[itemId]) always wins.

	  free          always
	  coins         bought (profile.owned)              reason "needs_coins"
	  level         profile.level >= rule.level         reason "needs_level"
	  gamepass      ownedPasses[rule.passKey]           reason "needs_pass"
	  product_pack  profile.packs[rule.packKey]         reason "needs_pack"
	  event         granted during the event (owned)    reason "event_only"
	  judge_tier    profile.fairJudge.tier >= rule.tier reason "needs_judge_tier"

	Unlocks.coinPrice(profile, itemDef) -> (price?, reason?) for coin purchases.
	Unlocks.canUseMaterial(profile, choice, materials, ownedPasses) -> (boolean, reason?)
	  choice: MaterialChoice { material, wood? }; materials: data/materials.json.
	  Unknown materials/woods are refused. An entry may carry an optional
	  `unlock` (same UnlockRule shapes as items); entries without one are
	  free. Explicit grants live in profile.owned["material:<key>"] /
	  profile.owned["wood:<key>"].
	Pay never wins: premium variants share theme tags and score weight with
	their free base (validator-enforced), so this only gates cosmetics.
]]
local Types = require("../Types")

export type ProfileView = {
	level: number,
	owned: { [string]: boolean },
	packs: { [string]: boolean },
	fairJudge: { tier: number },
}

local Unlocks = {}

local function ruleAllows(
	profile: ProfileView,
	rule: any,
	grantKey: string,
	ownedPasses: { [string]: boolean }?
): (boolean, string?)
	if profile.owned[grantKey] then
		return true, nil
	end
	local t = rule and rule.type
	if t == nil or t == "free" then
		return true, nil
	elseif t == "coins" then
		return false, "needs_coins"
	elseif t == "level" then
		if profile.level >= (rule.level or math.huge) then
			return true, nil
		end
		return false, "needs_level"
	elseif t == "gamepass" then
		if ownedPasses and ownedPasses[rule.passKey] then
			return true, nil
		end
		return false, "needs_pass"
	elseif t == "product_pack" then
		if profile.packs[rule.packKey] then
			return true, nil
		end
		return false, "needs_pack"
	elseif t == "event" then
		return false, "event_only"
	elseif t == "judge_tier" then
		if profile.fairJudge.tier >= (rule.tier or math.huge) then
			return true, nil
		end
		return false, "needs_judge_tier"
	end
	return false, "unknown_rule"
end

function Unlocks.canUseMaterial(
	profile: ProfileView,
	choice: { material: string, wood: string? },
	materials: any,
	ownedPasses: { [string]: boolean }?
): (boolean, string?)
	if type(choice) ~= "table" or type(choice.material) ~= "string" then
		return false, "bad_choice"
	end
	local mats = type(materials) == "table" and materials.materials or nil
	if type(mats) == "table" then
		local m = mats[choice.material]
		if m == nil then
			return false, "unknown_material"
		end
		local ok, why = ruleAllows(profile, m.unlock, "material:" .. choice.material, ownedPasses)
		if not ok then
			return false, why
		end
	end
	if choice.wood ~= nil then
		if choice.material ~= "wood" then
			return false, "wood_needs_wood"
		end
		local woods = type(materials) == "table" and materials.woods or nil
		if type(woods) == "table" then
			local w = woods[choice.wood]
			if w == nil then
				return false, "unknown_wood"
			end
			return ruleAllows(profile, w.unlock, "wood:" .. choice.wood, ownedPasses)
		end
	end
	return true, nil
end

function Unlocks.canUse(
	profile: ProfileView,
	def: Types.ItemDef,
	ownedPasses: { [string]: boolean }?
): (boolean, string?)
	if profile.owned[def.id] then
		return true, nil
	end
	local rule: any = def.unlock
	local t = rule and rule.type
	if t == "free" then
		return true, nil
	elseif t == "coins" then
		return false, "needs_coins"
	elseif t == "level" then
		if profile.level >= (rule.level or math.huge) then
			return true, nil
		end
		return false, "needs_level"
	elseif t == "gamepass" then
		if ownedPasses and ownedPasses[rule.passKey] then
			return true, nil
		end
		return false, "needs_pass"
	elseif t == "product_pack" then
		if profile.packs[rule.packKey] then
			return true, nil
		end
		return false, "needs_pack"
	elseif t == "event" then
		return false, "event_only"
	elseif t == "judge_tier" then
		if profile.fairJudge.tier >= (rule.tier or math.huge) then
			return true, nil
		end
		return false, "needs_judge_tier"
	end
	return false, "unknown_rule"
end

function Unlocks.coinPrice(profile: ProfileView, def: Types.ItemDef): (number?, string?)
	local rule: any = def.unlock
	if rule == nil or rule.type ~= "coins" then
		return nil, "not_for_coins"
	end
	if profile.owned[def.id] then
		return nil, "already_owned"
	end
	local price = rule.coins
	if type(price) ~= "number" or price < 0 or price % 1 ~= 0 then
		return nil, "bad_price"
	end
	return price, nil
end

return Unlocks
