--!strict
--[[
	UI/TextScale — text sizes from a role, the player's text-scale setting and
	the viewport. Pure; cfg is data/ui.json "text".
]]

export type TextCfg = {
	sizes: { [string]: number },
	scaleSteps: { number },
	minSize: number,
	maxSize: number,
	referenceShortSide: number,
	viewportFactorRange: { number },
}

local TextScale = {}

-- A bigger phone or a tablet gets slightly larger text; tiny screens never shrink
-- below the reference size by more than the configured factor.
function TextScale.viewportFactor(cfg: TextCfg, viewW: number, viewH: number): number
	local short = math.min(viewW, viewH)
	if short <= 0 then
		return 1
	end
	local f = short / cfg.referenceShortSide
	return math.clamp(f, cfg.viewportFactorRange[1], cfg.viewportFactorRange[2])
end

-- Snap any user scale to the nearest configured step.
function TextScale.snapScale(cfg: TextCfg, scale: number): number
	local best = cfg.scaleSteps[1] or 1
	local bestD = math.huge
	for _, s in cfg.scaleSteps do
		local d = math.abs(s - scale)
		if d < bestD then
			best, bestD = s, d
		end
	end
	return best
end

function TextScale.size(cfg: TextCfg, role: string, userScale: number, viewW: number, viewH: number): number
	local base = cfg.sizes[role] or cfg.sizes.body or 16
	local px = base * userScale * TextScale.viewportFactor(cfg, viewW, viewH)
	return math.clamp(math.floor(px + 0.5), cfg.minSize, cfg.maxSize)
end

-- Index of the next/previous step (for +/- buttons in Settings).
function TextScale.stepScale(cfg: TextCfg, current: number, dir: number): number
	local snapped = TextScale.snapScale(cfg, current)
	local idx = table.find(cfg.scaleSteps, snapped) or 1
	idx = math.clamp(idx + (if dir > 0 then 1 else -1), 1, #cfg.scaleSteps)
	return cfg.scaleSteps[idx]
end

return TextScale
