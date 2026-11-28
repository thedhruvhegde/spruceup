--!strict
--[[
	UI/Toolbar — layout maths for floating tool bars (pure).

	Toolbar.fit(available, count, preferred, minSize, gap) -> Fit
	  Fits `count` square buttons into `available` px: keeps the preferred size
	  on one line when it fits, shrinks towards minSize next, and only then
	  wraps into extra lines. Buttons never drop below minSize (tap target).
	Toolbar.span(count, size, gap) -> px length of a run of buttons
	Toolbar.cameraBar(cfg, screen, count, collapsed) -> BarRect
	  Thumb-reachable placement for the camera mode bar: a column on the
	  left edge just above the bottom palette (portrait), or a row along the
	  bottom-left beside the side palette (landscape). Collapsed it is a
	  single button in the same corner.
	Toolbar.aboveDock(cfg, screen, height, reserveLeft, reserveRight) -> BarRect
	  A horizontal strip just above the palette between two reserved gutters
	  (the selection toolbar uses this).
	Toolbar.cycle(ids, current, dir) -> id   wraps; unknown current -> first
]]

export type Fit = {
	size: number, -- px per button
	perLine: number,
	lines: number,
	length: number, -- px along the main axis (longest line)
	depth: number, -- px across (lines * size + gaps)
}

export type ToolbarCfg = {
	button: number,
	minButton: number,
	gap: number,
	margin: number,
}

export type Screen = {
	w: number,
	h: number,
	dock: string, -- "bottom" | "side"
	paletteSize: number, -- current (collapsed or expanded) px height or width
	top: number, -- px reserved for the HUD at the top
}

export type BarRect = {
	x: number,
	y: number,
	w: number,
	h: number,
	direction: string, -- "vertical" | "horizontal"
	size: number,
	lines: number,
}

local Toolbar = {}

function Toolbar.span(count: number, size: number, gap: number): number
	if count <= 0 then
		return 0
	end
	return count * size + (count - 1) * gap
end

function Toolbar.fit(available: number, count: number, preferred: number, minSize: number, gap: number): Fit
	local minS = math.max(1, minSize)
	local pref = math.max(minS, preferred)
	if count <= 0 then
		return { size = pref, perLine = 0, lines = 0, length = 0, depth = 0 }
	end
	-- one line at the preferred size
	if Toolbar.span(count, pref, gap) <= available then
		return {
			size = pref,
			perLine = count,
			lines = 1,
			length = Toolbar.span(count, pref, gap),
			depth = pref,
		}
	end
	-- one line, shrunk (never under the tap target)
	local shrunk = math.floor((available - (count - 1) * gap) / count)
	if shrunk >= minS then
		return {
			size = shrunk,
			perLine = count,
			lines = 1,
			length = Toolbar.span(count, shrunk, gap),
			depth = shrunk,
		}
	end
	-- wrap at the minimum size
	local perLine = math.max(1, math.floor((available + gap) / (minS + gap)))
	local lines = math.ceil(count / perLine)
	return {
		size = minS,
		perLine = perLine,
		lines = lines,
		length = Toolbar.span(math.min(perLine, count), minS, gap),
		depth = Toolbar.span(lines, minS, gap),
	}
end

function Toolbar.cameraBar(cfg: ToolbarCfg, screen: Screen, count: number, collapsed: boolean): BarRect
	local m = cfg.margin
	local n = if collapsed then 1 else count
	if screen.dock == "bottom" then
		local bottom = screen.h - screen.paletteSize - m * 2
		local available = math.max(0, bottom - screen.top - m)
		local f = Toolbar.fit(available, n, cfg.button, cfg.minButton, cfg.gap)
		-- extra columns grow to the right
		local w = Toolbar.span(f.lines, f.size, cfg.gap)
		local h = Toolbar.span(math.min(f.perLine, n), f.size, cfg.gap)
		return { x = m, y = bottom - h, w = w, h = h, direction = "vertical", size = f.size, lines = f.lines }
	end
	local right = screen.w - screen.paletteSize - m * 2
	local available = math.max(0, right - m)
	local f = Toolbar.fit(available, n, cfg.button, cfg.minButton, cfg.gap)
	local w = Toolbar.span(math.min(f.perLine, n), f.size, cfg.gap)
	local h = Toolbar.span(f.lines, f.size, cfg.gap)
	return {
		x = m,
		y = screen.h - m - h,
		w = w,
		h = h,
		direction = "horizontal",
		size = f.size,
		lines = f.lines,
	}
end

function Toolbar.aboveDock(
	cfg: ToolbarCfg,
	screen: Screen,
	height: number,
	reserveLeft: number,
	reserveRight: number
): BarRect
	local m = cfg.margin
	local x = reserveLeft + m
	local w, bottom
	if screen.dock == "bottom" then
		-- between the camera bar (left) and the undo/redo column (right), above the sheet
		w = math.max(cfg.minButton, screen.w - reserveLeft - reserveRight - m * 2)
		bottom = screen.h - screen.paletteSize - m * 2
	else
		-- side dock: the undo/redo column stands just left of the side panel,
		-- so the strip ends before both of them
		local right = screen.w - screen.paletteSize - m * 2 - reserveRight
		w = math.max(cfg.minButton, right - x)
		bottom = screen.h - m
	end
	return {
		x = x,
		y = bottom - height,
		w = w,
		h = height,
		direction = "horizontal",
		size = height,
		lines = 1,
	}
end

function Toolbar.cycle(ids: { string }, current: string?, dir: number): string?
	local n = #ids
	if n == 0 then
		return nil
	end
	local i = if current then table.find(ids, current) else nil
	if i == nil then
		return ids[1]
	end
	return ids[((i - 1 + dir) % n) + 1]
end

return Toolbar
