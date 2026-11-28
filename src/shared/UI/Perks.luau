--!strict
--[[
	UI/Perks — friendly perk gating for controls (pure). `perks` is
	data/economy.json "perks" ({ [id]: { level, desc } }); `labels` is
	data/ui.json "perkLabels". The server is authoritative
	(Economy:hasPerk); this only decides how a control looks and what the
	lock message says.

	Perks.level(perks, id) -> number?        level the perk unlocks at
	Perks.unlocked(perks, id, playerLevel, owned?) -> boolean
	  owned: optional set of perk ids the profile reports (passes, grants)
	Perks.gate(perks, id, playerLevel, owned?, labels?) -> Gate
	Perks.lockText(level) -> "Unlocks at level 5"
	Perks.nextUnlock(perks, playerLevel) -> { id, level }?  soonest locked perk
]]

export type PerkDef = { level: number?, desc: string? }
export type Gate = {
	id: string,
	locked: boolean,
	level: number?, -- unlock level (nil = unknown perk)
	levelsToGo: number,
	text: string, -- one friendly line for the control
	short: string, -- badge text, e.g. "Lv 5"
	label: string, -- display name
	desc: string,
}

local Perks = {}

function Perks.level(perks: { [string]: PerkDef }?, id: string): number?
	local p = perks and perks[id]
	if type(p) == "table" and type(p.level) == "number" then
		return p.level
	end
	return nil
end

function Perks.unlocked(
	perks: { [string]: PerkDef }?,
	id: string,
	playerLevel: number?,
	owned: { [string]: boolean }?
): boolean
	if owned and owned[id] then
		return true
	end
	local need = Perks.level(perks, id)
	if need == nil then
		return false -- unknown perks stay locked: never promise what the server won't grant
	end
	return (playerLevel or 1) >= need
end

function Perks.lockText(level: number): string
	return `Unlocks at level {level}`
end

local function prettyId(id: string): string
	local s = string.gsub(id, "_", " ")
	return (string.gsub(s, "^%l", string.upper))
end

function Perks.gate(
	perks: { [string]: PerkDef }?,
	id: string,
	playerLevel: number?,
	owned: { [string]: boolean }?,
	labels: { [string]: string }?
): Gate
	local need = Perks.level(perks, id)
	local lv = playerLevel or 1
	local unlocked = Perks.unlocked(perks, id, playerLevel, owned)
	local label = (labels and labels[id]) or prettyId(id)
	local p = perks and perks[id]
	local desc = if type(p) == "table" and type(p.desc) == "string" then p.desc else ""
	if unlocked then
		return {
			id = id,
			locked = false,
			level = need,
			levelsToGo = 0,
			text = "",
			short = "",
			label = label,
			desc = desc,
		}
	end
	if need == nil then
		return {
			id = id,
			locked = true,
			level = nil,
			levelsToGo = 0,
			text = "Coming soon!",
			short = "Soon",
			label = label,
			desc = desc,
		}
	end
	local togo = math.max(1, need - lv)
	local text = Perks.lockText(need)
	if togo == 1 then
		text ..= " (just one more level!)"
	end
	return {
		id = id,
		locked = true,
		level = need,
		levelsToGo = togo,
		text = text,
		short = `Lv {need}`,
		label = label,
		desc = desc,
	}
end

function Perks.nextUnlock(perks: { [string]: PerkDef }?, playerLevel: number?): { id: string, level: number }?
	local best: { id: string, level: number }? = nil
	for id, p in perks or {} do
		local need = if type(p) == "table" then p.level else nil
		if type(need) == "number" and need > (playerLevel or 1) then
			local b = best
			if b == nil or need < b.level or (need == b.level and id < b.id) then
				best = { id = id, level = need }
			end
		end
	end
	return best
end

return Perks
