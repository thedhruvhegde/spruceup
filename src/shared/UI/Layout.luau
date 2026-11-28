--!strict
--[[
	UI/Layout — responsive breakpoints and geometry helpers (pure).
	cfg is data/ui.json "layout"; tapTarget is data/ui.json "tapTarget".

	Mobile first: at 360x640 portrait the bottom palette takes about a third of
	the screen and collapses to a thin bar; in landscape it moves to a side
	panel so the room stays visible. The palette never covers more than
	paletteMaxFraction of the screen.
]]

export type LayoutCfg = {
	compactMaxShortSide: number,
	wideMinLongSide: number,
	paletteFractionPortrait: number,
	paletteFractionLandscape: number,
	paletteMaxFraction: number,
	paletteCollapsedHeight: number,
	sidePanelWidthLandscape: number,
	cardMinWidth: number,
	cardGap: number,
	hudTopHeight: number,
}

export type Breakpoint = {
	orientation: "portrait" | "landscape",
	compact: boolean, -- phone-sized
	wide: boolean, -- tablet / desktop
	paletteDock: "bottom" | "side",
	paletteSize: number, -- px height (bottom) or width (side) when expanded
	paletteCollapsedSize: number,
	paletteCoverage: number, -- fraction of the screen the expanded palette covers
	columns: number, -- catalog card columns
	cardSize: number, -- px
	tapTarget: number,
}

local Layout = {}

function Layout.columns(available: number, minCard: number, gap: number): number
	if available <= 0 then
		return 1
	end
	return math.max(1, math.floor((available + gap) / (minCard + gap)))
end

function Layout.cardSize(available: number, columns: number, gap: number): number
	return math.floor((available - gap * (columns - 1)) / columns)
end

function Layout.breakpoint(cfg: LayoutCfg, tapTarget: number, w: number, h: number): Breakpoint
	local portrait = h >= w
	local short = math.min(w, h)
	local long = math.max(w, h)
	local compact = short <= cfg.compactMaxShortSide
	local wide = long >= cfg.wideMinLongSide and not compact
	-- Landscape phones dock the palette at the side: bottom docking would hide the room.
	local dock: "bottom" | "side" = if portrait then "bottom" else "side"
	local size, coverage, columns, card
	local pad = 16
	if dock == "bottom" then
		local frac = math.min(cfg.paletteFractionPortrait, cfg.paletteMaxFraction)
		size = math.floor(h * frac)
		coverage = size / h
		columns = Layout.columns(w - pad * 2, cfg.cardMinWidth, cfg.cardGap)
		card = Layout.cardSize(w - pad * 2, columns, cfg.cardGap)
	else
		local frac = math.min(cfg.paletteFractionLandscape, cfg.paletteMaxFraction)
		size = math.min(cfg.sidePanelWidthLandscape, math.floor(w * frac))
		coverage = size / w
		columns = Layout.columns(size - pad * 2, cfg.cardMinWidth, cfg.cardGap)
		card = Layout.cardSize(size - pad * 2, columns, cfg.cardGap)
	end
	return {
		orientation = if portrait then "portrait" else "landscape",
		compact = compact,
		wide = wide,
		paletteDock = dock,
		paletteSize = size,
		paletteCollapsedSize = cfg.paletteCollapsedHeight,
		paletteCoverage = coverage,
		columns = columns,
		cardSize = math.max(card, tapTarget),
		tapTarget = tapTarget,
	}
end

-- Points on a circle for the dotted progress ring and the radial menu.
-- Returns offsets in [0,1] UDim2-scale space (centre 0.5,0.5), clockwise from 12 o'clock.
function Layout.ringPoints(n: number, radius: number): { { number } }
	local out = {}
	for i = 0, n - 1 do
		local a = (i / n) * 2 * math.pi
		table.insert(out, { 0.5 + math.sin(a) * radius, 0.5 - math.cos(a) * radius })
	end
	return out
end

-- Dialog height inside the safe area: grows with content up to
-- safeH - 2 * margin (never below chrome + one tap row), then scrolls.
-- Returns (height, scrolls).
function Layout.modalHeight(
	safeH: number,
	contentH: number,
	chromeH: number,
	margin: number
): (number, boolean)
	local maxH = math.max(chromeH + 48, safeH - margin * 2)
	local want = chromeH + contentH
	if want <= maxH then
		return want, false
	end
	return maxH, true
end

-- A vertical list anchored between a top and a bottom reserve (e.g. the
-- Intermission vote between the HUD and the mode buttons). Returns the
-- top y and the height; the list scrolls when its content is taller.
function Layout.band(
	safeH: number,
	topReserve: number,
	bottomReserve: number,
	contentH: number
): (number, number, boolean)
	local avail = math.max(0, safeH - topReserve - bottomReserve)
	local h = math.min(contentH, avail)
	return safeH - bottomReserve - h, h, contentH > avail
end

-- Ensures a requested pixel size meets the minimum tap target.
function Layout.tap(size: number, minTap: number): number
	return math.max(size, minTap)
end

return Layout
