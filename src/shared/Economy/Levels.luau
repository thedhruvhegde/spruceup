--!strict
--[[
	Economy/Levels — XP curve (pure).

	XP needed to go from level L to L + 1 = round(base * growth^(L - 1)).
	Levels.fromXp(totalXp, curve) -> (level, xpIntoLevel, xpForNextLevel)
	xpForNextLevel is 0 at maxLevel.
]]

export type Curve = { base: number, growth: number, maxLevel: number? }

local Levels = {}

local DEFAULT_MAX = 100

function Levels.xpForLevel(level: number, curve: Curve): number
	return math.max(1, math.floor(curve.base * curve.growth ^ (level - 1) + 0.5))
end

function Levels.totalXpFor(level: number, curve: Curve): number
	local total = 0
	for l = 1, level - 1 do
		total += Levels.xpForLevel(l, curve)
	end
	return total
end

function Levels.fromXp(totalXp: number, curve: Curve): (number, number, number)
	local maxLevel = curve.maxLevel or DEFAULT_MAX
	local xp = math.max(0, math.floor(totalXp))
	local level = 1
	while level < maxLevel do
		local need = Levels.xpForLevel(level, curve)
		if xp < need then
			return level, xp, need
		end
		xp -= need
		level += 1
	end
	return maxLevel, xp, 0
end

return Levels
