--!strict
--[[
	UI/Stars — star-rating math (pure).
	The star widget is large and touch-first: a tap anywhere across its width
	maps to a whole star 1..5. Half stars are display-only.
]]

local Stars = {}

Stars.MAX = 5

function Stars.clamp(stars: number): number
	if stars ~= stars then
		return 1
	end
	return math.clamp(math.floor(stars + 0.5), 1, Stars.MAX)
end

-- x: pointer x relative to the widget's left edge; width: widget width.
-- Returns a whole star 1..count. Touches slightly outside the bounds clamp.
function Stars.fromPosition(x: number, width: number, count: number?): number
	local n = count or Stars.MAX
	if width <= 0 then
		return 1
	end
	local idx = math.floor(x / (width / n)) + 1
	return math.clamp(idx, 1, n)
end

-- Fill state per star for a (possibly fractional) display value.
-- Returns {"full"|"half"|"empty"} of length count.
function Stars.fills(value: number, count: number?): { string }
	local n = count or Stars.MAX
	local out = table.create(n, "empty")
	for i = 1, n do
		if value >= i - 0.25 then
			out[i] = "full"
		elseif value >= i - 0.75 then
			out[i] = "half"
		end
	end
	return out
end

-- Voting UX hint: enabled after the minimum dwell (server enforces too).
function Stars.canVote(now: number, startsAt: number, minDwell: number, isOwn: boolean): boolean
	if isOwn then
		return false
	end
	return now - startsAt >= minDwell
end

-- Seconds until voting unlocks (0 when unlocked).
function Stars.unlockIn(now: number, startsAt: number, minDwell: number): number
	return math.max(0, startsAt + minDwell - now)
end

-- Short accessible label for screen readers / tooltips.
function Stars.label(stars: number): string
	local s = Stars.clamp(stars)
	return if s == 1 then "1 star" else `{s} stars`
end

-- Gamepad: DPad left/right steps the selection, wrapping disabled.
function Stars.step(current: number?, delta: number): number
	local base = current or 0
	return math.clamp(base + delta, 1, Stars.MAX)
end

return Stars
