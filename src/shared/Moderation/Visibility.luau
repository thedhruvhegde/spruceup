--!strict
--[[
	Visibility — pure rules for who may see user-generated content (brief §16).

	Visibility.canvasPolicy(q, cfg) -> { include: boolean, blur: boolean }
	  q.context: "own" | "tour" | "results" | "gallery"
	  * the author always sees their own canvases, unblurred
	  * hidden (reported / admin) canvases are never sent to anyone else
	  * other viewers get canvases only in cfg.visibleContexts, or while the
	    round phase is in cfg.visiblePhases (i.e. after Results begins)
	  * authors below cfg.blurBelowTier are blurred until the viewer taps
	Visibility.chatAllowed(phase, isBuilder, cfg) -> boolean
	Visibility.isQuickEmote(id, cfg) -> boolean
	Visibility.defaultRoomName(template, n) -> string
]]

export type CanvasQuery = {
	context: string,
	phase: string,
	authorTier: number,
	hidden: boolean,
	viewerIsAuthor: boolean,
}

export type CanvasConfig = {
	visiblePhases: { string },
	visibleContexts: { string },
	blurBelowTier: number,
}

export type ChatConfig = {
	blockedPhasesForBuilders: { string },
	quickEmotes: { string },
}

export type Policy = { include: boolean, blur: boolean }

local Visibility = {}

local function has(list: { string }, v: string): boolean
	for _, x in list do
		if x == v then
			return true
		end
	end
	return false
end

function Visibility.canvasPolicy(q: CanvasQuery, cfg: CanvasConfig): Policy
	if q.viewerIsAuthor or q.context == "own" then
		return { include = q.viewerIsAuthor, blur = false }
	end
	if q.hidden then
		return { include = false, blur = false }
	end
	local open = has(cfg.visibleContexts, q.context)
		or (q.context ~= "tour" and has(cfg.visiblePhases, q.phase))
	if not open then
		return { include = false, blur = false }
	end
	return { include = true, blur = q.authorTier < cfg.blurBelowTier }
end

function Visibility.chatAllowed(phase: string, isBuilder: boolean, cfg: ChatConfig): boolean
	if isBuilder and has(cfg.blockedPhasesForBuilders, phase) then
		return false
	end
	return true
end

function Visibility.isQuickEmote(id: any, cfg: ChatConfig): boolean
	return type(id) == "string" and has(cfg.quickEmotes, id)
end

function Visibility.defaultRoomName(template: string, n: number): string
	local s = string.gsub(template, "{n}", tostring(math.floor(n)))
	return s
end

return Visibility
