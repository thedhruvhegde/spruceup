--!strict
--[[
	UI/Inventory/Sheet — inventory sheet geometry (pure). Guarantees the item
	grid always shows at least `minRows` (2) full rows of cards.

	Sheet.fit(bodyW, bodyH, cfg, extra?) -> Fit
	  bodyW/H: px of the palette body (below the palette header).
	  extra: px of optional rows currently shown (folders, filter chips).
	  Normal chrome = toolbar + source tabs. When two rows of the smallest
	  card would not fit under that, the layout goes COMPACT: source tabs move
	  into the toolbar's "⋯" menu, leaving only the toolbar. The tile then
	  grows to fill the height for exactly minRows rows, clamped to
	  [minTile, maxTile]; minTile is at least the tap target.
	  Fit = { compact, tile, cardH, cols, rows, gridH, chrome }
	Sheet.halfHeight(viewH, baseHalf, headerH, cfg) -> px
	  Height of the portrait "half" snap: tall enough for normal chrome plus
	  minRows rows of minTile cards, at least the old half size, and never
	  more than cfg.maxHalfFraction of the screen (the room stays visible).

	cfg (data/ui.json inventory.sheet): { toolbar, tabs, gap, label, minTile,
	  maxTile, minRows, pad, maxHalfFraction, tapTarget }
]]

export type Cfg = {
	toolbar: number,
	tabs: number,
	gap: number,
	label: number,
	minTile: number,
	maxTile: number,
	minRows: number,
	pad: number,
	maxHalfFraction: number,
	tapTarget: number,
}

export type Fit = {
	compact: boolean,
	tile: number,
	cardH: number,
	cols: number,
	rows: number,
	gridH: number,
	chrome: number,
}

local Sheet = {}

local function minTile(cfg: Cfg): number
	return math.max(cfg.minTile, cfg.tapTarget)
end

-- Grid height needed for `rows` rows of `tile` cards.
function Sheet.gridFor(cfg: Cfg, rows: number, tile: number): number
	return rows * (tile + cfg.label) + (rows - 1) * cfg.gap + cfg.pad
end

function Sheet.fit(bodyW: number, bodyH: number, cfg: Cfg, extra: number?): Fit
	local more = extra or 0
	local lo = minTile(cfg)
	local normalChrome = cfg.toolbar + cfg.tabs + more
	local compact = bodyH - normalChrome < Sheet.gridFor(cfg, cfg.minRows, lo)
	local chrome = if compact then cfg.toolbar + more else normalChrome
	local avail = math.max(0, bodyH - chrome)
	local rows = cfg.minRows
	local tile = math.floor((avail - cfg.pad - (rows - 1) * cfg.gap) / rows) - cfg.label
	tile = math.clamp(tile, lo, math.max(lo, cfg.maxTile))
	-- never wider than the body allows for at least two columns
	local widthCap = math.floor((bodyW - cfg.gap) / 2)
	if widthCap >= lo and tile > widthCap then
		tile = widthCap
	end
	local cardH = tile + cfg.label
	local cols = math.max(1, math.floor((bodyW + cfg.gap) / (tile + cfg.gap)))
	local fitRows = math.max(0, math.floor((avail - cfg.pad + cfg.gap) / (cardH + cfg.gap)))
	return {
		compact = compact,
		tile = tile,
		cardH = cardH,
		cols = cols,
		rows = fitRows,
		gridH = avail,
		chrome = chrome,
	}
end

function Sheet.halfHeight(viewH: number, baseHalf: number, headerH: number, cfg: Cfg): number
	local need = headerH + cfg.toolbar + cfg.tabs + Sheet.gridFor(cfg, cfg.minRows, minTile(cfg))
	local cap = math.floor(viewH * cfg.maxHalfFraction)
	return math.min(math.max(baseHalf, need), math.max(cap, baseHalf))
end

return Sheet
