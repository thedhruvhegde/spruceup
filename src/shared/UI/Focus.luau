--!strict
--[[
	UI/Focus — gamepad focus order (pure).

	Given rectangles of selectable elements, compute explicit up/down/left/right
	neighbours (assigned to GuiObject.NextSelection* by the client) and a
	reading-order list for the default selection. Roblox's built-in spatial
	navigation is decent but jumps between panels; explicit neighbours keep the
	cursor inside one panel.
]]

export type Rect = { id: string, x: number, y: number, w: number, h: number }
export type Neighbours = { up: string?, down: string?, left: string?, right: string? }

local Focus = {}

local function centre(r: Rect): (number, number)
	return r.x + r.w / 2, r.y + r.h / 2
end

-- Reading order: rows top-to-bottom (rows grouped within rowTolerance px), then left-to-right.
function Focus.order(rects: { Rect }, rowTolerance: number?): { string }
	local tol = rowTolerance or 8
	local list = table.clone(rects)
	table.sort(list, function(a, b)
		local _, ay = centre(a)
		local _, by = centre(b)
		if math.abs(ay - by) > tol then
			return ay < by
		end
		local ax = centre(a)
		local bx = centre(b)
		if ax ~= bx then
			return ax < bx
		end
		return a.id < b.id
	end)
	local out = {}
	for _, r in list do
		table.insert(out, r.id)
	end
	return out
end

-- Best candidate in a direction: must lie in the half-plane, scored by distance
-- along the axis plus double the off-axis distance (prefers straight lines).
local function best(from: Rect, rects: { Rect }, dx: number, dy: number): string?
	local fx, fy = centre(from)
	local bestId: string? = nil
	local bestScore = math.huge
	for _, r in rects do
		if r.id ~= from.id then
			local cx, cy = centre(r)
			local ax, ay = cx - fx, cy - fy
			local along = ax * dx + ay * dy
			if along > 0.5 then
				local off = math.abs(ax * dy - ay * dx)
				local score = along + off * 2
				if score < bestScore or (score == bestScore and bestId ~= nil and r.id < bestId) then
					bestScore = score
					bestId = r.id
				end
			end
		end
	end
	return bestId
end

function Focus.neighbours(rects: { Rect }): { [string]: Neighbours }
	local out: { [string]: Neighbours } = {}
	for _, r in rects do
		out[r.id] = {
			up = best(r, rects, 0, -1),
			down = best(r, rects, 0, 1),
			left = best(r, rects, -1, 0),
			right = best(r, rects, 1, 0),
		}
	end
	return out
end

-- Grid helper for uniform card grids: index -> neighbour indices (nil at edges).
function Focus.gridNeighbours(count: number, columns: number, index: number): Neighbours
	local function id(i: number): string?
		if i >= 1 and i <= count then
			return tostring(i)
		end
		return nil
	end
	local col = (index - 1) % columns
	return {
		up = id(index - columns),
		down = id(index + columns),
		left = if col > 0 then id(index - 1) else nil,
		right = if col < columns - 1 then id(index + 1) else nil,
	}
end

return Focus
